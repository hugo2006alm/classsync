import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_snapshot.dart';
import '../../domain/academic/manual_academic_snapshot_codec.dart';
import '../database/classsync_database.dart';
import '../integrations/relay/account_sync_client.dart';
import '../security/secure_credential_store.dart';
import 'academic_account_guard.dart';

class ManualAcademicSyncView {
  ManualAcademicSyncView({
    required this.checkpoint,
    required Iterable<AcademicSnapshotRecord> conflicts,
    required Iterable<String> changedEvaluationKeys,
  }) : conflicts = List.unmodifiable(conflicts),
       changedEvaluationKeys = Set.unmodifiable(changedEvaluationKeys);

  final AcademicSyncCheckpoint checkpoint;
  final List<AcademicSnapshotRecord> conflicts;

  /// Reconcile local deterministic reminder IDs only after commit. This
  /// repository never schedules notifications or requests OS permission.
  final Set<String> changedEvaluationKeys;
}

/// Owner-guarded atomic migration and projection, for the later opt-in service.
/// No production service calls this yet. In particular conflicts must have a
/// visible review UI and existing manual actions must use this repository before
/// any activation: held-out rows cannot silently disappear from the user's view.
class ManualAcademicSnapshotRepository {
  ManualAcademicSnapshotRepository({
    required ClassSyncDatabase database,
    required SecureCredentialStore credentials,
    DateTime Function()? now,
  }) : _database = database,
       _credentials = credentials,
       _now = now ?? DateTime.now;

  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;
  final DateTime Function() _now;

  Future<ManualAcademicSyncView> initialize(
    String accountId, {
    SyncAccount? expectedSession,
    String? expectedWriterId,
  }) => _ownedTransaction(accountId, () async {
    final existing = await _database.readAcademicCheckpoint(accountId);
    if (existing != null) {
      _assertWriter(existing, expectedWriterId);
      final projection = await _verifiedProjection(existing.snapshot);
      return _view(existing, projection);
    }
    if (expectedWriterId != null) {
      throw const FormatException(
        'The local workspace changed. Reopen it before editing.',
      );
    }
    // No provider/lecture rows are read, and a seed exception aborts before
    // writing the new owner checkpoint or changing a single cache row.
    final rows = await _manualRows();
    final checkpoint = await _database.initializeAcademicCheckpoint(
      accountId: accountId,
      seed: (writer) => ManualAcademicSnapshotCodec.seed(
        accountId: accountId,
        writerId: writer,
        localRows: rows,
      ),
    );
    final projection = await _verifiedProjection(checkpoint.snapshot);
    return _view(checkpoint, projection);
  }, expectedSession: expectedSession);

  Future<ManualAcademicSyncView> read(
    String accountId, {
    SyncAccount? expectedSession,
  }) => _ownedTransaction(accountId, () async {
    final checkpoint = await _requireCheckpoint(accountId);
    return _view(checkpoint, await _verifiedProjection(checkpoint.snapshot));
  }, expectedSession: expectedSession);

  Future<ManualAcademicSyncView> mutate({
    required String accountId,
    required int expectedGeneration,
    required AcademicSnapshot Function(
      AcademicSnapshot current,
      String writerId,
    )
    mutation,
    SyncAccount? expectedSession,
    String? expectedWriterId,
    Future<void> Function()? validateCurrent,
  }) => mutateSequence(
    accountId: accountId,
    expectedGeneration: expectedGeneration,
    mutations: [mutation],
    expectedSession: expectedSession,
    expectedWriterId: expectedWriterId,
    validateCurrent: validateCurrent,
  );

  /// Preserve the database's exact one-causal-sequence-per-mutation guard.
  /// Multiple semantic fields advance one at a time in the same outer owner
  /// transaction, so a failed later choice rolls back every earlier choice.
  Future<ManualAcademicSyncView> mutateSequence({
    required String accountId,
    required int expectedGeneration,
    required Iterable<
      AcademicSnapshot Function(AcademicSnapshot current, String writerId)
    >
    mutations,
    SyncAccount? expectedSession,
    String? expectedWriterId,
    Future<void> Function()? validateCurrent,
  }) {
    final steps = mutations.take(9).toList(growable: false);
    if (steps.isEmpty || steps.length > 8) {
      throw const FormatException(
        'Academic edit contains too many operations.',
      );
    }
    return _ownedTransaction(accountId, () async {
      final current = await _requireCheckpoint(accountId);
      _assertWriter(current, expectedWriterId);
      await _verifiedProjection(current.snapshot);
      await validateCurrent?.call();
      var next = current;
      var generation = expectedGeneration;
      for (final mutation in steps) {
        next = await _database.mutateAcademicCheckpoint(
          accountId: accountId,
          expectedGeneration: generation,
          mutate: mutation,
        );
        generation = next.generation;
      }
      final projected = await _applyProjection(next);
      await validateCurrent?.call();
      return projected;
    }, expectedSession: expectedSession);
  }

  /// Explicit recovery creates a different identity and retires the deleted
  /// record's concurrent variants in the same outer DB transaction. It never
  /// revives the tombstone or restores missing fields without user input.
  Future<ManualAcademicSyncView> restoreDeletedConflict({
    required String accountId,
    required int expectedGeneration,
    required AcademicSnapshotKind kind,
    required String deletedId,
    required String newId,
    required Map<String, Map<String, Object?>> groups,
    SyncAccount? expectedSession,
    String? expectedWriterId,
  }) => _ownedTransaction(accountId, () async {
    final current = await _requireCheckpoint(accountId);
    _assertWriter(current, expectedWriterId);
    await _verifiedProjection(current.snapshot);
    final created = await _database.mutateAcademicCheckpoint(
      accountId: accountId,
      expectedGeneration: expectedGeneration,
      mutate: (snapshot, writer) {
        final deleted = snapshot.record(kind, deletedId);
        if (deleted == null ||
            !deleted.isDeleted ||
            deleted.conflictingGroups.isEmpty ||
            snapshot.record(kind, newId) != null) {
          throw const FormatException(
            'The deleted conflict changed. Review it again.',
          );
        }
        return snapshot.edit(
          kind: kind,
          id: newId,
          writer: writer,
          changes: groups,
        );
      },
    );
    final resolved = await _database.mutateAcademicCheckpoint(
      accountId: accountId,
      expectedGeneration: created.generation,
      mutate: (snapshot, writer) =>
          snapshot.remove(kind: kind, id: deletedId, writer: writer),
    );
    return _applyProjection(resolved);
  }, expectedSession: expectedSession);

  /// After an explicitly reviewed recovery, change only the local writer.
  /// This is a local primitive for a future restore workflow, not an import,
  /// backup validator, public UI action, or account/device rekey.
  Future<ManualAcademicSyncView> renewWriterForRecovery({
    required SyncAccount account,
    required ManualAcademicSyncView expected,
  }) => _ownedTransaction(account.id, () async {
    final current = await _requireCheckpoint(account.id);
    final projection = await _verifiedProjection(current.snapshot);
    final recovered = await _database.renewAcademicWriterForRecovery(
      accountId: account.id,
      expected: expected.checkpoint,
    );
    return _view(recovered, projection);
  }, expectedSession: account);

  Future<ManualAcademicSyncView> observe({
    required String accountId,
    required int revision,
    required AcademicSnapshot remote,
    SyncAccount? expectedSession,
    String? expectedWriterId,
  }) => _ownedTransaction(accountId, () async {
    final current = await _requireCheckpoint(accountId);
    _assertWriter(current, expectedWriterId);
    await _verifiedProjection(current.snapshot);
    final next = await _database.mergeObservedAcademicCheckpoint(
      accountId: accountId,
      revision: revision,
      remote: remote,
    );
    return _applyProjection(next);
  }, expectedSession: expectedSession);

  /// Serialize local OS effects with in-process account and checkpoint
  /// changes. A generation/session recheck after each external effect lets
  /// the caller stop rather than continuing a stale plan. The OS is never
  /// called from a SQLite transaction. Native account switching/recovery must
  /// still reconcile/cancel the previous owner before activation.
  Future<T> withCurrentLocalEffects<T>({
    required SyncAccount account,
    String? expectedWriterId,
    int? expectedGeneration,
    required Future<T> Function(
      ManualAcademicSyncView view,
      Future<void> Function() verifyCurrent,
    )
    run,
  }) => AcademicAccountGuard.exclusive(() async {
    await _assertOwner(account.id, expectedSession: account);
    final view = await _database.transaction(() async {
      final current = await _requireCheckpoint(account.id);
      _assertWriter(current, expectedWriterId);
      if (expectedGeneration != null &&
          current.generation != expectedGeneration) {
        throw const FormatException('The local academic workspace changed.');
      }
      return _view(current, await _verifiedProjection(current.snapshot));
    });
    Future<void> verify() async {
      await _assertOwner(account.id, expectedSession: account);
      final current = await _database.readAcademicCheckpoint(account.id);
      if (current == null ||
          current.writerId != view.checkpoint.writerId ||
          current.generation != view.checkpoint.generation) {
        throw const FormatException('The local academic workspace changed.');
      }
    }

    await verify();
    final result = await run(view, verify);
    await verify();
    return result;
  });

  /// Check the exact paired session immediately before a network action.
  /// Account and credentials are checked again under the transaction guard
  /// when its result is applied, not just at the start of synchronization.
  Future<void> verifySession(
    SyncAccount expected, {
    String? expectedWriterId,
  }) => AcademicAccountGuard.exclusive(() async {
    await _assertOwner(expected.id, expectedSession: expected);
    if (expectedWriterId != null) {
      _assertWriter(await _requireCheckpoint(expected.id), expectedWriterId);
      await _assertOwner(expected.id, expectedSession: expected);
    }
  });

  // Use as a top-level guarded operation; never call inside another exclusive
  // AcademicAccountGuard operation. The HTTP exchange must happen outside this
  // short transaction. Verify secure owner before and after the nested DB work.
  Future<T> _ownedTransaction<T>(
    String accountId,
    Future<T> Function() work, {
    SyncAccount? expectedSession,
  }) => AcademicAccountGuard.exclusive(() async {
    await _assertOwner(accountId, expectedSession: expectedSession);
    return _database.withAcademicAccountEpoch(
      () => _database.transaction(() async {
        await _assertOwner(accountId, expectedSession: expectedSession);
        final value = await work();
        await _assertOwner(accountId, expectedSession: expectedSession);
        return value;
      }),
    );
  });

  Future<void> _assertOwner(
    String accountId, {
    SyncAccount? expectedSession,
  }) async {
    if ((await _database.readSettings()).isLocalAcademicOnly) {
      throw const FormatException('This academic workspace is local only.');
    }
    final expected = <CredentialKey, String>{
      CredentialKey.syncAccountId: accountId,
      CredentialKey.syncLocalOwnerId: accountId,
      if (expectedSession != null) ...{
        CredentialKey.syncAccountAuthSecret: expectedSession.authSecret,
        CredentialKey.syncEncryptionKey: expectedSession.encryptionKey,
        CredentialKey.syncDeviceId: expectedSession.deviceId,
      },
    };
    if (expectedSession != null && expectedSession.id != accountId) {
      throw const FormatException(
        'The paired academic account changed. Local data was kept.',
      );
    }
    final keys = expected.keys.toList();
    final values = await Future.wait(keys.map(_credentials.read));
    for (var index = 0; index < keys.length; index++) {
      final value = expected[keys[index]]!;
      if (value.isEmpty || values[index] != value) {
        throw const FormatException(
          'The paired academic account changed. Local data was kept.',
        );
      }
    }
  }

  static void _assertWriter(AcademicSyncCheckpoint current, String? expected) {
    if (expected != null && current.writerId != expected) {
      throw const FormatException(
        'The local workspace changed. Reopen it before editing.',
      );
    }
  }

  Future<AcademicSyncCheckpoint> _requireCheckpoint(String accountId) async {
    final checkpoint = await _database.readAcademicCheckpoint(accountId);
    if (checkpoint == null) {
      throw const FormatException('Academic checkpoint is not initialized.');
    }
    return checkpoint;
  }

  Future<List<AcademicRecord>> _manualRows() async => [
    ...await _database.readAcademicRecords(
      source: AcademicSource.manual,
      kind: AcademicRecordKind.evaluation,
    ),
    ...await _database.readAcademicRecords(
      source: AcademicSource.manual,
      kind: AcademicRecordKind.grade,
    ),
  ];

  /// An old client, untracked legacy action or partial local edit must never be
  /// silently overwritten. Compare the current projection before any mutation;
  /// divergent rows remain local and require an explicit reconciliation path.
  Future<ManualAcademicProjection> _verifiedProjection(
    AcademicSnapshot snapshot,
  ) async {
    final projection = ManualAcademicSnapshotCodec.project(
      snapshot,
      projectedAt: _now(),
    );
    final expected = {for (final row in projection.visible) row.key: row};
    final actual = {for (final row in await _manualRows()) row.key: row};
    final blocked = <String>[];
    for (final key in {...expected.keys, ...actual.keys}) {
      final desired = expected[key];
      final existing = actual[key];
      if (desired == null || existing == null) {
        blocked.add(key);
        continue;
      }
      try {
        if (!ManualAcademicSnapshotCodec.equivalent(existing, desired)) {
          blocked.add(key);
        }
      } on FormatException {
        blocked.add(key);
      }
    }
    if (blocked.isNotEmpty) throw ManualAcademicMigrationBlocked(blocked);
    return projection;
  }

  Future<ManualAcademicSyncView> _applyProjection(
    AcademicSyncCheckpoint checkpoint,
  ) async {
    final projection = ManualAcademicSnapshotCodec.project(
      checkpoint.snapshot,
      projectedAt: _now(),
    );
    final changedEvaluations = <String>{};
    for (final row in projection.visible) {
      final previous = await _database.readAcademicRecord(row.key);
      if (previous != null) {
        _assertOwnedRow(previous, row.key, row.kind, row.externalId);
        if (ManualAcademicSnapshotCodec.equivalent(previous, row)) continue;
      }
      await _database.upsertAcademicRecord(row);
      if (row.kind == AcademicRecordKind.evaluation) {
        changedEvaluations.add(row.key);
      }
    }
    for (final record in checkpoint.snapshot.records) {
      if (record.kind == AcademicSnapshotKind.userIntent) continue;
      final key = ManualAcademicSnapshotCodec.keyFor(record);
      if (!projection.hiddenKeys.contains(key)) continue;
      final previous = await _database.readAcademicRecord(key);
      if (previous == null) continue;
      final kind = switch (record.kind) {
        AcademicSnapshotKind.manualEvaluation => AcademicRecordKind.evaluation,
        AcademicSnapshotKind.manualGrade => AcademicRecordKind.grade,
        AcademicSnapshotKind.userIntent => throw StateError(
          'User intent is not a manual cache record.',
        ),
      };
      _assertOwnedRow(previous, key, kind, record.id);
      await _database.deleteAcademicRecord(key);
      if (kind == AcademicRecordKind.evaluation) changedEvaluations.add(key);
    }
    // Any failure rolls both the typed checkpoint and cache projection back.
    await _verifiedProjection(checkpoint.snapshot);
    return _view(checkpoint, projection, changedEvaluations);
  }

  static void _assertOwnedRow(
    AcademicRecord row,
    String key,
    AcademicRecordKind kind,
    String externalId,
  ) {
    if (row.source != AcademicSource.manual ||
        row.key != key ||
        row.kind != kind ||
        row.externalId != externalId) {
      throw const FormatException('Conflicting local academic row identity.');
    }
  }

  static ManualAcademicSyncView _view(
    AcademicSyncCheckpoint checkpoint,
    ManualAcademicProjection projection, [
    Iterable<String> changed = const [],
  ]) => ManualAcademicSyncView(
    checkpoint: checkpoint,
    conflicts: projection.conflicts,
    changedEvaluationKeys: changed,
  );
}
