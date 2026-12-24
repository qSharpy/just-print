/// Turns pictures into printer rows. Plain Dart on whole bytes, so it runs in an isolate and
/// has no texture size limit, whatever the phone's graphics chip.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// An opaque RGB picture held as RGBA bytes.
class Bitmap {
  Bitmap(this.width, this.height, this.rgba);
  final int width, height;
  final Uint8List rgba;

  /// Puts premultiplied pixels on white paper, in place.
  void flattenOnWhite() {
    final p = rgba;
    for (var i = 0; i < p.length; i += 4) {
      final rest = 255 - p[i + 3];
      if (rest == 0) continue;
      p[i] = math.min(255, p[i] + rest);
      p[i + 1] = math.min(255, p[i + 1] + rest);
      p[i + 2] = math.min(255, p[i + 2] + rest);
      p[i + 3] = 255;
    }
  }

  Bitmap half() {
    final w = math.max(1, width ~/ 2), h = math.max(1, height ~/ 2);
    final out = Uint8List(w * h * 4);
    final right = width > 1 ? 4 : 0, below = height > 1 ? width * 4 : 0;
    var o = 0;
    for (var y = 0; y < h; y++) {
      var i = y * 2 * width * 4;
      for (var x = 0; x < w; x++, i += 8, o += 4) {
        for (var c = 0; c < 3; c++) {
          out[o + c] = (rgba[i + c] + rgba[i + right + c] + rgba[i + below + c] + rgba[i + right + below + c] + 2) >> 2;
        }
        out[o + 3] = 255;
      }
    }
    return Bitmap(w, h, out);
  }
}

/// Applies a 4 x 5 colour matrix and writes grey or RGB.
class ColorMap {
  ColorMap(List<double> m, {required this.color})
    : _identity = _isIdentity(m) && color,
      _m = Float64List.fromList(
        color
            ? [m[0], m[1], m[2], m[4], m[5], m[6], m[7], m[9], m[10], m[11], m[12], m[14]]
            : [
                for (final c in [0, 1, 2, 4]) 0.2126 * m[c] + 0.7152 * m[c + 5] + 0.0722 * m[c + 10],
              ],
      );

  final bool color;
  final bool _identity;
  final Float64List _m;

  static bool _isIdentity(List<double> m) {
    const id = [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0];
    for (var i = 0; i < 15; i++) {
      if ((m[i] - id[i]).abs() > 1e-6) return false;
    }
    return true;
  }

  int get channels => color ? 3 : 1;

  @pragma('vm:prefer-inline')
  static int _byte(double v) => v <= 0 ? 0 : (v >= 255 ? 255 : (v + 0.5).toInt());

  @pragma('vm:prefer-inline')
  void write(Uint8List out, int at, int r, int g, int b) {
    if (_identity) {
      out[at] = r;
      out[at + 1] = g;
      out[at + 2] = b;
      return;
    }
    final m = _m;
    out[at] = _byte(m[0] * r + m[1] * g + m[2] * b + m[3]);
    if (color) {
      out[at + 1] = _byte(m[4] * r + m[5] * g + m[6] * b + m[7]);
      out[at + 2] = _byte(m[8] * r + m[9] * g + m[10] * b + m[11]);
    }
  }
}

/// Draws a turned and scaled picture into bands of rows with smooth sampling.
class PicturePainter {
  PicturePainter(
    Bitmap source, {
    required this.left,
    required this.top,
    required this.contentWidth,
    required this.contentHeight,
    required int turns,
    required this.clipLeft,
    required this.clipTop,
    required this.clipRight,
    required this.clipBottom,
  }) : _turns = turns % 4 {
    // Halve the source until it is close to the printed size, or fine detail would sparkle.
    final sourceAcross = _turns.isOdd ? source.height : source.width;
    var ratio = sourceAcross / contentWidth;
    while (ratio >= 2 && source.width > 1 && source.height > 1) {
      source = source.half();
      ratio /= 2;
    }
    _s = source;
    _across = _axis(clipLeft, clipRight, left, contentWidth, along: _turns.isEven, flip: _turns == 1 || _turns == 2);
    _down = _axis(clipTop, clipBottom, top, contentHeight, along: _turns.isOdd, flip: _turns == 2 || _turns == 3);
  }

  final double left, top, contentWidth, contentHeight;
  final int clipLeft, clipTop, clipRight, clipBottom;
  final int _turns;
  late final Bitmap _s;
  late final (Int32List, Int32List, Int32List) _across, _down;

  /// For each printer pixel along one axis: byte offsets of the two nearest source
  /// pixels and the blend between them in 1/256. Offset -1 means outside the picture.
  (Int32List, Int32List, Int32List) _axis(
    int from,
    int to,
    double start,
    double length, {
    required bool along,
    required bool flip,
  }) {
    final n = math.max(0, to - from);
    final size = along ? _s.width : _s.height;
    final step = along ? 4 : _s.width * 4;
    final a = Int32List(n), b = Int32List(n), f = Int32List(n);
    for (var i = 0; i < n; i++) {
      var t = (from + i + 0.5 - start) / length;
      if (t < 0 || t >= 1) {
        a[i] = -1;
        continue;
      }
      if (flip) t = 1 - t;
      final p = (t * size - 0.5).clamp(0.0, size - 1.0);
      final lo = p.floor();
      a[i] = lo * step;
      b[i] = math.min(lo + 1, size - 1) * step;
      f[i] = ((p - lo) * 256).round();
    }
    return (a, b, f);
  }

  /// Fills [out], which must already be white, with rows [y0] to [y0] + [rows].
  void paint(Uint8List out, int width, int y0, int rows, ColorMap map) {
    final px = _s.rgba;
    final (xa, xb, xf) = _across;
    final (ya, yb, yf) = _down;
    final ch = map.channels;
    final from = math.max(y0, clipTop), to = math.min(y0 + rows, clipBottom);
    for (var y = from; y < to; y++) {
      final j = y - clipTop;
      final r0 = ya[j];
      if (r0 < 0) continue;
      final r1 = yb[j], fy = yf[j];
      var o = ((y - y0) * width + clipLeft) * ch;
      for (var i = 0; i < xa.length; i++, o += ch) {
        final c0 = xa[i];
        if (c0 < 0) continue;
        final c1 = xb[i], fx = xf[i];
        final w11 = fx * fy, w10 = (256 - fx) * fy, w01 = fx * (256 - fy), w00 = (256 - fx) * (256 - fy);
        final p00 = r0 + c0, p01 = r0 + c1, p10 = r1 + c0, p11 = r1 + c1;
        map.write(
          out,
          o,
          (px[p00] * w00 + px[p01] * w01 + px[p10] * w10 + px[p11] * w11 + 32768) >> 16,
          (px[p00 + 1] * w00 + px[p01 + 1] * w01 + px[p10 + 1] * w10 + px[p11 + 1] * w11 + 32768) >> 16,
          (px[p00 + 2] * w00 + px[p01 + 2] * w01 + px[p10 + 2] * w10 + px[p11 + 2] * w11 + 32768) >> 16,
        );
      }
    }
  }
}

/// Copies an already rendered BGRA block into a white band.
void placeBgra(
  Uint8List bgra, {
  required int blockX,
  required int blockY,
  required int blockWidth,
  required int blockHeight,
  required Uint8List out,
  required int width,
  required int y0,
  required ColorMap map,
}) {
  final ch = map.channels;
  for (var y = 0; y < blockHeight; y++) {
    var i = y * blockWidth * 4;
    var o = ((blockY - y0 + y) * width + blockX) * ch;
    for (var x = 0; x < blockWidth; x++, i += 4, o += ch) {
      map.write(out, o, bgra[i + 2], bgra[i + 1], bgra[i]);
    }
  }
}
