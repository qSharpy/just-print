import 'package:material_ui/material_ui.dart';

import '../engine/document.dart';
import '../engine/job.dart';
import '../engine/layout.dart';
import '../engine/printer.dart';
import '../l10n/l10n.dart';
import 'paper.dart';
import 'theme.dart';

typedef EditResult = ({PageEdit edit, bool everyPage});

/// Moves, sizes, turns and recolours one page. Dragging and pinching work on the paper itself.
class EditScreen extends StatefulWidget {
  const EditScreen({
    super.key,
    required this.page,
    required this.edit,
    required this.settings,
    required this.caps,
    required this.cache,
    required this.pageCount,
  });

  final DocPage page;
  final PageEdit edit;
  final PrintSettings settings;
  final PrinterCaps? caps;
  final PreviewCache cache;
  final int pageCount;

  @override
  State<EditScreen> createState() => _EditScreenState();
}

class _EditScreenState extends State<EditScreen> with SingleTickerProviderStateMixin {
  late PageEdit _edit = widget.edit;
  late final _tabs = TabController(length: 3, vsync: this);
  bool _everyPage = false;
  late PageEdit _before;
  Offset _from = Offset.zero;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _set(PageEdit e) => setState(() => _edit = e);

  void _start(ScaleStartDetails d) {
    _before = _edit;
    _from = d.focalPoint;
  }

  void _update(ScaleUpdateDetails d, Size paper) {
    final move = d.focalPoint - _from;
    var x = _before.offset.dx + move.dx / paper.width;
    var y = _before.offset.dy + move.dy / paper.height;
    // Settle on the centre when close to it.
    if (x.abs() < 0.012) x = 0;
    if (y.abs() < 0.012) y = 0;
    _set(
      _edit.copyWith(
        zoom: (_before.zoom * d.scale).clamp(0.1, 8.0),
        // The picture can hang off the paper, but never disappear from it.
        offset: Offset(x.clamp(-0.9, 0.9), y.clamp(-0.9, 0.9)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerHigh,
      appBar: AppBar(
        backgroundColor: scheme.surfaceContainerHigh,
        leading: IconButton(
          tooltip: context.l.discardChanges,
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: ShrinkLabel(context.l.adjust),
        actions: [
          TextButton(onPressed: _edit.isPlain ? null : () => _set(const PageEdit()), child: Text(context.l.reset)),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton(
              key: const Key('done'),
              onPressed: () => Navigator.pop<EditResult>(context, (edit: _edit, everyPage: _everyPage)),
              child: Text(context.l.done),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Center(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final layout = widget.page.layout(
                      widget.settings.paper,
                      widget.settings.marginsFor(widget.caps),
                      _edit,
                    );
                    final paper = applyBoxFit(BoxFit.contain, layout.paper, box.biggest).destination;
                    return GestureDetector(
                      key: const Key('canvas'),
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: _start,
                      onScaleUpdate: (d) => _update(d, paper),
                      child: PaperView(
                        page: widget.page,
                        edit: _edit,
                        settings: widget.settings,
                        caps: widget.caps,
                        cache: widget.cache,
                        showMargins: true,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          Material(
            color: scheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TabBar(
                    controller: _tabs,
                    onTap: (_) => setState(() {}),
                    dividerColor: Colors.transparent,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                    labelColor: scheme.onSurface,
                    unselectedLabelColor: scheme.onSurfaceVariant,
                    indicatorColor: scheme.secondary,
                    labelStyle: const TextStyle(
                      fontFamily: 'InstrumentSans',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                    tabs: [
                      Tab(child: ShrinkLabel(context.l.place)),
                      Tab(child: ShrinkLabel(context.l.look)),
                      Tab(child: ShrinkLabel(context.l.light)),
                    ],
                  ),
                  SizedBox(
                    height: 176,
                    child: TabBarView(
                      controller: _tabs,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [_place(), _look(), _light()],
                    ),
                  ),
                  if (widget.pageCount > 1)
                    CheckboxListTile(
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                      title: Text(context.l.useOnAllPages(widget.pageCount), style: const TextStyle(fontSize: 15)),
                      value: _everyPage,
                      onChanged: (v) => setState(() => _everyPage = v!),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _place() {
    final landscape = widget.page
        .layout(widget.settings.paper, widget.settings.marginsFor(widget.caps), _edit)
        .landscape;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<FitMode>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: FitMode.fit, label: ShrinkLabel(context.l.fit)),
                ButtonSegment(value: FitMode.fill, label: ShrinkLabel(context.l.fill)),
                ButtonSegment(value: FitMode.actual, label: ShrinkLabel(context.l.realSize)),
              ],
              selected: {_edit.mode},
              onSelectionChanged: (s) => _set(_edit.copyWith(mode: s.first, zoom: 1, offset: Offset.zero)),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('rotate'),
                  onPressed: () => _set(
                    _edit.copyWith(
                      turns: (_edit.turns + 1) % 4,
                      offset: Offset.zero,
                      // Keep the sheet as it is, so that the turn is visible.
                      landscape: () => landscape,
                    ),
                  ),
                  icon: const Icon(Icons.rotate_90_degrees_cw_outlined, size: 20),
                  label: ShrinkLabel(context.l.turn),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('orientation'),
                  onPressed: () => _set(_edit.copyWith(landscape: () => !landscape, offset: Offset.zero)),
                  icon: Icon(landscape ? Icons.crop_portrait : Icons.crop_landscape, size: 20),
                  label: ShrinkLabel(landscape ? context.l.upright : context.l.sideways),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _name(Tone tone) => switch (tone) {
    Tone.color => context.l.toneOriginal,
    Tone.grey => context.l.grey,
    Tone.ink => context.l.toneCleanText,
    Tone.warm => context.l.toneWarm,
    Tone.cool => context.l.toneCool,
  };

  Widget _look() {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      children: [
        for (final tone in Tone.values)
          Semantics(
            button: true,
            selected: _edit.tone == tone,
            child: GestureDetector(
              key: Key('tone-${tone.name}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _set(_edit.copyWith(tone: tone)),
              child: Container(
                width: 92,
                margin: const EdgeInsets.only(right: 10),
                child: Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              width: 2.5,
                              color: _edit.tone == tone ? scheme.secondary : Colors.transparent,
                            ),
                          ),
                          child: PaperView(
                            page: widget.page,
                            edit: _edit.copyWith(tone: tone),
                            settings: widget.settings,
                            caps: widget.caps,
                            cache: widget.cache,
                            longEdge: 320,
                            shadow: false,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _name(tone),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: _edit.tone == tone ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _light() {
    Widget slider(String name, double value, PageEdit Function(double) change) => Row(
      children: [
        SizedBox(
          width: 92,
          child: Align(alignment: Alignment.centerLeft, child: ShrinkLabel(name, size: 15)),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: -1,
            semanticFormatterCallback: (v) => '$name ${(v * 100).round()}',
            onChanged: (v) => _set(change(v.abs() < 0.04 ? 0 : v)),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            '${(value * 100).round()}',
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 14, fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: Column(
        children: [
          slider(context.l.brightness, _edit.brightness, (v) => _edit.copyWith(brightness: v)),
          slider(context.l.contrast, _edit.contrast, (v) => _edit.copyWith(contrast: v)),
          slider(context.l.saturation, _edit.saturation, (v) => _edit.copyWith(saturation: v)),
        ],
      ),
    );
  }
}
