import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:printing/printing.dart';

import '../data/page_range.dart';
import '../engine/document.dart';
import '../engine/job.dart';
import '../engine/layout.dart';
import '../engine/media.dart';
import '../engine/printer.dart';
import 'app.dart';
import 'edit.dart';
import 'paper.dart';
import 'printers.dart';
import 'printing.dart';

/// Opens files and shows them on paper.
Future<void> openForPrinting(
  BuildContext context,
  List<SourceFile> files, {
  List<(int, PageEdit)>? pages,
  PrintSettings? settings,
}) async {
  final navigator = Navigator.of(context);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator(color: Colors.white)),
      ),
    ),
  );
  PrintDocument? doc;
  String? problem;
  var tries = 0;
  try {
    doc = await PrintDocument.open(
      files,
      password: () async => navigator.mounted ? askPassword(navigator.context, again: tries++ > 0) : null,
    );
  } catch (e) {
    problem = e is UnreadableFile ? e.message : 'This file could not be opened.';
  }
  if (!navigator.mounted) return doc?.close();
  navigator.pop();
  if (doc == null) {
    say(navigator.context, problem!);
    return;
  }
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => PreviewScreen(doc: doc!, pages: pages, settings: settings),
    ),
  );
}

Future<String?> askPassword(BuildContext context, {required bool again}) {
  final text = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('This PDF is locked'),
      content: TextField(
        controller: text,
        autofocus: true,
        obscureText: true,
        onSubmitted: (v) => Navigator.pop(context, v),
        decoration: InputDecoration(labelText: 'Password', errorText: again ? 'That password did not work.' : null),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, text.text), child: const Text('Open')),
      ],
    ),
  );
}

class PreviewScreen extends StatefulWidget {
  const PreviewScreen({super.key, required this.doc, this.pages, this.settings});
  final PrintDocument doc;
  final List<(int, PageEdit)>? pages;
  final PrintSettings? settings;

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  final _cache = PreviewCache();
  final _pager = PageController(viewportFraction: 0.86);
  late final Set<int> _chosen;
  late final List<PageEdit> _edits;
  PrintSettings? _wanted;
  int _current = 0;

  PrintDocument get doc => widget.doc;
  int get count => doc.pages.length;

  @override
  void initState() {
    super.initState();
    _edits = List.filled(count, const PageEdit(), growable: false);
    final given = widget.pages?.where((p) => p.$1 < count).toList();
    if (given != null && given.isNotEmpty) {
      _chosen = {for (final (i, _) in given) i};
      for (final (i, e) in given) {
        _edits[i] = e;
      }
    } else {
      _chosen = {for (var i = 0; i < count; i++) i};
    }
    _wanted = widget.settings;
  }

  @override
  void dispose() {
    _pager.dispose();
    _cache.close();
    unawaited(doc.close());
    super.dispose();
  }

  /// The settings, kept within what the chosen printer can do.
  PrintSettings _settings(PrinterCaps? caps) {
    final s = _wanted ??= AppScope.read(context).store.settings;
    if (caps == null) return s;
    final paper =
        caps.papers.where((p) => p.keyword == s.paper.keyword).firstOrNull ??
        caps.papers.where((p) => p.label == s.paper.label).firstOrNull ??
        caps.defaultPaper;
    return s.copyWith(
      paper: paper,
      borderless: s.borderless && caps.borderless,
      duplex: s.duplex && caps.duplex,
      quality: caps.qualities.contains(s.quality)
          ? s.quality
          : (caps.qualities.contains(PrintQuality.normal) ? PrintQuality.normal : caps.qualities.first),
      mediaType: () => caps.mediaTypes.any((m) => m.keyword == s.mediaType) ? s.mediaType : null,
    );
  }

  void _set(PrintSettings s) => setState(() => _wanted = s);

  void _toggle(int i) {
    HapticFeedback.selectionClick();
    setState(() => _chosen.contains(i) ? _chosen.remove(i) : _chosen.add(i));
  }

  Future<void> _adjust(PrintSettings settings, PrinterCaps? caps) async {
    final result = await Navigator.of(context).push<EditResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => EditScreen(
          page: doc.pages[_current],
          edit: _edits[_current],
          settings: settings,
          caps: caps,
          cache: _cache,
          pageCount: count,
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.everyPage) {
        for (var i = 0; i < count; i++) {
          _edits[i] = result.edit;
        }
      } else {
        _edits[_current] = result.edit;
      }
    });
  }

  List<(int, PageEdit)> get _order => [for (final i in _chosen.toList()..sort()) (i, _edits[i])];

  Future<void> _print(PrintSettings settings) async {
    final scope = AppScope.read(context);
    final printer = scope.store.printer;
    if (printer == null) return showPrinters(context);
    final caps = scope.printerStatus.caps;
    if (caps == null) {
      unawaited(scope.printerStatus.refresh());
      say(context, 'The printer is not answering yet. Check that it is on.');
      return;
    }
    if (caps.delivery == null) return _system(settings);
    unawaited(scope.store.rememberSettings(settings));
    final again = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            PrintingScreen(doc: doc, pages: _order, settings: settings, printer: printer, caps: caps, cache: _cache),
      ),
    );
    if (again == false && mounted) Navigator.of(context).pop();
  }

  /// Hands the finished pages to Android's or iOS's own print dialog, for printers that only
  /// work through their maker's plug-in.
  Future<void> _system(PrintSettings settings) async {
    final temp = AppScope.read(context).temp;
    say(context, 'Preparing the pages.');
    final dir = await temp.createTemp('system');
    try {
      final files = await renderJob(
        pages: [for (final (i, e) in _order) (page: doc.pages[i], edit: e)],
        settings: settings,
        caps: PrinterCaps.anyPdf,
        delivery: Delivery.pdf,
        dir: dir,
      );
      final bytes = await files.single.readAsBytes();
      final paper = settings.paper;
      await Printing.layoutPdf(
        name: doc.title,
        format: PdfPageFormat(paper.width * 72 / 2540, paper.height * 72 / 2540),
        dynamicLayout: false,
        onLayout: (_) => bytes,
      );
    } catch (_) {
      if (mounted) say(context, 'The phone\'s print dialog could not be opened.');
    } finally {
      await dir.delete(recursive: true).catchError((_) => dir);
    }
  }

  Future<void> _choosePages() async {
    final result = await showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PagesSheet(count: count, chosen: _chosen),
    );
    if (result == null || !mounted) return;
    setState(() {
      _chosen
        ..clear()
        ..addAll(result);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final caps = scope.printerStatus.caps;
    final settings = _settings(caps);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canColor = caps?.color ?? true;
    final sheets = _chosen.length * settings.copies;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerHigh,
      appBar: AppBar(
        backgroundColor: scheme.surfaceContainerHigh,
        title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<void>(
            tooltip: 'More',
            itemBuilder: (_) => [
              PopupMenuItem(onTap: () => _system(settings), child: const Text('Use the phone\'s print dialog')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pager,
              itemCount: count,
              onPageChanged: (i) => setState(() => _current = i),
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 18),
                child: Center(
                  child: Semantics(
                    label: 'Page ${i + 1}, ${_chosen.contains(i) ? 'will print' : 'left out'}',
                    child: Stack(
                      children: [
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 160),
                          opacity: _chosen.contains(i) ? 1 : 0.35,
                          child: GestureDetector(
                            onTap: () => _adjust(settings, caps),
                            child: PaperView(
                              page: doc.pages[i],
                              edit: _edits[i],
                              settings: settings,
                              caps: caps,
                              cache: _cache,
                            ),
                          ),
                        ),
                        if (count > 1)
                          Positioned(
                            right: 4,
                            top: 4,
                            child: IconButton(
                              tooltip: _chosen.contains(i) ? 'Leave out page ${i + 1}' : 'Print page ${i + 1}',
                              onPressed: () => _toggle(i),
                              iconSize: 30,
                              icon: _PageCheck(on: _chosen.contains(i)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (count > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Page ${_current + 1} of $count',
                    style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                  ),
                  TextButton(
                    key: const Key('pages'),
                    onPressed: _choosePages,
                    child: Text(
                      _chosen.length == count
                          ? 'Printing all'
                          : _chosen.isEmpty
                          ? 'None chosen'
                          : 'Printing ${formatPageRange(_chosen)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          Material(
            color: scheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: 6,
                      spacing: 12,
                      children: [
                        _Stepper(
                          value: settings.copies,
                          onChanged: (v) => _set(settings.copyWith(copies: v)),
                        ),
                        if (canColor)
                          _ColorSwitch(
                            grey: settings.grey,
                            onChanged: (v) => _set(settings.copyWith(grey: v)),
                          )
                        else
                          Text(
                            'Black and white printer',
                            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('paper'),
                            onPressed: () => _paperSheet(settings, caps),
                            icon: const Icon(Icons.insert_drive_file_outlined, size: 20),
                            label: Text(settings.paper.label, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('adjust'),
                            onPressed: () => _adjust(settings, caps),
                            icon: const Icon(Icons.tune, size: 20),
                            label: const Text('Adjust'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const Key('print'),
                        onPressed: _chosen.isEmpty ? null : () => _print(settings),
                        child: Text(
                          scope.store.printer == null
                              ? 'Choose a printer'
                              : caps != null && caps.delivery == null
                              ? 'Print with the phone\'s dialog'
                              : sheets == 1
                              ? 'Print'
                              : 'Print $sheets pages',
                        ),
                      ),
                    ),
                    if (scope.store.printer != null)
                      TextButton(
                        onPressed: () => showPrinters(context),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 40),
                          foregroundColor: scope.printerStatus.reach == Reach.away
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                        child: Text(
                          switch (scope.printerStatus.reach) {
                            Reach.away => '${scope.store.printer!.shortName} is not answering',
                            _ when caps?.problem != null => '${scope.store.printer!.shortName}: ${caps!.problem}',
                            _ => 'on ${scope.store.printer!.shortName}',
                          },
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _paperSheet(PrintSettings start, PrinterCaps? caps) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => StatefulBuilder(
      builder: (context, refresh) {
        final s = _settings(caps);
        void set(PrintSettings v) {
          _set(v);
          refresh(() {});
        }

        final papers = caps?.papers ?? Paper.known;
        final theme = Theme.of(context);
        Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
          child: Text(text, style: theme.textTheme.titleMedium),
        );
        Widget choices<T>(Iterable<T> all, T? now, String Function(T) name, void Function(T) pick) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final v in all)
                ChoiceChip(label: Text(name(v)), selected: v == now, showCheckmark: false, onSelected: (_) => pick(v)),
            ],
          ),
        );
        return SingleChildScrollView(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              heading('Paper size'),
              choices(
                papers,
                papers.where((p) => p.keyword == s.paper.keyword).firstOrNull,
                (p) => p.label,
                (p) => set(s.copyWith(paper: p)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
                child: Text(s.paper.size, style: TextStyle(fontSize: 14, color: theme.colorScheme.onSurfaceVariant)),
              ),
              if (caps != null && caps.mediaTypes.length > 1) ...[
                heading('Paper type'),
                choices<String?>(
                  [
                    null,
                    for (final m in caps.mediaTypes)
                      if (m.keyword != 'auto') m.keyword,
                  ],
                  s.mediaType,
                  (k) => k == null ? 'Printer decides' : MediaType(k).label,
                  (k) => set(s.copyWith(mediaType: () => k)),
                ),
              ],
              if (caps != null && caps.qualities.length > 1) ...[
                heading('Quality'),
                choices(caps.qualities, s.quality, (q) => q.label, (q) => set(s.copyWith(quality: q))),
              ],
              if (caps?.borderless ?? false)
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: const Text('Borderless'),
                  subtitle: const Text('Print to the edge of the paper'),
                  value: s.borderless,
                  onChanged: (v) => set(s.copyWith(borderless: v)),
                ),
              if (caps?.duplex ?? false)
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: const Text('Both sides'),
                  value: s.duplex,
                  onChanged: (v) => set(s.copyWith(duplex: v)),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _PageCheck extends StatelessWidget {
  const _PageCheck({required this.on});
  final bool on;
  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: on ? const Color(0xff101418) : Colors.white,
      border: Border.all(color: on ? Colors.white : const Color(0xff77828a), width: 2),
    ),
    child: on ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.filledTonal(
        key: const Key('fewer'),
        tooltip: 'Fewer copies',
        onPressed: value > 1 ? () => onChanged(value - 1) : null,
        icon: const Icon(Icons.remove),
      ),
      SizedBox(
        width: 84,
        child: Text(
          value == 1 ? '1 copy' : '$value copies',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      IconButton.filledTonal(
        key: const Key('more'),
        tooltip: 'More copies',
        onPressed: value < 99 ? () => onChanged(value + 1) : null,
        icon: const Icon(Icons.add),
      ),
    ],
  );
}

class _ColorSwitch extends StatelessWidget {
  const _ColorSwitch({required this.grey, required this.onChanged});
  final bool grey;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<bool>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(value: false, label: Text('Colour')),
      ButtonSegment(value: true, label: Text('Grey')),
    ],
    selected: {grey},
    onSelectionChanged: (s) => onChanged(s.first),
  );
}

class _PagesSheet extends StatefulWidget {
  const _PagesSheet({required this.count, required this.chosen});
  final int count;
  final Set<int> chosen;
  @override
  State<_PagesSheet> createState() => _PagesSheetState();
}

class _PagesSheetState extends State<_PagesSheet> {
  late final _text = TextEditingController(text: formatPageRange(widget.chosen));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _use(Iterable<int> pages) => setState(() => _text.text = formatPageRange(pages.toSet()));

  @override
  Widget build(BuildContext context) {
    final all = List.generate(widget.count, (i) => i);
    final pages = parsePageRange(_text.text, widget.count);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        math.max(MediaQuery.viewInsetsOf(context).bottom, MediaQuery.paddingOf(context).bottom) + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Pages to print', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(label: const Text('All'), onPressed: () => _use(all)),
              ActionChip(label: const Text('Odd'), onPressed: () => _use(all.where((i) => i.isEven))),
              ActionChip(label: const Text('Even'), onPressed: () => _use(all.where((i) => i.isOdd))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('range'),
            controller: _text,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: 'Pages',
              helperText: 'For example 1-3, 5',
              errorText: _text.text.isNotEmpty && pages == null ? 'Use page numbers from 1 to ${widget.count}.' : null,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('use-pages'),
            onPressed: pages == null ? null : () => Navigator.pop(context, pages),
            child: Text(pages == null || pages.length == 1 ? 'Use 1 page' : 'Use ${pages.length} pages'),
          ),
        ],
      ),
    );
  }
}
