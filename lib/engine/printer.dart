/// What a printer can do, read from the printer itself.
library;

import 'dart:io';

import '../l10n/l10n.dart';
import 'ipp.dart';
import 'layout.dart';
import 'media.dart';
import 'raster.dart';

/// A printer the app knows how to reach.
class PrinterRef {
  const PrinterRef({required this.id, required this.name, required this.uri, this.model = '', this.location = ''});

  /// Stays the same when the printer gets a new network address.
  final String id;
  final String name;
  final Uri uri;
  final String model;
  final String location;

  /// The name without the hardware address that some printers add, as in "WorkCentre 3025 (24:DE:B1)".
  String get shortName {
    final short = name.replaceFirst(
      RegExp(r'\s*\((?:XRX)?[0-9A-F]{2}(?::?[0-9A-F]{2}){2,}\)$', caseSensitive: false),
      '',
    );
    return short.isEmpty ? name : short;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'uri': uri.toString(),
    'model': model,
    'location': location,
  };

  static PrinterRef? fromJson(Object? json) {
    if (json is! Map) return null;
    final uri = Uri.tryParse('${json['uri']}');
    if (uri == null || uri.host.isEmpty) return null;
    return PrinterRef(
      id: '${json['id']}',
      name: '${json['name']}',
      uri: uri,
      model: '${json['model'] ?? ''}',
      location: '${json['location'] ?? ''}',
    );
  }
}

/// How a job travels to the printer.
enum Delivery {
  urf('image/urf'),
  pwg('image/pwg-raster'),
  pdf('application/pdf'),
  jpeg('image/jpeg');

  const Delivery(this.mime);
  final String mime;
  RasterFormat? get raster => switch (this) {
    urf => RasterFormat.urf,
    pwg => RasterFormat.pwg,
    _ => null,
  };
}

enum PrintQuality {
  draft(3),
  normal(4),
  best(5);

  const PrintQuality(this.ipp);
  final int ipp;
  String label(AppLocalizations l) => switch (this) {
    draft => l.qualityDraft,
    normal => l.qualityNormal,
    best => l.qualityBest,
  };
}

class MediaType {
  const MediaType(this.keyword);
  final String keyword;
  String label(AppLocalizations l) => switch (keyword) {
    'auto' => l.mediaAuto,
    'stationery' => l.mediaPlain,
    'photographic' => l.mediaPhoto,
    'photographic-glossy' => l.mediaGlossy,
    'photographic-high-gloss' => l.mediaHighGloss,
    'photographic-semi-gloss' => l.mediaSemiGloss,
    'photographic-matte' => l.mediaMatte,
    'cardstock' => l.mediaCard,
    'envelope' => l.mediaEnvelope,
    'labels' => l.mediaLabels,
    'transparency' => l.mediaTransparency,
    _ => () {
      final s = keyword.replaceAll(RegExp('[-_.]+'), ' ').trim();
      return s.isEmpty ? keyword : s[0].toUpperCase() + s.substring(1);
    }(),
  };
}

class PrinterCaps {
  const PrinterCaps({
    required this.name,
    required this.model,
    required this.uuid,
    required this.delivery,
    required this.formats,
    required this.color,
    required this.resolutions,
    required this.papers,
    required this.defaultPaper,
    required this.margins,
    required this.borderless,
    required this.duplex,
    required this.maxCopies,
    required this.mediaTypes,
    required this.qualities,
    required this.colorModes,
    required this.state,
    required this.reasons,
    required this.jobAttributes,
    required this.version,
    required this.compressionAttribute,
  });

  final String name, model, uuid;

  /// Null when the printer takes no format this app can write.
  final Delivery? delivery;
  final List<String> formats;
  final bool color;
  final List<int> resolutions;
  final List<Paper> papers;
  final Paper defaultPaper;
  final PaperMargins margins;
  final bool borderless;
  final bool duplex;

  /// Copies the printer makes by itself. The app repeats the pages when this is 1.
  final int maxCopies;
  final List<MediaType> mediaTypes;

  /// Never empty. Many printers know only one.
  final List<PrintQuality> qualities;
  final Set<String> colorModes;

  /// 3 idle, 4 printing, 5 stopped.
  final int state;
  final List<String> reasons;
  final Set<String> jobAttributes;
  final (int, int) version;
  final bool compressionAttribute;

  /// Stands in for a printer that is reached through the phone's own print dialog.
  static final anyPdf = PrinterCaps.fromIpp({
    'document-format-supported': ['application/pdf'],
    'color-supported': [true],
    'printer-resolution-supported': [const IppResolution(300, 300)],
  });

  /// What stops or worries the printer, in plain words, or null.
  Message? get problem => describeReasons(reasons) ?? (state == 5 ? (l) => l.printerStopped : null);

  factory PrinterCaps.fromIpp(IppAttributes a, {(int, int) version = (2, 0)}) {
    final formats = [for (final f in a.texts('document-format-supported')) f.toLowerCase()];
    final urf = a.texts('urf-supported').expand((s) => s.split(',')).map((s) => s.trim().toUpperCase()).toList();
    final delivery = Delivery.values.where((d) => formats.contains(d.mime)).firstOrNull;

    final colorModes = {...a.texts('print-color-mode-supported'), ...a.texts('output-mode-supported')};
    var color = a.flag('color-supported') ?? colorModes.contains('color');
    var resolutions = <int>[
      for (final r in a['printer-resolution-supported'] ?? const [])
        if (r is IppResolution && r.x == r.y) r.x,
    ];
    if (delivery == Delivery.urf && urf.isNotEmpty) {
      color = color && urf.any((k) => k.startsWith('SRGB24'));
      final rs = urf.where((k) => RegExp(r'^RS\d').hasMatch(k)).expand((k) => k.substring(2).split('-'));
      final parsed = rs.map(int.tryParse).nonNulls.toList();
      if (parsed.isNotEmpty) resolutions = parsed;
    } else if (delivery == Delivery.pwg) {
      final types = a.texts('pwg-raster-document-type-supported');
      if (types.isNotEmpty) color = color && types.contains('srgb_8');
      final rs = [
        for (final r in a['pwg-raster-document-resolution-supported'] ?? const [])
          if (r is IppResolution && r.x == r.y) r.x,
      ];
      if (rs.isNotEmpty) resolutions = rs;
    }
    resolutions = ({...resolutions}..removeWhere((r) => r < 72 || r > 2400)).toList()..sort();
    if (resolutions.isEmpty) resolutions = [delivery == Delivery.urf && !color ? 600 : 300];

    final papers = <String, Paper>{};
    for (final k in [...a.texts('media-ready'), ...a.texts('media-supported')]) {
      final p = Paper.fromKeyword(k);
      // Some printers list a borderless twin under another name; one entry per size is enough.
      if (p != null) papers.putIfAbsent('${p.width}x${p.height}', () => p);
    }
    if (papers.isEmpty) papers['a4'] = Paper.a4;
    int rank(Paper p) {
      final i = Paper.known.indexWhere((k) => k.label == p.label);
      return i < 0 ? 99 : i;
    }

    final sorted = papers.values.toList();
    final order = {for (final (i, p) in sorted.indexed) p: i};
    sorted.sort((x, y) => rank(x) != rank(y) ? rank(x) - rank(y) : order[x]! - order[y]!);
    final ready = a.texts('media-ready').map(Paper.fromKeyword).nonNulls.firstOrNull;
    final byDefault = ready ?? Paper.fromKeyword(a.text('media-default') ?? '');
    final defaultPaper = sorted.firstWhere(
      (p) => p.width == byDefault?.width && p.height == byDefault?.height,
      orElse: () => sorted.first,
    );

    var borderless = true;
    int margin(String side) {
      final all = a.numbers('media-$side-margin-supported');
      if (!all.contains(0)) borderless = false;
      final real = all.where((m) => m > 0).toList()..sort();
      return real.isEmpty ? 423 : real.first.clamp(100, 2000);
    }

    final margins = PaperMargins(margin('left'), margin('top'), margin('right'), margin('bottom'));

    final copies = (a['copies-supported'] ?? const []).whereType<IppRange>().firstOrNull;
    var maxCopies = copies?.high ?? 1;
    if (delivery == Delivery.urf) {
      final cp = urf.where((k) => RegExp(r'^CP\d').hasMatch(k)).map((k) => int.tryParse(k.substring(2))).nonNulls;
      // Raster printers often ignore the copies setting unless they say otherwise here.
      final limit = cp.firstOrNull ?? 1;
      if (limit < maxCopies) maxCopies = limit;
    }

    final levels = a.numbers('print-quality-supported');
    final qualities = [
      for (final q in PrintQuality.values)
        if (levels.contains(q.ipp)) q,
    ];

    return PrinterCaps(
      name: a.text('printer-info') ?? a.text('printer-name') ?? '',
      model: a.text('printer-make-and-model') ?? '',
      uuid: a.text('printer-uuid') ?? '',
      delivery: delivery,
      formats: formats,
      color: color,
      resolutions: resolutions,
      papers: sorted,
      defaultPaper: defaultPaper,
      margins: margins,
      borderless: borderless,
      duplex: a.texts('sides-supported').contains('two-sided-long-edge'),
      maxCopies: maxCopies < 1 ? 1 : maxCopies,
      mediaTypes: [
        for (final t in {...a.texts('media-type-supported')})
          if (!t.startsWith('com.') && !t.startsWith('custom')) MediaType(t),
      ],
      qualities: qualities.isEmpty ? const [PrintQuality.normal] : qualities,
      colorModes: colorModes,
      state: a.number('printer-state') ?? 3,
      reasons: a.texts('printer-state-reasons'),
      jobAttributes: a.texts('job-creation-attributes-supported').toSet(),
      version: version,
      compressionAttribute: a.texts('compression-supported').contains('none'),
    );
  }

  /// The resolution to print at: enough for sharp text, without sending a needlessly huge job.
  int resolutionFor({required Paper paper, required bool color, required PrintQuality quality}) {
    final target = switch (quality) {
      PrintQuality.draft => 300,
      PrintQuality.normal => color ? 360 : 600,
      PrintQuality.best => color ? 720 : 600,
    };
    double pixels(int dpi) => paper.width / 2540 * dpi * (paper.height / 2540) * dpi;
    final fits = resolutions.where((r) => r <= target && pixels(r) <= 75e6);
    if (delivery?.raster == null) {
      // A JPEG page is held in memory as a whole.
      return resolutions.contains(300) ? 300 : fits.where((r) => r <= 300).lastOrNull ?? 300;
    }
    return fits.lastOrNull ?? resolutions.first;
  }
}

/// Turns IPP state reasons into something a person can act on.
Message? describeReasons(List<String> reasons) {
  final words = <String, Message>{
    'media-empty': (l) => l.outOfPaper,
    'media-needed': (l) => l.outOfPaper,
    'media-jam': (l) => l.paperJam,
    'door-open': (l) => l.doorOpen,
    'cover-open': (l) => l.coverOpen,
    'interlock-open': (l) => l.coverOpen,
    'toner-empty': (l) => l.outOfToner,
    'marker-supply-empty': (l) => l.outOfInk,
    'marker-waste-full': (l) => l.wasteInkFull,
    'input-tray-missing': (l) => l.trayMissing,
    'output-area-full': (l) => l.outputFull,
    'paused': (l) => l.printerPaused,
    'shutdown': (l) => l.printerOff,
    'offline': (l) => l.printerOffline,
    'media-low': (l) => l.paperLow,
    'toner-low': (l) => l.tonerLow,
    'marker-supply-low': (l) => l.inkLow,
  };
  for (final MapEntry(:key, :value) in words.entries) {
    if (reasons.any((r) => r == key || r.startsWith('$key-'))) return value;
  }
  return null;
}

/// Asks the printer at [uri] what it can do.
Future<PrinterCaps> fetchCaps(Uri uri) async {
  final (attributes, version) = await fetchAttributes(uri);
  return PrinterCaps.fromIpp(attributes, version: version);
}

/// Everything the printer at [uri] says about itself, and the version of IPP it understood.
Future<(IppAttributes, (int, int))> fetchAttributes(Uri uri) async {
  final client = IppClient(uri);
  try {
    for (final version in const [(2, 0), (1, 1)]) {
      final request = IppRequest(IppOp.getPrinterAttributes, uri, version: version)
        ..strings(IppTag.keyword, 'requested-attributes', const ['all']);
      final response = await client.send(request.finish());
      // Version not supported, or a printer that calls 2.0 a bad request.
      if (!response.ok && version == (2, 0) && (response.status == 0x0503 || response.status == 0x0400)) continue;
      if (!response.ok) {
        final code = '0x${response.status.toRadixString(16)}';
        throw IppException((l) => l.errorNotDescribed(code));
      }
      return (response.group(IppTag.printer), version);
    }
    throw IppException((l) => l.errorProtocol);
  } finally {
    client.close();
  }
}

/// Finds the print service at a typed or scanned address by trying the usual paths.
Future<(Uri, PrinterCaps)> probeAddress(String address) async {
  final text = address.trim();
  final parsed = text.contains('://') ? Uri.tryParse(text) : Uri.tryParse('ipp://$text');
  if (parsed == null || parsed.host.isEmpty) {
    throw IppException((l) => l.errorBadAddress);
  }
  final base = Uri(
    scheme: parsed.scheme == 'https' || parsed.scheme == 'ipps' ? 'ipps' : 'ipp',
    host: parsed.host,
    port: parsed.hasPort ? parsed.port : 631,
  );
  final paths = parsed.path.length > 1 ? [parsed.path] : const ['/ipp/print', '/ipp/printer', '/ipp', '/'];
  Object? last;
  for (final path in paths) {
    final uri = base.replace(path: path);
    try {
      return (uri, await fetchCaps(uri));
    } on SocketException {
      rethrow; // Nothing is listening; another path will not help.
    } catch (e) {
      last = e;
    }
  }
  throw last!;
}
