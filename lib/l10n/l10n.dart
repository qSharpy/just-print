/// The app's texts in the chosen language.
library;

import 'package:flutter/widgets.dart';

import 'app_localizations.dart';

export 'app_localizations.dart';

/// Something to tell the person, put into words only once the language is known. The engine uses
/// this, because it knows what happened but not who is reading.
typedef Message = String Function(AppLocalizations l);

extension Texts on BuildContext {
  AppLocalizations get l => AppLocalizations.of(this);
}
