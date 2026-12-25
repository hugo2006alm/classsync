import 'dart:async';

import 'package:classsync/core/academic/academic_account_guard.dart';
import 'package:classsync/core/academic/local_academic_admission_probe.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/local_academic_admission.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _sentinel = 'synthetic-metadata-not-for-admission';
const _generation = '00000000-0000-4000-8000-000000000001';
const _otherGeneration = '00000000-0000-4000-8000-000000000002';
const _incompatible = [
  CredentialKey.syncLocalOwnerId,
  CredentialKey.syncAccountId,
  CredentialKey.syncAccountAuthSecret,
  CredentialKey.syncEncryptionKey,
  CredentialKey.syncDeviceId,
  CredentialKey.syncConfigRevision,
  CredentialKey.syncJobsRevision,
  CredentialKey.relayDeviceToken,
  CredentialKey.relayDeviceCredential,
  CredentialKey.firefliesApiKey,
  CredentialKey.firefliesConnections,
  CredentialKey.geminiApiKey,
  CredentialKey.notionToken,
];

class _FakePresenceStore extends SecureCredentialStore {
  final present = <CredentialKey>{};
  final containsCalls = <CredentialKey>[];
  final valueReads = <CredentialKey>[];
  int mutations = 0;
  bool failContains = false;
  bool failRead = false;
  String? generation;
  FutureOr<void> Function(CredentialKey key, int index)? onContains;
  FutureOr<String?> Function(int index)? onGeneration;

  @override
  Future<bool> contains(CredentialKey key) async {
    containsCalls.add(key);
    if (failContains) throw StateError(_sentinel);
    await onContains?.call(key, containsCalls.length);
    return present.contains(key);
  }

  @override
  Future<String?> read(CredentialKey key) async {
    valueReads.add(key);
    if (key != CredentialKey.syncPairingGeneration) {
      throw StateError('Unexpected sensitive value read.');
    }
    if (failRead) throw StateError(_sentinel);
    if (onGeneration != null) return await onGeneration!(valueReads.length);
    return generation;
  }

  @override
  Future<void> write(CredentialKey key, String value) async {
    mutations++;
    throw StateError('Unexpected credential write.');
  }

  @override
  Future<void> delete(CredentialKey key) async {
    mutations++;
    throw StateError('Unexpected credential deletion.');
  }
}

/// Track the actual synthetic SQLite queries and returned result shape. Never
/// retain row content or arguments. Fixture setup writes happen outside audit.
final class _MetadataAudit extends QueryInterceptor {
  bool active = false;
  bool failRead = false;
  int transactions = 0;
  int writes = 0;
  bool privateValueReturned = false;
  final selects = <String>[];
  final resultColumns = <Set<String>>[];

  void start() {
    active = true;
    transactions = 0;
    writes = 0;
    privateValueReturned = false;
    selects.clear();
    resultColumns.clear();
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    if (active) transactions++;
    return super.beginTransaction(parent);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (active) {
      selects.add(statement);
      if (failRead) throw StateError(_sentinel);
    }
    final result = await executor.runSelect(statement, args);
    if (active) {
      resultColumns.add(result.expand((row) => row.keys).toSet());
      privateValueReturned |= result.any(
        (row) => row.values.any(
          (value) => value is String && value.contains(_sentinel),
        ),
      );
    }
    return result;
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writes++;
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writes++;
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writes++;
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    if (active) writes++;
    return super.runBatched(executor, statements);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active &&
        RegExp(
          r'^\s*(INSERT|UPDATE|DELETE|REPLACE|CREATE|DROP|ALTER)',
          caseSensitive: false,
        ).hasMatch(statement)) {
      writes++;
    }
    return super.runCustom(executor, statement, args);
  }
}

AppSettings _localSettings() => AppSettings.defaults.copyWith(
  displayName: _sentinel,
  setupComplete: true,
  academicIntegrationsEnabled: true,
  relayBaseUrl: null,
  notionSubjectsDataSourceId: null,
  notionSummariesDataSourceId: null,
  notionMetadataEnabled: false,
  useAiClassification: false,
  backgroundMobileSync: false,
);

void main() {
  late ClassSyncDatabase database;
  late _FakePresenceStore store;
  late _MetadataAudit audit;
  late LocalAcademicAdmissionProbe probe;

  setUp(() async {
    audit = _MetadataAudit();
    database = ClassSyncDatabase(NativeDatabase.memory().interceptWith(audit));
    await database.initialize();
    store = _FakePresenceStore();
    probe = LocalAcademicAdmissionProbe(database, store);
  });

  tearDown(() async {
    audit.active = false;
    await database.close();
  });

  Future<void> completedLocal() async {
    final settings = _localSettings();
    expect(settings.isLocalAcademicOnly, isTrue);
    await database.saveSettings(settings);
  }

  Future<LocalAcademicAdmissionStatus> inspect({
    int expectedFixtureWrites = 0,
  }) async {
    audit.start();
    try {
      return await probe.inspect();
    } finally {
      audit.active = false;
      expect(audit.writes, expectedFixtureWrites);
      expect(audit.transactions, 0); // No DB transaction spans native presence.
      expect(store.mutations, 0);
      expect(audit.privateValueReturned, isFalse);
      expect(
        store.valueReads.every(
          (key) => key == CredentialKey.syncPairingGeneration,
        ),
        isTrue,
      );
    }
  }

  void noCredentialAccess() {
    expect(store.containsCalls, isEmpty);
    expect(store.valueReads, isEmpty);
  }

  test(
    'completed local candidate reads only metadata and exact key presence twice',
    () async {
      await completedLocal();
      // Optional source access and release access are intentionally not inspected.
      store.present.addAll([
        CredentialKey.portalUsername,
        CredentialKey.portalPassword,
        CredentialKey.moodleToken,
        CredentialKey.githubReleaseToken,
      ]);
      expect(await inspect(), LocalAcademicAdmissionStatus.standaloneCandidate);
      expect(store.containsCalls, [
        ..._incompatible,
        CredentialKey.syncPairingGeneration,
        ..._incompatible,
        CredentialKey.syncPairingGeneration,
      ]);
      expect(store.valueReads, isEmpty);
      expect(audit.selects.length, 2);
      for (final sql in audit.selects) {
        expect(sql, contains('LIMIT 2'));
        expect(
          sql,
          contains('EXISTS(SELECT 1 FROM academic_snapshot_checkpoints)'),
        );
        expect(sql, contains('EXISTS(SELECT 1 FROM sync_jobs)'));
        expect(sql, isNot(contains('snapshot_json')));
        expect(sql, isNot(contains('transcript_json')));
        expect(sql, isNot(contains('display_name')));
      }
      expect(audit.resultColumns, [
        {'settings_count', 'completed_local', 'has_checkpoint', 'has_jobs'},
        {'settings_count', 'completed_local', 'has_checkpoint', 'has_jobs'},
      ]);
    },
  );

  test(
    'missing, extra and wrong singleton settings cannot be synthesized as local',
    () async {
      await completedLocal();
      final settingsRow = await database
          .select(database.settingsRecords)
          .getSingle();
      await database.delete(database.settingsRecords).go();
      expect(await inspect(), LocalAcademicAdmissionStatus.ambiguousSettings);
      noCredentialAccess();
      await database
          .into(database.settingsRecords)
          .insert(settingsRow.copyWith(id: 2));
      expect(
        await inspect(),
        LocalAcademicAdmissionStatus.notCompletedLocalWorkspace,
      );
      noCredentialAccess();
      await database.into(database.settingsRecords).insert(settingsRow);
      expect(await inspect(), LocalAcademicAdmissionStatus.ambiguousSettings);
      noCredentialAccess();
    },
  );

  test(
    'default incomplete settings and non-local mode fail before credential access',
    () async {
      expect(
        await inspect(),
        LocalAcademicAdmissionStatus.notCompletedLocalWorkspace,
      );
      noCredentialAccess();
      await completedLocal();
      for (final statement in [
        'UPDATE settings_records SET setup_complete = 0',
        'UPDATE settings_records SET academic_integrations_enabled = 0',
        "UPDATE settings_records SET relay_base_url = ''",
        "UPDATE settings_records SET notion_subjects_data_source_id = ''",
        "UPDATE settings_records SET notion_summaries_data_source_id = ''",
      ]) {
        await completedLocal();
        await database.customStatement(statement);
        expect(
          await inspect(),
          LocalAcademicAdmissionStatus.notCompletedLocalWorkspace,
        );
        noCredentialAccess();
      }
    },
  );

  test(
    'checkpoint presence blocks without snapshot content; schema already rejects non-singleton id',
    () async {
      await completedLocal();
      AcademicSnapshotCheckpointsCompanion checkpoint(int id) =>
          AcademicSnapshotCheckpointsCompanion.insert(
            id: Value(id),
            ownerAccountId: _sentinel,
            writerId: _sentinel,
            snapshotJson: _sentinel,
          );

      // The pinned schema already enforces id=1. Do not disable that constraint
      // merely to manufacture an impossible current-schema fixture.
      await expectLater(
        database
            .into(database.academicSnapshotCheckpoints)
            .insert(checkpoint(2)),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'existing singleton constraint',
            contains('CHECK constraint failed'),
          ),
        ),
      );
      await database
          .into(database.academicSnapshotCheckpoints)
          .insert(checkpoint(1));
      expect(await inspect(), LocalAcademicAdmissionStatus.checkpointPresent);
      noCredentialAccess();
      expect(audit.selects.length, 1);
      expect(audit.selects.single, isNot(contains('owner_account_id')));
      expect(audit.selects.single, isNot(contains('writer_id')));
      expect(audit.selects.single, isNot(contains('snapshot_json')));
    },
  );

  test(
    'existing lecture jobs block without loading titles, transcripts or summaries',
    () async {
      await completedLocal();
      final now = DateTime.utc(2027, 1, 1);
      await database
          .into(database.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              id: 'synthetic-job',
              firefliesId: 'synthetic-lecture',
              meetingTitle: _sentinel,
              meetingDate: now,
              transcriptJson: const Value(_sentinel),
              summaryJson: const Value(_sentinel),
              discoveredAt: now,
              updatedAt: now,
            ),
          );
      expect(await inspect(), LocalAcademicAdmissionStatus.lectureJobsPresent);
      noCredentialAccess();
      expect(audit.selects.length, 1);
    },
  );

  test(
    'every incompatible marker presence, even empty or partial, refuses without value reads',
    () async {
      await completedLocal();
      for (final key in _incompatible) {
        store.present
          ..clear()
          ..add(key);
        store.containsCalls.clear();
        expect(
          await inspect(),
          LocalAcademicAdmissionStatus.incompatibleCredentialPresent,
        );
        expect(store.containsCalls.last, key);
        expect(store.valueReads, isEmpty);
      }
    },
  );

  test(
    'actual secure-storage wrapper detects empty mock residual as present',
    () async {
      // Pinned plugin's in-memory mock; no native user store is contacted.
      FlutterSecureStorage.setMockInitialValues({
        CredentialKey.syncAccountAuthSecret.storageKey: '',
        CredentialKey.portalPassword.storageKey: _sentinel,
      });
      final mocked = SecureCredentialStore();
      expect(
        await mocked.contains(CredentialKey.syncAccountAuthSecret),
        isTrue,
      );
      expect(await mocked.contains(CredentialKey.syncAccountId), isFalse);
      await completedLocal();
      final result = await LocalAcademicAdmissionProbe(
        database,
        mocked,
      ).inspect();
      expect(
        result,
        LocalAcademicAdmissionStatus.incompatibleCredentialPresent,
      );
      expect(
        await mocked.contains(CredentialKey.syncAccountAuthSecret),
        isTrue,
      );
      expect(await mocked.contains(CredentialKey.portalPassword), isTrue);
      FlutterSecureStorage.setMockInitialValues({});
    },
  );

  test(
    'canonical standalone generation alone is observed, not promoted to owner',
    () async {
      await completedLocal();
      store.present.add(CredentialKey.syncPairingGeneration);
      store.generation = _generation;
      expect(await inspect(), LocalAcademicAdmissionStatus.standaloneCandidate);
      expect(store.valueReads, [
        CredentialKey.syncPairingGeneration,
        CredentialKey.syncPairingGeneration,
      ]);
      expect(store.present, {CredentialKey.syncPairingGeneration});
    },
  );

  test(
    'present missing, empty, padded or malformed generation blocks without rewriting',
    () async {
      await completedLocal();
      store.present.add(CredentialKey.syncPairingGeneration);
      for (final invalid in [
        null,
        '',
        ' $_generation',
        '$_generation\n',
        '\ufeff$_generation',
        'not-a-uuid',
      ]) {
        store.generation = invalid;
        store.valueReads.clear();
        expect(
          await inspect(),
          LocalAcademicAdmissionStatus.invalidPairingGeneration,
        );
        expect(store.valueReads, [CredentialKey.syncPairingGeneration]);
        expect(store.present, {CredentialKey.syncPairingGeneration});
      }
    },
  );

  test(
    'generation change and disappearance between observations require fresh status',
    () async {
      await completedLocal();
      store.present.add(CredentialKey.syncPairingGeneration);
      store.onGeneration = (index) =>
          index == 1 ? _generation : _otherGeneration;
      expect(await inspect(), LocalAcademicAdmissionStatus.changedDuringProbe);
      store.onGeneration = null;
      store.generation = _generation;
      store.valueReads.clear();
      store.containsCalls.clear();
      store.onContains = (key, index) {
        if (index == _incompatible.length + 2) {
          store.present.remove(CredentialKey.syncPairingGeneration);
        }
      };
      expect(await inspect(), LocalAcademicAdmissionStatus.changedDuringProbe);
    },
  );

  test(
    'new credential presence between observations requires fresh status',
    () async {
      await completedLocal();
      store.onContains = (key, index) {
        if (index == _incompatible.length + 2) {
          store.present.add(CredentialKey.syncLocalOwnerId);
        }
      };
      expect(await inspect(), LocalAcademicAdmissionStatus.changedDuringProbe);
      expect(store.valueReads, isEmpty);
    },
  );

  test(
    'actual fixture DB change while presence is pending is observed, no held DB lock',
    () async {
      await completedLocal();
      final entered = Completer<void>();
      final proceed = Completer<void>();
      store.onContains = (key, index) async {
        if (index == 1) {
          entered.complete();
          await proceed.future;
        }
      };
      final future = inspect(expectedFixtureWrites: 1);
      await entered.future;
      try {
        // Deliberate external synthetic fixture mutation, not a probe write.
        await database.customStatement(
          'UPDATE settings_records SET setup_complete = 0',
        );
      } finally {
        proceed.complete();
      }
      expect(await future, LocalAcademicAdmissionStatus.changedDuringProbe);
    },
  );

  test(
    'same-isolate guard orders participating work before any observation',
    () async {
      await completedLocal();
      final entered = Completer<void>();
      final release = Completer<void>();
      final prior = AcademicAccountGuard.exclusive(() async {
        entered.complete();
        await release.future;
      });
      await entered.future;
      final future = inspect();
      await Future<void>.delayed(Duration.zero);
      expect(audit.selects, isEmpty);
      noCredentialAccess();
      release.complete();
      await prior;
      expect(await future, LocalAcademicAdmissionStatus.standaloneCandidate);
    },
  );

  test(
    'second-pass storage or database failures cannot preserve a prior candidate',
    () async {
      await completedLocal();
      store.onContains = (key, index) {
        if (index == _incompatible.length + 2) throw StateError(_sentinel);
      };
      expect(await inspect(), LocalAcademicAdmissionStatus.unavailable);
      expect(store.valueReads, isEmpty);
      store.containsCalls.clear();
      store.onContains = (key, index) {
        if (index == (_incompatible.length + 1) * 2) {
          audit.failRead = true;
        }
      };
      expect(await inspect(), LocalAcademicAdmissionStatus.unavailable);
      expect(audit.selects.length, 2);
      expect(store.valueReads, isEmpty);
    },
  );

  test(
    'storage or database failure is unavailable, no exception contents or fallback',
    () async {
      await completedLocal();
      store.failContains = true;
      expect(await inspect(), LocalAcademicAdmissionStatus.unavailable);
      expect(store.valueReads, isEmpty);
      store.failContains = false;
      store.present.add(CredentialKey.syncPairingGeneration);
      store.failRead = true;
      expect(await inspect(), LocalAcademicAdmissionStatus.unavailable);
      store.failRead = false;
      store.generation = _generation;
      store.containsCalls.clear();
      store.valueReads.clear();
      audit.failRead = true;
      expect(await inspect(), LocalAcademicAdmissionStatus.unavailable);
      noCredentialAccess();
    },
  );
}
