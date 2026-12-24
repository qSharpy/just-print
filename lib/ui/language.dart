import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'app.dart';

/// Lists the app's languages, each in its own words so that it can be found from any other.
Future<void> showLanguages(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => const _Languages(),
);

class _Languages extends StatelessWidget {
  const _Languages();

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final theme = Theme.of(context);
    Widget tile(String? code, String name) {
      final chosen = store.language == code;
      return ListTile(
        key: Key('language-${code ?? 'phone'}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        selected: chosen,
        selectedColor: theme.colorScheme.onSurface,
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
        trailing: chosen ? Icon(Icons.check_circle, color: theme.colorScheme.secondary) : null,
        onTap: () {
          unawaited(store.chooseLanguage(code));
          Navigator.of(context).pop();
        },
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(context.l.language, style: theme.textTheme.titleLarge),
          ),
          tile(null, context.l.phoneLanguage),
          for (final locale in AppLocalizations.supportedLocales)
            tile(locale.languageCode, lookupAppLocalizations(locale).languageName),
        ],
      ),
    );
  }
}
