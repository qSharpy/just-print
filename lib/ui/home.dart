import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../engine/document.dart';
import '../l10n/l10n.dart';
import 'app.dart';
import 'history.dart';
import 'language.dart';
import 'paper.dart';
import 'preview.dart';
import 'printers.dart';
import 'theme.dart';
import 'update.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  Future<void> _photos(BuildContext context) async {
    try {
      final picked = await ImagePicker().pickMultiImage(requestFullMetadata: false);
      if (picked.isEmpty || !context.mounted) return;
      await openForPrinting(context, [
        for (final x in picked) SourceFile(path: x.path, name: x.name, kind: SourceKind.image),
      ]);
    } catch (_) {
      if (context.mounted) say(context, context.l.photosNotOpened);
    }
  }

  Future<void> _files(BuildContext context) async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'heic', 'gif', 'bmp'],
      );
      final files = [
        for (final f in picked)
          if (f.path case final path?) await SourceFile.detect(path, name: f.name),
      ];
      if (files.isEmpty || !context.mounted) return;
      await openForPrinting(context, files);
    } catch (_) {
      if (context.mounted) say(context, context.l.fileNotOpened);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final store = scope.store;
    final theme = Theme.of(context);
    final recent = store.history.take(4).toList();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark, // The top of the screen is cyan in both themes.
      child: Scaffold(
        body: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: ColoredBox(
                color: Inks.cyan,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown, // Makes room for the update button on small phones.
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      const Text(
                                        'Just Print',
                                        style: TextStyle(
                                          fontSize: 34,
                                          height: 1.1,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -1.2,
                                          color: Inks.black,
                                        ),
                                      ),
                                      if (scope.version case final version?) ...[
                                        const SizedBox(width: 8),
                                        Text(
                                          'v$version',
                                          key: const Key('version'),
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xcc101418), // Inks.black, a little quieter.
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const UpdateButton(),
                            IconButton(
                              key: const Key('language'),
                              tooltip: context.l.language,
                              color: Inks.black,
                              onPressed: () => showLanguages(context),
                              icon: const Icon(Icons.language),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const PrinterTile(),
                        const SizedBox(height: 22),
                        SizedBox(
                          height: recent.isEmpty ? math.max(190, MediaQuery.sizeOf(context).height * 0.4) : 200,
                          width: double.infinity,
                          child: PrinterSlot(out: 1, sheetWidth: 230, child: _Sheet(entry: store.history.firstOrNull)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('photos'),
                        onPressed: () => _photos(context),
                        icon: const Icon(Icons.photo_outlined),
                        label: ShrinkLabel(context.l.photos),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('files'),
                        onPressed: () => _files(context),
                        icon: const Icon(Icons.description_outlined),
                        label: ShrinkLabel(context.l.files),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (recent.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
                  child: Text(
                    context.l.shareHint,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, height: 1.4, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 26, 8, 2),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Expanded(child: Text(context.l.recentPrints, style: theme.textTheme.titleLarge)),
                      TextButton(
                        onPressed: () =>
                            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HistoryScreen())),
                        child: Text(context.l.seeAll),
                      ),
                    ],
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: recent.length,
                itemBuilder: (_, i) => HistoryTile(entry: recent[i]),
              ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
            ],
          ],
        ),
      ),
    );
  }
}

/// The sheet in the slot: the last print, or a drawn page before there is one.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.entry});
  final HistoryEntry? entry;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    if (e != null && e.pages.isNotEmpty) {
      return HistoryPaper(key: ValueKey(e.id), entry: e, longEdge: 900);
    }
    Widget line(double w) => Container(
      width: w,
      height: 7,
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(color: const Color(0xffdfe5e9), borderRadius: BorderRadius.circular(4)),
    );
    return AspectRatio(
      aspectRatio: 210 / 297,
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 10),
            Text(
              context.l.chooseSomething,
              // The words are part of a drawing. Below it, the buttons say the same in the phone's text size.
              textScaler: TextScaler.noScaling,
              style: const TextStyle(
                fontSize: 21,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: Inks.black,
              ),
            ),
            const SizedBox(height: 16),
            line(180),
            line(164),
            line(176),
            line(96),
          ],
        ),
      ),
    );
  }
}

/// Which printer is chosen and whether it answers. Tapping it lists the others.
class PrinterTile extends StatelessWidget {
  const PrinterTile({super.key, this.onCyan = true});
  final bool onCyan;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final status = scope.printerStatus;
    final printer = scope.store.printer;
    final (text, good) = switch (status.reach) {
      Reach.none => (context.l.tapToFind, true),
      Reach.asking => (context.l.connecting, true),
      Reach.away => (
        switch (scope.store.wifi) {
          final name? => context.l.notAnsweringWifi(name),
          null => context.l.notAnswering,
        },
        false,
      ),
      Reach.ready when status.caps!.problem != null => (status.caps!.problem!(context.l), false),
      Reach.ready => (status.caps!.state == 4 ? context.l.printing : context.l.ready, true),
    };
    return Material(
      color: onCyan ? Colors.white : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: Semantics(
        button: true,
        child: InkWell(
          key: const Key('printer'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => showPrinters(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.print_outlined, color: onCyan ? Inks.black : scheme.onSurface),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        printer?.shortName ?? context.l.chooseYourPrinter,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: onCyan ? Inks.black : scheme.onSurface,
                        ),
                      ),
                      Text(
                        text,
                        style: TextStyle(
                          fontSize: 14,
                          color: good
                              ? (onCyan ? const Color(0xff55616a) : scheme.onSurfaceVariant)
                              : (onCyan ? Inks.wrong : scheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
                if (status.reach == Reach.asking)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Inks.cyanDeep),
                  )
                else
                  Icon(Icons.expand_more, color: onCyan ? Inks.black : scheme.onSurface),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
