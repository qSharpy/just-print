import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../engine/document.dart';
import '../engine/job.dart';
import '../engine/layout.dart';
import '../engine/printer.dart';
import 'app.dart';
import 'paper.dart';
import 'theme.dart';

/// The print itself. The sheet comes out of the slot as the job advances. Closes with true to go
/// back to the pages and false when finished.
class PrintingScreen extends StatefulWidget {
  const PrintingScreen({
    super.key,
    required this.doc,
    required this.pages,
    required this.settings,
    required this.printer,
    required this.caps,
    required this.cache,
  });

  final PrintDocument doc;
  final List<(int, PageEdit)> pages;
  final PrintSettings settings;
  final PrinterRef printer;
  final PrinterCaps caps;
  final PreviewCache cache;

  @override
  State<PrintingScreen> createState() => _PrintingScreenState();
}

class _PrintingScreenState extends State<PrintingScreen> {
  PrintJob? _job;
  JobProgress _progress = const JobProgress(JobStage.preparing, 0);
  JobResult? _result;
  bool _cancelling = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_job == null) unawaited(_run());
  }

  Future<void> _run() async {
    final scope = AppScope.read(context);
    final job = _job = PrintJob(
      printer: widget.printer,
      caps: widget.caps,
      pages: [for (final (i, e) in widget.pages) (page: widget.doc.pages[i], edit: e)],
      settings: widget.settings,
      title: widget.doc.title,
      tempDir: scope.temp,
      onProgress: (p) => mounted ? setState(() => _progress = p) : null,
    );
    final result = await job.run();
    final now = DateTime.now();
    unawaited(
      scope.store.addPrint(
        HistoryEntry(
          id: '${now.microsecondsSinceEpoch}',
          time: now,
          title: widget.doc.title,
          printer: widget.printer.shortName,
          files: widget.doc.files,
          pages: widget.pages,
          settings: widget.settings,
          outcome: result.outcome,
          message: result.message,
        ),
      ),
    );
    unawaited(scope.printerStatus.refresh());
    if (!mounted) return;
    setState(() => _result = result);
    unawaited(result.outcome == JobOutcome.failed ? HapticFeedback.heavyImpact() : HapticFeedback.mediumImpact());
  }

  double get _out => switch ((_result?.outcome, _progress.stage)) {
    (JobOutcome.completed || JobOutcome.accepted, _) => 1,
    (JobOutcome.failed || JobOutcome.cancelled, _) => 0.12,
    (_, JobStage.preparing) => 0.05 + 0.25 * (_progress.fraction ?? 0),
    (_, JobStage.sending) => 0.30 + 0.35 * (_progress.fraction ?? 1),
    (_, JobStage.printing) => 0.85,
    (_, JobStage.done) => 1,
  };

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final (title, detail) = switch (result?.outcome) {
      null when _cancelling => ('Cancelling', null),
      null => switch (_progress.stage) {
        JobStage.preparing => ('Preparing your pages', null),
        JobStage.sending => ('Sending to the printer', _progress.note),
        _ => ('Printing', _progress.note ?? 'on ${widget.printer.shortName}'),
      },
      JobOutcome.completed => ('Printed', 'Collect it from ${widget.printer.shortName}.'),
      JobOutcome.accepted => (
        'Sent to the printer',
        '${widget.printer.shortName} took the pages but did not say when it finished.',
      ),
      JobOutcome.cancelled => ('Cancelled', 'A page that had already started may still come out.'),
      JobOutcome.failed => ('It did not print', result!.message),
    };
    final (index, edit) = widget.pages.first;
    final bad = result?.outcome == JobOutcome.failed;
    return PopScope(
      canPop: result != null,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Scaffold(
          backgroundColor: Inks.cyan,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final sheet = widget.doc.pages[index]
                            .layout(widget.settings.paper, widget.settings.marginsFor(widget.caps), edit)
                            .paper;
                        final width = (box.maxHeight - 24) * sheet.aspectRatio;
                        return TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: _out),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 900),
                          curve: Curves.easeOutCubic,
                          builder: (_, v, child) => PrinterSlot(
                            out: v,
                            rising: true,
                            sheetWidth: width.clamp(120, box.maxWidth - 44),
                            child: child!,
                          ),
                          child: PaperView(
                            page: widget.doc.pages[index],
                            edit: edit,
                            settings: widget.settings,
                            caps: widget.caps,
                            cache: widget.cache,
                            shadow: false,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 20),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 30,
                        height: 1.1,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.8,
                        color: Inks.black,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Text(
                      detail ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, height: 1.4, color: Inks.black),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (result == null)
                    OutlinedButton(
                      key: const Key('cancel'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Inks.black,
                        side: const BorderSide(color: Inks.black, width: 1.5),
                        minimumSize: const Size.fromHeight(54),
                      ),
                      onPressed: _cancelling
                          ? null
                          : () {
                              setState(() => _cancelling = true);
                              _job?.cancel();
                            },
                      child: const Text('Cancel'),
                    )
                  else
                    FilledButton(
                      key: const Key('finish'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Inks.black,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(54),
                      ),
                      onPressed: () => Navigator.pop(context, bad || result.outcome == JobOutcome.cancelled),
                      child: Text(bad || result.outcome == JobOutcome.cancelled ? 'Back to the pages' : 'Done'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
