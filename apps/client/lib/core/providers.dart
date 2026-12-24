import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../features/sync/lecture_connectivity.dart';

import '../domain/academic/academic_models.dart';
import '../domain/academic/academic_hub_models.dart';
import '../domain/academic/portal_record_validation.dart';
import '../domain/academic/academic_hub_actions.dart';
import '../domain/settings/app_settings.dart';
import '../domain/settings/fireflies_connection.dart';
import '../domain/sync/sync_coordinator.dart';
import '../domain/sync/sync_models.dart';
import 'database/classsync_database.dart';
import 'academic/academic_sync_service.dart';
import 'academic/academic_research_service.dart';
import 'academic/manual_academic_snapshot_repository.dart';
import 'academic/manual_academic_workspace_controller.dart';
import 'sync/manual_academic_device_sync_service.dart';
import 'integrations/fireflies/fireflies_client.dart';
import 'integrations/gemini/gemini_client.dart';
import 'integrations/notion/notion_client.dart';
import 'integrations/moodle/moodle_client.dart';
import 'integrations/portal/isep_portal_client.dart';
import 'integrations/portal/strict_isep_portal_parser.dart';
import 'integrations/relay/relay_client.dart';
import 'integrations/relay/account_sync_client.dart';
import 'notifications/classsync_notification_service.dart';
import 'security/secure_credential_store.dart';
import 'sync/device_sync_service.dart';

extension AsyncValueCompatibility<T> on AsyncValue<T> {
  T? get valueOrNull => switch (this) {
    AsyncData<T>(:final value) => value,
    _ => null,
  };
}

final databaseProvider = Provider<ClassSyncDatabase>(
  (ref) => throw StateError('databaseProvider must be overridden at bootstrap'),
);

final credentialStoreProvider = Provider((ref) => SecureCredentialStore());
final credentialConfiguredProvider = FutureProvider.family<bool, CredentialKey>(
  (ref, key) => ref.watch(credentialStoreProvider).isConfigured(key),
);
final firefliesConnectionsProvider =
    FutureProvider<List<FirefliesConnectionSummary>>((ref) async {
      final connections = await ref
          .watch(credentialStoreProvider)
          .readFirefliesConnections();
      return connections.map((item) => item.summary).toList();
    });
final firefliesClientProvider = Provider((ref) => FirefliesClient());
final geminiClientProvider = Provider((ref) => GeminiClient());
final notionClientProvider = Provider((ref) => NotionClient());
final portalClientProvider = Provider<PortalAdapter>(
  (ref) => IsepPortalClient(parser: const StrictIsepPortalParser()),
);
final moodleClientProvider = Provider((ref) => MoodleClient());
final relayClientProvider = Provider((ref) => RelayClient());
final accountSyncClientProvider = Provider((ref) => AccountSyncClient());
final notificationServiceProvider = Provider(
  (ref) => ClassSyncNotificationService(),
);

final settingsProvider = StreamProvider<AppSettings>(
  (ref) => ref.watch(databaseProvider).watchSettings(),
);

final syncAccountProvider = FutureProvider<SyncAccount?>((ref) async {
  final database = ref.watch(databaseProvider);
  final client = ref.watch(accountSyncClientProvider);
  final credentials = ref.watch(credentialStoreProvider);
  // Observe mode transitions, but use the persisted state before reading
  // account material. readAccount can remove obsolete relay credentials.
  ref.watch(
    settingsProvider.select(
      (value) => value.valueOrNull?.isLocalAcademicOnly ?? false,
    ),
  );
  if ((await database.readSettings()).isLocalAcademicOnly) return null;
  return client.readAccount(credentials);
});

/// Internal review only. Never enable this until reminders, migration recovery,
/// overlays, pairing/backup transitions, and native QA have all passed.
/// Production defaults must not start academic sync or change the legacy UI.
final manualAcademicSyncPreviewProvider = Provider<bool>((ref) => false);

/// The test-only preview must never override a local-only workspace choice.
/// Until settings are known, keep the paired surface closed.
final manualAcademicWorkspaceEnabledProvider = Provider<bool>((ref) {
  return ref.watch(manualAcademicSyncPreviewProvider) &&
      ref.watch(settingsProvider).valueOrNull?.isLocalAcademicOnly == false;
});

final manualAcademicWorkspaceControllerProvider =
    Provider<ManualAcademicWorkspaceController>((ref) {
      final database = ref.watch(databaseProvider);
      final credentials = ref.watch(credentialStoreProvider);
      final repository = ManualAcademicSnapshotRepository(
        database: database,
        credentials: credentials,
      );
      return ManualAcademicWorkspaceController(
        database: database,
        credentials: credentials,
        repository: repository,
        sync: ManualAcademicDeviceSyncService(
          repository: repository,
          client: ref.watch(accountSyncClientProvider),
        ),
      );
    });

final Provider<DeviceSyncService> deviceSyncServiceProvider =
    Provider<DeviceSyncService>(
      (ref) => DeviceSyncService(
        beforeAcademicAccountChange: (portal) => ref
            .read(academicSyncServiceProvider)
            .cancelImportedReminders(portal: portal),
        database: ref.watch(databaseProvider),
        credentials: ref.watch(credentialStoreProvider),
        client: ref.watch(accountSyncClientProvider),
      ),
    );

final activeSubjectsProvider = StreamProvider<List<AcademicSubject>>(
  (ref) => ref.watch(databaseProvider).watchActiveSubjects(),
);

final subjectsProvider = StreamProvider<List<AcademicSubject>>(
  (ref) => ref.watch(databaseProvider).watchSubjects(),
);

final academicRecordsProvider = StreamProvider<List<AcademicRecord>>((ref) {
  final enabled =
      ref.watch(settingsProvider).valueOrNull?.academicIntegrationsEnabled ??
      false;
  return ref
      .watch(databaseProvider)
      .watchAcademicRecords()
      .map(
        (records) => records
            .where(
              (record) =>
                  !isInvalidPortalRecord(record) &&
                  (enabled || !isImportedAcademicSource(record.source)),
            )
            .toList(),
      );
});

final academicChangesProvider = StreamProvider<List<AcademicChangeRow>>(
  (ref) => ref.watch(databaseProvider).watchAcademicChanges(),
);

final Provider<AcademicSyncService> academicSyncServiceProvider =
    Provider<AcademicSyncService>((ref) {
      final service = AcademicSyncService(
        database: ref.watch(databaseProvider),
        credentials: ref.watch(credentialStoreProvider),
        portal: ref.watch(portalClientProvider),
        moodle: ref.watch(moodleClientProvider),
        onConnectionChanged: () {
          if (ref.mounted) ref.invalidate(academicConnectionStateProvider);
        },
        networkAvailable: () =>
            ref.read(lectureOfflineProvider).valueOrNull != true,
        notifications: ref.watch(notificationServiceProvider),
        synchronizeTasks: () async {
          final settings = await ref.read(databaseProvider).readSettings();
          if (!settings.isLocalAcademicOnly) {
            await ref.read(deviceSyncServiceProvider).synchronize();
          }
        },
      );
      ref.onDispose(service.dispose);
      return service;
    });

final academicHubActionsProvider = Provider<AcademicHubActions>(
  (ref) => ref.watch(academicSyncServiceProvider),
);

final academicRefreshProvider = StreamProvider<AcademicRefreshState>((
  ref,
) async* {
  final service = ref.watch(academicSyncServiceProvider);
  yield service.refreshState;
  yield* service.refreshUpdates;
});

final academicFreshnessProvider = FutureProvider.family<DateTime?, String>((
  ref,
  stage,
) {
  ref.watch(academicRefreshProvider);
  return ref.watch(databaseProvider).readCursor('academic_success_$stage');
});

final academicSectionHealthProvider =
    FutureProvider.family<AcademicSectionHealth, String>((ref, key) async {
      ref.watch(academicRefreshProvider);
      final db = ref.watch(databaseProvider);
      final isWeek = key.startsWith('academic_week_');
      final dates = await Future.wait([
        db.readCursor(isWeek ? key : 'academic_success_$key'),
        db.readCursor('academic_problem_$key'),
        if (key == 'examSchedule')
          db.readCursor('academic_partial_examSchedule'),
        if (key == 'moodle') db.readCursor('academic_partial_moodle'),
        if (key == 'examRegistrations')
          db.readCursor('academic_partial_examRegistrations'),
      ]);
      return AcademicSectionHealth(
        updated: dates[0],
        failed: dates[1],
        timetableChecked: key == 'examSchedule' ? dates[2] : null,
        moodlePartial: key == 'moodle' ? dates[2] : null,
        registrationPartial: key == 'examRegistrations' ? dates[2] : null,
        maxAge: academicRefreshAge(isWeek ? 'timetable' : key),
      );
    });

class AcademicConnectionState {
  const AcademicConnectionState({
    required this.portalConfigured,
    required this.moodleConfigured,
  });
  final bool portalConfigured;
  final bool moodleConfigured;
  bool get anyConfigured => portalConfigured || moodleConfigured;
}

final academicConnectionStateProvider = FutureProvider((ref) async {
  final store = ref.watch(credentialStoreProvider);
  final values = await Future.wait([
    store.isConfigured(CredentialKey.portalUsername),
    store.isConfigured(CredentialKey.portalPassword),
    store.isConfigured(CredentialKey.moodleToken),
  ]);
  return AcademicConnectionState(
    portalConfigured: values[0] && values[1],
    moodleConfigured: values[2],
  );
});

final academicResearchServiceProvider = Provider(
  (ref) => AcademicResearchService(
    database: ref.watch(databaseProvider),
    credentials: ref.watch(credentialStoreProvider),
    gemini: ref.watch(geminiClientProvider),
  ),
);

class NotionLibraryData {
  const NotionLibraryData({required this.summaries, required this.subjects});
  final List<NotionSummaryRecord> summaries;
  final Map<String, AcademicSubject> subjects;
}

final _notionLibraryBaseProvider = FutureProvider<NotionLibraryData>((
  ref,
) async {
  final settings = await ref.watch(settingsProvider.future);
  if (settings.isLocalAcademicOnly) {
    throw StateError('Lecture Library is not configured in this workspace.');
  }
  final token = await ref
      .watch(credentialStoreProvider)
      .read(CredentialKey.notionToken);
  final subjectsId = settings.notionSubjectsDataSourceId;
  final summariesId = settings.notionSummariesDataSourceId;
  if (token == null || subjectsId == null || summariesId == null) {
    throw StateError('Connect Notion and select both databases first.');
  }
  final notion = ref.watch(notionClientProvider);
  final values = await Future.wait([
    notion.querySubjects(token: token, dataSourceId: subjectsId),
    notion.querySummaries(token: token, dataSourceId: summariesId),
  ]);
  final subjects = values[0] as List<AcademicSubject>;
  return NotionLibraryData(
    subjects: {for (final subject in subjects) subject.notionId: subject},
    summaries: values[1] as List<NotionSummaryRecord>,
  );
});

final retiredNotionPageProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(databaseProvider).watchRetiredNotionPages(),
);

/// Old and not-yet-published pages are hidden from Library and class summaries
/// even if a cached remote response still lists them.
final hiddenNotionPagesProvider = FutureProvider<Set<String>>((ref) async {
  final jobState = ref.watch(syncJobsProvider);
  final retiredState = ref.watch(retiredNotionPageProvider);
  final jobsFuture = jobState.hasValue
      ? null
      : ref.watch(syncJobsProvider.future);
  final retiredFuture = retiredState.hasValue
      ? null
      : ref.watch(retiredNotionPageProvider.future);
  final jobs = jobState.valueOrNull ?? await jobsFuture!;
  final retired = retiredState.valueOrNull ?? await retiredFuture!;
  return {
    ...retired,
    for (final job in jobs)
      if (job.summaryReplacement case final journal?) ...{
        notionPageIdentity(journal.oldPageId),
        if (!journal.published && journal.newPageId != null)
          notionPageIdentity(journal.newPageId!),
      },
  };
});

final notionLibraryProvider = FutureProvider<NotionLibraryData>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  if (settings.isLocalAcademicOnly) {
    throw StateError('Lecture Library is not configured in this workspace.');
  }
  final baseFuture = ref.watch(_notionLibraryBaseProvider.future);
  final hiddenFuture = ref.watch(hiddenNotionPagesProvider.future);
  final base = await baseFuture;
  final hidden = await hiddenFuture;
  return NotionLibraryData(
    subjects: base.subjects,
    summaries: base.summaries
        .where((row) => !hidden.contains(notionPageIdentity(row.id)))
        .toList(),
  );
});

void refreshNotionLists(WidgetRef ref) {
  ref.invalidate(_notionLibraryBaseProvider);
  ref.invalidate(_notionSubjectSummariesBaseProvider);
}

final notionPageContentProvider =
    FutureProvider.family<List<NotionContentBlock>, String>((
      ref,
      pageId,
    ) async {
      final settings = await ref.watch(settingsProvider.future);
      if (settings.isLocalAcademicOnly) {
        throw StateError(
          'Lecture Library is not configured in this workspace.',
        );
      }
      final hiddenFuture = ref.watch(hiddenNotionPagesProvider.future);
      final credentialStore = ref.watch(credentialStoreProvider);
      final notion = ref.watch(notionClientProvider);
      if ((await hiddenFuture).contains(notionPageIdentity(pageId))) {
        throw StateError(
          'This summary is being replaced or has already been archived.',
        );
      }
      final token = await credentialStore.read(CredentialKey.notionToken);
      if (token == null) throw StateError('Connect Notion first.');
      return notion.readPageContent(token: token, pageId: pageId);
    });

final _notionSubjectSummariesBaseProvider =
    FutureProvider.family<List<NotionSummaryRecord>, String>((
      ref,
      subjectId,
    ) async {
      final settings = await ref.watch(settingsProvider.future);
      if (settings.isLocalAcademicOnly) return const [];
      final token = await ref
          .watch(credentialStoreProvider)
          .read(CredentialKey.notionToken);
      final summariesId = settings.notionSummariesDataSourceId;
      if (token == null ||
          token.isEmpty ||
          summariesId == null ||
          summariesId.isEmpty) {
        return const [];
      }
      return ref
          .watch(notionClientProvider)
          .queryRecentSummariesForSubject(
            token: token,
            dataSourceId: summariesId,
            subjectId: subjectId,
          );
    });

final notionSubjectSummariesProvider =
    FutureProvider.family<List<NotionSummaryRecord>, String>((
      ref,
      subjectId,
    ) async {
      final settings = await ref.watch(settingsProvider.future);
      if (settings.isLocalAcademicOnly) return const [];
      final pagesFuture = ref.watch(
        _notionSubjectSummariesBaseProvider(subjectId).future,
      );
      final hiddenFuture = ref.watch(hiddenNotionPagesProvider.future);
      final pages = await pagesFuture;
      final hidden = await hiddenFuture;
      return pages
          .where((row) => !hidden.contains(notionPageIdentity(row.id)))
          .toList();
    });

final syncJobsProvider = StreamProvider<List<SyncJob>>(
  (ref) => ref.watch(databaseProvider).watchJobs(),
);

final classificationCorrectionsProvider =
    StreamProvider<List<ClassificationCorrectionRow>>(
      (ref) => ref.watch(databaseProvider).watchCorrections(),
    );

final syncJobProvider = StreamProvider.family<SyncJob?, String>(
  (ref, id) => ref.watch(databaseProvider).watchJob(id),
);

final jobTimelineProvider =
    StreamProvider.family<List<JobTimelineEvent>, String>(
      (ref, id) => ref.watch(databaseProvider).watchJobEvents(id),
    );

final modelRetryPromptProvider = StateProvider<ModelRetryPrompt?>(
  (ref) => null,
);

final syncCoordinatorProvider = Provider(
  (ref) => SyncCoordinator(
    database: ref.watch(databaseProvider),
    credentials: ref.watch(credentialStoreProvider),
    fireflies: ref.watch(firefliesClientProvider),
    gemini: ref.watch(geminiClientProvider),
    notion: ref.watch(notionClientProvider),
    relay: ref.watch(relayClientProvider),
    notifier: ref.watch(notificationServiceProvider),
    onModelRetrySuggested: (prompt) {
      ref.read(modelRetryPromptProvider.notifier).state = prompt;
    },
  ),
);

class SyncController extends StateNotifier<AsyncValue<SyncRunResult?>> {
  SyncController(
    this._coordinator,
    this._deviceSync,
    this._academicSync,
    this._database,
  ) : super(const AsyncData(null));
  final ClassSyncDatabase _database;
  final SyncCoordinator _coordinator;
  final DeviceSyncService _deviceSync;
  final AcademicSyncService _academicSync;

  Future<void> run(SyncReason reason) async {
    if (state.isLoading) return;
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final settings = await _database.readSettings();
      if (settings.isLocalAcademicOnly) {
        // Academic refresh has its own source status and result. Do not
        // construct a misleading empty lecture queue result or synchronize
        // an account/lecture pipeline for a local workspace.
        if (reason != SyncReason.firefliesWebhook &&
            reason != SyncReason.mobileBackground) {
          await _academicSync.synchronize(force: reason == SyncReason.manual);
        }
        return null;
      }
      Future<void> synchronizeAccountState() async {
        try {
          await _deviceSync.synchronize();
        } catch (_) {
          // Cloud state is an optional accelerator; lecture processing remains local-first.
        }
      }

      await synchronizeAccountState();
      final academic = _academicSync
          .synchronize(force: reason == SyncReason.manual)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {});
      final result = await _coordinator.run(
        reason,
        onQueueCheckpoint: synchronizeAccountState,
      );
      await academic;
      await synchronizeAccountState();
      return result;
    });
  }
}

final syncControllerProvider =
    StateNotifierProvider<SyncController, AsyncValue<SyncRunResult?>>(
      (ref) => SyncController(
        ref.watch(syncCoordinatorProvider),
        ref.watch(deviceSyncServiceProvider),
        ref.watch(academicSyncServiceProvider),
        ref.watch(databaseProvider),
      ),
    );

class SettingsController {
  const SettingsController(
    this._database,
    this._deviceSync,
    this._academicSync,
  );
  final ClassSyncDatabase _database;
  final DeviceSyncService _deviceSync;
  final AcademicSyncService _academicSync;

  Future<void> save(AppSettings settings) async {
    final current = await _database.readSettings();
    if (settings.isLocalAcademicOnly != current.isLocalAcademicOnly) {
      throw const FormatException(
        'Workspace mode changes require explicit setup.',
      );
    }
    await _database.saveSettings(settings);
    if (settings.isLocalAcademicOnly) return;
    if (!settings.academicIntegrationsEnabled) {
      await _academicSync.synchronize(force: true);
    }
    try {
      await _deviceSync.pushConfiguration();
    } catch (_) {
      // Settings remain saved locally and are retried by the next sync.
    }
  }
}

final settingsControllerProvider = Provider(
  (ref) => SettingsController(
    ref.watch(databaseProvider),
    ref.watch(deviceSyncServiceProvider),
    ref.watch(academicSyncServiceProvider),
  ),
);
