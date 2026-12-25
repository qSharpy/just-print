@TestOn('linux')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/report.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/engine/discovery.dart';
import 'package:just_print/engine/document.dart';
import 'package:just_print/engine/ipp.dart';
import 'package:just_print/engine/job.dart';
import 'package:just_print/engine/layout.dart';
import 'package:just_print/engine/printer.dart';
import 'package:just_print/ui/app.dart';
import 'package:just_print/ui/report.dart';
import 'package:material_ui/material_ui.dart';

import 'simulator.dart';

/// A report says enough to imitate the printer, and nothing about whose it is.
/// Set JUST_PRINT_SHOTS to a folder to keep a picture of every step.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final missing = !Simulator.isInstalled;
  final shots = Platform.environment['JUST_PRINT_SHOTS'];
  final screen = GlobalKey();
  late Directory dir;
  final printers = <Simulator>[];
  final opened = <String>[];
  String? copied;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('report');
    opened.clear();
    copied = null;
    final phone = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    phone.setMockMethodCallHandler(const MethodChannel('just_print/web'), (call) async {
      opened.add(call.arguments as String);
      return null;
    });
    phone.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
  });
  tearDown(() {
    for (final p in printers) {
      p.process.kill();
    }
    printers.clear();
    dir.deleteSync(recursive: true);
  });

  HistoryEntry printed({String title = 'Payslip Ana.pdf', JobOutcome outcome = JobOutcome.failed, String? message}) =>
      HistoryEntry(
        id: '1',
        time: DateTime(2026),
        title: title,
        printer: 'Study',
        files: const [SourceFile(path: '/x/a.pdf', name: 'a.pdf', kind: SourceKind.pdf)],
        pages: const [(0, PageEdit())],
        settings: const PrintSettings(),
        outcome: outcome,
        message: message,
      );

  test('nothing private gets into a report', () {
    final report = writeReport(
      model: '',
      verdict: Verdict.nothing,
      version: '0.4.0',
      system: 'Android',
      last: printed(),
      error:
          'Payslip Ana.pdf: refused by http://192.168.1.20:631/ipp and 192.168.1.20, fe80::1:2ff:fe03:4 '
          'ana@example.com study.local /data/user/0/app/Payslip 24:DE:B1:00:11:22 `x` <b>',
      attributes: {
        'printer-make-and-model': ['Xerox WorkCentre 3025 (24:DE:B1)'],
        'printer-name': ['Ana’s printer'],
        'printer-info': ['Ana’s printer'],
        'printer-location': ['Ana’s bedroom'],
        'printer-uuid': ['urn:uuid:16a65700-007c-1000-bb49-24deb1001122'],
        'printer-device-id': ['MFG:Xerox;SN:3357512345;'],
        'printer-serial-number': ['3357512345'],
        'printer-uri-supported': ['ipp://192.168.1.20/ipp/print'],
        'printer-more-info': ['http://192.168.1.20/'],
        'document-format-supported': ['image/urf', 'image/`#<script>'],
      },
    );
    final text = '${report.title}\n${report.body}\n${Uri.decodeFull('${report.link}')}';
    for (final secret in [
      'Ana', 'bedroom', '192.168', '3357512345', '24:DE', '24deb1', 'fe80', 'Payslip', 'study', 'script', '<b>', //
    ]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
    expect(report.title, 'Printer report: Xerox WorkCentre 3025, does not print');
    expect(report.body, contains('ATTR mimeMediaType document-format-supported image/urf\n'));
    expect(report.body, contains('refused by'));
    expect(report.link.queryParameters['body'], report.body);
    expect(report.link.queryParameters['title'], report.title);
  });

  test('a talkative printer still fits in a link', () {
    final report = writeReport(
      model: 'X',
      verdict: Verdict.good,
      version: null,
      system: 'Android',
      attributes: {
        'document-format-supported': ['image/urf'],
        'media-supported': [for (var i = 0; i < 500; i++) 'custom_a-rather-long-paper-name-${i}_100x${i}mm'],
        'job-creation-attributes-supported': [for (var i = 0; i < 500; i++) 'a-very-long-attribute-name-$i' * 3],
        'media-type-supported': [for (var i = 0; i < 500; i++) 'a-very-long-media-type-$i' * 3],
      },
    );
    expect('${report.link}'.length, lessThanOrEqualTo(7000));
    expect(report.body, contains('image/urf'));
    expect(report.link.queryParameters['body'], report.body, reason: 'the person sees what is sent');
  });

  test('a printer that says nothing can be reported too', () {
    final report = writeReport(
      model: 'Old printer',
      verdict: Verdict.nothing,
      version: '1.0.0',
      system: 'iPhone',
      error: 'The printer wants a password.',
    );
    expect(report.body, contains('did not describe itself'));
    expect(report.body, contains('**Error:** The printer wants a password.'));
  });

  for (final conf in ['xerox3025.conf', 'epson_l18050.conf']) {
    test('the report of $conf is enough to imitate it', () async {
      Future<IppAttributes> ask(String conf, String folder) async {
        final p = await Simulator.start(conf, await Directory('${dir.path}/$folder').create());
        printers.add(p);
        return (await fetchAttributes(p.uri)).$1;
      }

      final real = await ask(conf, 'a');
      final report = writeReport(model: '', verdict: Verdict.good, version: '', system: '', attributes: real);
      final copy = File('${dir.path}/copy.conf')..writeAsStringSync(report.body.split('```\n')[1]);
      final again = await ask('../${_relative(copy.path)}', 'b');
      String essence(IppAttributes a) {
        final c = PrinterCaps.fromIpp(a);
        final m = c.margins;
        return [
          c.model, c.delivery, c.color, c.resolutions, [for (final p in c.papers) p.keyword], c.defaultPaper.keyword, //
          m.left, m.top, m.right, m.bottom, c.borderless, c.duplex, c.maxCopies, c.colorModes, c.qualities,
          [for (final t in c.mediaTypes) t.keyword], c.compressionAttribute, (c.jobAttributes.toList()..sort()),
        ].join('\n');
      }

      expect(essence(again), essence(real));
    }, skip: missing);
  }

  Future<void> settle(WidgetTester t, [int ms = 600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (shots == null) return;
    await t.runAsync(() async {
      final image = await (screen.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(shots).createSync(recursive: true);
      File('$shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> start(WidgetTester t, {Locale language = const Locale('en'), bool small = false}) async {
    t.view
      ..physicalSize = (small ? const Size(320, 640) : const Size(390, 844)) * 2
      ..devicePixelRatio = 2
      ..padding = const FakeViewPadding(top: 88, bottom: 40);
    t.platformDispatcher
      ..platformBrightnessTestValue = small ? Brightness.dark : Brightness.light
      ..textScaleFactorTestValue = small ? 1.3 : 1
      ..localesTestValue = [language];
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    late Store store;
    await t.runAsync(() async {
      await (FontLoader('InstrumentSans')..addFont(rootBundle.load('assets/fonts/InstrumentSans.ttf'))).load();
      await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      final printer = await Simulator.start('xerox3025.conf', dir, name: 'Study');
      printers.add(printer);
      store = await Store.load(Directory('${dir.path}/data'));
      await store.choosePrinter(refFromCaps(printer.uri, await fetchCaps(printer.uri)));
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: JustPrintApp(store: store, temp: dir, version: '0.4.0'),
      ),
    );
    await settle(t);
    await t.tap(find.byKey(const Key('printer')));
    await settle(t);
    await shot(t, small ? 'report-ro-1-printers' : 'report-1-printers');
    await t.ensureVisible(find.byKey(const Key('report-printer')));
    await t.tap(find.byKey(const Key('report-printer')));
    await settle(t, 1200);
    expect(find.byType(ReportScreen), findsOneWidget);
  }

  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  }

  testWidgets('from the list of printers to a filled-in page on GitHub', (t) async {
    await start(t);
    await shot(t, 'report-2-empty');
    await t.tap(find.byKey(const Key('report-open')));
    await settle(t, 300);
    expect(opened, isEmpty, reason: 'first say how it prints');
    await t.tap(find.byKey(const Key('verdict-good')));
    await settle(t);
    await shot(t, 'report-3-chosen');
    await t.tap(find.byKey(const Key('report-open')));
    await settle(t);
    final link = Uri.parse(opened.single);
    expect((link.host, link.path), ('github.com', '/qSharpy/just-print/issues/new'));
    expect(link.queryParameters['title'], contains('works'));
    expect(link.queryParameters['body'], contains('ATTR keyword urf-supported W8,RS600'));
    expect(link.queryParameters['body'], isNot(contains('Study')));
    await t.tap(find.byKey(const Key('report-copy')));
    await settle(t);
    expect(copied, contains(link.queryParameters['body']));
    await leave(t);
  }, skip: missing);

  testWidgets('small phone, large text, Romanian: nothing overflows', (t) async {
    await start(t, language: const Locale('ro'), small: true);
    await shot(t, 'report-ro-2');
    await t.drag(find.byType(ListView).last, const Offset(0, -350));
    await settle(t);
    await shot(t, 'report-ro-3');
    await leave(t);
  }, skip: missing);
}

/// From the repository's tool folder's parent, where the simulator looks, to a file elsewhere.
String _relative(String path) => '${'../' * (Directory.current.path.split('/').length - 1)}${path.substring(1)}';
