import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/engine/printer.dart';
import 'package:just_print/ui/app.dart';
import 'package:material_ui/material_ui.dart';

/// The printer is on another Wi-Fi: it does not answer until the person has changed to that one.
/// Set JUST_PRINT_SHOTS to a folder to keep a picture of every step.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final shots = Platform.environment['JUST_PRINT_SHOTS'];
  final screen = GlobalKey();
  late Directory dir;
  late Store store;
  late int port;
  HttpServer? server;
  var opened = 0;

  Future<void> reachable() async {
    server = await HttpServer.bind('127.0.0.1', port);
    server!.listen((request) async {
      await request.drain<void>();
      const name = 'printer-state';
      request.response.add([
        ...[1, 1, 0, 0, 0, 0, 0, 1, 4, 0x23, 0, name.length, ...name.codeUnits],
        ...[0, 4, 0, 0, 0, 3, 3],
      ]);
      await request.response.close();
    });
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('wifi');
    final socket = await ServerSocket.bind('127.0.0.1', 0);
    port = socket.port;
    await socket.close();
    opened = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('just_print/wifi'),
      (call) async {
        opened++;
        return null;
      },
    );
  });
  tearDown(() async {
    await server?.close(force: true);
    server = null;
    dir.deleteSync(recursive: true);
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
    await t.runAsync(() async {
      await (FontLoader('InstrumentSans')..addFont(rootBundle.load('assets/fonts/InstrumentSans.ttf'))).load();
      await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      store = await Store.load(Directory('${dir.path}/data'));
      await store.choosePrinter(
        PrinterRef(id: 'x', name: 'Study printer', uri: Uri.parse('ipp://127.0.0.1:$port/ipp/print')),
      );
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: JustPrintApp(store: store, temp: dir),
      ),
    );
    await settle(t);
  }

  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, 1200);
  }

  testWidgets('changing the Wi-Fi brings the printer back by itself', (t) async {
    await start(t);
    expect(find.text('Not answering. Tap for help'), findsOneWidget);
    await shot(t, 'wifi-1-home');
    await t.tap(find.byKey(const Key('printer')));
    await settle(t);
    await shot(t, 'wifi-2-away');
    await t.tap(find.byKey(const Key('change-wifi')));
    await settle(t);
    expect(opened, 1);

    await t.runAsync(reachable);
    await settle(t, 5000);
    expect(find.byKey(const Key('other-wifi')), findsNothing);
    expect(find.byKey(const Key('address')), findsNothing, reason: 'the list of printers closes');
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Study printer is ready'), findsOneWidget);
    await shot(t, 'wifi-3-back');
    await leave(t);
  });

  testWidgets('the Wi-Fi name the person noted is shown when the printer is away', (t) async {
    await t.runAsync(reachable);
    await start(t);
    await t.tap(find.byKey(const Key('printer')));
    await settle(t);
    await shot(t, 'wifi-4-note');
    await t.tap(find.byKey(const Key('wifi-name')));
    await settle(t);
    await t.enterText(find.byKey(const Key('wifi-text')), ' Upstairs ');
    await settle(t);
    await shot(t, 'wifi-5-dialog');
    await t.tap(find.byKey(const Key('wifi-save')));
    await settle(t);
    expect(find.text('On the Wi-Fi “Upstairs”'), findsOneWidget);
    await shot(t, 'wifi-6-noted');
    final again = await t.runAsync(() => Store.load(Directory('${dir.path}/data')));
    expect(again!.wifi, 'Upstairs');
    await t.tapAt(const Offset(150, 30));
    await settle(t);

    await t.runAsync(() => server!.close(force: true));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(find.text('Not answering. Its Wi-Fi is “Upstairs”'), findsOneWidget);
    await shot(t, 'wifi-7-home-named');
    await t.tap(find.byKey(const Key('printer')));
    await settle(t);
    expect(find.textContaining('choose “Upstairs”'), findsOneWidget);
    await shot(t, 'wifi-8-away-named');
    await t.runAsync(() => store.forgetPrinter(store.printer!));
    expect(store.wifis, isEmpty);
    await leave(t);
  });

  testWidgets('on an iPhone, coming back from the settings is enough', (t) async {
    await start(t);
    await t.tap(find.byKey(const Key('printer')));
    await settle(t);
    expect(find.byKey(const Key('change-wifi')), findsNothing);
    expect(find.textContaining('Open the Settings app'), findsOneWidget);
    await shot(t, 'wifi-9-iphone');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.runAsync(reachable);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t, 1500);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Study printer is ready'), findsOneWidget);
    await leave(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('small phone, large text, Romanian: nothing overflows', (t) async {
    await start(t, language: const Locale('ro'), small: true);
    await shot(t, 'wifi-ro-1-home');
    await t.tap(find.byKey(const Key('printer')));
    await settle(t);
    await shot(t, 'wifi-ro-2-away');
    await t.runAsync(() => store.nameWifi(store.printer!, 'Reteaua cu un nume foarte lung 5G'));
    await settle(t);
    await shot(t, 'wifi-ro-3-named');
    await leave(t);
  });
}
