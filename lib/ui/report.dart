import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/report.dart';
import '../data/store.dart';
import '../engine/ipp.dart';
import '../engine/job.dart';
import '../engine/printer.dart';
import '../l10n/l10n.dart';
import 'app.dart';

/// Opens the report about [printer]. [last] is the latest print on it, and [error] what went wrong.
Future<void> showReport(BuildContext context, PrinterRef printer, {HistoryEntry? last, String? error}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportScreen(printer: printer, last: last, error: error),
      ),
    );

/// Shows the whole report before anything leaves the phone. GitHub then shows it once more, and only
/// posts it when the person says so there.
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.printer, this.last, this.error});
  final PrinterRef printer;
  final HistoryEntry? last;
  final String? error;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  bool _asking = true;
  IppAttributes? _attributes;
  String? _silence;
  late Verdict? _verdict = widget.last?.outcome == JobOutcome.failed ? Verdict.nothing : null;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  Future<void> _ask() async {
    try {
      _attributes = (await fetchAttributes(widget.printer.uri).timeout(const Duration(seconds: 15))).$1;
    } catch (e) {
      _silence = '$e';
    }
    if (mounted) setState(() => _asking = false);
  }

  Report _write(Verdict verdict) => writeReport(
    model: widget.printer.model.isEmpty ? widget.printer.shortName : widget.printer.model,
    verdict: verdict,
    version: AppScope.of(context).version,
    system: Platform.isIOS ? 'iPhone' : 'Android',
    attributes: _attributes,
    last: widget.last,
    error: widget.error ?? _silence,
  );

  Future<void> _open(Report report) async {
    try {
      await const MethodChannel('just_print/web').invokeMethod<void>('open', '${report.link}');
    } catch (_) {
      if (mounted) say(context, context.l.reportNotOpened);
    }
  }

  Future<void> _copy(Report report) async {
    await Clipboard.setData(ClipboardData(text: '${report.title}\n\n${report.body}'));
    if (mounted) say(context, context.l.reportCopied);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = TextStyle(fontSize: 15, height: 1.4, color: scheme.onSurfaceVariant);
    final verdict = _verdict;
    final report = _asking ? null : _write(verdict ?? Verdict.untried);
    return Scaffold(
      appBar: AppBar(title: Text(l.printerReport)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                children: [
                  Text(l.reportIntro, style: muted),
                  const SizedBox(height: 22),
                  Text(l.reportQuestion(widget.printer.shortName), style: theme.textTheme.titleMedium),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final v in Verdict.values)
                        ChoiceChip(
                          key: Key('verdict-${v.name}'),
                          label: Text(switch (v) {
                            Verdict.good => l.verdictGood,
                            Verdict.bad => l.verdictBad,
                            Verdict.nothing => l.verdictNothing,
                            Verdict.untried => l.verdictUntried,
                          }),
                          selected: verdict == v,
                          selectedColor: scheme.secondaryContainer,
                          onSelected: (_) => setState(() => _verdict = v),
                        ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Text(l.reportContents, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(l.reportPrivacy, style: muted),
                  const SizedBox(height: 12),
                  if (report == null)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: SelectableText(
                        // What GitHub makes of the marks is not worth showing them here.
                        '${report.title}\n\n${report.body.replaceAll(RegExp(r'\*\*|```\n?'), '').trim()}',
                        key: const Key('report'),
                        style: const TextStyle(fontSize: 13, height: 1.45),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                    key: const Key('report-open'),
                    onPressed: report == null || verdict == null ? null : () => _open(report),
                    child: FittedBox(child: Text(l.openOnGithub)),
                  ),
                  TextButton(
                    key: const Key('report-copy'),
                    onPressed: report == null || verdict == null ? null : () => _copy(report),
                    child: Text(l.copyReport),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
