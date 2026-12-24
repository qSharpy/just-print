import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/engine/document.dart';
import 'package:just_print/engine/printer.dart';
import 'package:just_print/ui/app.dart';
import 'package:just_print/ui/home.dart';
import 'package:just_print/ui/paper.dart';
import 'package:just_print/ui/preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

import 'scripted_printer.dart';

/// The sheet on the screen follows what the printer says, and nothing else.
/// Set JUST_PRINT_SHOTS to a folder to keep a picture of every step.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final shots = Platform.environment['JUST_PRINT_SHOTS'];
  final screen = GlobalKey();
  late Directory dir;
  late ScriptedPrinter printer;

  setUpAll(() async {
    pdfrxInitialize();
    await (FontLoader('InstrumentSans')..addFont(rootBundle.load('assets/fonts/InstrumentSans.ttf'))).load();
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('printing'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> settle(WidgetTester t, int ms) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester t, Finder what) async {
    for (var i = 0; i < 400 && what.evaluate().isEmpty; i++) {
      await settle(t, 100);
    }
    expect(what, findsOneWidget);
    await settle(t, 1600);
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

  Future<void> print(WidgetTester t, String file) async {
    t.view
      ..physicalSize = const Size(780, 1688)
      ..devicePixelRatio = 2
      ..padding = const FakeViewPadding(top: 88, bottom: 40);
    addTearDown(t.view.reset);
    late Store store;
    late SourceFile source;
    await t.runAsync(() async {
      printer = await ScriptedPrinter.start();
      store = await Store.load(Directory('${dir.path}/data'));
      await store.choosePrinter(PrinterRef(id: 'x', name: 'Scripted', uri: printer.uri));
      Directory('${dir.path}/temp').createSync();
      source = await SourceFile.detect('test/fixtures/$file', name: file);
    });
    addTearDown(() => printer.stop());
    await t.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: JustPrintApp(store: store, temp: Directory('${dir.path}/temp')),
      ),
    );
    await settle(t, 600);
    openForPrinting(t.element(find.byType(HomeScreen)), [source]);
    await until(t, find.byType(PreviewScreen));
    await t.tap(find.byKey(const Key('print')));
  }

  double out(WidgetTester t) => t.widget<PrinterSlot>(find.byType(PrinterSlot)).out;

  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  }

  testWidgets('a printer that counts its pages: each sheet comes out when it is counted', (t) async {
    // The order in which the real Xerox 3025 reported a print on 24 December 2026. For 11 seconds it
    // called itself printing, and the job in progress, while no paper moved.
    await print(t, 'document.pdf');
    printer.jobReasons = const ['job-interpreting'];
    await until(t, find.text('Waiting for the printer'));
    // However long it warms up, no paper shows.
    await settle(t, 4000);
    expect(out(t), 0);
    await shot(t, '50-waiting');

    printer.jobReasons = const ['job-printing'];
    await until(t, find.text('Printing'));
    expect(out(t), inExclusiveRange(0, 0.5));
    await shot(t, '51-first-sheet');

    printer.pagesDone = 1;
    await until(t, find.text('1 of 3 printed'));
    expect(out(t), inExclusiveRange(0, 0.5)); // the second sheet, over the first one
    expect(find.byType(PaperView), findsNWidgets(2));
    await shot(t, '52-second-sheet');

    printer.pagesDone = 3;
    await until(t, find.text('3 of 3 printed'));
    expect(out(t), 1);

    printer.jobState = 9;
    await until(t, find.text('Printed'));
    expect(out(t), 1);
    await shot(t, '53-printed');
    await leave(t);
  });

  testWidgets('a printer that only says when it is done: the sheet waits inside until then', (t) async {
    await print(t, 'photo.jpg');
    printer.pagesDone = null;
    await until(t, find.text('Waiting for the printer'));
    await settle(t, 3000);
    expect(out(t), 0);
    printer.printerReasons = const ['media-empty-error'];
    await until(t, find.text('Out of paper'));
    expect(out(t), 0);
    await shot(t, '54-out-of-paper');
    printer.jobState = 9;
    await until(t, find.text('Printed'));
    expect(out(t), 1);
    await leave(t);
  });

  testWidgets('a print that failed can be reported, with the reason but not the name of the file', (t) async {
    await print(t, 'photo.jpg');
    printer.jobReasons = const ['document-unprintable-error'];
    printer.jobState = 8;
    await until(t, find.text('It did not print'));
    await shot(t, '56-failed');
    await t.tap(find.byKey(const Key('report-printer')));
    await until(t, find.byKey(const Key('report')));
    final text = t.widget<SelectableText>(find.byKey(const Key('report'))).data!;
    expect(text, contains('does not print'));
    expect(text, contains('Error: The printer could not read the pages the app sent.'));
    expect(text, contains('Last print: failed, photos, 1 page'));
    expect(text, isNot(contains('photo.jpg')));
    await leave(t);
  });

  testWidgets('a printer that forgets the job: the app does not claim that the page is out', (t) async {
    await print(t, 'photo.jpg');
    printer.jobState = null;
    await until(t, find.text('Sent to the printer'));
    expect(out(t), 0);
    await shot(t, '55-sent');
    await leave(t);
  });
}
