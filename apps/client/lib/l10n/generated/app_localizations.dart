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
  /// **'Your records stay on this device. Lecture automation and account sync are not configured. There is no in-app backup or restore. Keep this app\'s data. An account recovery code cannot recover these records.'**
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

  /// No description provided for @taskChangedReopen.
  ///
  /// In en, this message translates to:
  /// **'This task has changed. Close and reopen it before editing.'**
  String get taskChangedReopen;

  /// No description provided for @evaluationReminderChangedReopen.
  ///
  /// In en, this message translates to:
  /// **'This evaluation has changed. Reopen it before setting a reminder.'**
  String get evaluationReminderChangedReopen;

  /// No description provided for @evaluationReminderSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not update this reminder.'**
  String get evaluationReminderSaveFailed;

  /// No description provided for @evaluationReminderDefaultsPartial.
  ///
  /// In en, this message translates to:
  /// **'Could not update all reminders. Review the current choices and try again.'**
  String get evaluationReminderDefaultsPartial;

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

  /// No description provided for @setupWelcomeEyebrow.
  ///
  /// In en, this message translates to:
  /// **'WELCOME TO YOUR STUDY DESK'**
  String get setupWelcomeEyebrow;

  /// No description provided for @setupWelcomeTitle.
  ///
  /// In en, this message translates to:
  /// **'From lecture to study notes, quietly.'**
  String get setupWelcomeTitle;

  /// No description provided for @setupWelcomeDescription.
  ///
  /// In en, this message translates to:
  /// **'Use your academic workspace on its own, or connect lecture automation to turn completed Fireflies lectures into Notion study notes.'**
  String get setupWelcomeDescription;

  /// No description provided for @setupLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Academic workspace only'**
  String get setupLocalOnly;

  /// No description provided for @setupLocalOnlyHelp.
  ///
  /// In en, this message translates to:
  /// **'Timetable, grades, tasks. No AI/relay; no in-app backup.'**
  String get setupLocalOnlyHelp;

  /// No description provided for @setupRecovery.
  ///
  /// In en, this message translates to:
  /// **'Use recovery code'**
  String get setupRecovery;

  /// No description provided for @setupRecoveryHelp.
  ///
  /// In en, this message translates to:
  /// **'Already have an account? Restore saved setup, not a full data backup.'**
  String get setupRecoveryHelp;

  /// No description provided for @setupLectureGuide.
  ///
  /// In en, this message translates to:
  /// **'For lecture automation, have these ready'**
  String get setupLectureGuide;

  /// No description provided for @setupGuideFireflies.
  ///
  /// In en, this message translates to:
  /// **'A Fireflies API key'**
  String get setupGuideFireflies;

  /// No description provided for @setupGuideGemini.
  ///
  /// In en, this message translates to:
  /// **'A Gemini API key'**
  String get setupGuideGemini;

  /// No description provided for @setupGuideNotion.
  ///
  /// In en, this message translates to:
  /// **'A Notion integration token and the ISEP page shared with it'**
  String get setupGuideNotion;

  /// No description provided for @setupLectureDataNotice.
  ///
  /// In en, this message translates to:
  /// **'Lecture automation sends transcript content and related context to Gemini and publishes generated summaries to Notion. Only process recordings you are authorized to use, and check provider eligibility and terms.'**
  String get setupLectureDataNotice;

  /// No description provided for @setupRelayRegistration.
  ///
  /// In en, this message translates to:
  /// **'Registration depends on the selected relay. It may allow open registration or require an invite or setup token. If unavailable, account creation cannot continue.'**
  String get setupRelayRegistration;

  /// No description provided for @setupRelayPolicyCheck.
  ///
  /// In en, this message translates to:
  /// **'Registration policy is checked before account creation.'**
  String get setupRelayPolicyCheck;

  /// No description provided for @setupPrivacyDisclosure.
  ///
  /// In en, this message translates to:
  /// **'Keys are stored in the device\'s secure storage. If you pair devices, provider credentials and selected job/task data, including titles and task descriptions, also travel in encrypted account snapshots. The relay handles webhook and sync metadata.'**
  String get setupPrivacyDisclosure;

  /// No description provided for @setupAcademicEyebrow.
  ///
  /// In en, this message translates to:
  /// **'ACADEMIC SOURCES · OPTIONAL'**
  String get setupAcademicEyebrow;

  /// No description provided for @setupAcademicTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect your academic sources.'**
  String get setupAcademicTitle;

  /// No description provided for @setupAcademicLocalDescription.
  ///
  /// In en, this message translates to:
  /// **'Connect either read-only source now or do it later from Settings. Tasks and manual assessments work without ISEP.'**
  String get setupAcademicLocalDescription;

  /// No description provided for @setupAcademicFullDescription.
  ///
  /// In en, this message translates to:
  /// **'Optional: import your timetable and grades. Tasks and manual assessments work without ISEP.'**
  String get setupAcademicFullDescription;

  /// No description provided for @setupAcademicToggle.
  ///
  /// In en, this message translates to:
  /// **'Use ISEP Portal and Moodle'**
  String get setupAcademicToggle;

  /// No description provided for @setupAcademicToggleHelp.
  ///
  /// In en, this message translates to:
  /// **'See your timetable and grades from Portal, and assignments from Moodle. You can connect later.'**
  String get setupAcademicToggleHelp;

  /// No description provided for @setupAcademicLocalPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Read-only. Credentials are stored securely on this device only.'**
  String get setupAcademicLocalPrivacy;

  /// No description provided for @setupAcademicPairedPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Read-only. Credentials stay in secure storage and sync only in your encrypted account snapshot.'**
  String get setupAcademicPairedPrivacy;

  /// No description provided for @setupPortalSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Recommended · username and password'**
  String get setupPortalSubtitle;

  /// No description provided for @setupPortalUsername.
  ///
  /// In en, this message translates to:
  /// **'Portal username or ISEP email'**
  String get setupPortalUsername;

  /// No description provided for @setupPortalUsernameHelp.
  ///
  /// In en, this message translates to:
  /// **'Username and password are both required on the first connection.'**
  String get setupPortalUsernameHelp;

  /// No description provided for @setupPortalPassword.
  ///
  /// In en, this message translates to:
  /// **'Portal password'**
  String get setupPortalPassword;

  /// No description provided for @setupPortalPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Same password used at portal.isep.ipp.pt'**
  String get setupPortalPasswordHint;

  /// No description provided for @setupMoodleSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Optional · ISEP username and password'**
  String get setupMoodleSubtitle;

  /// No description provided for @setupUsePortalCredentials.
  ///
  /// In en, this message translates to:
  /// **'Use Portal credentials'**
  String get setupUsePortalCredentials;

  /// No description provided for @setupMoodleUsername.
  ///
  /// In en, this message translates to:
  /// **'Moodle username or ISEP email'**
  String get setupMoodleUsername;

  /// No description provided for @setupMoodleUsernameHint.
  ///
  /// In en, this message translates to:
  /// **'Usually the same username as the Portal'**
  String get setupMoodleUsernameHint;

  /// No description provided for @setupMoodlePassword.
  ///
  /// In en, this message translates to:
  /// **'Moodle password'**
  String get setupMoodlePassword;

  /// No description provided for @setupMoodlePasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Leave blank to connect later'**
  String get setupMoodlePasswordHint;

  /// No description provided for @setupMoodleTokenHelp.
  ///
  /// In en, this message translates to:
  /// **'ClassSync exchanges these credentials for a Moodle app token. It stores only the token and clears the password from the form.'**
  String get setupMoodleTokenHelp;

  /// No description provided for @setupConnectLater.
  ///
  /// In en, this message translates to:
  /// **'You can connect or replace either source later from Academic → Connections.'**
  String get setupConnectLater;

  /// No description provided for @setupAccountEyebrow.
  ///
  /// In en, this message translates to:
  /// **'YOUR ACCOUNT'**
  String get setupAccountEyebrow;

  /// No description provided for @setupAccountRestoreTitle.
  ///
  /// In en, this message translates to:
  /// **'Restore your study desk.'**
  String get setupAccountRestoreTitle;

  /// No description provided for @setupAccountNewTitle.
  ///
  /// In en, this message translates to:
  /// **'Keep each person separate.'**
  String get setupAccountNewTitle;

  /// No description provided for @setupAccountDescription.
  ///
  /// In en, this message translates to:
  /// **'One private account connects your own PCs and phone. Other people create their own account, keys, Notion workspace, and queue.'**
  String get setupAccountDescription;

  /// No description provided for @setupAccountName.
  ///
  /// In en, this message translates to:
  /// **'Your name'**
  String get setupAccountName;

  /// No description provided for @setupAccountNameHint.
  ///
  /// In en, this message translates to:
  /// **'Name shown across your ClassSync devices'**
  String get setupAccountNameHint;

  /// No description provided for @setupAccountNew.
  ///
  /// In en, this message translates to:
  /// **'New account'**
  String get setupAccountNew;

  /// No description provided for @setupAccountJoin.
  ///
  /// In en, this message translates to:
  /// **'Join mine'**
  String get setupAccountJoin;

  /// No description provided for @setupAccountRecoveryHelp.
  ///
  /// In en, this message translates to:
  /// **'Use your recovery code to restore saved API keys and Notion mappings. No registration token needed. Manual evaluations and grades, standalone tasks and other local-only data cannot be recovered with this code. Keep the original app data.'**
  String get setupAccountRecoveryHelp;

  /// No description provided for @setupAccountCode.
  ///
  /// In en, this message translates to:
  /// **'Recovery code from your first device'**
  String get setupAccountCode;

  /// No description provided for @setupCustomRelay.
  ///
  /// In en, this message translates to:
  /// **'Custom relay (optional)'**
  String get setupCustomRelay;

  /// No description provided for @setupRelayUrl.
  ///
  /// In en, this message translates to:
  /// **'Relay URL'**
  String get setupRelayUrl;

  /// No description provided for @setupJoinAccount.
  ///
  /// In en, this message translates to:
  /// **'Join account'**
  String get setupJoinAccount;

  /// No description provided for @setupCreateAccount.
  ///
  /// In en, this message translates to:
  /// **'Create private account'**
  String get setupCreateAccount;

  /// No description provided for @setupAccountRecoveryTitle.
  ///
  /// In en, this message translates to:
  /// **'Account recovery'**
  String get setupAccountRecoveryTitle;

  /// No description provided for @setupAccountSaveCodeHelp.
  ///
  /// In en, this message translates to:
  /// **'Save this recovery code before continuing. It restores account identity and decrypts account configuration on another device. It does not back up manual academic records or local-only content.'**
  String get setupAccountSaveCodeHelp;

  /// No description provided for @setupCopyRecoveryCode.
  ///
  /// In en, this message translates to:
  /// **'Copy recovery code'**
  String get setupCopyRecoveryCode;

  /// No description provided for @setupRecoveryCodeSecurity.
  ///
  /// In en, this message translates to:
  /// **'Save the recovery code in a password manager. The relay cannot decrypt your synced API keys or settings.'**
  String get setupRecoveryCodeSecurity;

  /// No description provided for @recoveryScopeWarning.
  ///
  /// In en, this message translates to:
  /// **'A recovery code is not a full backup: manual grades, manual evaluations and local tasks are not recovered. In-app academic backup and restore are not available yet. Keep the original app data.'**
  String get recoveryScopeWarning;

  /// No description provided for @recoveryAccountNoAccount.
  ///
  /// In en, this message translates to:
  /// **'No ClassSync account'**
  String get recoveryAccountNoAccount;

  /// No description provided for @recoveryAccountJoinHelp.
  ///
  /// In en, this message translates to:
  /// **'Join your existing account with its recovery code, or create one for your devices on a fresh profile. Each person should use a different local profile.'**
  String get recoveryAccountJoinHelp;

  /// No description provided for @recoveryAccountConnectedHelp.
  ///
  /// In en, this message translates to:
  /// **'The relay stores encrypted snapshots. Keep the recovery code private: it can join another device and decrypt your keys.'**
  String get recoveryAccountConnectedHelp;

  /// No description provided for @recoveryScopeFollowingTitle.
  ///
  /// In en, this message translates to:
  /// **'What follows you'**
  String get recoveryScopeFollowingTitle;

  /// No description provided for @recoveryScopeSynced.
  ///
  /// In en, this message translates to:
  /// **'Saved account configuration: Fireflies sources, Gemini and Notion keys, Notion mappings, Moodle token, Portal login and synced preferences. After a successful device sync, up to 500 job metadata entries and 500 lecture-derived tasks from the encrypted snapshot can also be recovered.'**
  String get recoveryScopeSynced;

  /// No description provided for @recoveryScopeLocalTitle.
  ///
  /// In en, this message translates to:
  /// **'What stays on this device'**
  String get recoveryScopeLocalTitle;

  /// No description provided for @recoveryScopeLocal.
  ///
  /// In en, this message translates to:
  /// **'Manual evaluations and grades, standalone tasks, imported academic caches and history stay on this device. So do Windows start-up, Android background behavior, local notifications, cached transcripts and full generated content. Published Notion pages remain in Notion.'**
  String get recoveryScopeLocal;

  /// No description provided for @recoveryScopeDataActionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Disconnect and local purge'**
  String get recoveryScopeDataActionsTitle;

  /// No description provided for @recoveryScopeDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Local disconnect removes this device\'s account access and decryption key, not records, source credentials or cloud snapshots. Other devices remain connected. It cannot revoke a lost device or delete the account.'**
  String get recoveryScopeDisconnect;

  /// No description provided for @recoveryJoinWithCode.
  ///
  /// In en, this message translates to:
  /// **'Join with a code'**
  String get recoveryJoinWithCode;

  /// No description provided for @recoveryJoinTitle.
  ///
  /// In en, this message translates to:
  /// **'Join your ClassSync account'**
  String get recoveryJoinTitle;

  /// No description provided for @recoveryCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Recovery code'**
  String get recoveryCodeLabel;

  /// No description provided for @recoveryJoinAction.
  ///
  /// In en, this message translates to:
  /// **'Join'**
  String get recoveryJoinAction;

  /// No description provided for @recoveryDisconnectDevice.
  ///
  /// In en, this message translates to:
  /// **'Disconnect this device'**
  String get recoveryDisconnectDevice;

  /// No description provided for @recoveryDisconnectRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry local disconnect'**
  String get recoveryDisconnectRetry;

  /// No description provided for @recoveryDisconnectTitle.
  ///
  /// In en, this message translates to:
  /// **'Disconnect this device?'**
  String get recoveryDisconnectTitle;

  /// No description provided for @recoveryDisconnectStart.
  ///
  /// In en, this message translates to:
  /// **'Remove this device’s local account access and decryption key.'**
  String get recoveryDisconnectStart;

  /// No description provided for @recoveryDisconnectFinish.
  ///
  /// In en, this message translates to:
  /// **'Finish removing the remaining local account access and decryption key.'**
  String get recoveryDisconnectFinish;

  /// No description provided for @recoveryDisconnectDetails.
  ///
  /// In en, this message translates to:
  /// **'Local records and source credentials stay on this device. Cloud snapshots and other devices are unchanged; this is not account deletion or remote revocation.\n\nSave your recovery code in a password manager before disconnecting. You need that code to rejoin this account.'**
  String get recoveryDisconnectDetails;

  /// No description provided for @recoveryDisconnectAction.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get recoveryDisconnectAction;

  /// No description provided for @recoveryDisconnectDone.
  ///
  /// In en, this message translates to:
  /// **'This device is disconnected. Local data, the cloud account and other devices are unchanged.'**
  String get recoveryDisconnectDone;

  /// No description provided for @recoveryDisconnectChanged.
  ///
  /// In en, this message translates to:
  /// **'The local pairing changed. Review it before disconnecting.'**
  String get recoveryDisconnectChanged;

  /// No description provided for @recoveryDisconnectFailed.
  ///
  /// In en, this message translates to:
  /// **'Local disconnect could not be completed. Review the current account and retry.'**
  String get recoveryDisconnectFailed;

  /// No description provided for @recoveryPurgeTitle.
  ///
  /// In en, this message translates to:
  /// **'Purge stored lecture content'**
  String get recoveryPurgeTitle;

  /// No description provided for @recoveryPurgeHelp.
  ///
  /// In en, this message translates to:
  /// **'Remove stored transcripts, partial AI work and local summaries. Job metadata, academic records, the account and published Notion pages remain.'**
  String get recoveryPurgeHelp;

  /// No description provided for @recoveryPurgeConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Purge local lecture content?'**
  String get recoveryPurgeConfirmTitle;

  /// No description provided for @recoveryPurgeAction.
  ///
  /// In en, this message translates to:
  /// **'Purge'**
  String get recoveryPurgeAction;

  /// No description provided for @setupReadyEyebrow.
  ///
  /// In en, this message translates to:
  /// **'READY'**
  String get setupReadyEyebrow;

  /// No description provided for @setupLocalReadyTitle.
  ///
  /// In en, this message translates to:
  /// **'Your academic workspace is ready.'**
  String get setupLocalReadyTitle;

  /// No description provided for @setupLocalReadyDescription.
  ///
  /// In en, this message translates to:
  /// **'Your records stay on this device. No lecture services, account or relay are connected. If you skipped ISEP sources, connect them later in Settings. There is no in-app backup or restore. Keep this app\'s data; an account recovery code cannot recover these records.'**
  String get setupLocalReadyDescription;

  /// No description provided for @setupLocalReadyPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Local workspace only. Automatic lecture processing and cross-device account sync are not configured.'**
  String get setupLocalReadyPrivacy;

  /// No description provided for @setupStart.
  ///
  /// In en, this message translates to:
  /// **'Start setup'**
  String get setupStart;

  /// No description provided for @setupTestContinue.
  ///
  /// In en, this message translates to:
  /// **'Test & continue'**
  String get setupTestContinue;

  /// No description provided for @setupSaveSkip.
  ///
  /// In en, this message translates to:
  /// **'Save or skip'**
  String get setupSaveSkip;

  /// No description provided for @setupCheckRelayContinue.
  ///
  /// In en, this message translates to:
  /// **'Check relay & continue'**
  String get setupCheckRelayContinue;

  /// No description provided for @setupContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get setupContinue;

  /// No description provided for @setupFinish.
  ///
  /// In en, this message translates to:
  /// **'Finish setup'**
  String get setupFinish;

  /// No description provided for @setupBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get setupBack;

  /// No description provided for @setupProgress.
  ///
  /// In en, this message translates to:
  /// **'Setup progress'**
  String get setupProgress;

  /// No description provided for @setupRailTitle.
  ///
  /// In en, this message translates to:
  /// **'Setup syllabus'**
  String get setupRailTitle;

  /// No description provided for @setupRailPrivacyTitle.
  ///
  /// In en, this message translates to:
  /// **'Private by design'**
  String get setupRailPrivacyTitle;

  /// No description provided for @setupRailPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Device keys are stored securely. Pairing syncs encrypted setup, including provider credentials.'**
  String get setupRailPrivacy;

  /// No description provided for @setupStepWelcome.
  ///
  /// In en, this message translates to:
  /// **'Welcome'**
  String get setupStepWelcome;

  /// No description provided for @setupStepAcademic.
  ///
  /// In en, this message translates to:
  /// **'Academic'**
  String get setupStepAcademic;

  /// No description provided for @setupStepRelay.
  ///
  /// In en, this message translates to:
  /// **'Relay'**
  String get setupStepRelay;

  /// No description provided for @setupStepAccount.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get setupStepAccount;

  /// No description provided for @setupStepAutomation.
  ///
  /// In en, this message translates to:
  /// **'Automation'**
  String get setupStepAutomation;

  /// No description provided for @setupStepReady.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get setupStepReady;

  /// No description provided for @setupStepCompleted.
  ///
  /// In en, this message translates to:
  /// **'completed'**
  String get setupStepCompleted;

  /// No description provided for @setupStepCurrent.
  ///
  /// In en, this message translates to:
  /// **'current'**
  String get setupStepCurrent;

  /// No description provided for @setupStepUpcoming.
  ///
  /// In en, this message translates to:
  /// **'upcoming'**
  String get setupStepUpcoming;

  /// Accessible setup progress step label.
  ///
  /// In en, this message translates to:
  /// **'Step {index}, {label}, {status}'**
  String setupStepSemantics(int index, String label, String status);

  /// No description provided for @setupLocalIncompatible.
  ///
  /// In en, this message translates to:
  /// **'This workspace already has lecture or account setup. Continue the existing setup or use recovery instead.'**
  String get setupLocalIncompatible;

  /// No description provided for @setupLocalOwnershipFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not verify local workspace ownership. Try again.'**
  String get setupLocalOwnershipFailed;

  /// No description provided for @setupPortalBothFields.
  ///
  /// In en, this message translates to:
  /// **'Enter both Portal fields, or leave both blank to skip.'**
  String get setupPortalBothFields;

  /// No description provided for @setupMoodleBothFields.
  ///
  /// In en, this message translates to:
  /// **'Enter both Moodle fields, or leave both blank to skip.'**
  String get setupMoodleBothFields;

  /// No description provided for @restoreReviewTitle.
  ///
  /// In en, this message translates to:
  /// **'Backup preview'**
  String get restoreReviewTitle;

  /// No description provided for @restoreReviewOnly.
  ///
  /// In en, this message translates to:
  /// **'Review your choices. Nothing is changed on this screen.'**
  String get restoreReviewOnly;

  /// No description provided for @restoreReviewScope.
  ///
  /// In en, this message translates to:
  /// **'Manual evaluations, provisional grades and local tasks only. No account settings, credentials or imported records.'**
  String get restoreReviewScope;

  /// Dormant local backup review count; no data is applied.
  ///
  /// In en, this message translates to:
  /// **'{resolved} of {total} choices'**
  String restoreReviewProgress(int resolved, int total);

  /// No description provided for @restoreNeedsChoice.
  ///
  /// In en, this message translates to:
  /// **'Needs a choice'**
  String get restoreNeedsChoice;

  /// No description provided for @restoreAllRecords.
  ///
  /// In en, this message translates to:
  /// **'All records'**
  String get restoreAllRecords;

  /// Dormant local backup review count; no data is applied.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 conflict} other{{count} conflicts}}'**
  String restoreConflictCount(int count);

  /// Dormant local backup review count; no data is applied.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 new record} other{{count} new records}}'**
  String restoreIncomingCount(int count);

  /// Dormant local backup review count; no data is applied.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 unchanged record} other{{count} unchanged records}}'**
  String restoreUnchangedCount(int count);

  /// Dormant local backup review count; no data is applied.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 existing record preserved} other{{count} existing records preserved}}'**
  String restoreTargetOnlyCount(int count);

  /// No description provided for @restoreConflictLabel.
  ///
  /// In en, this message translates to:
  /// **'Conflict'**
  String get restoreConflictLabel;

  /// No description provided for @restoreIncomingLabel.
  ///
  /// In en, this message translates to:
  /// **'New record'**
  String get restoreIncomingLabel;

  /// No description provided for @restoreUnchangedLabel.
  ///
  /// In en, this message translates to:
  /// **'Unchanged'**
  String get restoreUnchangedLabel;

  /// No description provided for @restoreTargetOnlyLabel.
  ///
  /// In en, this message translates to:
  /// **'Existing record preserved'**
  String get restoreTargetOnlyLabel;

  /// No description provided for @restoreCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current record'**
  String get restoreCurrent;

  /// No description provided for @restoreBackup.
  ///
  /// In en, this message translates to:
  /// **'Backup record'**
  String get restoreBackup;

  /// No description provided for @restoreAllFields.
  ///
  /// In en, this message translates to:
  /// **'View all fields'**
  String get restoreAllFields;

  /// No description provided for @restoreKeepCurrent.
  ///
  /// In en, this message translates to:
  /// **'Keep current'**
  String get restoreKeepCurrent;

  /// No description provided for @restoreUseBackup.
  ///
  /// In en, this message translates to:
  /// **'Use backup version'**
  String get restoreUseBackup;

  /// No description provided for @restoreSkip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get restoreSkip;

  /// No description provided for @restoreChooseSubject.
  ///
  /// In en, this message translates to:
  /// **'Choose the subject association'**
  String get restoreChooseSubject;

  /// No description provided for @restoreUnlinked.
  ///
  /// In en, this message translates to:
  /// **'Leave unlinked'**
  String get restoreUnlinked;

  /// No description provided for @restoreHintWarning.
  ///
  /// In en, this message translates to:
  /// **'A backup reference is not a verified association.'**
  String get restoreHintWarning;

  /// No description provided for @restoreNoVerifiedSubjects.
  ///
  /// In en, this message translates to:
  /// **'There are no verified subjects to link.'**
  String get restoreNoVerifiedSubjects;

  /// No description provided for @restoreBlockedRecord.
  ///
  /// In en, this message translates to:
  /// **'This record cannot be used in this review.'**
  String get restoreBlockedRecord;

  /// Dormant local backup review count; no data is applied.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 choice remains.} other{{count} choices remain.}}'**
  String restoreMissingChoices(int count);

  /// Dormant local backup review count; no data is applied.
  ///
  /// In en, this message translates to:
  /// **'New records selected: {count} / {slots}'**
  String restoreCapacityCount(int count, int slots);

  /// No description provided for @restoreCapacityError.
  ///
  /// In en, this message translates to:
  /// **'Too many additions for the supplied limit. Change a choice.'**
  String get restoreCapacityError;

  /// No description provided for @restoreStale.
  ///
  /// In en, this message translates to:
  /// **'The data for this review changed. Compare again.'**
  String get restoreStale;

  /// No description provided for @restoreUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This review is unavailable for the supplied workspace or subject list.'**
  String get restoreUnavailable;

  /// No description provided for @restoreReviewInvalid.
  ///
  /// In en, this message translates to:
  /// **'These choices cannot be reviewed. Check the records.'**
  String get restoreReviewInvalid;

  /// No description provided for @restoreCompareAgain.
  ///
  /// In en, this message translates to:
  /// **'Compare again'**
  String get restoreCompareAgain;

  /// No description provided for @restoreReviewAction.
  ///
  /// In en, this message translates to:
  /// **'Review choices'**
  String get restoreReviewAction;

  /// No description provided for @restoreReviewedTitle.
  ///
  /// In en, this message translates to:
  /// **'Choices reviewed'**
  String get restoreReviewedTitle;

  /// No description provided for @restoreNothingChanged.
  ///
  /// In en, this message translates to:
  /// **'Nothing was changed.'**
  String get restoreNothingChanged;

  /// No description provided for @restoreBackToChoices.
  ///
  /// In en, this message translates to:
  /// **'Back to choices'**
  String get restoreBackToChoices;

  /// No description provided for @restoreClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get restoreClose;

  /// No description provided for @restoreClosedTitle.
  ///
  /// In en, this message translates to:
  /// **'Review closed'**
  String get restoreClosedTitle;

  /// No description provided for @restoreNoActionable.
  ///
  /// In en, this message translates to:
  /// **'No choices are needed. Existing records stay preserved.'**
  String get restoreNoActionable;

  /// No description provided for @restoreNoValue.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get restoreNoValue;

  /// No description provided for @restoreEmptyText.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get restoreEmptyText;

  /// No description provided for @restoreReference.
  ///
  /// In en, this message translates to:
  /// **'Unverified subject reference'**
  String get restoreReference;

  /// No description provided for @restoreStart.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get restoreStart;

  /// No description provided for @restoreEnd.
  ///
  /// In en, this message translates to:
  /// **'End'**
  String get restoreEnd;

  /// No description provided for @restoreDue.
  ///
  /// In en, this message translates to:
  /// **'Deadline'**
  String get restoreDue;

  /// No description provided for @restoreLocation.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get restoreLocation;

  /// No description provided for @restoreReminder.
  ///
  /// In en, this message translates to:
  /// **'Reminder (minutes)'**
  String get restoreReminder;

  /// No description provided for @restoreAcademicYear.
  ///
  /// In en, this message translates to:
  /// **'Academic year'**
  String get restoreAcademicYear;

  /// No description provided for @restoreGrade.
  ///
  /// In en, this message translates to:
  /// **'Provisional grade'**
  String get restoreGrade;

  /// No description provided for @restoreWeightFraction.
  ///
  /// In en, this message translates to:
  /// **'Stored weight fraction'**
  String get restoreWeightFraction;

  /// No description provided for @restoreMinimum.
  ///
  /// In en, this message translates to:
  /// **'Minimum grade'**
  String get restoreMinimum;

  /// No description provided for @restoreTaskStatus.
  ///
  /// In en, this message translates to:
  /// **'Task status'**
  String get restoreTaskStatus;

  /// No description provided for @restoreTaskPending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get restoreTaskPending;

  /// No description provided for @restoreTaskCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get restoreTaskCompleted;

  /// No description provided for @restoreTaskDismissed.
  ///
  /// In en, this message translates to:
  /// **'Dismissed'**
  String get restoreTaskDismissed;

  /// No description provided for @restoreFieldRecordId.
  ///
  /// In en, this message translates to:
  /// **'Record identity'**
  String get restoreFieldRecordId;

  /// No description provided for @restoreAssessmentComponent.
  ///
  /// In en, this message translates to:
  /// **'Assessment component'**
  String get restoreAssessmentComponent;

  /// Explicit linking action referring to a supplied verified subject display label, distinct from leave unlinked.
  ///
  /// In en, this message translates to:
  /// **'Link to “{label}”'**
  String restoreLinkVerifiedSubject(String label);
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
