/// Writers for the two page formats that driverless printers read: Apple's URF and PWG Raster.
library;

import 'dart:convert';
import 'dart:typed_data';

enum RasterFormat {
  urf('image/urf'),
  pwg('image/pwg-raster');

  const RasterFormat(this.mime);
  final String mime;
}

enum Sides { one, longEdge, shortEdge }

class RasterPage {
  const RasterPage({
    required this.width,
    required this.height,
    required this.dpi,
    required this.color,
    required this.pageCount,
    this.sides = Sides.one,
    this.quality = 4,
    this.mediaName = '',
  });

  /// Pixels.
  final int width, height;
  final int dpi;
  final bool color;
  final int pageCount;
  final Sides sides;

  /// IPP print-quality: 3 draft, 4 normal, 5 best.
  final int quality;
  final String mediaName;

  int get bytesPerPixel => color ? 3 : 1;
  int get bytesPerLine => width * bytesPerPixel;
}

Uint8List rasterFileHeader(RasterFormat format, int pageCount) => switch (format) {
  // A page count of 0 means "unknown", which some Samsung-built printers reject.
  RasterFormat.urf =>
    (BytesBuilder()
          ..add(ascii.encode('UNIRAST'))
          ..addByte(0)
          ..add((ByteData(4)..setUint32(0, pageCount)).buffer.asUint8List()))
        .takeBytes(),
  RasterFormat.pwg => ascii.encode('RaS2'),
};

Uint8List rasterPageHeader(RasterFormat format, RasterPage p) =>
    format == RasterFormat.urf ? _urfHeader(p) : _pwgHeader(p);

Uint8List _urfHeader(RasterPage p) {
  final d = ByteData(32);
  d.setUint8(0, p.color ? 24 : 8);
  d.setUint8(1, p.color ? 1 : 0); // sRGB or sGray
  // 0 rather than 1 for one-sided: readers treat both the same, but at least one
  // Samsung-built engine is reported to reject 1.
  d.setUint8(2, switch (p.sides) {
    Sides.one => 0,
    Sides.shortEdge => 2,
    Sides.longEdge => 3,
  });
  d.setUint8(3, p.quality);
  d.setUint32(12, p.width);
  d.setUint32(16, p.height);
  d.setUint32(20, p.dpi);
  return d.buffer.asUint8List();
}

Uint8List _pwgHeader(RasterPage p) {
  final bytes = Uint8List(1796);
  final d = ByteData.sublistView(bytes);
  void text(int at, String s) {
    final b = ascii.encode(s);
    bytes.setRange(at, at + (b.length > 63 ? 63 : b.length), b);
  }

  int points(int px) => (px * 72 / p.dpi).round();
  text(0, 'PwgRaster');
  d.setUint32(272, p.sides == Sides.one ? 0 : 1);
  d.setUint32(276, p.dpi);
  d.setUint32(280, p.dpi);
  d.setUint32(340, 1); // copies are asked for in the job, not here
  d.setUint32(352, points(p.width));
  d.setUint32(356, points(p.height));
  d.setUint32(368, p.sides == Sides.shortEdge ? 1 : 0);
  d.setUint32(372, p.width);
  d.setUint32(376, p.height);
  d.setUint32(384, 8);
  d.setUint32(388, p.color ? 24 : 8);
  d.setUint32(392, p.bytesPerLine);
  d.setUint32(400, p.color ? 19 : 18); // sRGB or sGray
  d.setUint32(420, p.color ? 3 : 1);
  d.setUint32(452, p.pageCount);
  d.setInt32(456, 1);
  d.setInt32(460, 1);
  d.setUint32(480, 0xffffff);
  d.setUint32(484, p.quality);
  text(1732, p.mediaName);
  return bytes;
}

/// Compresses rows for either format. Both use the same scheme: identical rows are counted, and
/// each row is run-length encoded in whole pixels.
class RasterEncoder {
  RasterEncoder(this.page) : _previous = Uint8List(page.bytesPerLine);

  final RasterPage page;
  final Uint8List _previous;
  int _repeat = 0;
  int _rows = 0;
  Uint8List _out = Uint8List(1 << 16);
  int _n = 0;

  /// Adds whole rows of packed 8-bit grey or RGB pixels.
  void addRows(Uint8List pixels) {
    final stride = page.bytesPerLine;
    assert(pixels.length % stride == 0);
    for (var at = 0; at < pixels.length; at += stride) {
      if (_repeat > 0 && _repeat < 256 && _same(pixels, at)) {
        _repeat++;
      } else {
        _flushRow();
        _previous.setRange(0, stride, pixels, at);
        _repeat = 1;
      }
      _rows++;
    }
  }

  /// Returns what has been encoded so far and starts a new buffer.
  Uint8List take() {
    final result = Uint8List.fromList(Uint8List.sublistView(_out, 0, _n));
    _n = 0;
    return result;
  }

  Uint8List finish() {
    if (_rows != page.height) throw StateError('Page has $_rows rows, expected ${page.height}');
    _flushRow();
    _repeat = 0;
    return take();
  }

  bool _same(Uint8List pixels, int at) {
    final previous = _previous;
    for (var i = 0; i < previous.length; i++) {
      if (previous[i] != pixels[at + i]) return false;
    }
    return true;
  }

  void _flushRow() {
    if (_repeat == 0) return;
    final row = _previous;
    final bpp = page.bytesPerPixel;
    final width = page.width;
    final need = _n + 2 + row.length + width ~/ 128 + 2;
    if (need > _out.length) {
      _out = Uint8List(need * 2)..setRange(0, _n, _out);
    }
    final out = _out;
    var n = _n;
    bool equal(int a, int b) {
      a *= bpp;
      b *= bpp;
      return row[a] == row[b] && (bpp == 1 || (row[a + 1] == row[b + 1] && row[a + 2] == row[b + 2]));
    }

    out[n++] = _repeat - 1;
    var x = 0;
    while (x < width) {
      var end = x + 1;
      if (end < width && equal(x, end)) {
        while (end < width && end - x < 128 && equal(x, end)) {
          end++;
        }
        out[n++] = end - x - 1;
        for (var i = 0; i < bpp; i++) {
          out[n++] = row[x * bpp + i];
        }
      } else {
        // Literal pixels, up to the next pair that repeats.
        while (end < width && end - x < 128 && !(end + 1 < width && equal(end, end + 1))) {
          end++;
        }
        final count = end - x;
        // A single pixel is written as a run of one; the literal form needs at least two.
        out[n++] = count == 1 ? 0 : 257 - count;
        out.setRange(n, n + count * bpp, row, x * bpp);
        n += count * bpp;
      }
      x = end;
    }
    _n = n;
  }
}
