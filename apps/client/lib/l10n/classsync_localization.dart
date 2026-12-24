import 'package:material_ui/material_ui.dart';

import 'generated/app_localizations.dart';
import 'generated/app_localizations_en.dart';

export 'generated/app_localizations.dart';

/// Explicitly select European Portuguese for Portuguese system locales.
const classSyncSupportedLocales = <Locale>[Locale('en'), Locale('pt', 'PT')];
const classSyncLocalizationDelegates = AppLocalizations.localizationsDelegates;

final _english = AppLocalizationsEn();

extension ClassSyncLocalizedContext on BuildContext {
  /// English fallback keeps standalone feature previews usable even when they
  /// don't mount the complete application localization delegates.
  AppLocalizations get l10n => AppLocalizations.of(this) ?? _english;
}
