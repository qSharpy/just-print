@TestOn('linux')
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:just_print/engine/document.dart';
import 'package:just_print/engine/job.dart';
import 'package:just_print/engine/layout.dart';
import 'package:just_print/engine/printer.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

import '../simulator.dart';

/// Files as they come: large, damaged, empty, turned by the camera.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUpAll(() async => pdfrxInitialize());
  setUp(() => dir = Directory.systemTemp.createTempSync('document'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<SourceFile> file(String name, List<int> bytes) async {
    final f = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    return SourceFile.detect(f.path);
  }

  Future<String> problem(List<SourceFile> files) async {
    try {
      await (await PrintDocument.open(files)).close();
      return 'none';
    } on UnreadableFile catch (e) {
      return '$e';
    }
  }

  test('a picture keeps its full size, seen the way the camera was held', () async {
    final picture = img.Image(width: 1200, height: 900);
    expect(
      (await PrintDocument.open([await file('a.jpg', img.encodeJpg(picture))])).pages.single.size,
      const Size(1200, 900),
    );
    picture.exif.imageIfd.orientation = 6;
    final turned = await PrintDocument.open([await file('b.jpg', img.encodeJpg(picture))]);
    expect(turned.pages.single.size, const Size(900, 1200));
    final shown = await turned.pages.single.preview(400);
    expect((shown.width, shown.height), (300, 400));
  });

  test('odd shapes open', () async {
    for (final (w, h) in [(1, 1), (6000, 2), (2, 6000)]) {
      final doc = await PrintDocument.open([await file('$w.png', img.encodePng(img.Image(width: w, height: h)))]);
      expect(doc.pages.single.size, Size(w.toDouble(), h.toDouble()));
      await doc.pages.single.preview(160);
    }
  });

  test('says which file is damaged', () async {
    final good = await SourceFile.detect('test/fixtures/photo.jpg');
    final pdf = File('test/fixtures/document.pdf').readAsBytesSync();
    expect(await problem([good, await file('empty.jpg', [])]), startsWith('"empty.jpg" could not be opened.'));
    expect(await problem([good, await file('text.jpg', 'hello'.codeUnits)]), startsWith('"text.jpg"'));
    expect(await problem([await file('empty.pdf', [])]), startsWith('"empty.pdf" could not be opened.'));
    expect(await problem([await file('half.pdf', pdf.sublist(0, pdf.length ~/ 2))]), startsWith('"half.pdf"'));
  });

  test('on both sides, a repeated copy starts on a new sheet', () async {
    final caps = PrinterCaps.fromIpp({
      'document-format-supported': ['image/urf', 'application/pdf'],
      'urf-supported': ['W8', 'RS300'],
      'sides-supported': ['one-sided', 'two-sided-long-edge'],
    });
    final doc = await PrintDocument.open([await SourceFile.detect('test/fixtures/document.pdf')]);
    addTearDown(doc.close);
    Future<File> render(int pages, {required bool duplex, Delivery delivery = Delivery.urf}) async => (await renderJob(
      pages: [for (final p in doc.pages.take(pages)) (page: p, edit: const PageEdit())],
      settings: PrintSettings(copies: 2, duplex: duplex),
      caps: caps,
      delivery: delivery,
      dir: await dir.createTemp('job'),
      repeatCopies: true,
    )).single;
    int inHeader(File f) => ByteData.sublistView(f.readAsBytesSync(), 8, 12).getUint32(0);

    final job = await render(3, duplex: true);
    expect(inHeader(job), 7);
    if (Simulator.isInstalled) expect(Simulator.decode(job, '${dir.path}/page').length, 7);
    expect(inHeader(await render(2, duplex: true)), 4);
    expect(inHeader(await render(3, duplex: false)), 6);
    final pdf = await PrintDocument.open([
      await SourceFile.detect((await render(3, duplex: true, delivery: Delivery.pdf)).path),
    ]);
    expect(pdf.pages.length, 7);
    await pdf.close();
  });
}
