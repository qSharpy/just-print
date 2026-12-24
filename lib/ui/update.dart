import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/updates.dart';
import '../l10n/l10n.dart';
import 'app.dart';
import 'theme.dart';

/// Sits in the corner of the home screen when there is a newer version, and is not there otherwise.
class UpdateButton extends StatelessWidget {
  const UpdateButton({super.key});

  @override
  Widget build(BuildContext context) {
    final updates = AppScope.of(context).updates;
    if (updates?.release == null) return const SizedBox.shrink();
    // Next to a large title there is no room for a word on a small phone or with large text.
    final wide = MediaQuery.sizeOf(context).width / MediaQuery.textScalerOf(context).scale(1) >= 340;
    if (!wide) {
      return IconButton.filled(
        key: const Key('update'),
        style: IconButton.styleFrom(backgroundColor: Inks.black, foregroundColor: Colors.white),
        tooltip: context.l.update,
        onPressed: () => showUpdate(context),
        icon: const Icon(Icons.arrow_circle_down),
      );
    }
    return FilledButton.icon(
      key: const Key('update'),
      style: FilledButton.styleFrom(
        backgroundColor: Inks.black, // On cyan in both themes.
        foregroundColor: Colors.white,
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
        textStyle: const TextStyle(fontFamily: 'InstrumentSans', fontSize: 15, fontWeight: FontWeight.w600),
      ),
      onPressed: () => showUpdate(context),
      icon: const Icon(Icons.arrow_circle_down, size: 20),
      label: Text(context.l.update),
    );
  }
}

Future<void> showUpdate(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => const _Update(),
);

class _Update extends StatefulWidget {
  const _Update();
  @override
  State<_Update> createState() => _UpdateState();
}

class _UpdateState extends State<_Update> {
  /// Installing closes the app, so it only starts by itself while the person is still looking at
  /// this. Otherwise the file waits behind the Install button.
  Future<void> _start(Updates updates) async {
    await updates.download();
    if (!mounted || updates.step != UpdateStep.downloaded) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) return;
    if (ModalRoute.of(context)?.isCurrent ?? false) await updates.install();
  }

  @override
  Widget build(BuildContext context) {
    final updates = AppScope.of(context).updates!;
    final release = updates.release;
    if (release == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final l = context.l;
    final loading = updates.step == UpdateStep.downloading;
    final failed = updates.step == UpdateStep.downloadFailed || updates.step == UpdateStep.installFailed;
    final (text, button) = switch (updates.step) {
      UpdateStep.available => (l.updateDetail(updates.installed, (release.size / 1e6).ceil()), l.update),
      UpdateStep.downloading => (l.updateDownloading((updates.progress * 100).floor()), l.update),
      UpdateStep.downloaded => (l.updateReady, l.install),
      UpdateStep.downloadFailed => (l.updateNotDownloaded, l.tryAgain),
      UpdateStep.installFailed => (l.updateNotOpened, l.tryAgain),
    };
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 0, 24, MediaQuery.paddingOf(context).bottom + 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l.updateTitle(release.name), style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            text,
            style: TextStyle(
              fontSize: 15,
              height: 1.4,
              color: failed ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          if (loading)
            SizedBox(
              height: 54,
              child: Center(
                child: LinearProgressIndicator(
                  value: updates.progress,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                  color: theme.colorScheme.secondary,
                  backgroundColor: theme.colorScheme.surfaceContainerHigh,
                ),
              ),
            )
          else
            FilledButton(
              key: const Key('update-go'),
              onPressed: () => unawaited(
                updates.step == UpdateStep.downloaded || updates.step == UpdateStep.installFailed
                    ? updates.install()
                    : _start(updates),
              ),
              child: Text(button),
            ),
          const SizedBox(height: 4),
          TextButton(
            key: const Key('update-later'),
            onPressed: loading ? updates.cancel : () => Navigator.of(context).pop(),
            child: Text(loading ? l.cancel : l.later),
          ),
        ],
      ),
    );
  }
}
