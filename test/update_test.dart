import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/data/updates.dart';
import 'package:just_print/ui/app.dart';
import 'package:material_ui/material_ui.dart';

/// Finds, downloads and hands over an update, with a small server in GitHub's place.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  const phone = MethodChannel('just_print/update');
  final shots = Platform.environment['JUST_PRINT_SHOTS'];
  final apk = List.generate(400000, (i) => i % 251);
  late Directory dir;
  late HttpServer server;
  late Uri base;
  late List<Object?> releases;
  late List<String> installed;
  late bool broken;
  var asked = 0;
  var offline = 0;

  Map<String, Object?> release(
    String tag, {
    bool draft = false,
    bool apkReady = true,
    String? digest,
    String name = 'JustPrint.apk',
  }) => {
    'tag_name': tag,
    'draft': draft,
    'prerelease': true,
    'assets': [
      {'name': 'JustPrint-unsigned.ipa', 'state': 'uploaded', 'size': 5, 'browser_download_url': '$base/ipa'},
      if (apkReady)
        {
          'name': name,
          'state': 'uploaded',
          'size': apk.length,
          'digest': 'sha256:${digest ?? sha256.convert(apk)}',
          'browser_download_url': '$base/moved',
        },
    ],
  };

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('update');
    installed = [];
    broken = false;
    asked = 0;
    offline = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://localhost:${server.port}');
    server.listen((r) async {
      if (r.uri.path == '/releases') {
        asked++;
        if (asked <= offline) {
          r.response.statusCode = 503;
          await r.response.close();
          return;
        }
        r.response.write(jsonEncode(releases));
      } else if (r.uri.path == '/moved') {
        await r.response.redirect(base.resolve('/apk')); // As GitHub does.
        return;
      } else if (broken) {
        r.response.statusCode = 500;
      } else {
        r.response.add(apk);
      }
      await r.response.close();
    });
    releases = [release('v0.2.0')];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phone, (call) async {
      if (call.method == 'version') return '0.1.1';
      installed.add(call.arguments as String);
      return null;
    });
  });
  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  Updates updates() => Updates(Directory('${dir.path}/updates'), releases: base.resolve('/releases'));

  test('compares versions as numbers', () {
    expect(isNewer(parseVersion('v0.10.0')!, parseVersion('0.9.9')!), true);
    expect(isNewer(parseVersion('0.1.1')!, parseVersion('v0.1.1')!), false);
    expect(parseVersion('v0.2.0-test'), null);
    expect(parseVersion('emulator'), null);
  });

  test('picks the newest release whose app is ready, pre-releases included', () {
    const mine = (0, 1, 1);
    expect(newestRelease([release('v0.1.1'), release('v0.1.0')], mine), null);
    expect(newestRelease([release('v0.2.0'), release('v0.10.0'), release('v0.3.0')], mine)!.name, '0.10.0');
    expect(newestRelease([release('v0.4.0', apkReady: false), release('v0.3.0')], mine)!.name, '0.3.0');
    expect(newestRelease([release('v0.4.0', draft: true)], mine), null);
    expect(newestRelease([release('v0.4.0', digest: 'odd')], mine), null);
    expect(newestRelease([release('v0.4.0', name: 'JustPrint-0.4.0.apk')], mine)!.name, '0.4.0');
    expect(newestRelease([release('v0.4.0', name: 'JustPrint-0.3.0.apk')], mine), null);
  });

  test('downloads once, checks the file and tidies up after itself', () async {
    final u = updates();
    await u.check();
    expect((u.release!.name, u.step), ('0.2.0', UpdateStep.available));
    await u.check();
    expect(asked, 1); // Not again so soon.
    await u.download();
    expect(u.step, UpdateStep.downloaded);
    final file = File('${dir.path}/updates/JustPrint-0.2.0.apk');
    expect(file.readAsBytesSync(), apk);
    // The next start remembers the file, and drops it once something newer is out.
    final later = updates();
    await later.check();
    expect(later.step, UpdateStep.downloaded);
    releases = [release('v0.3.0')];
    final last = updates();
    await last.check();
    expect(last.step, UpdateStep.available);
    expect(file.existsSync(), false);
  });

  test('a file that is not what GitHub promised is never installed', () async {
    releases = [release('v0.2.0', digest: '0' * 64)];
    final u = updates();
    await u.check();
    await u.download();
    expect(u.step, UpdateStep.downloadFailed);
    expect(File('${dir.path}/updates/JustPrint-0.2.0.apk').existsSync(), false);
  });

  test('cancelling a download brings the offer back', () async {
    final u = updates();
    await u.check();
    final download = u.download();
    u.cancel();
    await download;
    expect(u.step, UpdateStep.available);
    await u.download();
    expect(u.step, UpdateStep.downloaded);
  });

  test('stays quiet without internet, and finds the update once there is some', () async {
    offline = 2;
    final u = Updates(
      Directory('${dir.path}/updates'),
      releases: base.resolve('/releases'),
      retry: const Duration(milliseconds: 20),
    );
    addTearDown(u.dispose);
    await u.check();
    expect(u.release, null);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(u.release!.name, '0.2.0');
    expect(asked, 3);
  });

  test('a release without its file yet is found on a later visit, without asking each time', () async {
    final ready = releases;
    releases = [];
    final u = Updates(
      Directory('${dir.path}/updates'),
      releases: base.resolve('/releases'),
      pause: const Duration(milliseconds: 300),
    );
    addTearDown(u.dispose);
    await u.check();
    releases = ready;
    await u.check();
    expect((u.release, asked), (null, 1));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await u.check();
    expect((u.release?.name, asked), ('0.2.0', 2));
  });

  final screen = GlobalKey();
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

  for (final (name, language, size, text, dark, words) in [
    ('en', const Locale('en'), const Size(390, 844), 1.0, false, ('Update', 'Try again')),
    ('ro-small', const Locale('ro'), const Size(320, 640), 1.3, true, ('Actualizează', 'Încearcă din nou')),
  ]) {
    testWidgets('offers the update in the corner and opens the installer, $name', (t) async {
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
      broken = true;
      late Store store;
      await t.runAsync(() async {
        await (FontLoader('InstrumentSans')..addFont(rootBundle.load('assets/fonts/InstrumentSans.ttf'))).load();
        await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
        store = await Store.load(Directory('${dir.path}/data'));
      });
      final u = updates();
      await t.pumpWidget(
        RepaintBoundary(
          key: screen,
          child: JustPrintApp(store: store, temp: dir, updates: u, version: '0.1.1'),
        ),
      );
      await settle(t);
      expect(find.byKey(const Key('update')), findsOneWidget);
      expect(find.text(words.$1), text > 1 ? findsNothing : findsOneWidget);
      await shot(t, 'update-$name-1-home');
      await t.tap(find.byKey(const Key('update')));
      await settle(t);
      await shot(t, 'update-$name-2-offer');
      await t.tap(find.byKey(const Key('update-go')));
      await settle(t);
      expect(find.text(words.$2), findsOneWidget);
      await shot(t, 'update-$name-3-failed');
      expect(installed, isEmpty);
      u
        ..step = UpdateStep.downloading
        ..received = 150000
        ..notifyListeners();
      await settle(t);
      await shot(t, 'update-$name-4-downloading');
      u
        ..step = UpdateStep.downloadFailed
        ..notifyListeners();
      await t.pump();

      broken = false;
      await t.tap(find.byKey(const Key('update-go')));
      await settle(t, 1000);
      expect(installed, ['${dir.path}/updates/JustPrint-0.2.0.apk']);
      await shot(t, 'update-$name-5-ready');
      await t.tap(find.byKey(const Key('update-later')));
      await settle(t);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }

  testWidgets('no button when this is the newest version', (t) async {
    releases = [release('v0.1.1')];
    late Store store;
    await t.runAsync(() async => store = await Store.load(Directory('${dir.path}/data')));
    await t.pumpWidget(JustPrintApp(store: store, temp: dir, updates: updates()));
    await settle(t);
    expect(asked, 1);
    expect(find.byKey(const Key('update')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
}
