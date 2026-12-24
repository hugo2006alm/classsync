import 'dart:io';

import 'package:classsync/core/academic/academic_sync_service.dart';
import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/academic/manual_academic_workspace_controller.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:classsync/core/integrations/portal/isep_portal_client.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/notifications/classsync_notification_service.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/core/sync/manual_academic_device_sync_service.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/academic/academic_user_intent.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'manual_academic_snapshot_repository_test.dart' as fixture;

const owner = fixture.owner;
const kind = fixture.gradeKind;
const id = fixture.gradeId;
const key = fixture.gradeKey;

class _Credentials extends SecureCredentialStore {
  final values = <CredentialKey, String>{
    CredentialKey.syncAccountId: owner,
    CredentialKey.syncLocalOwnerId: owner,
    CredentialKey.syncAccountAuthSecret: 'synthetic-only',
    CredentialKey.syncEncryptionKey: 'synthetic-key-not-for-network',
    CredentialKey.syncDeviceId: 'synthetic-device',
  };
  @override
  Future<String?> read(CredentialKey key) async => values[key];
}

class Harness {
  Harness({
    this.previewRelay,
    this.mockEmptyRead = false,
    this.previewRecovery,
    ClassSyncDatabase? database,
  }) : db = database ?? ClassSyncDatabase(NativeDatabase.memory());
  final ManualAcademicPreviewRelay? previewRelay;
  final ManualAcademicPreviewRecovery? previewRecovery;
  final bool mockEmptyRead;
  final requestPaths = <String>[];
  final ClassSyncDatabase db;
  final credentials = _Credentials();
  int requests = 0;
  late final repository = ManualAcademicSnapshotRepository(
    database: db,
    credentials: credentials,
  );
  late final controller = ManualAcademicWorkspaceController(
    database: db,
    credentials: credentials,
    repository: repository,
    sync: ManualAcademicDeviceSyncService(
      repository: repository,
      client: _client(),
    ),
    previewRelay: previewRelay,
    previewRecovery: previewRecovery,
  );
  AccountSyncClient _client() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests++;
          requestPaths.add(options.path);
          if (mockEmptyRead) {
            expect(options.method, 'GET');
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'revision': 0},
              ),
            );
            return;
          }
          handler.reject(
            DioException(
              requestOptions: options,
              error: 'network disabled in test',
            ),
          );
        },
      ),
    );
    return AccountSyncClient(dio: dio);
  }

  Future<ManualAcademicWorkspaceState> prepared() async {
    return controller.prepare(await controller.load());
  }

  Future<ManualAcademicWorkspaceState> conflict({bool deletion = false}) async {
    await db.upsertAcademicRecord(fixture.grade(value: 10));
    final initial = await prepared();
    final base = initial.view!.checkpoint.snapshot;
    final original = base.record(kind, id)!.resolvedGroups!;
    if (deletion) {
      await controller.remove(expected: initial, kind: kind, id: id);
    } else {
      await controller.save(
        expected: initial,
        kind: kind,
        id: id,
        groups: {
          ...original,
          'mark': {...original['mark']!, 'value': 12.0},
        },
      );
    }
    await repository.observe(
      accountId: owner,
      revision: 1,
      remote: base.edit(
        kind: kind,
        id: id,
        writer: 'other-synthetic-writer',
        changes: {
          'mark': {...original['mark']!, 'value': 16.0},
        },
      ),
    );
    return controller.load();
  }
}

void main() {
  test(
    'release gate defaults off without constructing database or credential providers',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(manualAcademicSyncPreviewProvider), isFalse);
    },
  );
  late Harness h;
  setUp(() async {
    h = Harness();
    await h.db.initialize();
  });
  tearDown(() async {
    expect(h.requests, 0, reason: 'load, preparation and CRUD are local');
    await h.db.close();
  });
  test(
    'explicit synthetic SQLite restore review adopts exactly once across restart',
    () async {
      final work = await Directory.systemTemp.createTemp(
        'academic-preview-recovery-',
      );
      addTearDown(() => work.delete(recursive: true));
      final original = File.fromUri(work.uri.resolve('original.sqlite'));
      final primary = Harness(
        database: ClassSyncDatabase(NativeDatabase(original)),
      );
      late final ManualAcademicWorkspaceState backup;
      try {
        await primary.db.upsertAcademicRecord(fixture.grade(value: 10));
        backup = await primary.prepared();
      } finally {
        await primary.db.close();
      }

      final restoredFile = await original.copy(
        work.uri.resolve('restored.sqlite').toFilePath(),
      );
      final approval = ManualAcademicPreviewRecovery(
        syntheticAccountId: owner,
        restoredCheckpoint: backup.view!.checkpoint,
      );
      final candidate = Harness(
        database: ClassSyncDatabase(NativeDatabase(restoredFile)),
        previewRecovery: approval,
        previewRelay: ManualAcademicPreviewRelay(
          baseUrl: 'https://test-preview.example',
          syntheticAccountId: owner,
        ),
      );
      late final AcademicSyncCheckpoint adopted;
      try {
        final review = await candidate.controller.load();
        expect(
          review.status,
          ManualAcademicWorkspaceStatus.needsWriterRecovery,
        );
        expect(review.canSync, isFalse);
        expect(
          review.reminderStatus,
          ManualAcademicPreviewReminderStatus.unavailable,
        );
        // Retaining a ready editor from before restore cannot bypass the gate.
        await expectLater(
          candidate.controller.save(
            expected: backup,
            kind: kind,
            id: id,
            groups: fixture.gradeGroups(value: 11),
          ),
          throwsFormatException,
        );
        await expectLater(
          candidate.controller.syncNow(backup),
          throwsFormatException,
        );
        expect(candidate.requests, 0);
        final ready = await candidate.controller.completeWriterRecovery(review);
        adopted = ready.view!.checkpoint;
        expect(ready.status, ManualAcademicWorkspaceStatus.ready);
        expect(adopted.writerId, isNot(backup.view!.checkpoint.writerId));
        expect(adopted.generation, backup.view!.checkpoint.generation + 1);
        expect(
          adopted.snapshot.encode(),
          backup.view!.checkpoint.snapshot.encode(),
        );
        await expectLater(
          candidate.controller.completeWriterRecovery(review),
          throwsFormatException,
        );
        final groups = adopted.snapshot.record(kind, id)!.resolvedGroups!;
        final edited = await candidate.controller.save(
          expected: ready,
          kind: kind,
          id: id,
          groups: {
            ...groups,
            'mark': {...groups['mark']!, 'value': 12.0},
          },
        );
        expect(edited.view!.checkpoint.snapshot.clock[adopted.writerId], 1);
        expect(candidate.requests, 0);
      } finally {
        await candidate.db.close();
      }
      final reopened = Harness(
        database: ClassSyncDatabase(NativeDatabase(restoredFile)),
        previewRecovery: approval,
      );
      addTearDown(reopened.db.close);
      final state = await reopened.controller.load();
      expect(state.status, ManualAcademicWorkspaceStatus.ready);
      expect(state.view!.checkpoint.writerId, adopted.writerId);
      expect(
        state.view!.checkpoint.snapshot
            .record(kind, id)!
            .resolvedGroups!['mark']!['value'],
        12.0,
      );
      expect(reopened.requests, 0);
    },
  );

  test(
    'stale restore proof cannot seed or adopt a changed old writer',
    () async {
      final original = await h.prepared();
      final approval = ManualAcademicPreviewRecovery(
        syntheticAccountId: owner,
        restoredCheckpoint: original.view!.checkpoint,
      );
      await h.controller.save(
        expected: original,
        kind: kind,
        groups: fixture.gradeGroups(value: 10),
      );
      final candidate = ManualAcademicWorkspaceController(
        database: h.db,
        credentials: h.credentials,
        repository: h.repository,
        sync: ManualAcademicDeviceSyncService(
          repository: h.repository,
          client: AccountSyncClient(),
        ),
        previewRecovery: approval,
      );
      await expectLater(candidate.load(), throwsFormatException);
      expect(
        (await h.db.readAcademicCheckpoint(owner))!.writerId,
        original.view!.checkpoint.writerId,
      );
      expect(h.requests, 0);
      expect(
        () => ManualAcademicPreviewRecovery(
          syntheticAccountId: 'other-owner',
          restoredCheckpoint: original.view!.checkpoint,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'default preview cannot send requests using a normal stored relay',
    () async {
      final original = await h.db.readSettings();
      await h.db.saveSettings(
        original.copyWith(relayBaseUrl: 'https://ordinary-config.test'),
      );
      final ready = await h.prepared();
      expect(ready.canSync, isFalse);
      await expectLater(h.controller.syncNow(ready), throwsFormatException);
      expect(h.requests, 0);
    },
  );

  test('preview transport cannot name the production host or invalid URLs', () {
    final production = Uri.parse(AppSettings.productionRelayBaseUrl);
    final alias = production.replace(
      host: '${production.host.toUpperCase()}.',
      port: 444,
      path: '/alternate',
    );
    for (final url in [
      AppSettings.productionRelayBaseUrl,
      alias.toString(),
      'http://isolated-preview.test',
      'https://name:secret@isolated-preview.test',
    ]) {
      expect(
        () =>
            ManualAcademicPreviewRelay(baseUrl: url, syntheticAccountId: owner),
        throwsFormatException,
      );
    }
  });

  test(
    'only an explicitly approved synthetic pairing can send to the pinned test endpoint',
    () async {
      final other = Harness(
        previewRelay: ManualAcademicPreviewRelay(
          baseUrl: 'https://isolated-preview.test',
          syntheticAccountId: 'other-synthetic-owner',
        ),
      );
      addTearDown(other.db.close);
      final unavailable = await other.prepared();
      expect(unavailable.canSync, isFalse);
      await expectLater(
        other.controller.syncNow(unavailable),
        throwsFormatException,
      );
      expect(other.requests, 0);

      final allowed = Harness(
        previewRelay: ManualAcademicPreviewRelay(
          baseUrl: 'https://isolated-preview.test/qa/',
          syntheticAccountId: owner,
        ),
        mockEmptyRead: true,
      );
      addTearDown(allowed.db.close);
      final oldSettings = await allowed.db.readSettings();
      await allowed.db.saveSettings(
        oldSettings.copyWith(relayBaseUrl: 'https://ordinary-config.test'),
      );
      final ready = await allowed.prepared();
      expect(ready.canSync, isTrue);
      expect(allowed.requests, 0);
      final synced = await allowed.controller.syncNow(ready);
      expect(synced.pending, isFalse);
      expect(synced.canSync, isTrue);
      expect(allowed.requestPaths, [
        'https://isolated-preview.test/qa/account/sync/academic',
      ]);
    },
  );

  test(
    'load is read-only and unpaired state does not create a checkpoint',
    () async {
      h.credentials.values.remove(CredentialKey.syncAccountId);
      expect(
        (await h.controller.load()).status,
        ManualAcademicWorkspaceStatus.unpaired,
      );
      expect(await h.db.readAcademicCheckpoint(owner), isNull);
      h.credentials.values[CredentialKey.syncAccountId] = owner;
      expect(
        (await h.controller.load()).status,
        ManualAcademicWorkspaceStatus.needsPreparation,
      );
      expect(await h.db.readAcademicCheckpoint(owner), isNull);
    },
  );
  test(
    'prepare is explicit, legacy manual fields preserved; unsupported seed is all-or-nothing',
    () async {
      final valid = fixture.evaluation();
      final malformed = fixture.grade(
        extra: {'providerEvidence': 'synthetic private evidence'},
      );
      await h.db.upsertAcademicRecord(valid);
      await h.db.upsertAcademicRecord(malformed);
      final state = await h.prepared();
      expect(state.status, ManualAcademicWorkspaceStatus.needsMigrationReview);
      expect(state.migrationIssues.single.label, malformed.title);
      expect(await h.db.readAcademicCheckpoint(owner), isNull);
      expect(
        (await h.db.readAcademicRecord(malformed.key))!.payload,
        malformed.payload,
      );
      expect(
        (await h.db.readAcademicRecord(valid.key))!.payload,
        valid.payload,
      );
      expect(
        (await h.controller.prepare(state)).status,
        ManualAcademicWorkspaceStatus.needsMigrationReview,
      );
    },
  );
  test(
    'create, edit, delete use fresh generation; pending survives reopen, receipt clears it',
    () async {
      final initial = await h.prepared();
      expect(initial.pending, false);
      final added = await h.controller.save(
        expected: initial,
        kind: kind,
        groups: fixture.gradeGroups(value: null),
      );
      final record = added.view!.checkpoint.snapshot.records.single;
      expect(record.id, startsWith('manual-'));
      expect(added.pending, true);
      expect((await h.controller.load()).pending, true);
      expect(record.resolvedGroups!['mark']!['value'], isNull);
      await expectLater(
        h.controller.save(
          expected: initial,
          kind: kind,
          groups: fixture.gradeGroups(value: 20),
        ),
        throwsFormatException,
      );
      final edited = await h.controller.save(
        expected: added,
        kind: kind,
        id: record.id,
        groups: fixture.gradeGroups(value: 0),
      );
      expect(
        edited.view!.checkpoint.snapshot
            .record(kind, record.id)!
            .resolvedGroups!['mark']!['value'],
        0,
      );
      final noChange = await h.controller.save(
        expected: edited,
        kind: kind,
        id: record.id,
        groups: fixture.gradeGroups(value: 0),
      );
      expect(
        noChange.view!.checkpoint.generation,
        edited.view!.checkpoint.generation,
      );
      await h.repository.observe(
        accountId: owner,
        revision: 1,
        remote: edited.view!.checkpoint.snapshot,
      );
      final confirmed = await h.controller.load();
      expect(confirmed.pending, false);
      final removed = await h.controller.remove(
        expected: confirmed,
        kind: kind,
        id: record.id,
      );
      expect(removed.pending, true);
      expect(
        removed.view!.checkpoint.snapshot.record(kind, record.id)!.isDeleted,
        true,
      );
      expect(
        await h.db.readAcademicRecord('manual:grade:${record.id}'),
        isNull,
      );
    },
  );
  test(
    'only explicit recorded alternatives resolve conflict, no invented mark accepted',
    () async {
      final state = await h.conflict();
      final conflict = state.view!.conflicts.single;
      expect(await h.db.readAcademicRecord(key), isNull);
      expect(conflict.conflictingGroups, {'mark'});
      await expectLater(
        h.controller.resolve(
          expected: state,
          kind: kind,
          id: id,
          selections: {},
        ),
        throwsFormatException,
      );
      await expectLater(
        h.controller.resolve(
          expected: state,
          kind: kind,
          id: id,
          selections: {
            'mark': {...conflict.valuesFor('mark').first, 'value': 18.0},
          },
        ),
        throwsFormatException,
      );
      final chosen = conflict
          .valuesFor('mark')
          .singleWhere((v) => v['value'] == 16);
      final resolved = await h.controller.resolve(
        expected: state,
        kind: kind,
        id: id,
        selections: {'mark': chosen},
      );
      expect(resolved.view!.conflicts, isEmpty);
      expect((await h.db.readAcademicRecord(key))!.payload['value'], 16);
      expect(resolved.pending, true);
    },
  );
  test(
    'restore deletion requires complete new record, retires old tombstone atomically',
    () async {
      final state = await h.conflict(deletion: true);
      final old = state.view!.conflicts.single;
      expect(old.isDeleted, true);
      expect(old.conflictingGroups, {'mark'});
      await expectLater(
        h.controller.restoreDeleted(
          expected: state,
          kind: kind,
          id: id,
          groups: {'mark': old.valuesFor('mark').single},
        ),
        throwsFormatException,
      );
      expect(
        (await h.controller.load()).view!.checkpoint.generation,
        state.view!.checkpoint.generation,
      );
      final restored = await h.controller.restoreDeleted(
        expected: state,
        kind: kind,
        id: id,
        groups: fixture.gradeGroups(value: 16),
      );
      expect(restored.view!.conflicts, isEmpty);
      final records = restored.view!.checkpoint.snapshot.records;
      expect(records.length, 2);
      expect(records.singleWhere((r) => r.id == id).isDeleted, true);
      expect(records.singleWhere((r) => r.id == id).conflictingGroups, isEmpty);
      final newRecord = records.singleWhere((r) => r.id != id);
      expect(newRecord.resolvedGroups!['mark']!['value'], 16);
      expect(await h.db.readAcademicRecord(key), isNull);
      expect(
        (await h.db.readAcademicRecord(
          'manual:grade:${newRecord.id}',
        ))!.payload['value'],
        16,
      );
    },
  );
  test(
    'keep deletion clears only the explicitly reviewed retained variants',
    () async {
      final state = await h.conflict(deletion: true);
      final kept = await h.controller.keepDeleted(
        expected: state,
        kind: kind,
        id: id,
      );
      expect(kept.view!.conflicts, isEmpty);
      expect(kept.view!.checkpoint.snapshot.records.single.isDeleted, true);
      expect(await h.db.readAcademicRecord(key), isNull);
    },
  );
  test(
    'stale paired session cannot prepare or edit even with same account id',
    () async {
      final pending = await h.controller.load();
      h.credentials.values[CredentialKey.syncDeviceId] = 'new-device';
      await expectLater(h.controller.prepare(pending), throwsFormatException);
      expect(await h.db.readAcademicCheckpoint(owner), isNull);
      final state = await h.prepared();
      h.credentials.values[CredentialKey.syncAccountAuthSecret] =
          'rotated-synthetic';
      await expectLater(
        h.controller.save(
          expected: state,
          kind: kind,
          groups: fixture.gradeGroups(value: 20),
        ),
        throwsFormatException,
      );
      expect(
        (await h.db.readAcademicCheckpoint(owner))!.snapshot.records,
        isEmpty,
      );
    },
  );
  test(
    'legacy public actions cannot bypass a checkpoint, even when preview flag false',
    () async {
      final db = h.db;
      final service = AcademicSyncService(
        database: db,
        credentials: h.credentials,
        portal: IsepPortalClient(),
        moodle: MoodleClient(),
        notifications: ClassSyncNotificationService(),
      );
      addTearDown(service.dispose);
      await service.addManualEvaluation(
        EvaluationEvent.fromJson(fixture.evaluation().payload),
      );
      await service.addManualGrade(
        GradeComponent.fromJson(fixture.grade().payload),
      );
      final state = await h.prepared();
      final record = (await db.readAcademicRecord(fixture.evaluationKey))!;
      await expectLater(
        service.addManualEvaluation(EvaluationEvent.fromJson(record.payload)),
        throwsFormatException,
      );
      await expectLater(
        service.addManualGrade(
          GradeComponent.fromJson(fixture.grade().payload),
        ),
        throwsFormatException,
      );
      await expectLater(
        service.setEvaluationReminder(record, 15),
        throwsFormatException,
      );
      await expectLater(
        service.setEvaluationTypeReminder('Test', 15),
        throwsFormatException,
      );
      expect(
        (await db.readAcademicRecord(fixture.evaluationKey))!.payload,
        record.payload,
      );
      expect(
        (await h.controller.load()).view!.checkpoint.generation,
        state.view!.checkpoint.generation,
      );
    },
  );
  test('a restored writer cannot accept an old editor generation', () async {
    final state = await h.prepared();
    final checkpoint = state.view!.checkpoint;
    await expectLater(
      h.repository.mutate(
        accountId: owner,
        expectedGeneration: checkpoint.generation,
        expectedWriterId: 'stale-writer',
        mutation: (_, _) => throw StateError('must not run'),
      ),
      throwsFormatException,
    );
    expect(
      (await h.controller.load()).view!.checkpoint.generation,
      checkpoint.generation,
    );
  });

  test(
    'reviewed legacy alert preference imports its actual canonical alias without removing original',
    () async {
      const source = 'portalNotification',
          externalId = 'updates:portalNotification';
      final row = AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.manual,
          AcademicRecordKind.reminderPreference,
          externalId,
        ),
        source: AcademicSource.manual,
        kind: AcademicRecordKind.reminderPreference,
        externalId: externalId,
        title: 'Portal notice alerts',
        payload: const {'source': source, 'enabled': false},
        syncedAt: DateTime.utc(2027),
      );
      await h.db.upsertAcademicRecord(row);
      final state = await h.prepared();
      final candidate = state.legacyPreferences.single;
      expect(candidate.intent.target, 'portal');
      expect(candidate.intent.value, false);
      expect(state.view!.checkpoint.snapshot.records, isEmpty);
      final imported = await h.controller.importLegacyPreference(
        expected: state,
        candidate: candidate,
      );
      expect(imported.legacyPreferences, isEmpty);
      expect(imported.view!.checkpoint.snapshot.wireSchemaVersion, 2);
      expect(imported.pending, true);
      expect((await h.db.readAcademicRecord(row.key))!.payload, row.payload);
      await expectLater(
        h.controller.importLegacyPreference(
          expected: imported,
          candidate: candidate,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'stale legacy choice cannot be imported; global conflict requires recorded version',
    () async {
      const externalId = 'updates:moodleAnnouncement';
      final row = AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.manual,
          AcademicRecordKind.reminderPreference,
          externalId,
        ),
        source: AcademicSource.manual,
        kind: AcademicRecordKind.reminderPreference,
        externalId: externalId,
        title: 'Moodle announcement alerts',
        payload: const {'source': 'moodleAnnouncement', 'enabled': true},
        syncedAt: DateTime.utc(2027),
      );
      await h.db.upsertAcademicRecord(row);
      final state = await h.prepared();
      final candidate = state.legacyPreferences.single;
      expect(candidate.intent.target, 'moodle');
      await h.db.upsertAcademicRecord(
        row.copyWith(payload: {...row.payload, 'enabled': false}),
      );
      await expectLater(
        h.controller.importLegacyPreference(
          expected: state,
          candidate: candidate,
        ),
        throwsFormatException,
      );
      expect(
        (await h.controller.load()).view!.checkpoint.snapshot.records,
        isEmpty,
      );
      final off = AcademicUserIntent.set(
        AcademicUserIntentType.academicUpdates,
        'moodle',
        false,
      );
      final inherited = AcademicUserIntent.inherit(
        AcademicUserIntentType.academicUpdates,
        'moodle',
      );
      final base = (await h.controller.load()).view!.checkpoint.snapshot;
      await h.controller.saveGlobalIntent(
        expected: await h.controller.load(),
        intent: off,
      );
      await h.repository.observe(
        accountId: owner,
        revision: 1,
        remote: base.editUserIntent(inherited, 'other'),
      );
      final conflict = await h.controller.load();
      final record = conflict.view!.checkpoint.snapshot.record(
        AcademicSnapshotKind.userIntent,
        off.recordId,
      )!;
      expect(record.conflictingGroups, {'intent'});
      await expectLater(
        h.controller.resolveGlobalIntent(
          expected: conflict,
          selected: AcademicUserIntent.set(
            AcademicUserIntentType.academicUpdates,
            'moodle',
            true,
          ),
        ),
        throwsFormatException,
      );
      final resolved = await h.controller.resolveGlobalIntent(
        expected: conflict,
        selected: off,
      );
      expect(
        resolved.view!.checkpoint.snapshot
            .record(AcademicSnapshotKind.userIntent, off.recordId)!
            .resolvedGroups!['intent']!['value'],
        false,
      );
      expect(resolved.legacyPreferences, isEmpty);
      expect(
        (await h.db.readAcademicRecord(row.key))!.payload['enabled'],
        false,
      );
    },
  );
  test(
    'new reminder defaults preserve off and zero; cannot overwrite existing via create',
    () async {
      final initial = await h.prepared();
      final off = AcademicUserIntent.set(
        AcademicUserIntentType.evaluationTypeReminder,
        'Éxame',
        null,
      );
      final added = await h.controller.saveGlobalIntent(
        expected: initial,
        intent: off,
        createOnly: true,
      );
      final zero = AcademicUserIntent.set(
        AcademicUserIntentType.evaluationTypeReminder,
        'exame',
        0,
      );
      await expectLater(
        h.controller.saveGlobalIntent(
          expected: added,
          intent: zero,
          createOnly: true,
        ),
        throwsFormatException,
      );
      final edited = await h.controller.saveGlobalIntent(
        expected: added,
        intent: zero,
      );
      expect(
        edited.view!.checkpoint.snapshot
            .record(AcademicSnapshotKind.userIntent, off.recordId)!
            .resolvedGroups!['intent']!['value'],
        0,
      );
      final foreign = AcademicUserIntent.set(
        AcademicUserIntentType.lectureTitle,
        'a' * 64,
        'Unverified',
      );
      await expectLater(
        h.controller.saveGlobalIntent(expected: edited, intent: foreign),
        throwsFormatException,
      );
    },
  );
}
