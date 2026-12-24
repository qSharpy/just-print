/// Renders the chosen pages, sends them and follows the job until the printer is done.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' hide PdfDocument;

import 'document.dart';
import 'ipp.dart';
import 'layout.dart';
import 'media.dart';
import 'pixels.dart';
import 'printer.dart';
import 'raster.dart';

class PrintSettings {
  const PrintSettings({
    this.copies = 1,
    this.grey = false,
    this.paper = Paper.a4,
    this.borderless = false,
    this.duplex = false,
    this.quality = PrintQuality.normal,
    this.mediaType,
  });
  final int copies;
  final bool grey;
  final Paper paper;
  final bool borderless;
  final bool duplex;
  final PrintQuality quality;
  final String? mediaType;

  PrintSettings copyWith({
    int? copies,
    bool? grey,
    Paper? paper,
    bool? borderless,
    bool? duplex,
    PrintQuality? quality,
    String? Function()? mediaType,
  }) => PrintSettings(
    copies: copies ?? this.copies,
    grey: grey ?? this.grey,
    paper: paper ?? this.paper,
    borderless: borderless ?? this.borderless,
    duplex: duplex ?? this.duplex,
    quality: quality ?? this.quality,
    mediaType: mediaType == null ? this.mediaType : mediaType(),
  );

  Map<String, Object?> toJson() => {
    'copies': copies,
    'grey': grey,
    'paper': paper.keyword,
    'borderless': borderless,
    'duplex': duplex,
    'quality': quality.name,
    'mediaType': mediaType,
  };
  factory PrintSettings.fromJson(Map<String, Object?> j) => PrintSettings(
    copies: (j['copies'] as num?)?.toInt() ?? 1,
    grey: j['grey'] == true,
    paper: Paper.fromKeyword('${j['paper']}') ?? Paper.a4,
    borderless: j['borderless'] == true,
    duplex: j['duplex'] == true,
    quality: PrintQuality.values.asNameMap()[j['quality']] ?? PrintQuality.normal,
    mediaType: j['mediaType'] as String?,
  );

  PaperMargins marginsFor(PrinterCaps? caps) =>
      borderless && (caps?.borderless ?? false) ? PaperMargins.none : caps?.margins ?? const PaperMargins.all(423);
}

/// A page to print and how it was adjusted.
typedef PageJob = ({DocPage page, PageEdit edit});

enum JobStage { preparing, sending, printing, done }

enum JobOutcome {
  /// The printer reported that it finished.
  completed,

  /// The printer accepted the pages, but the app could not watch it finish.
  accepted,
  cancelled,
  failed,
}

class JobProgress {
  const JobProgress(this.stage, this.fraction, {this.note});
  final JobStage stage;
  final double? fraction;
  final String? note;
}

class JobResult {
  const JobResult(this.outcome, {this.message});
  final JobOutcome outcome;
  final String? message;
}

class _Cancelled implements Exception {}

class PrintJob {
  PrintJob({
    required this.printer,
    required this.caps,
    required this.pages,
    required this.settings,
    required this.title,
    required this.tempDir,
    this.onProgress,
  });

  final PrinterRef printer;
  final PrinterCaps caps;
  final List<PageJob> pages;
  final PrintSettings settings;
  final String title;
  final Directory tempDir;
  final void Function(JobProgress)? onProgress;

  bool _cancelled = false;
  int? _jobId;
  IppClient? _sending;

  void cancel() {
    _cancelled = true;
    // Closing the connection is the only way to stop a job that is half sent.
    if (_jobId == null) _sending?.close();
  }

  void _check() {
    if (_cancelled) throw _Cancelled();
  }

  void _report(JobStage stage, double? fraction, {String? note}) =>
      onProgress?.call(JobProgress(stage, fraction, note: note));

  Future<JobResult> run() async {
    final delivery = caps.delivery;
    if (delivery == null) {
      return const JobResult(JobOutcome.failed, message: 'This printer does not take pages directly from the app.');
    }
    final dir = await tempDir.createTemp('job');
    final client = IppClient(printer.uri);
    try {
      _report(JobStage.preparing, 0);
      final repeat = settings.copies > caps.maxCopies;
      final files = await renderJob(
        pages: pages,
        settings: settings,
        caps: caps,
        delivery: delivery,
        dir: dir,
        repeatCopies: repeat,
        onProgress: (v) => _report(JobStage.preparing, v),
        check: _check,
      );
      JobResult? last;
      for (final (i, f) in files.indexed) {
        _check();
        final sent = await _send(client, delivery, f, repeat, (v) => _report(JobStage.sending, (i + v) / files.length));
        _jobId = sent;
        last = await _follow(client, sent);
        if (last.outcome == JobOutcome.failed || last.outcome == JobOutcome.cancelled) return last;
        _jobId = null;
      }
      _report(JobStage.done, 1);
      return last!;
    } on _Cancelled {
      return const JobResult(JobOutcome.cancelled);
    } on IppException catch (e) {
      return JobResult(JobOutcome.failed, message: e.message);
    } on UnreadableFile catch (e) {
      return JobResult(JobOutcome.failed, message: e.message);
    } on FileSystemException {
      return const JobResult(JobOutcome.failed, message: 'The phone could not store the pages. Is it out of space?');
    } catch (e) {
      if (_cancelled) return const JobResult(JobOutcome.cancelled);
      if (e is SocketException || e is HttpException || e is TimeoutException || e is HandshakeException) {
        return const JobResult(
          JobOutcome.failed,
          message:
              'The connection to the printer was lost. Check that it is on and on the same Wi-Fi. '
              'Look at the printer before trying again, as some pages may already have come out.',
        );
      }
      return JobResult(JobOutcome.failed, message: 'Something went wrong while printing. ($e)');
    } finally {
      _sending = null;
      client.close();
      await dir.delete(recursive: true).catchError((_) => dir);
    }
  }

  Uint8List _request(Delivery delivery, bool repeated, {required bool full}) {
    final r = IppRequest(IppOp.printJob, printer.uri, version: caps.version)
      ..string(IppTag.name, 'requesting-user-name', 'Just Print')
      ..string(IppTag.name, 'job-name', title);
    if (caps.compressionAttribute) r.string(IppTag.keyword, 'compression', 'none');
    r
      ..string(IppTag.mimeType, 'document-format', delivery.mime)
      ..group(IppTag.job);
    final can = caps.jobAttributes;
    // Printers that do not say what they accept still get the basics.
    bool ok(String name) => can.isEmpty || can.contains(name);
    if (!repeated && settings.copies > 1) r.integer('copies', settings.copies);
    final s = settings, paper = settings.paper;
    if (full && (s.borderless || s.mediaType != null) && ok('media-col')) {
      final m = s.marginsFor(caps);
      r.collection('media-col', {
        'media-size': {'x-dimension': paper.width, 'y-dimension': paper.height},
        'media-left-margin': m.left,
        'media-top-margin': m.top,
        'media-right-margin': m.right,
        'media-bottom-margin': m.bottom,
        if (s.mediaType != null) 'media-type': s.mediaType!,
      });
    } else {
      r.string(IppTag.keyword, 'media', paper.keyword);
    }
    if (caps.duplex) r.string(IppTag.keyword, 'sides', _sides.$2);
    if (full) {
      final mode = caps.color && !s.grey ? 'color' : 'monochrome';
      if (caps.colorModes.contains(mode) && ok('print-color-mode')) {
        r.string(IppTag.keyword, 'print-color-mode', mode);
      }
      if (caps.qualities.length > 1 && ok('print-quality')) {
        r.integer('print-quality', s.quality.ipp, tag: IppTag.enumeration);
      }
      if (delivery.raster == null && can.contains('print-scaling')) {
        r.string(IppTag.keyword, 'print-scaling', s.borderless ? 'fill' : 'none');
      }
    }
    return r.finish();
  }

  (Sides, String) get _sides => sidesFor(settings, caps, pages);

  Future<int> _send(
    IppClient client,
    Delivery delivery,
    File file,
    bool repeated,
    void Function(double) progress,
  ) async {
    // Rendering a large page takes a while; the printer still has to print it before it answers.
    const patience = Duration(minutes: 5);
    var full = true;
    for (var attempt = 0; ; attempt++) {
      _check();
      _sending = client;
      _report(JobStage.sending, 0);
      final response = await client.send(
        _request(delivery, repeated, full: full),
        document: file,
        onProgress: progress,
        timeout: patience,
      );
      if (response.ok) {
        final id = response.group(IppTag.job).number('job-id');
        if (id == null) throw IppException('The printer took the pages but did not confirm the job.');
        return id;
      }
      switch (response.status) {
        case 0x0400 || 0x040b || 0x040e when full:
          full = false; // It refused an option, so nothing printed: ask again with the basics.
        case 0x0506 || 0x0507 when attempt < 24:
          _report(JobStage.sending, null, note: 'The printer is busy. Waiting for it.');
          await Future<void>.delayed(const Duration(seconds: 5));
        case 0x040a:
          throw IppException('The printer refused this kind of page (${delivery.mime}).');
        case 0x0401 || 0x0402 || 0x0403:
          throw IppException('The printer does not allow printing without signing in.');
        default:
          final why = response.statusMessage;
          throw IppException(
            'The printer refused the job (0x${response.status.toRadixString(16).padLeft(4, '0')}'
            '${why == null || why.isEmpty ? '' : ', $why'}).',
          );
      }
    }
  }

  Future<JobResult> _follow(IppClient client, int id) async {
    _report(JobStage.printing, null);
    var misses = 0;
    var cancelSent = false;
    final started = DateTime.now();
    while (true) {
      if (_cancelled && !cancelSent) {
        cancelSent = true;
        final r = IppRequest(IppOp.cancelJob, printer.uri, version: caps.version)
          ..integer('job-id', id)
          ..string(IppTag.name, 'requesting-user-name', 'Just Print');
        await client.send(r.finish()).then((_) {}, onError: (_) {});
      }
      try {
        final ask = IppRequest(IppOp.getJobAttributes, printer.uri, version: caps.version)
          ..integer('job-id', id)
          ..string(IppTag.name, 'requesting-user-name', 'Just Print');
        final answer = await client.send(ask.finish());
        final job = answer.group(IppTag.job);
        final state = answer.ok ? job.number('job-state') : null;
        if (state == null) {
          misses++;
        } else {
          misses = 0;
          final reasons = job.texts('job-state-reasons');
          switch (state) {
            case 9:
              return const JobResult(JobOutcome.completed);
            case 7:
              return cancelSent
                  ? const JobResult(JobOutcome.cancelled)
                  : const JobResult(JobOutcome.failed, message: 'The job was cancelled at the printer.');
            case 8:
              final format = reasons.any((r) => r.startsWith('document-format') || r == 'document-unprintable-error');
              return JobResult(
                JobOutcome.failed,
                message: format
                    ? 'The printer could not read the pages the app sent.'
                    : 'The printer stopped the job. ${describeReasons(reasons) ?? ''}'.trim(),
              );
          }
          final done = job.number('job-impressions-completed');
          final printerNow = IppRequest(IppOp.getPrinterAttributes, printer.uri, version: caps.version)
            ..strings(IppTag.keyword, 'requested-attributes', const ['printer-state', 'printer-state-reasons']);
          final now = (await client.send(printerNow.finish())).group(IppTag.printer);
          _report(
            JobStage.printing,
            null,
            note:
                describeReasons(now.texts('printer-state-reasons')) ??
                (done != null && done > 0 ? '$done of ${pages.length * settings.copies} printed' : null),
          );
        }
      } catch (_) {
        misses++;
      }
      if (cancelSent && misses > 0) return const JobResult(JobOutcome.cancelled);
      // Small printers often forget a job the moment it is done.
      if (misses >= 4 || DateTime.now().difference(started) > const Duration(minutes: 15)) {
        return const JobResult(JobOutcome.accepted);
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
}

(Sides, String) sidesFor(PrintSettings settings, PrinterCaps caps, List<PageJob> pages) {
  if (!settings.duplex || !caps.duplex || pages.length * settings.copies < 2) return (Sides.one, 'one-sided');
  final first = pages.first;
  final landscape = first.page.layout(settings.paper, settings.marginsFor(caps), first.edit).landscape;
  return landscape ? (Sides.shortEdge, 'two-sided-short-edge') : (Sides.longEdge, 'two-sided-long-edge');
}

/// Writes the job in the printer's format. Returns one file, or one per sheet for JPEG.
Future<List<File>> renderJob({
  required List<PageJob> pages,
  required PrintSettings settings,
  required PrinterCaps caps,
  required Delivery delivery,
  required Directory dir,
  bool repeatCopies = false,
  void Function(double)? onProgress,
  void Function()? check,
}) async {
  final color = caps.color && !settings.grey;
  final dpi = caps.resolutionFor(paper: settings.paper, color: color, quality: settings.quality);
  final width = (settings.paper.width * dpi / 2540).round();
  final height = (settings.paper.height * dpi / 2540).round();
  final copies = repeatCopies ? settings.copies : 1;
  final format = delivery.raster;
  final margins = settings.marginsFor(caps);
  final sheet = RasterPage(
    width: width,
    height: height,
    dpi: dpi,
    color: color,
    pageCount: pages.length * copies,
    sides: sidesFor(settings, caps, pages).$1,
    quality: settings.quality.ipp,
    mediaName: settings.paper.keyword,
  );

  final worker = await _RenderWorker.start();
  final parts = <File>[];
  try {
    for (final (i, job) in pages.indexed) {
      check?.call();
      final layout = job.page.layout(settings.paper, margins, job.edit);
      final place = layout.onDevice(width, height);
      Bitmap? picture;
      if (job.page case final ImageDocPage image) picture = await image.pixels();
      await worker.begin(
        sheet: sheet,
        format: format,
        matrix: job.edit.colorMatrix(grey: !color),
        place: place,
        picture: picture,
        path: p.join(dir.path, 'page$i'),
      );
      picture = null;
      const band = 256;
      for (var y = 0; y < height; y += band) {
        check?.call();
        final rows = math.min(band, height - y);
        _Block? block;
        if (job.page case PdfDocPage(:final page)) block = await _renderPdf(page, place, y, rows);
        await worker.rows(rows, block);
        onProgress?.call((i + (y + rows) / height) / pages.length);
      }
      await worker.end();
      parts.add(File(p.join(dir.path, 'page$i')));
    }
  } finally {
    worker.stop();
  }

  final order = [for (var c = 0; c < copies; c++) ...parts];
  switch (delivery) {
    case Delivery.jpeg:
      return order;
    case Delivery.pdf:
      final out = File(p.join(dir.path, 'job.pdf'));
      final bytes = await pagesToPdf(parts, settings.paper, copies: copies);
      await out.writeAsBytes(bytes);
      return [out];
    case Delivery.urf || Delivery.pwg:
      final out = File(p.join(dir.path, 'job.ras'));
      final sink = out.openWrite()..add(rasterFileHeader(format!, sheet.pageCount));
      try {
        for (final part in order) {
          await sink.addStream(part.openRead());
        }
      } finally {
        await sink.close();
      }
      return [out];
  }
}

/// Wraps rendered JPEG pages into a PDF at the exact paper size.
Future<Uint8List> pagesToPdf(List<File> jpegs, Paper paper, {int copies = 1}) async {
  final data = [for (final f in jpegs) await f.readAsBytes()];
  final width = paper.width * 72 / 2540, height = paper.height * 72 / 2540;
  return Isolate.run(() {
    final doc = pw.Document();
    final images = [for (final d in data) pw.MemoryImage(d)];
    for (var c = 0; c < copies; c++) {
      for (final image in images) {
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat(width, height),
            build: (_) => pw.FullPage(ignoreMargins: true, child: pw.Image(image, fit: pw.BoxFit.fill)),
          ),
        );
      }
    }
    return doc.save();
  });
}

typedef _Block = ({TransferableTypedData bgra, int x, int y, int width, int height});

Future<_Block?> _renderPdf(PdfPage page, DevicePlacement place, int y0, int rows) async {
  final c = place.content;
  final left = math.max(place.clipLeft, c.left.floor()), right = math.min(place.clipRight, c.right.ceil());
  final top = math.max(math.max(y0, place.clipTop), c.top.floor());
  final bottom = math.min(math.min(y0 + rows, place.clipBottom), c.bottom.ceil());
  if (right <= left || bottom <= top) return null;
  final image = await page.render(
    x: left - c.left.round(),
    y: top - c.top.round(),
    width: right - left,
    height: bottom - top,
    fullWidth: c.width,
    fullHeight: c.height,
    backgroundColor: 0xffffffff,
    rotationOverride: PdfPageRotation.values[(page.rotation.index + place.turns) % 4],
  );
  if (image == null) throw UnreadableFile('A page could not be prepared for printing.');
  try {
    return (
      bgra: TransferableTypedData.fromList([image.pixels]),
      x: left,
      y: top,
      width: image.width,
      height: image.height,
    );
  } finally {
    image.dispose();
  }
}

/// An isolate that turns bands of a page into the printer's format and writes them to a file,
/// so that the screen stays smooth.
class _RenderWorker {
  _RenderWorker._(this._isolate, this._to, this._from, this._answers);
  final Isolate _isolate;
  final SendPort _to;
  final ReceivePort _from;
  final StreamIterator<Object?> _answers;

  static Future<_RenderWorker> start() async {
    final from = ReceivePort();
    final isolate = await Isolate.spawn(_main, from.sendPort, onError: from.sendPort);
    final answers = StreamIterator<Object?>(from);
    await answers.moveNext();
    return _RenderWorker._(isolate, answers.current! as SendPort, from, answers);
  }

  Future<void> _ask(Object message) async {
    _to.send(message);
    await _answers.moveNext();
    final answer = _answers.current;
    if (answer is List) {
      final text = '${answer.first}';
      if (text.contains('FileSystemException')) throw FileSystemException(text);
      throw StateError(text);
    }
  }

  Future<void> begin({
    required RasterPage sheet,
    required RasterFormat? format,
    required List<double> matrix,
    required DevicePlacement place,
    required Bitmap? picture,
    required String path,
  }) => _ask((
    sheet: sheet,
    format: format,
    matrix: matrix,
    place: place,
    picture: picture == null ? null : (picture.width, picture.height, TransferableTypedData.fromList([picture.rgba])),
    path: path,
  ));

  Future<void> rows(int count, _Block? block) => _ask((count: count, block: block));
  Future<void> end() => _ask(true);

  void stop() {
    _isolate.kill(priority: Isolate.immediate);
    _from.close();
  }

  static void _main(SendPort to) {
    final from = ReceivePort();
    to.send(from.sendPort);
    late RasterPage sheet;
    late ColorMap map;
    late RandomAccessFile out;
    PicturePainter? painter;
    RasterEncoder? encoder;
    img.Image? whole;
    var y = 0;

    from.listen((message) {
      switch (message) {
        case (
          sheet: final RasterPage s,
          format: final RasterFormat? format,
          matrix: final List<double> matrix,
          place: final DevicePlacement place,
          picture: final (int, int, TransferableTypedData)? picture,
          path: final String path,
        ):
          sheet = s;
          map = ColorMap(matrix, color: s.color);
          y = 0;
          painter = null;
          if (picture != null) {
            final bitmap = Bitmap(picture.$1, picture.$2, picture.$3.materialize().asUint8List())..flattenOnWhite();
            painter = PicturePainter(
              bitmap,
              left: place.content.left,
              top: place.content.top,
              contentWidth: place.content.width,
              contentHeight: place.content.height,
              turns: place.turns,
              clipLeft: place.clipLeft,
              clipTop: place.clipTop,
              clipRight: place.clipRight,
              clipBottom: place.clipBottom,
            );
          }
          out = File(path).openSync(mode: FileMode.write);
          if (format == null) {
            encoder = null;
            whole = img.Image(width: s.width, height: s.height, numChannels: s.color ? 3 : 1);
          } else {
            encoder = RasterEncoder(s);
            out.writeFromSync(rasterPageHeader(format, s));
          }
        case (count: final int count, block: final _Block? block):
          final band = Uint8List(count * sheet.bytesPerLine)..fillRange(0, count * sheet.bytesPerLine, 255);
          painter?.paint(band, sheet.width, y, count, map);
          if (block != null) {
            placeBgra(
              block.bgra.materialize().asUint8List(),
              blockX: block.x,
              blockY: block.y,
              blockWidth: block.width,
              blockHeight: block.height,
              out: band,
              width: sheet.width,
              y0: y,
              map: map,
            );
          }
          if (encoder case final e?) {
            e.addRows(band);
            out.writeFromSync(e.take());
          } else {
            whole!.toUint8List().setAll(y * sheet.bytesPerLine, band);
          }
          y += count;
        case true:
          if (encoder case final e?) {
            out.writeFromSync(e.finish());
          } else {
            whole!.exif.imageIfd
              ..xResolution = img.IfdValueRational(sheet.dpi, 1)
              ..yResolution = img.IfdValueRational(sheet.dpi, 1);
            out.writeFromSync(img.encodeJpg(whole!, quality: 92));
            whole = null;
          }
          out.closeSync();
          painter = null;
      }
      to.send(null);
    });
  }
}
