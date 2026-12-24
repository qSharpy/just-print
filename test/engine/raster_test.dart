import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/engine/raster.dart';

/// A reader written from the format's description, separate from the encoder.
Uint8List decode(Uint8List data, RasterPage p) {
  final out = BytesBuilder();
  var at = 0;
  var rows = 0;
  while (rows < p.height) {
    final repeat = data[at++] + 1;
    final row = BytesBuilder();
    while (row.length < p.bytesPerLine) {
      final n = data[at++];
      if (n < 128) {
        for (var i = 0; i <= n; i++) {
          row.add(data.sublist(at, at + p.bytesPerPixel));
        }
        at += p.bytesPerPixel;
      } else {
        final bytes = (257 - n) * p.bytesPerPixel;
        row.add(data.sublist(at, at + bytes));
        at += bytes;
      }
    }
    final r = row.takeBytes();
    expect(r.length, p.bytesPerLine);
    for (var i = 0; i < repeat; i++) {
      out.add(r);
    }
    rows += repeat;
  }
  expect(rows, p.height);
  expect(at, data.length);
  return out.takeBytes();
}

void main() {
  final random = Random(7);
  Uint8List pattern(RasterPage p, String kind) {
    final px = Uint8List(p.height * p.bytesPerLine);
    for (var y = 0; y < p.height; y++) {
      for (var x = 0; x < p.width; x++) {
        for (var c = 0; c < p.bytesPerPixel; c++) {
          px[y * p.bytesPerLine + x * p.bytesPerPixel + c] = switch (kind) {
            'white' => 255,
            'noise' => random.nextInt(256),
            'runs' => (x ~/ (1 + y % 7)) * 37 % 256,
            // Same first byte, different others: catches encoders that compare bytes, not pixels.
            _ => c == 0 ? 9 : (x * (c + 1)) % 5,
          };
        }
      }
    }
    return px;
  }

  for (final color in [false, true]) {
    for (final (w, h) in [(1, 1), (2, 3), (127, 5), (128, 5), (129, 5), (257, 600), (640, 300)]) {
      for (final kind in ['white', 'noise', 'runs', 'near']) {
        test('$w x $h ${color ? 'colour' : 'grey'} $kind survives a round trip', () {
          final page = RasterPage(width: w, height: h, dpi: 300, color: color, pageCount: 1);
          final px = pattern(page, kind);
          final encoder = RasterEncoder(page);
          final out = BytesBuilder();
          // Uneven bands, as the page renderer produces at the end of a page.
          for (var y = 0; y < h; y += 100) {
            encoder.addRows(px.sublist(y * page.bytesPerLine, min(h, y + 100) * page.bytesPerLine));
            out.add(encoder.take());
          }
          out.add(encoder.finish());
          expect(decode(out.takeBytes(), page), px);
        });
      }
    }
  }

  test('a page with missing rows is refused', () {
    final e = RasterEncoder(const RasterPage(width: 4, height: 2, dpi: 300, color: false, pageCount: 1))
      ..addRows(Uint8List(4));
    expect(e.finish, throwsStateError);
  });

  test('URF carries the real page count and no duplex byte for one-sided pages', () {
    final head = rasterFileHeader(RasterFormat.urf, 3);
    expect(head, [...ascii.encode('UNIRAST'), 0, 0, 0, 0, 3]);
    final page = rasterPageHeader(
      RasterFormat.urf,
      const RasterPage(width: 4960, height: 7016, dpi: 600, color: false, pageCount: 3),
    );
    expect(page.length, 32);
    expect(page.sublist(0, 4), [8, 0, 0, 4]);
    expect(ByteData.sublistView(page).getUint32(12), 4960);
    expect(ByteData.sublistView(page).getUint32(16), 7016);
    expect(ByteData.sublistView(page).getUint32(20), 600);
  });

  // libcups is a separate implementation of both formats. CI installs it; elsewhere this is skipped.
  final hasCups =
      Platform.isLinux &&
      Process.runSync('python3', ['-c', 'import ctypes; ctypes.CDLL("libcups.so.2")']).exitCode == 0;
  for (final format in RasterFormat.values) {
    for (final color in [false, true]) {
      test('libcups reads ${format.name} ${color ? 'colour' : 'grey'}', () {
        final dir = Directory.systemTemp.createTempSync('ras');
        addTearDown(() => dir.deleteSync(recursive: true));
        final page = RasterPage(
          width: 300,
          height: 400,
          dpi: 300,
          color: color,
          pageCount: 2,
          mediaName: 'iso_a4_210x297mm',
        );
        final all = BytesBuilder()..add(rasterFileHeader(format, 2));
        final sheets = [pattern(page, 'runs'), pattern(page, 'noise')];
        for (final px in sheets) {
          all.add(rasterPageHeader(format, page));
          final e = RasterEncoder(page)..addRows(px);
          all.add(e.finish());
        }
        final file = File('${dir.path}/job')..writeAsBytesSync(all.takeBytes());
        final r = Process.runSync('python3', ['tool/decode_raster.py', file.path, '${dir.path}/out']);
        expect(r.exitCode, 0, reason: '${r.stderr}');
        final info = LineSplitter.split(r.stdout as String).map(jsonDecode).toList();
        expect(info.length, 2);
        for (final (i, m) in info.indexed) {
          expect((m as Map)['width'], 300);
          expect(m['height'], 400);
          expect(m['dpi'], 300);
          expect(m['duplex'], 0);
          final ppm = File(m['file'] as String).readAsBytesSync();
          expect(ppm.sublist(ppm.length - sheets[i].length), sheets[i]);
        }
      }, skip: hasCups ? false : 'libcups is not installed');
    }
  }
}
