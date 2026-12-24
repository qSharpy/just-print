import 'dart:async';
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../engine/document.dart';
import '../engine/job.dart';
import '../l10n/l10n.dart';
import 'app.dart';
import 'paper.dart';
import 'preview.dart';

String describeTime(AppLocalizations l, DateTime t, {DateTime? now}) {
  now ??= DateTime.now();
  final clock = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  return switch (days) {
    0 => l.today(clock),
    1 => l.yesterday(clock),
    _ => '${t.year == now.year ? l.dayMonth(t) : l.dayMonthYear(t)} $clock',
  };
}

String describePrint(AppLocalizations l, HistoryEntry e) {
  final n = e.pages.length, c = e.settings.copies;
  return [describeTime(l, e.time), l.pageCount(n), if (c > 1) l.copyCount(c)].join(', ');
}

class HistoryTile extends StatelessWidget {
  const HistoryTile({super.key, required this.entry});
  final HistoryEntry entry;

  Future<void> _again(BuildContext context) async {
    final missing = [
      for (final f in entry.files)
        if (!await File(f.path).exists()) f.name,
    ];
    if (!context.mounted) return;
    if (missing.isNotEmpty) return say(context, context.l.noLongerOnPhone(missing.first));
    await openForPrinting(context, entry.files, pages: entry.pages, settings: entry.settings);
  }

  /// Takes the print off the list. Its files go only once the chance to undo has passed.
  void _remove(BuildContext context) {
    final store = AppScope.read(context).store;
    unawaited(store.removePrint(entry));
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final bar = messenger.showSnackBar(
      SnackBar(
        content: Text(context.l.printRemoved(entry.title), maxLines: 2, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 6),
        persist: MediaQuery.accessibleNavigationOf(context), // A screen reader needs longer to get to the button.
        action: SnackBarAction(label: context.l.undo, onPressed: () => unawaited(store.restorePrint(entry))),
      ),
    );
    unawaited(bar.closed.then((_) => store.forgetPrint(entry)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bad = entry.outcome == JobOutcome.failed || entry.outcome == JobOutcome.cancelled;
    // Swiping is out of reach with a screen reader, which offers this in its list of actions.
    return Semantics(
      customSemanticsActions: {CustomSemanticsAction(label: context.l.removePrint): () => _remove(context)},
      child: Dismissible(
        key: ValueKey(entry.id),
        direction: DismissDirection.endToStart,
        background: Container(
          color: theme.colorScheme.error,
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 24),
          child: Icon(Icons.delete_outline, color: theme.colorScheme.onError),
        ),
        onDismissed: (_) => _remove(context),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
          leading: Container(
            width: 52,
            height: 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(10),
            ),
            padding: const EdgeInsets.all(6),
            child: HistoryPaper(entry: entry, longEdge: 160),
          ),
          title: Text(
            entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            bad
                ? '${describeTime(context.l, entry.time)}, ${entry.outcome == JobOutcome.failed ? context.l.didNotPrintShort : context.l.cancelledShort}'
                : describePrint(context.l, entry),
            style: TextStyle(fontSize: 14, color: bad ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant),
          ),
          trailing: IconButton(
            tooltip: context.l.printAgain(entry.title),
            icon: const Icon(Icons.replay),
            onPressed: () => _again(context),
          ),
          onTap: () => _again(context),
        ),
      ),
    );
  }
}

/// The first page of an old print. Opens the kept file only while it is on screen.
class HistoryPaper extends StatefulWidget {
  const HistoryPaper({super.key, required this.entry, required this.longEdge});
  final HistoryEntry entry;
  final int longEdge;
  @override
  State<HistoryPaper> createState() => _HistoryPaperState();
}

class _HistoryPaperState extends State<HistoryPaper> {
  final _cache = PreviewCache();
  PrintDocument? _doc;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final doc = await PrintDocument.open(widget.entry.files);
      if (!mounted) return await doc.close();
      setState(() => _doc = doc);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _cache.close();
    unawaited(_doc?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final (index, edit) = widget.entry.pages.first;
    if (doc == null || index >= doc.pages.length) {
      return AspectRatio(
        aspectRatio: 210 / 297,
        child: ColoredBox(
          color: Colors.white,
          child: _failed ? const Icon(Icons.description_outlined, color: Colors.black26) : null,
        ),
      );
    }
    return PaperView(
      page: doc.pages[index],
      edit: edit,
      settings: widget.entry.settings,
      caps: null,
      cache: _cache,
      longEdge: widget.longEdge,
      shadow: false,
    );
  }
}

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  Future<void> _clear(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l.clearQuestion),
        content: Text(context.l.clearDetail),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.l.keep)),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(context.l.clear)),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar(); // Nothing is left to undo.
    await AppScope.read(context).store.clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final history = AppScope.of(context).store.history;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l.yourPrints),
        actions: [
          if (history.isNotEmpty) TextButton(onPressed: () => _clear(context), child: Text(context.l.clearAll)),
        ],
      ),
      body: history.isEmpty
          ? Center(
              child: Text(
                context.l.nothingPrinted,
                style: TextStyle(fontSize: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            )
          : ListView.builder(
              itemCount: history.length,
              itemBuilder: (_, i) => HistoryTile(entry: history[i]),
            ),
    );
  }
}
