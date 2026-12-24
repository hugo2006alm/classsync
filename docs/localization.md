# ClassSync UI localization
The first locale foundation uses Flutter's generated localization catalog and
the Material UI localization delegates. The app follows the system language:
English is the fallback; Portuguese resolves deliberately to European
Portuguese (`pt-PT`), including when the device reports a different Portuguese
region. Native iOS bundle metadata advertises English and Portuguese (Portugal).
No language setting changes the database, academic identity, or AI summary
language preference.

## Editing the catalog
- Source messages are in `apps/client/lib/l10n/app_en.arb` and
  `app_pt.arb` (European Portuguese). The `app_pt_PT.arb` regional locale
  inherits the fully translated base; it can override regional wording.
- Run `flutter gen-l10n` in `apps/client` after editing ARBs. The generator is
  configured in `l10n.yaml` and generates formatted Dart files in
  `lib/l10n/generated`. Do not edit generated code by hand.
- `ClassSyncLocalizedContext.l10n` retrieves translated strings; standalone
  fixtures without the app delegate retain the original English fallback.
- Navigation uses stable paths and numeric section IDs, never translated labels.
  Do not translate official ISEP Portal/Notion/Moodle course names, provider/model
  IDs, stored records or integration response content.
- Do not set global `Intl.defaultLocale`: provider parsers depend on their
  source locale. Introduce explicit locale formatting at individual display
  callsites as those features migrate.

## Scope of the first slice
Main phone/desktop navigation, workspace tools, major page headings, key
refresh/sync/import actions and error headings, Academic section navigation,
startup/database failure and model-retry controls. Material widgets use the
matching Portuguese delegate.

This is not a complete translation. Setup form guidance, detailed page bodies,
dialogs, settings categories, source/error details, notifications, native
widgets, installer and remaining date/number display callsites need subsequent
feature-by-feature localization. Installed native language switching, long
translated text, real screen readers and first-paint acceptance remain part of
roadmap #130.
