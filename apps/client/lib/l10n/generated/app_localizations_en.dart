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

  @override
  String get localAcademicWorkspace => 'Local academic workspace';

  @override
  String get localAcademicPreferencesUnavailable =>
      'Academic preferences are unavailable.';

  @override
  String get localAcademicScope =>
      'Your records stay on this device. Lecture automation and account sync are not configured.';

  @override
  String get localAcademicConnections => 'ISEP Portal and Moodle';

  @override
  String get localAcademicOptionalSources =>
      'Read-only academic sources · optional';

  @override
  String get localAcademicAutoRefresh =>
      'Refresh academic sources automatically';

  @override
  String get localAcademicAutoRefreshHelp =>
      'Keep connected sources up to date.';

  @override
  String get localAcademicReminders => 'Academic reminders';

  @override
  String get localAcademicRemindersHelp => 'Optional local notifications.';

  @override
  String get checkForUpdates => 'Check for updates';

  @override
  String get preferenceSaveFailed => 'Could not save this preference.';

  @override
  String get upcomingTasks => 'Upcoming tasks';

  @override
  String get addLocalTask => 'Add local task';

  @override
  String get localTasksMoodleEmpty =>
      'No local tasks or upcoming assignments in the saved Moodle copy.';

  @override
  String get localTasksConnectMoodle =>
      'Add a local task or connect Moodle to see official deadlines.';

  @override
  String get taskLabel => 'Task';

  @override
  String get optionalSubject => 'Subject (optional)';

  @override
  String get optionalDetails => 'Details (optional)';

  @override
  String get noDeadline => 'No deadline';

  @override
  String get noConfirmedDeadline => 'No confirmed deadline';

  @override
  String get clearDeadline => 'Clear deadline';

  @override
  String get cancelAction => 'Cancel';

  @override
  String get addAction => 'Add';

  @override
  String get saveAction => 'Save';

  @override
  String get editAction => 'Edit';

  @override
  String get completeAction => 'Complete';

  @override
  String get reopenAction => 'Reopen';

  @override
  String get restoreAction => 'Restore';

  @override
  String get dismissAction => 'Dismiss';

  @override
  String get enterTaskTitle => 'Enter a task title.';

  @override
  String get taskSaveFailed => 'Could not save this task.';

  @override
  String get editLocalTask => 'Edit local task';

  @override
  String get reviewLectureTask => 'Review lecture task';

  @override
  String get detailsLabel => 'Details';

  @override
  String get manualEvaluation => 'Manual evaluation';

  @override
  String get noUpcomingEvaluations => 'No upcoming evaluations';

  @override
  String get noUpcomingEvaluationsHelp =>
      'Tests, exams, presentations and other graded assessments appear here. Task deadlines stay under Tasks.';

  @override
  String get titleLabel => 'Title';

  @override
  String get assessmentType => 'Assessment type';

  @override
  String get assessmentTypeHelp =>
      'Only add work that directly counts for a grade.';

  @override
  String get assessmentTest => 'Test';

  @override
  String get assessmentExam => 'Exam';

  @override
  String get assessmentPresentation => 'Presentation';

  @override
  String get assessmentOral => 'Oral assessment';

  @override
  String get assessmentDefence => 'Project defence';

  @override
  String get subjectLabel => 'Subject';

  @override
  String get ownLocalSubject => 'Your own subject name · stays local';

  @override
  String get enterTitleAndSubject => 'Enter a title and subject.';

  @override
  String get addAssessmentWeight => 'Add assessment weight';

  @override
  String get assessmentLabel => 'Assessment';

  @override
  String get assessmentExample => 'Example: Test 1';

  @override
  String get optionalGrade => 'Grade (optional, 0–20)';

  @override
  String get gradeWeight => 'Weight (%)';

  @override
  String get optionalMinimumGrade => 'Minimum grade (optional)';

  @override
  String get manualGradeRequiredError => 'Enter a subject and assessment.';

  @override
  String get manualGradeValueError => 'Grade: 0–20 or blank.';

  @override
  String get manualGradeWeightError => 'Weight: above 0%, up to 100%.';

  @override
  String get manualGradeMinimumError => 'Minimum grade: 0–20 or blank.';

  @override
  String manualGradeNotOfficial(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count manual values · not official',
      one: '1 manual value · not official',
    );
    return '$_temp0';
  }

  @override
  String get manualProvisionalValue => 'Manual provisional value';

  @override
  String get noGradesCached => 'No grades cached';

  @override
  String get noGradesCachedHelp =>
      'Portal values stay official. Manual provisional values are always labeled.';
}
