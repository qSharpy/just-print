@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/engine/document.dart';
import 'package:just_print/engine/printer.dart';
import 'package:just_print/ui/app.dart';
import 'package:just_print/ui/history.dart';
import 'package:just_print/ui/home.dart';
import 'package:just_print/ui/preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

import 'scripted_printer.dart';

/// Every step of a print fits on the screen and can be reached, with the phone's largest text and
/// with the phone on its side. Anything that does not fit fails the test by itself.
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
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('fit'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> settle(WidgetTester t, [int ms = 500]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester t, Finder what) async {
    for (var i = 0; i < 300 && what.evaluate().isEmpty; i++) {
      await settle(t, 100);
    }
    expect(what, findsOneWidget);
    await settle(t, 800);
  }

  Future<Store> start(WidgetTester t, {Size size = const Size(390, 844), double text = 1, String lang = 'en'}) async {
    t.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2
      ..padding = size.width > size.height
          ? const FakeViewPadding(left: 88, right: 88, bottom: 40)
          : const FakeViewPadding(top: 88, bottom: 40);
    t.platformDispatcher
      ..textScaleFactorTestValue = text
      ..localesTestValue = [Locale(lang)];
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    late Store store;
    await t.runAsync(() async {
      printer = await ScriptedPrinter.start();
      store = await Store.load(Directory('${dir.path}/data'));
      await store.choosePrinter(PrinterRef(id: 'x', name: 'Xerox WorkCentre 3025', uri: printer.uri));
      Directory('${dir.path}/temp').createSync();
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: JustPrintApp(store: store, temp: Directory('${dir.path}/temp')),
      ),
    );
    await settle(t, 600);
    return store;
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
    await t.runAsync(printer.stop);
  }

  Future<List<SourceFile>> files(WidgetTester t, List<String> names) async =>
      (await t.runAsync(() => Future.wait([for (final n in names) SourceFile.detect('test/fixtures/$n', name: n)])))!;

  for (final (name, size, text, lang) in [
    ('large-text', const Size(360, 740), 2.0, 'ro'),
    ('small-largest-text', const Size(320, 568), 2.0, 'ro'),
    ('on-its-side', const Size(740, 360), 1.0, 'en'),
    ('small-on-its-side', const Size(568, 320), 1.5, 'ro'),
  ]) {
    testWidgets('fits: $name', (t) async {
      Future<void> shot(String step) async {
        if (shots == null) return;
        await t.runAsync(() async {
          final boundary = screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final png = await (await boundary.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png);
          Directory(shots).createSync(recursive: true);
          File('$shots/fit-$name-$step.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      Future<void> tap(Finder what) async {
        await t.ensureVisible(what);
        await settle(t, 200);
        await t.tap(what);
        await settle(t, 700);
      }

      Future<void> back() async {
        Navigator.of(t.element(find.byType(HomeScreen, skipOffstage: false))).pop();
        await settle(t, 600);
      }

      await start(t, size: size, text: text, lang: lang);
      await shot('01-home');
      await tap(find.byKey(const Key('printer')));
      await shot('02-printers');
      await back();
      unawaited(openForPrinting(t.element(find.byType(HomeScreen)), await files(t, ['document.pdf'])));
      await until(t, find.byType(PreviewScreen));
      await shot('03-preview');
      await tap(find.byKey(const Key('pages')));
      await shot('04-pages');
      await tap(find.byKey(const Key('use-pages')));
      await tap(find.byKey(const Key('paper')));
      await shot('05-paper');
      await back();
      await tap(find.byKey(const Key('adjust')));
      await shot('06-place');
      await tap(find.text(lang == 'ro' ? 'Aspect' : 'Look'));
      await shot('07-look');
      await tap(find.text(lang == 'ro' ? 'Lumină' : 'Light'));
      await shot('08-light');
      await tap(find.byType(CheckboxListTile));
      await tap(find.byKey(const Key('done')));
      printer.printerReasons = const ['media-empty-error'];
      await tap(find.byKey(const Key('print')));
      await until(t, find.text(lang == 'ro' ? 'Nu mai are hârtie' : 'Out of paper'));
      await shot('09-out-of-paper');
      // The longest reason there is: the printer stops the job and says why.
      printer
        ..jobState = 8
        ..jobReasons = const ['document-format-error'];
      await until(t, find.byKey(const Key('finish')));
      await shot('10-failed');
      await tap(find.byKey(const Key('finish')));
      await back();
      await shot('11-home-after');
      await stop(t);
    });
  }

  testWidgets('turning the phone keeps the page that was open', (t) async {
    await start(t);
    unawaited(openForPrinting(t.element(find.byType(HomeScreen)), await files(t, ['document.pdf'])));
    await until(t, find.byType(PreviewScreen));
    await t.fling(find.byType(PageView), const Offset(-300, 0), 1500);
    await settle(t, 900);
    expect(find.text('Page 2 of 3'), findsOneWidget);
    for (final size in [const Size(844, 390), const Size(390, 844)]) {
      t.view.physicalSize = size * 2;
      await settle(t, 900);
      expect(find.text('Page 2 of 3'), findsOneWidget);
      expect(find.byTooltip('Leave out page 2').hitTestable(), findsOneWidget);
    }
    await stop(t);
  });

  testWidgets('a second file that arrives while the first one opens does not get in its way', (t) async {
    await start(t);
    final all = await files(t, ['document.pdf', 'photo.jpg']);
    final home = t.element(find.byType(HomeScreen));
    unawaited(openForPrinting(home, [all[0]]));
    unawaited(openForPrinting(home, [all[1]]));
    await settle(t, 2500);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(PreviewScreen, skipOffstage: false), findsNWidgets(2));
    await stop(t);
  });

  testWidgets('with a screen reader, a print can be removed and brought back', (t) async {
    final reader = t.ensureSemantics();
    final store = await start(t);
    unawaited(openForPrinting(t.element(find.byType(HomeScreen)), await files(t, ['photo.jpg'])));
    await until(t, find.byType(PreviewScreen));
    printer.jobState = 9;
    await t.tap(find.byKey(const Key('print')));
    await until(t, find.byKey(const Key('finish')));
    await t.tap(find.byKey(const Key('finish')));
    await settle(t, 1500);
    await t.scrollUntilVisible(find.byType(HistoryTile), 100);
    await settle(t);
    expect(store.history.length, 1);
    t.semantics.customAction(
      find.semantics.byAction(SemanticsAction.customAction),
      const CustomSemanticsAction(label: 'Remove from the list'),
    );
    await settle(t);
    expect(store.history, isEmpty);
    await t.tap(find.text('Undo'));
    await settle(t);
    expect(store.history.length, 1);
    reader.dispose();
    await stop(t);
  });

  test('what could not be saved once is saved the next time', () async {
    final data = Directory('${dir.path}/data');
    final store = await Store.load(data);
    // A folder in the way stands in for a phone without space.
    final block = Directory('${data.path}/just_print.json.new')..createSync();
    await expectLater(store.chooseLanguage('ro'), throwsA(isA<FileSystemException>()));
    block.deleteSync();
    await store.chooseLanguage('en');
    expect((await Store.load(data)).language, 'en');
  });
}
