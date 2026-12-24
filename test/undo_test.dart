import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/engine/document.dart';
import 'package:just_print/engine/job.dart';
import 'package:just_print/engine/layout.dart';
import 'package:just_print/ui/app.dart';
import 'package:just_print/ui/history.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

/// Swiping a print off the list, and changing one's mind.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final shots = Platform.environment['JUST_PRINT_SHOTS'];
  final screen = GlobalKey();
  late Directory dir;

  setUpAll(() async {
    pdfrxInitialize();
    await (FontLoader('InstrumentSans')..addFont(rootBundle.load('assets/fonts/InstrumentSans.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('undo'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Store> load() => Store.load(Directory('${dir.path}/data'));
  bool kept(HistoryEntry e) => File(e.files.single.path).existsSync();
  List<String> titles(Store s) => [for (final e in s.history) e.title];

  /// Three prints: c.jpg is the newest, a.jpg the oldest.
  Future<Store> filled() async {
    final store = await load();
    for (final (i, name) in ['a.jpg', 'b.jpg', 'c.jpg'].indexed) {
      await store.addPrint(
        HistoryEntry(
          id: name[0],
          time: DateTime(2026, 12, 20 + i, 9),
          title: name,
          printer: 'Xerox',
          files: [SourceFile(path: 'test/fixtures/photo.jpg', name: name, kind: SourceKind.image)],
          pages: [(0, const PageEdit())],
          settings: const PrintSettings(),
          outcome: JobOutcome.completed,
        ),
      );
    }
    return store;
  }

  test('a removed print comes back to its old place with its files', () async {
    final store = await filled();
    final b = store.history[1];
    await store.removePrint(b);
    expect((titles(store), kept(b)), (['c.jpg', 'a.jpg'], true));
    await store.restorePrint(b);
    await store.restorePrint(b);
    await store.forgetPrint(b); // It is on the list again, so nothing may go.
    expect((titles(store), kept(b)), (['c.jpg', 'b.jpg', 'a.jpg'], true));
    expect(titles(await load()), ['c.jpg', 'b.jpg', 'a.jpg']);
  });

  test('without undo the files go, at the latest when the app starts again', () async {
    final store = await filled();
    final [c, b, a] = store.history;
    await store.removePrint(c);
    await store.forgetPrint(c);
    expect(kept(c), false);
    await store.removePrint(b); // The app closes before the undo has run out.
    expect(kept(b), true);
    final again = await load();
    expect(titles(again), ['a.jpg']);
    expect((kept(b), kept(a)), (false, true));
  });

  test('a damaged list does not cost the files', () async {
    final store = await filled();
    File('${dir.path}/data/just_print.json').writeAsStringSync('{"history": [');
    expect((await load()).history, isEmpty);
    expect(store.history.every(kept), true);
  });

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

  for (final (name, language, size, text, dark, undo) in [
    ('en', const Locale('en'), const Size(390, 844), 1.0, false, 'Undo'),
    ('ro-small', const Locale('ro'), const Size(320, 640), 1.3, true, 'Adu înapoi'),
  ]) {
    testWidgets('a print swiped away by mistake can be brought back, $name', (t) async {
      t.view
        ..physicalSize = size * 2
        ..devicePixelRatio = 2
        ..padding = const FakeViewPadding(top: 88, bottom: 40);
      t.platformDispatcher
        ..platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light
        ..textScaleFactorTestValue = text
        ..localesTestValue = [language];
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      final store = (await t.runAsync(filled))!;
      await t.pumpWidget(
        RepaintBoundary(
          key: screen,
          child: JustPrintApp(store: store, temp: dir, version: '0.2.2'),
        ),
      );
      await settle(t);
      expect(find.text('v0.2.2'), findsOneWidget);
      await shot(t, 'undo-$name-1-home');

      Future<void> swipe(String title) async {
        final tile = find.ancestor(of: find.text(title), matching: find.byType(HistoryTile));
        await t.scrollUntilVisible(tile, 100);
        await settle(t, 200);
        await t.drag(tile, Offset(-size.width, 0));
        await settle(t, 1000);
      }

      final c = store.history.first, b = store.history[1];
      await swipe('c.jpg');
      expect(titles(store), ['b.jpg', 'a.jpg']);
      await shot(t, 'undo-$name-2-removed');
      await t.tap(find.text(undo));
      await settle(t, 1000);
      expect((titles(store), kept(c)), (['c.jpg', 'b.jpg', 'a.jpg'], true));
      expect(find.text(undo), findsNothing);

      // Left alone, the offer ends by itself and the files go.
      await swipe('b.jpg');
      expect(kept(b), true);
      await t.pump(const Duration(seconds: 7));
      await settle(t, 1000);
      expect(find.text(undo), findsNothing);
      expect((titles(store), kept(b)), (['c.jpg', 'a.jpg'], false));
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }
}
