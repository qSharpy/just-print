import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../engine/document.dart';
import '../engine/job.dart';
import '../engine/layout.dart';
import '../engine/printer.dart';
import '../l10n/app_localizations_en.dart';
import '../l10n/l10n.dart';
import 'app.dart';
import 'paper.dart';
import 'report.dart';
import 'theme.dart';

/// The print itself. The sheet stays in the printer until the printer says that it is printing, and
/// is only all the way out once the printer says so. Closes with true to go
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

class _PrintingScreenState extends State<PrintingScreen> with SingleTickerProviderStateMixin {
  PrintJob? _job;
  JobProgress _progress = const JobProgress(JobStage.preparing, 0);
  JobResult? _result;
  HistoryEntry? _entry;
  bool _cancelling = false;

  /// How many sheets are out: 1.4 is the first one, and a good part of the second.
  late final _out = AnimationController.unbounded(vsync: this);
  double _goal = 0;

  int get _total => widget.pages.length * widget.settings.copies;

  @override
  void dispose() {
    _out.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_job == null) unawaited(_run());
  }

  Future<void> _run() async {
    final scope = AppScope.read(context);
    final l = context.l;
    final title = widget.doc.title(l);
    final job = _job = PrintJob(
      printer: widget.printer,
      caps: widget.caps,
      pages: [for (final (i, e) in widget.pages) (page: widget.doc.pages[i], edit: e)],
      settings: widget.settings,
      title: title,
      tempDir: scope.temp,
      onProgress: (p) {
        if (!mounted) return;
        setState(() => _progress = p);
        _move();
      },
    );
    // A phone that locks itself stops the app, on an iPhone in the middle of sending the pages.
    unawaited(_keepScreenOn(true));
    final result = await job.run();
    unawaited(_keepScreenOn(false));
    final now = DateTime.now();
    final entry = _entry = HistoryEntry(
      id: '${now.microsecondsSinceEpoch}',
      time: now,
      title: title,
      printer: widget.printer.shortName,
      files: widget.doc.files,
      pages: widget.pages,
      settings: widget.settings,
      outcome: result.outcome,
      message: result.message?.call(l),
    );
    unawaited(scope.store.addPrint(entry));
    unawaited(scope.printerStatus.refresh());
    if (!mounted) return;
    setState(() => _result = result);
    _move();
    unawaited(result.outcome == JobOutcome.failed ? HapticFeedback.heavyImpact() : HapticFeedback.mediumImpact());
  }

  Future<void> _keepScreenOn(bool on) =>
      const MethodChannel('just_print/screen').invokeMethod<void>('keepOn', on).catchError((_) {});

  /// Sends the sheet to where the real one can be by now, never further.
  void _move() {
    final done = _progress.pagesDone.clamp(0, _total).toDouble();
    final (goal, time, curve) = switch ((_result?.outcome, _progress.stage)) {
      (JobOutcome.completed, _) => (_total.toDouble(), 1400, Curves.easeOutCubic),
      // Without word from the printer, the app does not claim that a page is out.
      (JobOutcome.accepted || JobOutcome.failed || JobOutcome.cancelled, _) => (done, 700, Curves.easeInOutCubic),
      // Paper is moving, but no printer says how far. Show a sheet on its way and hold it there until
      // the printer counts it. Nothing here is guessed from time: printers differ too much.
      (_, JobStage.printing) when done < _total => (done + 0.35, 1200, Curves.easeOutCubic),
      _ => (done, 700, Curves.easeOutCubic),
    };
    if (goal == _goal) return;
    _goal = goal;
    if (MediaQuery.disableAnimationsOf(context)) {
      _out.value = goal;
      return;
    }
    // After a long job that was not counted page by page, only the last sheet needs to be seen.
    if (goal - _out.value > 2) _out.value = goal.ceil() - 1;
    unawaited(
      _out
          .animateTo(
            goal,
            duration: Duration(milliseconds: time),
            curve: curve,
          )
          .orCancel
          .catchError((_) {}),
    );
  }

  Widget _sheet(int index) {
    final (page, edit) = widget.pages[index % widget.pages.length];
    return PaperView(
      key: ValueKey(index),
      page: widget.doc.pages[page],
      edit: edit,
      settings: widget.settings,
      caps: widget.caps,
      cache: widget.cache,
      shadow: index > 0, // Sets it apart from the sheet behind it.
    );
  }

  Widget _feed(BoxConstraints box) {
    final (first, edit) = widget.pages.first;
    final paper = widget.doc.pages[first]
        .layout(widget.settings.paper, widget.settings.marginsFor(widget.caps), edit)
        .paper;
    final width = ((box.maxHeight - 24) * paper.aspectRatio).clamp(120.0, box.maxWidth - 44);
    final stage = _progress.stage, fraction = _progress.fraction;
    return AnimatedBuilder(
      animation: _out,
      builder: (_, _) {
        final index = (_out.value.ceil() - 1).clamp(0, _total - 1);
        return PrinterSlot(
          out: _out.value - index,
          rising: true,
          sheetWidth: width,
          behind: index > 0
              ? _sheet(index - 1)
              : AspectRatio(
                  aspectRatio: paper.aspectRatio,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0x24ffffff),
                      border: Border.fromBorderSide(BorderSide(color: Color(0x73ffffff), width: 1.5)),
                    ),
                  ),
                ),
          light: _result != null
              ? null
              : LinearProgressIndicator(
                  color: Colors.white,
                  backgroundColor: Colors.transparent,
                  // Getting the pages there is half preparing and half sending. After that, only the
                  // printer knows how long it takes.
                  value: switch (stage) {
                    JobStage.preparing when fraction != null => fraction / 2,
                    JobStage.sending when fraction != null => 0.5 + fraction / 2,
                    _ => null,
                  },
                ),
          child: _sheet(index),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final l = context.l;
    final printer = widget.printer.shortName;
    final (title, detail) = switch (result?.outcome) {
      null when _cancelling => (l.cancelling, null),
      null => switch (_progress.stage) {
        JobStage.preparing => (l.preparingYourPages, null),
        JobStage.sending => (l.sendingToPrinter, _progress.note?.call(l)),
        JobStage.waiting => (l.waitingForPrinter, _progress.note?.call(l) ?? l.printerHasPages),
        _ => (l.printing, _progress.note?.call(l) ?? l.onPrinter(printer)),
      },
      JobOutcome.completed => (l.printed, l.collectFrom(printer)),
      JobOutcome.accepted => (l.sentToPrinter, l.sentDetail(printer)),
      JobOutcome.cancelled => (l.cancelled, l.cancelledDetail),
      JobOutcome.failed => (l.itDidNotPrint, result!.message?.call(l)),
    };
    final bad = result?.outcome == JobOutcome.failed;
    final screen = MediaQuery.of(context);
    final wordsHeight = (screen.size.height - screen.padding.vertical) * (isSideways(context) ? 0.4 : 0.5);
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
                  Expanded(child: LayoutBuilder(builder: (_, box) => _feed(box))),
                  const SizedBox(height: 20),
                  // Large text can make the reason of a failure longer than the screen, so the words scroll
                  // and leave room for the sheet and the button.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: wordsHeight),
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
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
                            child: Semantics(
                              liveRegion: true, // Says "Out of paper" or why it failed.
                              child: Text(
                                detail ?? '',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 16, height: 1.4, color: Inks.black),
                              ),
                            ),
                          ),
                        ],
                      ),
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
                      child: Text(l.cancel),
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
                      child: Text(bad || result.outcome == JobOutcome.cancelled ? l.backToPages : l.done),
                    ),
                  if (bad)
                    TextButton(
                      key: const Key('report-printer'),
                      style: TextButton.styleFrom(foregroundColor: Inks.black),
                      onPressed: () => showReport(
                        context,
                        widget.printer,
                        last: _entry,
                        error: result?.message?.call(AppLocalizationsEn()),
                      ),
                      child: Text(l.sendPrinterReport),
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
