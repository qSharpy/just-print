/// Describes a printer for a public report on GitHub, without saying whose printer it is.
library;

import '../engine/ipp.dart';
import '../engine/job.dart';
import 'store.dart';

/// How the paper looked, which only a person can say.
enum Verdict {
  good('works'),
  bad('prints, but looks wrong'),
  nothing('does not print'),
  untried('not tried yet');

  const Verdict(this.words);

  /// Always English, as are the reports.
  final String words;
}

/// What may be in a report, and how ippeveprinter wants it written. Everything else the printer says
/// stays on the phone: its name, place, addresses, serial number and owner are not on this list.
/// The most useful come first, because a long report loses its end.
const _allowed = {
  'printer-make-and-model': 'textWithoutLanguage',
  'document-format-supported': 'mimeMediaType',
  'urf-supported': 'keyword',
  'pwg-raster-document-type-supported': 'keyword',
  'pwg-raster-document-resolution-supported': 'resolution',
  'pwg-raster-document-sheet-back': 'keyword',
  'color-supported': 'boolean',
  'print-color-mode-supported': 'keyword',
  'output-mode-supported': 'keyword',
  'printer-resolution-supported': 'resolution',
  'print-quality-supported': 'enum',
  'sides-supported': 'keyword',
  'copies-supported': 'rangeOfInteger',
  'media-default': 'keyword',
  'media-ready': 'keyword',
  'media-bottom-margin-supported': 'integer',
  'media-left-margin-supported': 'integer',
  'media-right-margin-supported': 'integer',
  'media-top-margin-supported': 'integer',
  'media-type-supported': 'keyword',
  'compression-supported': 'keyword',
  'job-creation-attributes-supported': 'keyword',
  'print-scaling-supported': 'keyword',
  'ipp-versions-supported': 'keyword',
  'ipp-features-supported': 'keyword',
};

/// Often by far the longest, so it is shortened before anything else is left out.
const _papers = 'media-supported';

/// GitHub refuses an address of more than about 8000 characters.
const _longest = 7000;

typedef Report = ({String title, String body, Uri link});

/// Writes the report. [attributes] is null when the printer did not describe itself.
Report writeReport({
  required String model,
  required Verdict verdict,
  required String? version,
  required String system,
  IppAttributes? attributes,
  HistoryEntry? last,
  String? error,
}) {
  final described = attributes?.text('printer-make-and-model') ?? '';
  final name = _plain(described.isEmpty ? model : described);
  final title = 'Printer report: ${name.isEmpty ? 'unknown printer' : name}, ${verdict.words}';
  final lines = [
    for (final MapEntry(key: name, value: type) in _allowed.entries)
      if (_values(attributes?[name], type) case final v when v.isNotEmpty) _line(name, type, v),
  ];
  var papers = _values(attributes?[_papers], 'keyword');

  String write() {
    final all = [...lines, if (papers.isNotEmpty) _line(_papers, 'keyword', papers)];
    return [
      '**Printer:** ${name.isEmpty ? 'unknown' : name}',
      '**Result:** ${verdict.words}',
      '**App:** Just Print ${version ?? '(version unknown)'} on $system',
      if (last != null) '**Last print:** ${_print(last)}',
      if (error != null) '**Error:** ${_scrub(error, last?.title)}',
      '',
      if (all.isEmpty)
        'The printer did not describe itself.'
      else ...[
        'What the printer says it can do:',
        '',
        '```',
        ...all,
        '```',
      ],
      '',
      '**Anything else?** Write it here, or add a photo of the page.',
      '',
    ].join('\n');
  }

  var body = write();
  var link = _link(title, body);
  while ('$link'.length > _longest && (papers.isNotEmpty || lines.isNotEmpty)) {
    if (papers.isNotEmpty) {
      papers = papers.sublist(0, papers.length * 3 ~/ 4);
    } else {
      lines.removeLast();
    }
    body = write();
    link = _link(title, body);
  }
  return (title: title, body: body, link: link);
}

Uri _link(String title, String body) {
  // These are allowed as they are, and written out they would make a list of papers twice as long.
  String encode(String s) =>
      Uri.encodeComponent(s).replaceAll('%2C', ',').replaceAll('%2F', '/').replaceAll('%3A', ':');
  return Uri.parse('https://github.com/qSharpy/just-print/issues/new?title=${encode(title)}&body=${encode(body)}');
}

String _line(String name, String type, List<String> values) => 'ATTR $type $name ${values.join(',')}';

List<String> _values(List<Object?>? values, String type) => [
  for (final v in values?.take(80) ?? const <Object?>[])
    ?switch (v) {
      String() when type == 'textWithoutLanguage' => switch (_plain(v)) {
        '' => null,
        final s => '"$s"',
      },
      // A printer may answer with anything, and this ends up in a file and on a web page.
      String() => RegExp(r'^[\w.+/;=-]{1,100}$').hasMatch(v) ? v : null,
      int() || bool() => '$v',
      IppRange(:final low, :final high) => '$low-$high',
      IppResolution(:final x, :final y) => '${x}x${y}dpi',
      _ => null,
    },
];

/// A model name without the hardware address that some printers put behind it.
String _plain(String s) {
  final t = _scrub(s, null).replaceAll('(…)', '').replaceAll(RegExp(r'[^\w .,+/()-]'), ' ');
  final short = t.replaceAll(RegExp(' +'), ' ').trim();
  return short.length > 100 ? short.substring(0, 100) : short;
}

String _print(HistoryEntry e) {
  final s = e.settings;
  final pages = e.pages.length;
  return [
    switch (e.outcome) {
      JobOutcome.completed => 'the printer said it was done',
      JobOutcome.accepted => 'sent, but the printer did not say when it was done',
      JobOutcome.cancelled => 'cancelled',
      JobOutcome.failed => 'failed',
    },
    '${e.isPhotos ? 'photos' : 'PDF'}, $pages ${pages == 1 ? 'page' : 'pages'}',
    if (s.copies > 1) '${s.copies} copies',
    s.paper.keyword,
    s.grey ? 'greyscale' : 'colour if the printer has it',
    '${s.quality.name} quality',
    if (s.borderless) 'borderless',
    if (s.duplex) 'both sides',
    ?s.mediaType,
  ].map(_oneLine).join(', ');
}

String _oneLine(String s) => s.replaceAll(RegExp(r'[\s`<>@#]+'), ' ').trim();

/// Takes out what could say who or where someone is: addresses, files and the document's name.
String _scrub(String text, String? document) {
  var s = text;
  if (document != null && document.isNotEmpty) s = s.replaceAll(document, '…');
  for (final private in [
    r'\w+://\S+',
    r'[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}',
    r'\b(XRX)?[0-9a-f]{2}([:-][0-9a-f]{2}){2,}\b',
    r'\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b',
    r'\b[0-9a-f]{0,4}(:[0-9a-f]{0,4}){3,}(%\w+)?',
    r'\S+@\S+',
    r'(?<![\w/])/\w[^\s,)]*/[^\s,)]*',
    r'\b[\w-]+\.(local|lan|home)\b',
  ]) {
    s = s.replaceAll(RegExp(private, caseSensitive: false), '…');
  }
  s = _oneLine(s);
  return s.length > 400 ? s.substring(0, 400) : s;
}
