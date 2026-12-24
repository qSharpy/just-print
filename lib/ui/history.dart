import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../engine/document.dart';
import '../engine/job.dart';
import 'app.dart';
import 'paper.dart';
import 'preview.dart';

String describeTime(DateTime t, {DateTime? now}) {
  now ??= DateTime.now();
  final clock = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return switch (days) {
    0 => 'Today $clock',
    1 => 'Yesterday $clock',
    _ => '${t.day} ${months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'} $clock',
  };
}

String describePrint(HistoryEntry e) {
  final n = e.pages.length, c = e.settings.copies;
  return [describeTime(e.time), n == 1 ? '1 page' : '$n pages', if (c > 1) '$c copies'].join(', ');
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
    if (missing.isNotEmpty) return say(context, '"${missing.first}" is no longer on this phone.');
    await openForPrinting(context, entry.files, pages: entry.pages, settings: entry.settings);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bad = entry.outcome == JobOutcome.failed || entry.outcome == JobOutcome.cancelled;
    return Dismissible(
      key: ValueKey(entry.id),
      direction: DismissDirection.endToStart,
      background: Container(
        color: theme.colorScheme.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.delete_outline, color: theme.colorScheme.onError),
      ),
      onDismissed: (_) => AppScope.read(context).store.removePrint(entry),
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
              ? '${describeTime(entry.time)}, ${entry.outcome == JobOutcome.failed ? 'did not print' : 'cancelled'}'
              : describePrint(entry),
          style: TextStyle(fontSize: 14, color: bad ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant),
        ),
        trailing: IconButton(
          tooltip: 'Print ${entry.title} again',
          icon: const Icon(Icons.replay),
          onPressed: () => _again(context),
        ),
        onTap: () => _again(context),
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
        title: const Text('Clear all prints?'),
        content: const Text('This removes the list and the copies kept on this phone. The original files stay.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear')),
        ],
      ),
    );
    if (yes == true && context.mounted) await AppScope.read(context).store.clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final history = AppScope.of(context).store.history;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Your prints'),
        actions: [if (history.isNotEmpty) TextButton(onPressed: () => _clear(context), child: const Text('Clear all'))],
      ),
      body: history.isEmpty
          ? Center(
              child: Text(
                'Nothing printed yet.',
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
