// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get navOverview => 'Overview';

  @override
  String get navClasses => 'Classes';

  @override
  String get navLibrary => 'Library';

  @override
  String get navAcademic => 'Academic';

  @override
  String get navSync => 'Sync';

  @override
  String get navSettings => 'Settings';

  @override
  String get more => 'More';

  @override
  String get moreDestinations => 'More destinations';

  @override
  String get workspaceTools => 'Workspace tools';

  @override
  String get workspaceSyncSubtitle => 'Lecture queue and imports';

  @override
  String get workspaceSettingsSubtitle =>
      'Connections, devices and preferences';

  @override
  String get studyDesk => 'Study desk';

  @override
  String get classesSubtitle =>
      'Current, future, and completed subjects from Notion';

  @override
  String get librarySubtitle =>
      'Notion lecture notebooks, organized by semester';

  @override
  String get settingsSubtitle =>
      'Integrations, automation, AI, storage, and diagnostics';

  @override
  String get lectureQueue => 'Lecture queue';

  @override
  String get starting => 'ClassSync is starting';

  @override
  String get localDatabaseOpenFailed =>
      'ClassSync could not open its local database.';

  @override
  String get refresh => 'Refresh';

  @override
  String get refreshing => 'Refreshing';

  @override
  String get syncNow => 'Sync now';

  @override
  String get syncing => 'Syncing…';

  @override
  String get importTranscript => 'Import transcript';

  @override
  String get syncInProgress => 'Sync in progress';

  @override
  String get tryAgain => 'Try again';

  @override
  String get openQueue => 'Open queue';

  @override
  String syncFailed(String error) {
    return 'Sync failed: $error';
  }

  @override
  String get syncComplete => 'Sync complete · Everything is up to date.';

  @override
  String syncCompleteCounts(int discovered, int processed) {
    return 'Sync complete · $discovered discovered · $processed processed';
  }

  @override
  String syncFailedSuffix(int failed) {
    return ' · $failed failed';
  }

  @override
  String get classesLoadError => 'Could not load classes';

  @override
  String get libraryLoadError => 'Could not load your Notion library.';

  @override
  String get academicCacheError => 'Could not open academic cache';

  @override
  String get academicCacheHelp =>
      'The saved academic workspace could not be opened. Try again without changing your Portal credentials.';

  @override
  String get academicConnections => 'Connections';

  @override
  String get refreshSection => 'Refresh section';

  @override
  String get academicTimetable => 'Timetable';

  @override
  String get academicTasks => 'Tasks';

  @override
  String get academicEvaluations => 'Evaluations';

  @override
  String get academicAbsences => 'Absences';

  @override
  String get academicSchoolCalendar => 'School calendar';

  @override
  String get academicGradesProgress => 'Grades & progress';

  @override
  String get academicFinance => 'Finance';

  @override
  String get moreAcademicSections => 'More academic sections';

  @override
  String moreSectionLabel(String section) {
    return 'More · $section';
  }

  @override
  String get retryModelTitle => 'Try another Gemini model?';

  @override
  String get classIdentification => 'class identification';

  @override
  String get summaryGeneration => 'summary generation';

  @override
  String retryModelSummary(String operation, int count, String model) {
    return '$operation failed $count times. Current model: $model.';
  }

  @override
  String get retryModelLabel => 'Retry model';

  @override
  String get keepScheduledRetry => 'Keep scheduled retry';

  @override
  String get keepCurrentModel => 'Keep current model';

  @override
  String get switchRetryNow => 'Switch and retry now';

  @override
  String retryFailed(String error) {
    return 'Retry failed: $error';
  }
}
