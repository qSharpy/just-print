/// Where a page's content lands on the paper. The preview and the print both use this, so
/// what the screen shows is what comes out.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'media.dart';

enum FitMode { fit, fill, actual }

enum Tone { color, grey, ink, warm, cool }

class PageEdit {
  const PageEdit({
    this.mode = FitMode.fit,
    this.turns = 0,
    this.zoom = 1,
    this.offset = Offset.zero,
    this.landscape,
    this.tone = Tone.color,
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
  });

  final FitMode mode;

  /// Clockwise quarter turns of the content.
  final int turns;
  final double zoom;

  /// Shift of the content's centre, as a fraction of the paper's width and height.
  final Offset offset;

  /// Null follows the shape of the content.
  final bool? landscape;
  final Tone tone;

  /// -1 to 1.
  final double brightness, contrast, saturation;

  bool get isPlain =>
      mode == FitMode.fit &&
      turns == 0 &&
      zoom == 1 &&
      offset == Offset.zero &&
      landscape == null &&
      !hasColorEdit;
  bool get hasColorEdit => tone != Tone.color || brightness != 0 || contrast != 0 || saturation != 0;

  PageEdit copyWith({
    FitMode? mode,
    int? turns,
    double? zoom,
    Offset? offset,
    bool? Function()? landscape,
    Tone? tone,
    double? brightness,
    double? contrast,
    double? saturation,
  }) => PageEdit(
    mode: mode ?? this.mode,
    turns: turns ?? this.turns,
    zoom: zoom ?? this.zoom,
    offset: offset ?? this.offset,
    landscape: landscape == null ? this.landscape : landscape(),
    tone: tone ?? this.tone,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
  );

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'turns': turns,
    'zoom': zoom,
    'dx': offset.dx,
    'dy': offset.dy,
    'landscape': landscape,
    'tone': tone.name,
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
  };

  factory PageEdit.fromJson(Map<String, Object?> j) {
    double d(String k, [double or = 0]) => (j[k] as num?)?.toDouble() ?? or;
    return PageEdit(
      mode: FitMode.values.asNameMap()[j['mode']] ?? FitMode.fit,
      turns: (j['turns'] as num?)?.toInt() ?? 0,
      zoom: d('zoom', 1),
      offset: Offset(d('dx'), d('dy')),
      landscape: j['landscape'] as bool?,
      tone: Tone.values.asNameMap()[j['tone']] ?? Tone.color,
      brightness: d('brightness'),
      contrast: d('contrast'),
      saturation: d('saturation'),
    );
  }

  /// The 4 x 5 colour matrix, in the form Flutter's ColorFilter.matrix takes. [grey] is the
  /// job-wide greyscale switch.
  List<double> colorMatrix({bool grey = false}) {
    const r = 0.2126, g = 0.7152, b = 0.0722;
    final flat = grey || tone == Tone.grey || tone == Tone.ink;
    final s = flat ? 0.0 : (1 + saturation).clamp(0.0, 2.0);
    // Contrast pivots on mid grey; brightness shifts. "Ink" pushes paper to white and text to black.
    var c = contrast >= 0 ? 1 + contrast * 1.5 : 1 + contrast * 0.8;
    var shift = brightness * 90;
    if (tone == Tone.ink) {
      c *= 2.4;
      shift += 40;
    }
    final o = 127.5 * (1 - c) + shift;
    final (wr, wb) = switch (flat ? Tone.grey : tone) {
      Tone.warm => (1.06, 0.90),
      Tone.cool => (0.93, 1.06),
      _ => (1.0, 1.0),
    };
    List<double> row(double k, double kr, double kg, double kb) => [
      k * c * ((1 - s) * r + s * kr),
      k * c * ((1 - s) * g + s * kg),
      k * c * ((1 - s) * b + s * kb),
      0,
      k * o,
    ];
    return [...row(wr, 1, 0, 0), ...row(1, 0, 1, 0), ...row(wb, 0, 0, 1), 0, 0, 0, 1, 0];
  }
}

/// Margins the printer cannot print in, in hundredths of a millimetre.
class PaperMargins {
  const PaperMargins(this.left, this.top, this.right, this.bottom);
  const PaperMargins.all(int v) : this(v, v, v, v);
  static const none = PaperMargins.all(0);
  final int left, top, right, bottom;

  PaperMargins get turned => PaperMargins(top, right, bottom, left);
}

/// A resolved layout. Rectangles are in hundredths of a millimetre on the paper as the
/// person looks at it, which is on its side when [landscape] is true.
class PageLayout {
  PageLayout._(this.paper, this.landscape, this.turns, this.content, this.printable);

  final Size paper;
  final bool landscape;
  final int turns;
  final Rect content;
  final Rect printable;

  factory PageLayout.resolve({
    required Size contentSize,

    /// Natural size on paper, for [FitMode.actual]; the same units as the paper.
    required Size naturalSize,
    required Paper paper,
    required PaperMargins margins,
    required PageEdit edit,
  }) {
    final odd = edit.turns.isOdd;
    final cw = odd ? contentSize.height : contentSize.width;
    final ch = odd ? contentSize.width : contentSize.height;
    final landscape = edit.landscape ?? (cw > ch * 1.02);
    final pw = (landscape ? paper.height : paper.width).toDouble();
    final ph = (landscape ? paper.width : paper.height).toDouble();
    // The sheet is always fed upright. Its margins turn with it.
    final m = landscape ? margins.turned : margins;
    final printable = Rect.fromLTRB(
      m.left.toDouble(),
      m.top.toDouble(),
      pw - m.right,
      ph - m.bottom,
    );
    final scale = switch (edit.mode) {
      FitMode.fit => math.min(printable.width / cw, printable.height / ch),
      FitMode.fill => math.max(printable.width / cw, printable.height / ch),
      FitMode.actual => naturalSize.width / contentSize.width,
    };
    final k = scale * edit.zoom;
    final centre = printable.center + Offset(edit.offset.dx * pw, edit.offset.dy * ph);
    return PageLayout._(
      Size(pw, ph),
      landscape,
      edit.turns % 4,
      Rect.fromCenter(center: centre, width: cw * k, height: ch * k),
      printable,
    );
  }

  /// The layout in printer pixels on an upright sheet.
  DevicePlacement onDevice(int width, int height) {
    final sx = width / (landscape ? paper.height : paper.width);
    final sy = height / (landscape ? paper.width : paper.height);
    Rect map(Rect r) {
      if (landscape) {
        // Turned a quarter clockwise: the top of the picture runs down the right edge.
        r = Rect.fromLTRB(paper.height - r.bottom, r.left, paper.height - r.top, r.right);
      }
      return Rect.fromLTRB(r.left * sx, r.top * sy, r.right * sx, r.bottom * sy);
    }

    final clip = map(printable);
    return DevicePlacement(
      content: map(content),
      clipLeft: clip.left.round().clamp(0, width),
      clipTop: clip.top.round().clamp(0, height),
      clipRight: clip.right.round().clamp(0, width),
      clipBottom: clip.bottom.round().clamp(0, height),
      turns: (turns + (landscape ? 1 : 0)) % 4,
    );
  }
}

class DevicePlacement {
  const DevicePlacement({
    required this.content,
    required this.clipLeft,
    required this.clipTop,
    required this.clipRight,
    required this.clipBottom,
    required this.turns,
  });
  final Rect content;
  final int clipLeft, clipTop, clipRight, clipBottom;
  final int turns;
}
