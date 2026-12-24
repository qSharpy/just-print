@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/engine/document.dart';
import 'package:just_print/engine/job.dart';
import 'package:just_print/engine/layout.dart';
import 'package:just_print/engine/media.dart';
import 'package:just_print/engine/printer.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

/// Runs whole jobs against ippeveprinter, the IPP reference printer from CUPS, and reads the
/// result with libcups. Set JUST_PRINT_OUT to keep the decoded pages.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  binding.reassembleApplication;
  HttpOverrides.global = null;
  final missing = Process.runSync('which', ['ippeveprinter']).exitCode != 0;
  final skip = missing ? 'ippeveprinter (cups-ipp-utils) is not installed' : false;

  late Directory dir;
  final printers = <Process>[];

  setUpAll(() async => pdfrxInitialize());
  setUp(() => dir = Directory.systemTemp.createTempSync('print'));
  tearDown(() {
    for (final p in printers) {
      p.kill();
    }
    printers.clear();
    final keep = Platform.environment['JUST_PRINT_OUT'];
    if (keep != null) {
      Directory(keep).createSync(recursive: true);
      for (final f in dir.listSync().whereType<File>().where((f) => f.path.contains('page-'))) {
        f.copySync('$keep/${f.uri.pathSegments.last}');
      }
    }
    dir.deleteSync(recursive: true);
  });

  Future<Uri> simulate(String conf) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final spool = Directory('${dir.path}/spool')..createSync();
    final process = await Process.start('ippeveprinter', [
      '-r', 'off', '-n', 'localhost', '-p', '$port', '-d', spool.path, '-k', '-a', 'tool/$conf', 'Simulated', //
    ]);
    printers.add(process);
    process.stdout.drain<void>();
    process.stderr.transform(utf8.decoder).listen((s) => s.contains('rror') ? printOnFailure(s) : null);
    for (var i = 0; i < 50; i++) {
      try {
        (await Socket.connect('localhost', port)).destroy();
        return Uri.parse('ipp://localhost:$port/ipp/print');
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    throw StateError('ippeveprinter did not start');
  }

  File spooled() => Directory('${dir.path}/spool')
      .listSync(recursive: true)
      .whereType<File>()
      .singleWhere((f) => f.lengthSync() > 0 && RegExp(r'\.(urf|pwg|ras|prn|jpg|pdf|bin)$').hasMatch(f.path));

  List<Map<String, Object?>> decode(File job, String name) {
    final r = Process.runSync('python3', ['tool/decode_raster.py', job.path, '${dir.path}/page-$name']);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return LineSplitter.split(r.stdout as String).map((l) => (jsonDecode(l) as Map).cast<String, Object?>()).toList();
  }

  Future<(JobResult, PrinterCaps)> print(
    Uri uri,
    List<PageJob> Function(PrintDocument) choose,
    String file,
    PrintSettings settings, {
    List<JobProgress>? progress,
  }) async {
    final caps = await fetchCaps(uri);
    final doc = await PrintDocument.open([await SourceFile.detect('test/fixtures/$file')]);
    addTearDown(doc.close);
    final result = await PrintJob(
      printer: PrinterRef(id: 'x', name: 'x', uri: uri),
      caps: caps,
      pages: choose(doc),
      settings: settings,
      title: file,
      tempDir: dir,
      onProgress: progress?.add,
    ).run();
    return (result, caps);
  }

  /// The pixel at a fraction of a decoded page.
  List<int> pixel(Map<String, Object?> page, double fx, double fy) {
    final w = page['width']! as int, h = page['height']! as int, n = (page['bpp']! as int) ~/ 8;
    final f = File(page['file']! as String).readAsBytesSync();
    final at = f.length - w * h * n + ((fy * h).floor() * w + (fx * w).floor()) * n;
    return f.sublist(at, at + n);
  }

  Future<void> run(WidgetTester t, Future<void> Function() body) => t.runAsync(body).then((_) {});

  testWidgets('Xerox stand-in: chosen PDF pages arrive as 600 dpi grey, copies repeated', (t) async {
    await run(t, () async {
      final uri = await simulate('xerox3025.conf');
      final progress = <JobProgress>[];
      final (result, caps) = await print(
        uri,
        (d) => [for (final i in [0, 2]) (page: d.pages[i], edit: const PageEdit())],
        'document.pdf',
        const PrintSettings(copies: 2),
        progress: progress,
      );
      expect(caps.delivery, Delivery.urf);
      expect(caps.color, false);
      expect(caps.duplex, false);
      expect(caps.maxCopies, 1);
      expect(caps.papers.map((p) => p.label), containsAll(['A4', 'A5', 'Letter', 'Legal']));
      expect(result.outcome, JobOutcome.completed, reason: result.message);
      expect(progress.last.stage, JobStage.done);
      final pages = decode(spooled(), 'xerox');
      expect(pages.length, 4); // two pages, twice
      for (final p in pages) {
        expect((p['width'], p['height'], p['bpp'], p['dpi']), (4961, 7016, 8, 600));
      }
      expect(pixel(pages[0], 0.01, 0.5), [255]); // the margin stays clean
      expect(pixel(pages[0], 0.2, 0.86).single, inInclusiveRange(100, 140)); // the cyan box, as grey
    });
  }, skip: missing);

  testWidgets('Epson stand-in: a borderless colour photo fills A3+', (t) async {
    await run(t, () async {
      final uri = await simulate('epson_l18050.conf');
      final caps = await fetchCaps(uri);
      expect(caps.color, true);
      expect(caps.borderless, true);
      expect(caps.margins.left, 300);
      expect(caps.mediaTypes.map((m) => m.keyword), contains('photographic-glossy'));
      final big = caps.papers.firstWhere((p) => p.label == 'A3+');
      final (result, _) = await print(
        uri,
        (d) => [(page: d.pages.single, edit: const PageEdit(mode: FitMode.fill))],
        'photo.jpg',
        PrintSettings(paper: big, borderless: true, mediaType: 'photographic-glossy'),
      );
      expect(result.outcome, JobOutcome.completed, reason: result.message);
      final page = decode(spooled(), 'epson').single;
      expect((page['width'], page['height'], page['bpp'], page['dpi']), (4680, 6840, 24, 360));
      // Landscape photo on an upright sheet: its top left corner is at the sheet's top right.
      final corner = pixel(page, 0.995, 0.005);
      expect(corner[0], greaterThan(corner[2] + 100)); // orange sky, not blue ground or white
    });
  }, skip: missing);

  testWidgets('a PDF page and a picture turn the same way', (t) async {
    await run(t, () async {
      final uri = await simulate('epson_l18050.conf');
      final caps = await fetchCaps(uri);
      for (final file in ['document.pdf', 'photo.jpg']) {
        for (var turns = 0; turns < 4; turns++) {
          final doc = await PrintDocument.open([await SourceFile.detect('test/fixtures/$file')]);
          final files = await renderJob(
            pages: [(page: doc.pages.first, edit: PageEdit(turns: turns, landscape: false))],
            settings: const PrintSettings(quality: PrintQuality.draft),
            caps: caps,
            delivery: Delivery.urf,
            dir: Directory('${dir.path}/r$turns${file.length}')..createSync(),
          );
          decode(files.single, '${file.split('.').first}-turn$turns');
          await doc.close();
        }
      }
    });
  }, skip: missing);

  testWidgets('cancelling before sending leaves nothing at the printer', (t) async {
    await run(t, () async {
      final uri = await simulate('xerox3025.conf');
      final caps = await fetchCaps(uri);
      final doc = await PrintDocument.open([await SourceFile.detect('test/fixtures/document.pdf')]);
      late PrintJob job;
      job = PrintJob(
        printer: PrinterRef(id: 'x', name: 'x', uri: uri),
        caps: caps,
        pages: [(page: doc.pages.first, edit: const PageEdit())],
        settings: const PrintSettings(),
        title: 'x',
        tempDir: dir,
        onProgress: (p) => (p.fraction ?? 0) > 0.3 ? job.cancel() : null,
      );
      expect((await job.run()).outcome, JobOutcome.cancelled);
      expect(Directory('${dir.path}/spool').listSync().whereType<File>(), isEmpty);
      await doc.close();
    });
  }, skip: missing);

  testWidgets('a printer that is off is reported plainly', (t) async {
    await run(t, () async {
      final uri = await simulate('xerox3025.conf');
      final caps = await fetchCaps(uri);
      printers.single.kill(ProcessSignal.sigkill);
      await printers.single.exitCode;
      final doc = await PrintDocument.open([await SourceFile.detect('test/fixtures/document.pdf')]);
      final result = await PrintJob(
        printer: PrinterRef(id: 'x', name: 'x', uri: uri),
        caps: caps,
        pages: [(page: doc.pages.first, edit: const PageEdit())],
        settings: const PrintSettings(quality: PrintQuality.draft),
        title: 'x',
        tempDir: dir,
      ).run();
      expect(result.outcome, JobOutcome.failed);
      expect(result.message, contains('same Wi-Fi'));
      await doc.close();
    });
  }, skip: missing);

  test('skips are visible', () {}, skip: skip);

  test('preview and print place content alike', () {
    // A landscape picture on an upright sheet: the preview's top edge is the sheet's right edge.
    final l = PageLayout.resolve(
      contentSize: const Size(400, 300),
      naturalSize: const Size(400, 300),
      paper: Paper.a4,
      margins: const PaperMargins(100, 200, 300, 400),
      edit: const PageEdit(offset: Offset(0.1, 0)),
    );
    expect(l.landscape, true);
    final d = l.onDevice(21000, 29700);
    expect(d.turns, 1);
    expect((d.clipLeft, d.clipTop, d.clipRight, d.clipBottom), (100, 200, 20700, 29300));
    // Moving right on the screen moves down on the sheet.
    expect(d.content.center.dy, closeTo((200 + 29300) / 2 + 2970, 1));
  });
}
