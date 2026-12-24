import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../engine/document.dart';
import '../engine/job.dart';
import '../engine/layout.dart';
import '../engine/printer.dart';

/// Loads screen pictures of pages once and lets them go when the document closes.
class PreviewCache {
  final _images = <(DocPage, int), Future<ui.Image>>{};
  final _order = <(DocPage, int)>[];
  bool _closed = false;

  Future<ui.Image> of(DocPage page, int longEdge) {
    final key = (page, longEdge);
    final known = _images[key];
    if (known != null) return known;
    _order.add(key);
    // Large previews are heavy; keep only a few pages around the current one.
    final large = _order.where((k) => k.$2 > 600).toList();
    if (longEdge > 600 && large.length > 6) _drop(large.first);
    final small = _order.where((k) => k.$2 <= 600).toList();
    if (small.length > 80) _drop(small.first);
    return _images[key] = page.preview(longEdge);
  }

  void _drop((DocPage, int) key) {
    _order.remove(key);
    // A widget may still be drawing it for one more frame.
    _images.remove(key)?.then((i) => Future.delayed(const Duration(seconds: 1), i.dispose), onError: (_) {});
  }

  void close() {
    _closed = true;
    for (final k in [..._order]) {
      _drop(k);
    }
  }

  bool get isClosed => _closed;
}

/// A sheet of paper with the page on it, exactly as it will print.
class PaperView extends StatefulWidget {
  const PaperView({
    super.key,
    required this.page,
    required this.edit,
    required this.settings,
    required this.caps,
    required this.cache,
    this.longEdge = 1600,
    this.shadow = true,
    this.showMargins = false,
  });

  final DocPage page;
  final PageEdit edit;
  final PrintSettings settings;
  final PrinterCaps? caps;
  final PreviewCache cache;
  final int longEdge;
  final bool shadow;
  final bool showMargins;

  @override
  State<PaperView> createState() => _PaperViewState();
}

class _PaperViewState extends State<PaperView> {
  ui.Image? _image;
  bool _failed = false;
  DocPage? _loaded;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PaperView old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page || old.longEdge != widget.longEdge) _load();
  }

  Future<void> _load() async {
    final page = widget.page;
    _failed = false;
    if (_loaded != page) {
      _image?.dispose();
      _image = null;
    }
    try {
      final image = await widget.cache.of(page, widget.longEdge);
      if (!mounted || page != widget.page) return;
      setState(() {
        _image?.dispose();
        _image = image.clone(); // The cache may drop its own copy at any time.
        _loaded = page;
      });
    } catch (_) {
      if (mounted && page == widget.page) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final caps = widget.caps;
    final layout = widget.page.layout(widget.settings.paper, widget.settings.marginsFor(caps), widget.edit);
    final grey = widget.settings.grey || (caps != null && !caps.color);
    return AspectRatio(
      aspectRatio: layout.paper.aspectRatio,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: widget.shadow
              ? const [
                  BoxShadow(color: Color(0x1f000000), blurRadius: 3, offset: Offset(0, 1)),
                  BoxShadow(color: Color(0x26000000), blurRadius: 24, offset: Offset(0, 10)),
                ]
              : null,
        ),
        child: _failed
            ? const Center(child: Icon(Icons.broken_image_outlined, color: Colors.black38))
            : RepaintBoundary(
                child: CustomPaint(
                  painter: _PagePainter(_image, layout, widget.edit.colorMatrix(grey: grey), widget.showMargins),
                ),
              ),
      ),
    );
  }
}

class _PagePainter extends CustomPainter {
  _PagePainter(this.image, this.layout, this.matrix, this.showMargins);
  final ui.Image? image;
  final PageLayout layout;
  final List<double> matrix;
  final bool showMargins;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / layout.paper.width;
    Rect scale(Rect r) => Rect.fromLTRB(r.left * k, r.top * k, r.right * k, r.bottom * k);
    final printable = scale(layout.printable);
    if (image case final image?) {
      final box = scale(layout.content);
      canvas
        ..save()
        ..clipRect(printable)
        ..translate(box.center.dx, box.center.dy)
        ..rotate(layout.turns * math.pi / 2);
      final odd = layout.turns.isOdd;
      canvas
        ..drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          Rect.fromCenter(
            center: Offset.zero,
            width: odd ? box.height : box.width,
            height: odd ? box.width : box.height,
          ),
          Paint()
            ..filterQuality = FilterQuality.medium
            ..colorFilter = ColorFilter.matrix(matrix),
        )
        ..restore();
    }
    if (showMargins && layout.printable.left > 0) {
      canvas.drawRect(
        printable,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x5500aeef),
      );
    }
  }

  @override
  bool shouldRepaint(_PagePainter old) =>
      old.image != image ||
      old.showMargins != showMargins ||
      old.layout.content != layout.content ||
      old.layout.printable != layout.printable ||
      old.layout.turns != layout.turns ||
      !_same(old.matrix, matrix);

  static bool _same(List<double> a, List<double> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The app's picture: a printer slot with a sheet in it. The sheet hangs down, or rises out of
/// the slot top first when [rising].
class PrinterSlot extends StatelessWidget {
  const PrinterSlot({
    super.key,
    required this.out,
    required this.child,
    required this.sheetWidth,
    this.rising = false,
    this.behind,
    this.light,
  });

  /// How much of the sheet is out, 0 to 1.
  final double out;
  final Widget child;
  final double sheetWidth;
  final bool rising;

  /// What lies where the sheet will end up: an empty space, or the sheet before it.
  final Widget? behind;

  /// Drawn in the mouth of the slot.
  final Widget? light;

  @override
  Widget build(BuildContext context) {
    final at = rising ? Alignment.bottomCenter : Alignment.topCenter;
    final hidden = 1 - out.clamp(0.0, 1.0);
    Widget place(Widget sheet) => Positioned.fill(
      top: rising ? 0 : 11,
      bottom: rising ? 11 : 0,
      child: ClipRect(
        child: OverflowBox(
          alignment: at,
          minWidth: 0,
          maxHeight: double.infinity,
          child: SizedBox(width: sheetWidth, child: sheet),
        ),
      ),
    );
    return Stack(
      alignment: at,
      children: [
        if (behind case final behind?) place(behind),
        // The sheet slides from behind the slot; it never stretches.
        place(FractionalTranslation(translation: Offset(0, rising ? hidden : -hidden), child: child)),
        Container(
          height: 22,
          width: sheetWidth + 44,
          decoration: BoxDecoration(color: const Color(0xff101418), borderRadius: BorderRadius.circular(11)),
          alignment: Alignment.center,
          child: SizedBox(
            height: 4,
            width: sheetWidth + 12,
            child: ColoredBox(color: Colors.black, child: light),
          ),
        ),
      ],
    );
  }
}
