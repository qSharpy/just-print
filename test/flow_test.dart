@TestOn('linux')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/engine/discovery.dart';
import 'package:just_print/engine/document.dart';
import 'package:just_print/engine/job.dart';
import 'package:just_print/engine/printer.dart';
import 'package:just_print/ui/app.dart';
import 'package:just_print/ui/home.dart';
import 'package:just_print/ui/preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

import 'simulator.dart';

/// Walks through the app as a person would, against a simulated printer.
/// Set JUST_PRINT_SHOTS to a folder to keep a picture of every step.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final missing = !Simulator.isInstalled;
  final shots = Platform.environment['JUST_PRINT_SHOTS'];
  final screen = GlobalKey();
  late Directory dir;
  Simulator? printer;

  setUpAll(() async {
    pdfrxInitialize();
    final text = FontLoader('InstrumentSans')..addFont(rootBundle.load('assets/fonts/InstrumentSans.ttf'));
    final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await text.load();
    await icons.load();
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('flow'));
  tearDown(() {
    printer?.process.kill();
    printer = null;
    dir.deleteSync(recursive: true);
  });

  /// Lets real work (files, network, isolates) and frames both move on.
  Future<void> settle(WidgetTester t, [int ms = 500]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester t, bool Function() done, {int seconds = 80}) async {
    for (var i = 0; i < seconds * 10 && !done(); i++) {
      await settle(t, 100);
    }
    expect(done(), true, reason: 'waited $seconds s');
    await settle(t, 200);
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

  Future<Store> start(
    WidgetTester t, {
    String? conf,
    Size size = const Size(390, 844),
    bool dark = false,
    double text = 1,
    Locale language = const Locale('en'),
  }) async {
    t.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2
      ..padding = const FakeViewPadding(top: 88, bottom: 40);
    t.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    t.platformDispatcher.textScaleFactorTestValue = text;
    t.platformDispatcher.localesTestValue = [language];
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    late Store store;
    await t.runAsync(() async {
      store = await Store.load(Directory('${dir.path}/data'));
      if (conf != null) {
        printer = await Simulator.start(
          conf,
          dir,
          name: conf.startsWith('x') ? 'Xerox WorkCentre 3025' : 'EPSON L18050',
        );
        final caps = await fetchCaps(printer!.uri);
        await store.choosePrinter(refFromCaps(printer!.uri, caps));
      }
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

  Future<void> open(WidgetTester t, List<String> names) async {
    final files = await t.runAsync(
      () => Future.wait([for (final n in names) SourceFile.detect('test/fixtures/$n', name: n)]),
    );
    openForPrinting(t.element(find.byType(HomeScreen)), files!);
    await until(t, () => find.byType(PreviewScreen).evaluate().isNotEmpty);
    await settle(t, 900);
  }

  testWidgets('prints chosen pages of a PDF on the Xerox stand-in and remembers it', (t) async {
    final store = await start(t, conf: 'xerox3025.conf');
    await shot(t, '01-home');
    expect(find.text('Ready'), findsOneWidget);
    await open(t, ['document.pdf']);
    await shot(t, '02-preview');
    expect(find.text('Black and white printer'), findsOneWidget);
    expect(find.text('Print 3 pages'), findsOneWidget);
    await t.tap(find.byKey(const Key('pages')));
    await settle(t);
    await t.enterText(find.byKey(const Key('range')), '1, 3');
    await settle(t);
    await shot(t, '03-pages');
    await t.tap(find.byKey(const Key('use-pages')));
    await settle(t);
    await t.tap(find.byKey(const Key('more')));
    await settle(t);
    expect(find.text('Print 4 pages'), findsOneWidget);
    await t.tap(find.byKey(const Key('print')));
    await settle(t, 1200);
    await shot(t, '04-printing');
    await until(t, () => find.byKey(const Key('finish')).evaluate().isNotEmpty);
    await settle(t, 1200);
    await shot(t, '05-printed');
    expect(find.text('Printed'), findsOneWidget);
    await t.runAsync(() async {
      final pages = Simulator.decode(printer!.job, '${dir.path}/page');
      expect(pages.map((p) => (p['bpp'], p['dpi'])).toSet(), {(8, 600)});
      expect(pages.length, 4);
    });
    await t.tap(find.byKey(const Key('finish')));
    await settle(t, 1200);
    expect(store.history.single.pages.map((p) => p.$1), [0, 2]);
    expect(find.text('Recent prints'), findsOneWidget);
    await shot(t, '06-home-after');

    // Repeating it brings back the same pages and copies.
    await t.scrollUntilVisible(find.byTooltip('Print document.pdf again'), 100);
    await t.tap(find.byTooltip('Print document.pdf again'));
    await until(t, () => find.byType(PreviewScreen).evaluate().isNotEmpty);
    expect(find.text('Print 4 pages'), findsOneWidget);
    // The list survives a restart.
    final again = await t.runAsync(() => Store.load(Directory('${dir.path}/data')));
    expect(again!.history.single.title, 'document.pdf');
    expect(again.history.single.outcome, JobOutcome.completed);
    expect(File(again.history.single.files.single.path).existsSync(), true);
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  }, skip: missing);

  testWidgets('edits a photo and prints it in colour on the Epson stand-in', (t) async {
    final store = await start(t, conf: 'epson_l18050.conf');
    await open(t, ['photo.jpg']);
    await t.tap(find.byKey(const Key('paper')));
    await settle(t);
    await t.tap(find.text('A3+'));
    await settle(t);
    await t.tap(find.text('Borderless'));
    await settle(t);
    await shot(t, '10-paper');
    await t.tapAt(const Offset(200, 60));
    await settle(t);
    await shot(t, '11-photo');
    await t.tap(find.byKey(const Key('adjust')));
    await settle(t, 800);
    await t.tap(find.text('Fill'));
    await t.drag(find.byKey(const Key('canvas')), const Offset(30, 0));
    await settle(t);
    await shot(t, '12-place');
    await t.tap(find.text('Look'));
    await settle(t, 900);
    await t.tap(find.byKey(const Key('tone-warm')));
    await settle(t);
    await shot(t, '13-look');
    await t.tap(find.text('Light'));
    await settle(t);
    await shot(t, '14-light');
    await t.tap(find.byKey(const Key('done')));
    await settle(t, 800);
    await t.tap(find.byKey(const Key('print')));
    await until(t, () => find.byKey(const Key('finish')).evaluate().isNotEmpty);
    expect(find.text('Printed'), findsOneWidget);
    final page = (await t.runAsync(() async => Simulator.decode(printer!.job, '${dir.path}/page')))!.single;
    expect((page['width'], page['height'], page['bpp']), (4680, 6840, 24));
    await until(t, () => store.history.isNotEmpty);
    expect(store.history.single.pages.single.$2.tone.name, 'warm');
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  }, skip: missing);

  testWidgets('says so when the printer is off, and keeps the pages', (t) async {
    await start(t, conf: 'xerox3025.conf');
    await open(t, ['photo.jpg']);
    printer!.process.kill(ProcessSignal.sigkill);
    await t.tap(find.byKey(const Key('print')));
    await until(t, () => find.text('It did not print').evaluate().isNotEmpty);
    await settle(t, 1000);
    await shot(t, '20-failed');
    await t.tap(find.text('Back to the pages'));
    await settle(t, 800);
    expect(find.byType(PreviewScreen), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  }, skip: missing);

  testWidgets('small phone, large text, dark: nothing overflows', (t) async {
    await start(t, conf: missing ? null : 'epson_l18050.conf', size: const Size(320, 640), dark: true, text: 1.3);
    await shot(t, '30-small-home');
    await open(t, ['document.pdf']);
    await shot(t, '31-small-preview');
    await t.tap(find.byKey(const Key('adjust')));
    await settle(t, 800);
    await shot(t, '32-small-edit');
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  });

  testWidgets('first start without a printer', (t) async {
    await start(t);
    expect(find.text('Choose your printer'), findsOneWidget);
    await shot(t, '40-first');
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  });

  testWidgets('follows the phone into Romanian, and can be told otherwise', (t) async {
    final store = await start(t, language: const Locale('ro', 'RO'));
    expect(find.text('Alege imprimanta'), findsOneWidget);
    Future<void> pick(String key) async {
      await t.tap(find.byKey(const Key('language')));
      await settle(t);
      await t.tap(find.byKey(Key(key)));
      await settle(t);
    }

    await pick('language-en');
    expect(find.text('Choose your printer'), findsOneWidget);
    final again = await t.runAsync(() => Store.load(Directory('${dir.path}/data')));
    expect(again!.language, 'en');
    await pick('language-phone');
    expect(store.language, null);
    expect(find.text('Alege imprimanta'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  });

  testWidgets('a language the app does not have falls back to English', (t) async {
    await start(t, language: const Locale('fi', 'FI'));
    expect(find.text('Choose your printer'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  });

  // Romanian words are longer, so every screen is opened on a small phone with large text too.
  for (final (name, size, text) in [('ro', const Size(390, 844), 1.0), ('ro-small', const Size(320, 640), 1.3)]) {
    testWidgets('prints in Romanian, $name', (t) async {
      final store = await start(
        t,
        conf: 'epson_l18050.conf',
        size: size,
        text: text,
        language: const Locale('ro', 'RO'),
      );
      expect(find.text('Pregătită'), findsOneWidget);
      await shot(t, '$name-01-home');
      await t.tap(find.byKey(const Key('language')));
      await settle(t);
      await shot(t, '$name-02-language');
      await t.tapAt(const Offset(150, 30));
      await settle(t);
      await t.tap(find.byKey(const Key('printer')));
      await settle(t);
      await shot(t, '$name-03-printers');
      await t.tap(find.byKey(const Key('address')));
      await settle(t);
      await shot(t, '$name-04-address');
      await t.tap(find.text('Anulează'));
      await settle(t);
      await t.tapAt(const Offset(150, 30));
      await settle(t);

      await open(t, ['document.pdf', 'photo.jpg']);
      expect(find.text('document.pdf și încă 1'), findsOneWidget);
      expect(find.text('Pagina 1 din 4'), findsOneWidget);
      await shot(t, '$name-05-preview');
      await t.tap(find.byKey(const Key('pages')));
      await settle(t);
      await t.enterText(find.byKey(const Key('range')), '9');
      await settle(t);
      expect(find.text('Folosește numere de pagină de la 1 la 4.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('range')), '1, 3');
      await settle(t);
      await shot(t, '$name-06-pages');
      await t.tap(find.byKey(const Key('use-pages')));
      await settle(t);
      await t.tap(find.byKey(const Key('paper')));
      await settle(t);
      await shot(t, '$name-07-paper');
      await t.tapAt(const Offset(150, 30));
      await settle(t);
      await t.tap(find.byKey(const Key('adjust')));
      await settle(t, 800);
      await shot(t, '$name-08-place');
      await t.tap(find.text('Aspect'));
      await settle(t, 900);
      await shot(t, '$name-09-look');
      await t.tap(find.text('Lumină'));
      await settle(t);
      await shot(t, '$name-10-light');
      await t.tap(find.byKey(const Key('done')));
      await settle(t, 800);

      // Romanian says "20 de pagini", but "4 pagini".
      await t.tap(find.byKey(const Key('more')));
      await settle(t);
      expect(find.text('Printează 4 pagini'), findsOneWidget);
      for (var i = 0; i < 8; i++) {
        await t.tap(find.byKey(const Key('more')));
        await t.pump();
      }
      await settle(t);
      expect(find.text('Printează 20 de pagini'), findsOneWidget);
      await shot(t, '$name-11-copies');
      for (var i = 0; i < 9; i++) {
        await t.tap(find.byKey(const Key('fewer')));
        await t.pump();
      }
      await settle(t);
      await t.tap(find.byKey(const Key('print')));
      await until(t, () => find.byKey(const Key('finish')).evaluate().isNotEmpty);
      await settle(t, 1200);
      expect(find.text('S-a printat'), findsOneWidget);
      await shot(t, '$name-12-printed');
      await t.tap(find.byKey(const Key('finish')));
      await until(t, () => store.history.isNotEmpty && find.byType(PreviewScreen).evaluate().isEmpty);
      await settle(t, 1200);
      expect(find.textContaining('Azi'), findsWidgets);
      await shot(t, '$name-13-home-after');
      await t.tap(find.text('Vezi tot'));
      await settle(t, 800);
      await t.tap(find.text('Șterge tot'));
      await settle(t);
      await shot(t, '$name-14-clear');
      await t.pumpWidget(const SizedBox());
      await settle(t, 1200);
    }, skip: missing);
  }
}
