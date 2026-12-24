import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('pt'),
    Locale('pt', 'PT'),
  ];

  /// No description provided for @navOverview.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get navOverview;

  /// No description provided for @navClasses.
  ///
  /// In en, this message translates to:
  /// **'Classes'**
  String get navClasses;

  /// No description provided for @navLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navLibrary;

  /// No description provided for @navAcademic.
  ///
  /// In en, this message translates to:
  /// **'Academic'**
  String get navAcademic;

  /// No description provided for @navSync.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get navSync;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @moreDestinations.
  ///
  /// In en, this message translates to:
  /// **'More destinations'**
  String get moreDestinations;

  /// No description provided for @workspaceTools.
  ///
  /// In en, this message translates to:
  /// **'Workspace tools'**
  String get workspaceTools;

  /// No description provided for @workspaceSyncSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Lecture queue and imports'**
  String get workspaceSyncSubtitle;

  /// No description provided for @workspaceSettingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Connections, devices and preferences'**
  String get workspaceSettingsSubtitle;

  /// No description provided for @studyDesk.
  ///
  /// In en, this message translates to:
  /// **'Study desk'**
  String get studyDesk;

  /// No description provided for @classesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Current, future, and completed subjects from Notion'**
  String get classesSubtitle;

  /// No description provided for @librarySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Notion lecture notebooks, organized by semester'**
  String get librarySubtitle;

  /// No description provided for @settingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Integrations, automation, AI, storage, and diagnostics'**
  String get settingsSubtitle;

  /// No description provided for @lectureQueue.
  ///
  /// In en, this message translates to:
  /// **'Lecture queue'**
  String get lectureQueue;

  /// No description provided for @starting.
  ///
  /// In en, this message translates to:
  /// **'ClassSync is starting'**
  String get starting;

  /// No description provided for @localDatabaseOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'ClassSync could not open its local database.'**
  String get localDatabaseOpenFailed;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @refreshing.
  ///
  /// In en, this message translates to:
  /// **'Refreshing'**
  String get refreshing;

  /// No description provided for @syncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get syncNow;

  /// No description provided for @syncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing…'**
  String get syncing;

  /// No description provided for @importTranscript.
  ///
  /// In en, this message translates to:
  /// **'Import transcript'**
  String get importTranscript;

  /// No description provided for @syncInProgress.
  ///
  /// In en, this message translates to:
  /// **'Sync in progress'**
  String get syncInProgress;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// No description provided for @openQueue.
  ///
  /// In en, this message translates to:
  /// **'Open queue'**
  String get openQueue;

  /// Presentation string only. Preserve the supplied domain/source value.
  ///
  /// In en, this message translates to:
  /// **'Sync failed: {error}'**
  String syncFailed(String error);

  /// No description provided for @syncComplete.
  ///
  /// In en, this message translates to:
  /// **'Sync complete · Everything is up to date.'**
  String get syncComplete;

  /// Presentation string only. Preserve the supplied domain/source value.
  ///
  /// In en, this message translates to:
  /// **'Sync complete · {discovered} discovered · {processed} processed'**
  String syncCompleteCounts(int discovered, int processed);

  /// Presentation string only. Preserve the supplied domain/source value.
  ///
  /// In en, this message translates to:
  /// **' · {failed} failed'**
  String syncFailedSuffix(int failed);

  /// No description provided for @classesLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load classes'**
  String get classesLoadError;

  /// No description provided for @libraryLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load your Notion library.'**
  String get libraryLoadError;

  /// No description provided for @academicCacheError.
  ///
  /// In en, this message translates to:
  /// **'Could not open academic cache'**
  String get academicCacheError;

  /// No description provided for @academicCacheHelp.
  ///
  /// In en, this message translates to:
  /// **'The saved academic workspace could not be opened. Try again without changing your Portal credentials.'**
  String get academicCacheHelp;

  /// No description provided for @academicConnections.
  ///
  /// In en, this message translates to:
  /// **'Connections'**
  String get academicConnections;

  /// No description provided for @refreshSection.
  ///
  /// In en, this message translates to:
  /// **'Refresh section'**
  String get refreshSection;

  /// No description provided for @academicTimetable.
  ///
  /// In en, this message translates to:
  /// **'Timetable'**
  String get academicTimetable;

  /// No description provided for @academicTasks.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get academicTasks;

  /// No description provided for @academicEvaluations.
  ///
  /// In en, this message translates to:
  /// **'Evaluations'**
  String get academicEvaluations;

  /// No description provided for @academicAbsences.
  ///
  /// In en, this message translates to:
  /// **'Absences'**
  String get academicAbsences;

  /// No description provided for @academicSchoolCalendar.
  ///
  /// In en, this message translates to:
  /// **'School calendar'**
  String get academicSchoolCalendar;

  /// No description provided for @academicGradesProgress.
  ///
  /// In en, this message translates to:
  /// **'Grades & progress'**
  String get academicGradesProgress;

  /// No description provided for @academicFinance.
  ///
  /// In en, this message translates to:
  /// **'Finance'**
  String get academicFinance;

  /// No description provided for @moreAcademicSections.
  ///
  /// In en, this message translates to:
  /// **'More academic sections'**
  String get moreAcademicSections;

  /// Presentation string only. Preserve the supplied domain/source value.
  ///
  /// In en, this message translates to:
  /// **'More · {section}'**
  String moreSectionLabel(String section);

  /// No description provided for @retryModelTitle.
  ///
  /// In en, this message translates to:
  /// **'Try another Gemini model?'**
  String get retryModelTitle;

  /// No description provided for @classIdentification.
  ///
  /// In en, this message translates to:
  /// **'class identification'**
  String get classIdentification;

  /// No description provided for @summaryGeneration.
  ///
  /// In en, this message translates to:
  /// **'summary generation'**
  String get summaryGeneration;

  /// Presentation string only. Preserve the supplied domain/source value.
  ///
  /// In en, this message translates to:
  /// **'{operation} failed {count} times. Current model: {model}.'**
  String retryModelSummary(String operation, int count, String model);

  /// No description provided for @retryModelLabel.
  ///
  /// In en, this message translates to:
  /// **'Retry model'**
  String get retryModelLabel;

  /// No description provided for @keepScheduledRetry.
  ///
  /// In en, this message translates to:
  /// **'Keep scheduled retry'**
  String get keepScheduledRetry;

  /// No description provided for @keepCurrentModel.
  ///
  /// In en, this message translates to:
  /// **'Keep current model'**
  String get keepCurrentModel;

  /// No description provided for @switchRetryNow.
  ///
  /// In en, this message translates to:
  /// **'Switch and retry now'**
  String get switchRetryNow;

  /// Presentation string only. Preserve the supplied domain/source value.
  ///
  /// In en, this message translates to:
  /// **'Retry failed: {error}'**
  String retryFailed(String error);

  /// No description provided for @localAcademicWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Local academic workspace'**
  String get localAcademicWorkspace;

  /// No description provided for @localAcademicPreferencesUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Academic preferences are unavailable.'**
  String get localAcademicPreferencesUnavailable;

  /// No description provided for @localAcademicScope.
  ///
  /// In en, this message translates to:
  /// **'Your records stay on this device. Lecture automation and account sync are not configured.'**
  String get localAcademicScope;

  /// No description provided for @localAcademicConnections.
  ///
  /// In en, this message translates to:
  /// **'ISEP Portal and Moodle'**
  String get localAcademicConnections;

  /// No description provided for @localAcademicOptionalSources.
  ///
  /// In en, this message translates to:
  /// **'Read-only academic sources · optional'**
  String get localAcademicOptionalSources;

  /// No description provided for @localAcademicAutoRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh academic sources automatically'**
  String get localAcademicAutoRefresh;

  /// No description provided for @localAcademicAutoRefreshHelp.
  ///
  /// In en, this message translates to:
  /// **'Keep connected sources up to date.'**
  String get localAcademicAutoRefreshHelp;

  /// No description provided for @localAcademicReminders.
  ///
  /// In en, this message translates to:
  /// **'Academic reminders'**
  String get localAcademicReminders;

  /// No description provided for @localAcademicRemindersHelp.
  ///
  /// In en, this message translates to:
  /// **'Optional local notifications.'**
  String get localAcademicRemindersHelp;

  /// No description provided for @checkForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get checkForUpdates;

  /// No description provided for @preferenceSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save this preference.'**
  String get preferenceSaveFailed;

  /// No description provided for @upcomingTasks.
  ///
  /// In en, this message translates to:
  /// **'Upcoming tasks'**
  String get upcomingTasks;

  /// No description provided for @addLocalTask.
  ///
  /// In en, this message translates to:
  /// **'Add local task'**
  String get addLocalTask;

  /// No description provided for @localTasksMoodleEmpty.
  ///
  /// In en, this message translates to:
  /// **'No local tasks or upcoming assignments in the saved Moodle copy.'**
  String get localTasksMoodleEmpty;

  /// No description provided for @localTasksConnectMoodle.
  ///
  /// In en, this message translates to:
  /// **'Add a local task or connect Moodle to see official deadlines.'**
  String get localTasksConnectMoodle;

  /// No description provided for @taskLabel.
  ///
  /// In en, this message translates to:
  /// **'Task'**
  String get taskLabel;

  /// No description provided for @optionalSubject.
  ///
  /// In en, this message translates to:
  /// **'Subject (optional)'**
  String get optionalSubject;

  /// No description provided for @optionalDetails.
  ///
  /// In en, this message translates to:
  /// **'Details (optional)'**
  String get optionalDetails;

  /// No description provided for @noDeadline.
  ///
  /// In en, this message translates to:
  /// **'No deadline'**
  String get noDeadline;

  /// No description provided for @noConfirmedDeadline.
  ///
  /// In en, this message translates to:
  /// **'No confirmed deadline'**
  String get noConfirmedDeadline;

  /// No description provided for @clearDeadline.
  ///
  /// In en, this message translates to:
  /// **'Clear deadline'**
  String get clearDeadline;

  /// No description provided for @cancelAction.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancelAction;

  /// No description provided for @addAction.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get addAction;

  /// No description provided for @saveAction.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get saveAction;

  /// No description provided for @editAction.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get editAction;

  /// No description provided for @completeAction.
  ///
  /// In en, this message translates to:
  /// **'Complete'**
  String get completeAction;

  /// No description provided for @reopenAction.
  ///
  /// In en, this message translates to:
  /// **'Reopen'**
  String get reopenAction;

  /// No description provided for @restoreAction.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restoreAction;

  /// No description provided for @dismissAction.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get dismissAction;

  /// No description provided for @enterTaskTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter a task title.'**
  String get enterTaskTitle;

  /// No description provided for @taskSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save this task.'**
  String get taskSaveFailed;

  /// No description provided for @editLocalTask.
  ///
  /// In en, this message translates to:
  /// **'Edit local task'**
  String get editLocalTask;

  /// No description provided for @reviewLectureTask.
  ///
  /// In en, this message translates to:
  /// **'Review lecture task'**
  String get reviewLectureTask;

  /// No description provided for @detailsLabel.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get detailsLabel;

  /// No description provided for @manualEvaluation.
  ///
  /// In en, this message translates to:
  /// **'Manual evaluation'**
  String get manualEvaluation;

  /// No description provided for @noUpcomingEvaluations.
  ///
  /// In en, this message translates to:
  /// **'No upcoming evaluations'**
  String get noUpcomingEvaluations;

  /// No description provided for @noUpcomingEvaluationsHelp.
  ///
  /// In en, this message translates to:
  /// **'Tests, exams, presentations and other graded assessments appear here. Task deadlines stay under Tasks.'**
  String get noUpcomingEvaluationsHelp;

  /// No description provided for @titleLabel.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get titleLabel;

  /// No description provided for @assessmentType.
  ///
  /// In en, this message translates to:
  /// **'Assessment type'**
  String get assessmentType;

  /// No description provided for @assessmentTypeHelp.
  ///
  /// In en, this message translates to:
  /// **'Only add work that directly counts for a grade.'**
  String get assessmentTypeHelp;

  /// No description provided for @assessmentTest.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get assessmentTest;

  /// No description provided for @assessmentExam.
  ///
  /// In en, this message translates to:
  /// **'Exam'**
  String get assessmentExam;

  /// No description provided for @assessmentPresentation.
  ///
  /// In en, this message translates to:
  /// **'Presentation'**
  String get assessmentPresentation;

  /// No description provided for @assessmentOral.
  ///
  /// In en, this message translates to:
  /// **'Oral assessment'**
  String get assessmentOral;

  /// No description provided for @assessmentDefence.
  ///
  /// In en, this message translates to:
  /// **'Project defence'**
  String get assessmentDefence;

  /// No description provided for @subjectLabel.
  ///
  /// In en, this message translates to:
  /// **'Subject'**
  String get subjectLabel;

  /// No description provided for @ownLocalSubject.
  ///
  /// In en, this message translates to:
  /// **'Your own subject name · stays local'**
  String get ownLocalSubject;

  /// No description provided for @enterTitleAndSubject.
  ///
  /// In en, this message translates to:
  /// **'Enter a title and subject.'**
  String get enterTitleAndSubject;

  /// No description provided for @addAssessmentWeight.
  ///
  /// In en, this message translates to:
  /// **'Add assessment weight'**
  String get addAssessmentWeight;

  /// No description provided for @assessmentLabel.
  ///
  /// In en, this message translates to:
  /// **'Assessment'**
  String get assessmentLabel;

  /// No description provided for @assessmentExample.
  ///
  /// In en, this message translates to:
  /// **'Example: Test 1'**
  String get assessmentExample;

  /// No description provided for @optionalGrade.
  ///
  /// In en, this message translates to:
  /// **'Grade (optional, 0–20)'**
  String get optionalGrade;

  /// No description provided for @gradeWeight.
  ///
  /// In en, this message translates to:
  /// **'Weight (%)'**
  String get gradeWeight;

  /// No description provided for @optionalMinimumGrade.
  ///
  /// In en, this message translates to:
  /// **'Minimum grade (optional)'**
  String get optionalMinimumGrade;

  /// No description provided for @manualGradeRequiredError.
  ///
  /// In en, this message translates to:
  /// **'Enter a subject and assessment.'**
  String get manualGradeRequiredError;

  /// No description provided for @manualGradeValueError.
  ///
  /// In en, this message translates to:
  /// **'Grade: 0–20 or blank.'**
  String get manualGradeValueError;

  /// No description provided for @manualGradeWeightError.
  ///
  /// In en, this message translates to:
  /// **'Weight: above 0%, up to 100%.'**
  String get manualGradeWeightError;

  /// No description provided for @manualGradeMinimumError.
  ///
  /// In en, this message translates to:
  /// **'Minimum grade: 0–20 or blank.'**
  String get manualGradeMinimumError;

  /// Count of manual values, never implying an official grade.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 manual value · not official} other{{count} manual values · not official}}'**
  String manualGradeNotOfficial(int count);

  /// No description provided for @manualProvisionalValue.
  ///
  /// In en, this message translates to:
  /// **'Manual provisional value'**
  String get manualProvisionalValue;

  /// No description provided for @noGradesCached.
  ///
  /// In en, this message translates to:
  /// **'No grades cached'**
  String get noGradesCached;

  /// No description provided for @noGradesCachedHelp.
  ///
  /// In en, this message translates to:
  /// **'Portal values stay official. Manual provisional values are always labeled.'**
  String get noGradesCachedHelp;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'pt'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when language+country codes are specified.
  switch (locale.languageCode) {
    case 'pt':
      {
        switch (locale.countryCode) {
          case 'PT':
            return AppLocalizationsPtPt();
        }
        break;
      }
  }

  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
