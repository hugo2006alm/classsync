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
      'Your records stay on this device. Lecture automation and account sync are not configured. There is no in-app backup or restore. Keep this app\'s data. An account recovery code cannot recover these records.';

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
  String get taskChangedReopen =>
      'This task has changed. Close and reopen it before editing.';

  @override
  String get evaluationReminderChangedReopen =>
      'This evaluation has changed. Reopen it before setting a reminder.';

  @override
  String get evaluationReminderSaveFailed => 'Could not update this reminder.';

  @override
  String get evaluationReminderDefaultsPartial =>
      'Could not update all reminders. Review the current choices and try again.';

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

  @override
  String get setupWelcomeEyebrow => 'WELCOME TO YOUR STUDY DESK';

  @override
  String get setupWelcomeTitle => 'From lecture to study notes, quietly.';

  @override
  String get setupWelcomeDescription =>
      'Use your academic workspace on its own, or connect lecture automation to turn completed Fireflies lectures into Notion study notes.';

  @override
  String get setupLocalOnly => 'Academic workspace only';

  @override
  String get setupLocalOnlyHelp =>
      'Timetable, grades, tasks. No AI/relay; no in-app backup.';

  @override
  String get setupRecovery => 'Use recovery code';

  @override
  String get setupRecoveryHelp =>
      'Already have an account? Restore saved setup, not a full data backup.';

  @override
  String get setupLectureGuide => 'For lecture automation, have these ready';

  @override
  String get setupGuideFireflies => 'A Fireflies API key';

  @override
  String get setupGuideGemini => 'A Gemini API key';

  @override
  String get setupGuideNotion =>
      'A Notion integration token and the ISEP page shared with it';

  @override
  String get setupLectureDataNotice =>
      'Lecture automation sends transcript content and related context to Gemini and publishes generated summaries to Notion. Only process recordings you are authorized to use, and check provider eligibility and terms.';

  @override
  String get setupRelayRegistration =>
      'Registration depends on the selected relay. It may allow open registration or require an invite or setup token. If unavailable, account creation cannot continue.';

  @override
  String get setupRelayPolicyCheck =>
      'Registration policy is checked before account creation.';

  @override
  String get setupPrivacyDisclosure =>
      'Keys are stored in the device\'s secure storage. If you pair devices, provider credentials and selected job/task data, including titles and task descriptions, also travel in encrypted account snapshots. The relay handles webhook and sync metadata.';

  @override
  String get setupAcademicEyebrow => 'ACADEMIC SOURCES · OPTIONAL';

  @override
  String get setupAcademicTitle => 'Connect your academic sources.';

  @override
  String get setupAcademicLocalDescription =>
      'Connect either read-only source now or do it later from Settings. Tasks and manual assessments work without ISEP.';

  @override
  String get setupAcademicFullDescription =>
      'Optional: import your timetable and grades. Tasks and manual assessments work without ISEP.';

  @override
  String get setupAcademicToggle => 'Use ISEP Portal and Moodle';

  @override
  String get setupAcademicToggleHelp =>
      'See your timetable and grades from Portal, and assignments from Moodle. You can connect later.';

  @override
  String get setupAcademicLocalPrivacy =>
      'Read-only. Credentials are stored securely on this device only.';

  @override
  String get setupAcademicPairedPrivacy =>
      'Read-only. Credentials stay in secure storage and sync only in your encrypted account snapshot.';

  @override
  String get setupPortalSubtitle => 'Recommended · username and password';

  @override
  String get setupPortalUsername => 'Portal username or ISEP email';

  @override
  String get setupPortalUsernameHelp =>
      'Username and password are both required on the first connection.';

  @override
  String get setupPortalPassword => 'Portal password';

  @override
  String get setupPortalPasswordHint =>
      'Same password used at portal.isep.ipp.pt';

  @override
  String get setupMoodleSubtitle => 'Optional · ISEP username and password';

  @override
  String get setupUsePortalCredentials => 'Use Portal credentials';

  @override
  String get setupMoodleUsername => 'Moodle username or ISEP email';

  @override
  String get setupMoodleUsernameHint =>
      'Usually the same username as the Portal';

  @override
  String get setupMoodlePassword => 'Moodle password';

  @override
  String get setupMoodlePasswordHint => 'Leave blank to connect later';

  @override
  String get setupMoodleTokenHelp =>
      'ClassSync exchanges these credentials for a Moodle app token. It stores only the token and clears the password from the form.';

  @override
  String get setupConnectLater =>
      'You can connect or replace either source later from Academic → Connections.';

  @override
  String get setupAccountEyebrow => 'YOUR ACCOUNT';

  @override
  String get setupAccountRestoreTitle => 'Restore your study desk.';

  @override
  String get setupAccountNewTitle => 'Keep each person separate.';

  @override
  String get setupAccountDescription =>
      'One private account connects your own PCs and phone. Other people create their own account, keys, Notion workspace, and queue.';

  @override
  String get setupAccountName => 'Your name';

  @override
  String get setupAccountNameHint => 'Name shown across your ClassSync devices';

  @override
  String get setupAccountNew => 'New account';

  @override
  String get setupAccountJoin => 'Join mine';

  @override
  String get setupAccountRecoveryHelp =>
      'Use your recovery code to restore saved API keys and Notion mappings. No registration token needed. Manual evaluations and grades, standalone tasks and other local-only data cannot be recovered with this code. Keep the original app data.';

  @override
  String get setupAccountCode => 'Recovery code from your first device';

  @override
  String get setupCustomRelay => 'Custom relay (optional)';

  @override
  String get setupRelayUrl => 'Relay URL';

  @override
  String get setupJoinAccount => 'Join account';

  @override
  String get setupCreateAccount => 'Create private account';

  @override
  String get setupAccountRecoveryTitle => 'Account recovery';

  @override
  String get setupAccountSaveCodeHelp =>
      'Save this recovery code before continuing. It restores account identity and decrypts account configuration on another device. It does not back up manual academic records or local-only content.';

  @override
  String get setupCopyRecoveryCode => 'Copy recovery code';

  @override
  String get setupRecoveryCodeSecurity =>
      'Save the recovery code in a password manager. The relay cannot decrypt your synced API keys or settings.';

  @override
  String get recoveryScopeWarning =>
      'A recovery code is not a full backup: manual grades, manual evaluations and local tasks are not recovered. In-app academic backup and restore are not available yet. Keep the original app data.';

  @override
  String get recoveryAccountNoAccount => 'No ClassSync account';

  @override
  String get recoveryAccountJoinHelp =>
      'Join your existing account with its recovery code, or create one for your devices on a fresh profile. Each person should use a different local profile.';

  @override
  String get recoveryAccountConnectedHelp =>
      'The relay stores encrypted snapshots. Keep the recovery code private: it can join another device and decrypt your keys.';

  @override
  String get recoveryScopeFollowingTitle => 'What follows you';

  @override
  String get recoveryScopeSynced =>
      'Saved account configuration: Fireflies sources, Gemini and Notion keys, Notion mappings, Moodle token, Portal login and synced preferences. After a successful device sync, up to 500 job metadata entries and 500 lecture-derived tasks from the encrypted snapshot can also be recovered.';

  @override
  String get recoveryScopeLocalTitle => 'What stays on this device';

  @override
  String get recoveryScopeLocal =>
      'Manual evaluations and grades, standalone tasks, imported academic caches and history stay on this device. So do Windows start-up, Android background behavior, local notifications, cached transcripts and full generated content. Published Notion pages remain in Notion.';

  @override
  String get recoveryScopeDataActionsTitle => 'Disconnect and local purge';

  @override
  String get recoveryScopeDisconnect =>
      'Local disconnect removes this device\'s account access and decryption key, not records, source credentials or cloud snapshots. Other devices remain connected. It cannot revoke a lost device or delete the account.';

  @override
  String get recoveryJoinWithCode => 'Join with a code';

  @override
  String get recoveryJoinTitle => 'Join your ClassSync account';

  @override
  String get recoveryCodeLabel => 'Recovery code';

  @override
  String get recoveryJoinAction => 'Join';

  @override
  String get recoveryDisconnectDevice => 'Disconnect this device';

  @override
  String get recoveryDisconnectRetry => 'Retry local disconnect';

  @override
  String get recoveryDisconnectTitle => 'Disconnect this device?';

  @override
  String get recoveryDisconnectStart =>
      'Remove this device’s local account access and decryption key.';

  @override
  String get recoveryDisconnectFinish =>
      'Finish removing the remaining local account access and decryption key.';

  @override
  String get recoveryDisconnectDetails =>
      'Local records and source credentials stay on this device. Cloud snapshots and other devices are unchanged; this is not account deletion or remote revocation.\n\nSave your recovery code in a password manager before disconnecting. You need that code to rejoin this account.';

  @override
  String get recoveryDisconnectAction => 'Disconnect';

  @override
  String get recoveryDisconnectDone =>
      'This device is disconnected. Local data, the cloud account and other devices are unchanged.';

  @override
  String get recoveryDisconnectChanged =>
      'The local pairing changed. Review it before disconnecting.';

  @override
  String get recoveryDisconnectFailed =>
      'Local disconnect could not be completed. Review the current account and retry.';

  @override
  String get recoveryPurgeTitle => 'Purge stored lecture content';

  @override
  String get recoveryPurgeHelp =>
      'Remove stored transcripts, partial AI work and local summaries. Job metadata, academic records, the account and published Notion pages remain.';

  @override
  String get recoveryPurgeConfirmTitle => 'Purge local lecture content?';

  @override
  String get recoveryPurgeAction => 'Purge';

  @override
  String get setupReadyEyebrow => 'READY';

  @override
  String get setupLocalReadyTitle => 'Your academic workspace is ready.';

  @override
  String get setupLocalReadyDescription =>
      'Your records stay on this device. No lecture services, account or relay are connected. If you skipped ISEP sources, connect them later in Settings. There is no in-app backup or restore. Keep this app\'s data; an account recovery code cannot recover these records.';

  @override
  String get setupLocalReadyPrivacy =>
      'Local workspace only. Automatic lecture processing and cross-device account sync are not configured.';

  @override
  String get setupStart => 'Start setup';

  @override
  String get setupTestContinue => 'Test & continue';

  @override
  String get setupSaveSkip => 'Save or skip';

  @override
  String get setupCheckRelayContinue => 'Check relay & continue';

  @override
  String get setupContinue => 'Continue';

  @override
  String get setupFinish => 'Finish setup';

  @override
  String get setupBack => 'Back';

  @override
  String get setupProgress => 'Setup progress';

  @override
  String get setupRailTitle => 'Setup syllabus';

  @override
  String get setupRailPrivacyTitle => 'Private by design';

  @override
  String get setupRailPrivacy =>
      'Device keys are stored securely. Pairing syncs encrypted setup, including provider credentials.';

  @override
  String get setupStepWelcome => 'Welcome';

  @override
  String get setupStepAcademic => 'Academic';

  @override
  String get setupStepRelay => 'Relay';

  @override
  String get setupStepAccount => 'Account';

  @override
  String get setupStepAutomation => 'Automation';

  @override
  String get setupStepReady => 'Ready';

  @override
  String get setupStepCompleted => 'completed';

  @override
  String get setupStepCurrent => 'current';

  @override
  String get setupStepUpcoming => 'upcoming';

  @override
  String setupStepSemantics(int index, String label, String status) {
    return 'Step $index, $label, $status';
  }

  @override
  String get setupLocalIncompatible =>
      'This workspace already has lecture or account setup. Continue the existing setup or use recovery instead.';

  @override
  String get setupLocalOwnershipFailed =>
      'Could not verify local workspace ownership. Try again.';

  @override
  String get setupPortalBothFields =>
      'Enter both Portal fields, or leave both blank to skip.';

  @override
  String get setupMoodleBothFields =>
      'Enter both Moodle fields, or leave both blank to skip.';

  @override
  String get restoreReviewTitle => 'Backup preview';

  @override
  String get restoreReviewOnly =>
      'Review your choices. Nothing is changed on this screen.';

  @override
  String get restoreReviewScope =>
      'Manual evaluations, provisional grades and local tasks only. No account settings, credentials or imported records.';

  @override
  String restoreReviewProgress(int resolved, int total) {
    return '$resolved of $total choices';
  }

  @override
  String get restoreNeedsChoice => 'Needs a choice';

  @override
  String get restoreAllRecords => 'All records';

  @override
  String restoreConflictCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count conflicts',
      one: '1 conflict',
    );
    return '$_temp0';
  }

  @override
  String restoreIncomingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new records',
      one: '1 new record',
    );
    return '$_temp0';
  }

  @override
  String restoreUnchangedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count unchanged records',
      one: '1 unchanged record',
    );
    return '$_temp0';
  }

  @override
  String restoreTargetOnlyCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count existing records preserved',
      one: '1 existing record preserved',
    );
    return '$_temp0';
  }

  @override
  String get restoreConflictLabel => 'Conflict';

  @override
  String get restoreIncomingLabel => 'New record';

  @override
  String get restoreUnchangedLabel => 'Unchanged';

  @override
  String get restoreTargetOnlyLabel => 'Existing record preserved';

  @override
  String get restoreCurrent => 'Current record';

  @override
  String get restoreBackup => 'Backup record';

  @override
  String get restoreAllFields => 'View all fields';

  @override
  String get restoreKeepCurrent => 'Keep current';

  @override
  String get restoreUseBackup => 'Use backup version';

  @override
  String get restoreSkip => 'Skip';

  @override
  String get restoreChooseSubject => 'Choose the subject association';

  @override
  String get restoreUnlinked => 'Leave unlinked';

  @override
  String get restoreHintWarning =>
      'A backup reference is not a verified association.';

  @override
  String get restoreNoVerifiedSubjects =>
      'There are no verified subjects to link.';

  @override
  String get restoreBlockedRecord =>
      'This record cannot be used in this review.';

  @override
  String restoreMissingChoices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count choices remain.',
      one: '1 choice remains.',
    );
    return '$_temp0';
  }

  @override
  String restoreCapacityCount(int count, int slots) {
    return 'New records selected: $count / $slots';
  }

  @override
  String get restoreCapacityError =>
      'Too many additions for the supplied limit. Change a choice.';

  @override
  String get restoreStale => 'The data for this review changed. Compare again.';

  @override
  String get restoreUnavailable =>
      'This review is unavailable for the supplied workspace or subject list.';

  @override
  String get restoreReviewInvalid =>
      'These choices cannot be reviewed. Check the records.';

  @override
  String get restoreCompareAgain => 'Compare again';

  @override
  String get restoreReviewAction => 'Review choices';

  @override
  String get restoreReviewedTitle => 'Choices reviewed';

  @override
  String get restoreNothingChanged => 'Nothing was changed.';

  @override
  String get restoreBackToChoices => 'Back to choices';

  @override
  String get restoreClose => 'Close';

  @override
  String get restoreClosedTitle => 'Review closed';

  @override
  String get restoreNoActionable =>
      'No choices are needed. Existing records stay preserved.';

  @override
  String get restoreNoValue => 'Not set';

  @override
  String get restoreEmptyText => 'Empty';

  @override
  String get restoreReference => 'Unverified subject reference';

  @override
  String get restoreStart => 'Start';

  @override
  String get restoreEnd => 'End';

  @override
  String get restoreDue => 'Deadline';

  @override
  String get restoreLocation => 'Location';

  @override
  String get restoreReminder => 'Reminder (minutes)';

  @override
  String get restoreAcademicYear => 'Academic year';

  @override
  String get restoreGrade => 'Provisional grade';

  @override
  String get restoreWeightFraction => 'Stored weight fraction';

  @override
  String get restoreMinimum => 'Minimum grade';

  @override
  String get restoreTaskStatus => 'Task status';

  @override
  String get restoreTaskPending => 'Pending';

  @override
  String get restoreTaskCompleted => 'Completed';

  @override
  String get restoreTaskDismissed => 'Dismissed';

  @override
  String get restoreFieldRecordId => 'Record identity';

  @override
  String get restoreAssessmentComponent => 'Assessment component';

  @override
  String restoreLinkVerifiedSubject(String label) {
    return 'Link to “$label”';
  }
}
