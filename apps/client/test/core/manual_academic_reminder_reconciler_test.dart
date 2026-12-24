import 'package:classsync/core/academic/manual_academic_reminder_reconciler.dart';
import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/academic/manual_academic_workspace_controller.dart';
import 'package:classsync/core/sync/manual_academic_device_sync_service.dart';
import 'package:dio/dio.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/notifications/classsync_notification_service.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:drift/native.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'manual_academic_snapshot_repository_test.dart' as fixture;

final account = SyncAccount(
  id: fixture.owner,
  authSecret: 'synthetic-only',
  encryptionKey: 'synthetic-key',
  deviceId: 'device-a',
);
const kind = AcademicSnapshotKind.manualEvaluation;
const id = fixture.evaluationId;
const key = fixture.evaluationKey;
final now = DateTime.utc(2027, 1, 1);
int native(String key) =>
    ClassSyncNotificationService.academicReminderNativeId(key);

class _Credentials extends SecureCredentialStore {
  late final values = <CredentialKey, String>{
    CredentialKey.syncAccountId: account.id,
    CredentialKey.syncLocalOwnerId: account.id,
    CredentialKey.syncAccountAuthSecret: account.authSecret,
    CredentialKey.syncEncryptionKey: account.encryptionKey,
    CredentialKey.syncDeviceId: account.deviceId,
  };
  @override
  Future<String?> read(CredentialKey key) async => values[key];
}

class _Notifications extends ClassSyncNotificationService {
  final requests = <int, PendingNotificationRequest>{};
  final due = <String, DateTime>{};
  final cancelled = <String>[], scheduled = <String>[];
  String? failCancel, failSchedule;
  bool loseSchedule = false;
  void Function()? afterSchedule;
  void Function(int)? beforeInventory;
  int reads = 0;
  @override
  Future<List<PendingNotificationRequest>> pendingAcademicRequests() async {
    beforeInventory?.call(++reads);
    return requests.values.toList();
  }

  void legacy(String key) => requests[native(key)] = PendingNotificationRequest(
    native(key),
    'Legacy',
    'Synthetic',
    'academic:2:$key',
  );
  @override
  Future<void> cancelAcademicReminder(String id) async {
    if (id == failCancel) throw StateError('synthetic OS failure');
    cancelled.add(id);
    requests.remove(native(id));
    due.remove(id);
  }

  @override
  Future<void> scheduleReconciledManualReminder({
    required String id,
    required String title,
    required DateTime scheduledAt,
    required String fingerprint,
  }) async {
    if (id == failSchedule) throw StateError('synthetic OS failure');
    scheduled.add(id);
    if (!loseSchedule) {
      expect(
        requests.containsKey(native(id)),
        false,
        reason: 'replace must cancel legacy or changed request first',
      );
      requests[native(id)] = PendingNotificationRequest(
        native(id),
        'Reminder',
        title,
        'academic:2:$id:v1:$fingerprint',
      );
      due[id] = scheduledAt;
    }
    afterSchedule?.call();
  }

  @override
  Future<void> requestPermissions() async =>
      throw StateError('Never request OS permission');
}

class _Harness {
  final db = ClassSyncDatabase(NativeDatabase.memory());
  final creds = _Credentials();
  final os = _Notifications();
  late final repository = ManualAcademicSnapshotRepository(
    database: db,
    credentials: creds,
  );
  ManualAcademicReminderReconciler reconciler({int? capacity}) =>
      ManualAcademicReminderReconciler(
        database: db,
        repository: repository,
        notifications: os,
        now: () => now,
        maxPendingRequests: capacity,
      );
  int networkRequests = 0;
  ManualAcademicWorkspaceController controller({
    String? allowedOwner,
    bool relay = false,
  }) {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          networkRequests++;
          handler.reject(
            DioException(requestOptions: options, error: 'synthetic outage'),
          );
        },
      ),
    );
    return ManualAcademicWorkspaceController(
      database: db,
      credentials: creds,
      repository: repository,
      sync: ManualAcademicDeviceSyncService(
        repository: repository,
        client: AccountSyncClient(dio: dio),
      ),
      previewReminders: allowedOwner == null
          ? null
          : ManualAcademicPreviewReminders(
              syntheticAccountId: allowedOwner,
              reconciler: reconciler(),
            ),
      previewRelay: !relay
          ? null
          : ManualAcademicPreviewRelay(
              syntheticAccountId: account.id,
              baseUrl: 'https://test-preview.example',
            ),
    );
  }

  Future<void> start() async {
    await db.initialize();
    await db.upsertAcademicRecord(fixture.evaluation());
    await repository.initialize(account.id, expectedSession: account);
  }

  Future<void> mutate(
    AcademicSnapshot Function(AcademicSnapshot, String) fn,
  ) async {
    final view = await repository.read(account.id, expectedSession: account);
    await repository.mutate(
      accountId: account.id,
      expectedGeneration: view.checkpoint.generation,
      mutation: fn,
      expectedSession: account,
    );
  }

  Future<void> add(String id, DateTime start, {int? minutes = 30}) => mutate(
    (s, w) => s.edit(
      kind: kind,
      id: id,
      writer: w,
      changes: {
        ...fixture.evaluationGroups(title: 'Synthetic $id', reminder: minutes),
        'schedule': {
          'start': start.toIso8601String(),
          'end': null,
          'location': null,
        },
      },
    ),
  );
}

void main() {
  late _Harness h;
  setUp(() async {
    h = _Harness();
    await h.start();
  });
  tearDown(() => h.db.close());
  test(
    'preview commands schedule after durable commit and preserve saved state on effect failure',
    () async {
      final controller = h.controller(allowedOwner: account.id);
      final initial = await controller.load();
      expect(
        initial.reminderStatus,
        ManualAcademicPreviewReminderStatus.needsCheck,
      );
      expect(h.os.reads, 0);
      final opened = await controller.reconcileLocalReminders(initial);
      expect(
        opened.reminderStatus,
        ManualAcademicPreviewReminderStatus.checked,
      );
      expect(h.os.scheduled, [key]);
      final editedGroups = fixture.evaluationGroups(
        title: 'New saved title',
        reminder: 0,
      );
      h.os.failSchedule = key;
      final saved = await controller.save(
        expected: opened,
        kind: kind,
        id: id,
        groups: editedGroups,
      );
      expect(
        saved.reminderStatus,
        ManualAcademicPreviewReminderStatus.needsCheck,
      );
      expect((await h.db.readAcademicRecord(key))!.title, 'New saved title');
      expect(h.os.requests, isEmpty);
      h.os.failSchedule = null;
      final retried = await controller.reconcileLocalReminders(saved);
      expect(
        retried.reminderStatus,
        ManualAcademicPreviewReminderStatus.checked,
      );
      expect(h.os.requests[native(key)]!.body, 'New saved title');
      expect(
        await controller
            .reconcileLocalReminders(await controller.load())
            .then((s) => s.reminderStatus),
        ManualAcademicPreviewReminderStatus.checked,
      );
      expect(h.os.scheduled, [key, key]);
      final removed = await controller.remove(
        expected: await controller.load(),
        kind: kind,
        id: id,
      );
      expect(
        removed.reminderStatus,
        ManualAcademicPreviewReminderStatus.checked,
      );
      expect(await h.db.readAcademicRecord(key), isNull);
      expect(h.os.requests, isEmpty);
      expect(h.networkRequests, 0);
    },
  );

  test(
    'default and mismatched fixture never touch reminder driver; settings retry is local',
    () async {
      for (final controller in [
        h.controller(),
        h.controller(allowedOwner: 'other-owner'),
      ]) {
        final state = await controller.load();
        expect(
          state.reminderStatus,
          ManualAcademicPreviewReminderStatus.unavailable,
        );
        await expectLater(
          controller.reconcileLocalReminders(state),
          throwsFormatException,
        );
      }
      expect(h.os.reads, 0);
      final controller = h.controller(allowedOwner: account.id);
      await controller.reconcileLocalReminders(await controller.load());
      final settings = await h.db.readSettings();
      await h.db.saveSettings(settings.copyWith(notificationsEnabled: false));
      final result = await controller.reconcileLocalReminders(
        await controller.load(),
      );
      expect(
        result.reminderStatus,
        ManualAcademicPreviewReminderStatus.checked,
      );
      expect(h.os.requests, isEmpty);
      await h.db.saveSettings(settings);
      await controller.reconcileLocalReminders(await controller.load());
      expect(h.os.scheduled, [key, key]);
      expect(h.networkRequests, 0);
    },
  );

  test(
    'stale checkpoint generation and recovered writer refuse all local effects',
    () async {
      final before = await h.repository.read(
        account.id,
        expectedSession: account,
      );
      await h.mutate(
        (s, w) => s.edit(
          kind: kind,
          id: id,
          writer: w,
          changes: {
            'reminder': {'minutes': 0},
          },
        ),
      );
      await expectLater(
        h.reconciler().reconcile(
          account,
          expectedWriterId: before.checkpoint.writerId,
          expectedGeneration: before.checkpoint.generation,
        ),
        throwsFormatException,
      );
      final edited = await h.repository.read(
        account.id,
        expectedSession: account,
      );
      await h.repository.renewWriterForRecovery(
        account: account,
        expected: edited,
      );
      await expectLater(
        h.reconciler().reconcile(
          account,
          expectedWriterId: edited.checkpoint.writerId,
        ),
        throwsFormatException,
      );
      expect(h.os.reads, 0);
      expect(h.os.scheduled, isEmpty);
    },
  );

  test(
    'failed explicitly approved network sync still rechecks the same durable reminder',
    () async {
      final controller = h.controller(allowedOwner: account.id, relay: true);
      await expectLater(
        controller.syncNow(await controller.load()),
        throwsA(isA<Exception>()),
      );
      expect(h.networkRequests, 1);
      expect(h.os.requests[native(key)], isNotNull);
      expect(
        (await h.db.readAcademicCheckpoint(account.id))!.confirmedRevision,
        0,
      );
    },
  );

  test(
    'legacy request migrates once; restart recognizes exact durable notification',
    () async {
      h.os.legacy(key);
      final first = await h.reconciler().reconcile(account);
      expect(first.complete, true);
      expect(h.os.cancelled, [key]);
      expect(h.os.scheduled, [key]);
      expect(h.os.due[key], DateTime.utc(2027, 1, 3, 9, 30));
      final pending = h.os.requests[native(key)]!.payload!;
      expect(
        pending,
        matches(
          r'^academic:2:manual:evaluation:manual-legacy-evaluation:v1:[0-9a-f]{64}$',
        ),
      );
      final again = await h.reconciler().reconcile(account);
      expect(again.complete, true);
      expect(again.unchanged, 1);
      expect(h.os.cancelled, [key]);
      expect(h.os.scheduled, [key]);
      expect(h.os.requests.length, 1);
    },
  );
  test(
    'date/title change replaces same native key; off or past cancels',
    () async {
      await h.reconciler().reconcile(account);
      await h.mutate(
        (s, w) => s.edit(
          kind: kind,
          id: id,
          writer: w,
          changes: {
            'label': {'title': 'New title', 'type': 'Test'},
            'schedule': {
              'start': '2027-01-03T12:15:00.000Z',
              'end': null,
              'location': null,
            },
          },
        ),
      );
      final changed = await h.reconciler().reconcile(account);
      expect(changed.complete, true);
      expect(changed.scheduled, 1);
      expect(changed.cancelled, 1);
      expect(h.os.due[key], DateTime.utc(2027, 1, 3, 11, 45));
      expect(h.os.requests[native(key)]!.body, 'New title');
      await h.mutate(
        (s, w) => s.edit(
          kind: kind,
          id: id,
          writer: w,
          changes: {
            'reminder': {'minutes': null},
          },
        ),
      );
      expect((await h.reconciler().reconcile(account)).complete, true);
      expect(h.os.requests, isEmpty);
      await h.mutate(
        (s, w) => s.edit(
          kind: kind,
          id: id,
          writer: w,
          changes: {
            'reminder': {'minutes': 0},
            'schedule': {
              'start': '2026-12-30T12:15:00.000Z',
              'end': null,
              'location': null,
            },
          },
        ),
      );
      expect((await h.reconciler().reconcile(account)).complete, true);
      expect(h.os.requests, isEmpty);
    },
  );
  test(
    'unresolved records and durable tombstones remove pending notifications after restart',
    () async {
      await h.add('manual-second', DateTime.utc(2027, 1, 2));
      await h.reconciler().reconcile(account);
      final initial = (await h.repository.read(account.id)).checkpoint.snapshot;
      await h.mutate(
        (s, w) => s.remove(kind: kind, id: 'manual-second', writer: w),
      );
      await h.mutate(
        (s, w) => s.edit(
          kind: kind,
          id: id,
          writer: w,
          changes: {
            'label': {'title': 'Local edit', 'type': 'Test'},
          },
        ),
      );
      await h.repository.observe(
        accountId: account.id,
        revision: 1,
        remote: initial.edit(
          kind: kind,
          id: id,
          writer: 'other-device',
          changes: {
            'label': {'title': 'Other edit', 'type': 'Test'},
          },
        ),
      );
      final result = await h.reconciler().reconcile(account);
      expect(result.complete, true);
      expect(result.cancelled, 2);
      expect(h.os.requests, isEmpty);
      expect((await h.repository.read(account.id)).conflicts.single.id, id);
    },
  );
  test(
    'local notification preference off cancels only manual-owned requests',
    () async {
      await h.reconciler().reconcile(account);
      const imported = 'portal:evaluation:official';
      h.os.legacy(imported);
      final settings = await h.db.readSettings();
      await h.db.saveSettings(settings.copyWith(notificationsEnabled: false));
      final result = await h.reconciler().reconcile(account);
      expect(result.complete, true);
      expect(result.cancelled, 1);
      expect(h.os.requests.keys, [native(imported)]);
      expect(
        (await h.repository.read(account.id)).checkpoint.snapshot
            .record(kind, id)!
            .resolvedGroups!['reminder']!['minutes'],
        30,
      );
    },
  );
  test(
    'limited native capacity prioritizes nearest and reserves imported slots',
    () async {
      await h.reconciler().reconcile(account);
      await h.add('manual-sooner', DateTime.utc(2027, 1, 2));
      const imported = 'portal:evaluation:official';
      h.os.legacy(imported);
      final result = await h.reconciler(capacity: 2).reconcile(account);
      expect(result.verified, true);
      expect(result.complete, false);
      expect(result.deferred, 1);
      expect(result.cancelled, 1);
      expect(h.os.requests.keys.toSet(), {
        native(imported),
        native('manual:evaluation:manual-sooner'),
      });
    },
  );
  test(
    'numeric collision or missing native payload never cancels another request',
    () async {
      h.os.requests[native(key)] = PendingNotificationRequest(
        native(key),
        'Other',
        'Other',
        null,
      );
      final result = await h.reconciler().reconcile(account);
      expect(result.collisions, 1);
      expect(result.complete, false);
      expect(h.os.cancelled, isEmpty);
      expect(h.os.scheduled, isEmpty);
      expect(h.os.requests[native(key)]!.payload, isNull);
    },
  );
  test(
    'deterministic numeric collision between two distinct manual identities is deferred',
    () async {
      const a = '4rcnhxxuid24', b = 'pqz6h8aj1he9';
      expect(native('manual:evaluation:$a'), native('manual:evaluation:$b'));
      await h.add(a, DateTime.utc(2027, 1, 2));
      await h.add(b, DateTime.utc(2027, 1, 2, 1));
      final result = await h.reconciler().reconcile(account);
      expect(result.collisions, 2);
      expect(result.complete, false);
      expect(h.os.scheduled, [key]);
    },
  );
  test(
    'failed cancellation never schedules into uncertain capacity; retry recovers',
    () async {
      h.os.legacy(key);
      h.os.failCancel = key;
      final failed = await h.reconciler(capacity: 1).reconcile(account);
      expect(failed.failed, 1);
      expect(failed.complete, false);
      expect(h.os.scheduled, isEmpty);
      h.os.failCancel = null;
      expect(
        (await h.reconciler(capacity: 1).reconcile(account)).complete,
        true,
      );
      expect(h.os.scheduled, [key]);
    },
  );
  test(
    'unconfirmed OS schedule is not reported as complete; restart repairs',
    () async {
      h.os.loseSchedule = true;
      final lost = await h.reconciler().reconcile(account);
      expect(lost.scheduled, 1);
      expect(lost.verified, false);
      expect(lost.complete, false);
      h.os.loseSchedule = false;
      expect((await h.reconciler().reconcile(account)).complete, true);
      expect(h.os.requests.length, 1);
    },
  );
  test(
    'revoked session halts further OS operations and owner mismatch fails before actions',
    () async {
      await h.add('manual-sooner', DateTime.utc(2027, 1, 2));
      h.os.afterSchedule = () =>
          h.creds.values[CredentialKey.syncAccountId] = 'other-owner';
      await expectLater(
        h.reconciler().reconcile(account),
        throwsFormatException,
      );
      expect(h.os.scheduled, ['manual:evaluation:manual-sooner']);
      await expectLater(
        h.reconciler().reconcile(account),
        throwsFormatException,
      );
      expect(h.os.scheduled.length, 1);
    },
  );

  test(
    'a collision with a retired tombstone does not defer a sole live reminder',
    () async {
      const a = '4rcnhxxuid24', b = 'pqz6h8aj1he9';
      await h.add(a, DateTime.utc(2027, 1, 2));
      h.os.legacy('manual:evaluation:$a');
      await h.add(b, DateTime.utc(2027, 1, 2, 1));
      await h.mutate(
        (snapshot, writer) =>
            snapshot.remove(kind: kind, id: a, writer: writer),
      );
      final result = await h.reconciler().reconcile(account);
      expect(result.complete, true);
      expect(result.collisions, 0);
      expect(h.os.cancelled, ['manual:evaluation:$a']);
      expect(h.os.scheduled.toSet(), {key, 'manual:evaluation:$b'});
      expect(
        h.os.requests[native('manual:evaluation:$b')]!.payload,
        startsWith('academic:2:manual:evaluation:$b:v1:'),
      );
    },
  );
  test(
    'inventory drift before cancel blocks unrelated request instead of overwriting',
    () async {
      h.os.legacy(key);
      h.os.beforeInventory = (reads) {
        if (reads == 2) {
          h.os.requests[native(key)] = PendingNotificationRequest(
            native(key),
            'Other',
            'Other',
            'other',
          );
        }
      };
      final result = await h.reconciler().reconcile(account);
      expect(result.complete, false);
      expect(result.failed, 1);
      expect(h.os.cancelled, isEmpty);
      expect(h.os.scheduled, isEmpty);
      expect(h.os.requests[native(key)]!.payload, 'other');
    },
  );
  test(
    'late unrelated request takes final capacity slot without being evicted',
    () async {
      const imported = 'portal:evaluation:official';
      h.os.beforeInventory = (reads) {
        if (reads == 2) h.os.legacy(imported);
      };
      final result = await h.reconciler(capacity: 1).reconcile(account);
      expect(result.complete, false);
      expect(result.deferred, 1);
      expect(h.os.scheduled, isEmpty);
      expect(h.os.requests.keys, [native(imported)]);
    },
  );
}
