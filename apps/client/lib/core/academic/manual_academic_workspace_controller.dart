import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_snapshot.dart';
import '../../domain/academic/academic_user_intent.dart';
import '../../domain/academic/academic_intent_projection.dart';
import '../../domain/academic/manual_academic_snapshot_codec.dart';
import '../../domain/settings/app_settings.dart';
import '../database/classsync_database.dart';
import '../integrations/relay/account_sync_client.dart';
import '../security/secure_credential_store.dart';
import '../sync/manual_academic_device_sync_service.dart';
import 'academic_account_guard.dart';
import 'manual_academic_snapshot_repository.dart';
import 'manual_academic_reminder_reconciler.dart';

enum ManualAcademicWorkspaceStatus {
  unpaired,
  needsPreparation,
  needsMigrationReview,
  needsWriterRecovery,
  ready,
}

class ManualAcademicMigrationIssue {
  const ManualAcademicMigrationIssue({
    required this.label,
    required this.kindLabel,
  });
  final String label;
  final String kindLabel;
}

class LegacyAcademicPreferenceCandidate {
  const LegacyAcademicPreferenceCandidate({
    required this.recordKey,
    required this.label,
    required this.intent,
  });
  final String recordKey, label;
  final AcademicUserIntent intent;
}

/// Internal validation only. The released provider does not supply a relay.
/// An isolated test must deliberately choose an endpoint and synthetic
/// account; never use the normal device relay or a signed-in user's account.
final class ManualAcademicPreviewRelay {
  ManualAcademicPreviewRelay({
    required String baseUrl,
    required String syntheticAccountId,
  }) : _baseUrl = AccountSyncClient.academicRelayBaseUrl(baseUrl),
       _accountId = AcademicSnapshot.empty(syntheticAccountId).accountId {
    String host(String url) =>
        Uri.parse(url).host.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    if (host(_baseUrl) == host(AppSettings.productionRelayBaseUrl)) {
      throw const FormatException(
        'The academic preview cannot use the production relay.',
      );
    }
  }

  final String _baseUrl, _accountId;

  bool _allows(SyncAccount session) => session.id == _accountId;
}

enum ManualAcademicPreviewReminderStatus { unavailable, needsCheck, checked }

/// Explicitly injected local-only fixture. The shipped provider supplies no
/// effects capability. A native trial needs separate approval and validation.
final class ManualAcademicPreviewReminders {
  ManualAcademicPreviewReminders({
    required String syntheticAccountId,
    required ManualAcademicReminderReconciler reconciler,
  }) : _accountId = AcademicSnapshot.empty(syntheticAccountId).accountId,
       _reconciler = reconciler;

  final String _accountId;
  final ManualAcademicReminderReconciler _reconciler;
  bool _allows(SyncAccount session) => session.id == _accountId;
}

/// A synthetic rehearsal is given an independently verified checkpoint of
/// an already restored, isolated SQLite copy. This does not open/import a
/// file, validate an external backup, or authorize a production recovery.
final class ManualAcademicPreviewRecovery {
  ManualAcademicPreviewRecovery({
    required String syntheticAccountId,
    required AcademicSyncCheckpoint restoredCheckpoint,
  }) : _accountId = AcademicSnapshot.empty(syntheticAccountId).accountId,
       _restored = restoredCheckpoint {
    if (_restored.snapshot.accountId != _accountId) {
      throw const FormatException('Restored copy belongs to another account.');
    }
  }

  final String _accountId;
  final AcademicSyncCheckpoint _restored;

  void _requireOwner(SyncAccount session) {
    if (session.id != _accountId) {
      throw const FormatException(
        'The restored copy is not approved for this pairing.',
      );
    }
  }

  bool _needsAdoption(AcademicSyncCheckpoint current) {
    if (current.snapshot.accountId == _accountId) {
      if (current.writerId == _restored.writerId &&
          current.generation == _restored.generation &&
          current.confirmedRevision == _restored.confirmedRevision &&
          current.remoteFingerprint == _restored.remoteFingerprint &&
          current.snapshot.encode() == _restored.snapshot.encode()) {
        return true;
      }
      // In the known isolated profile, a different durable writer plus the
      // complete preserved history/watermark is the continuation of adoption.
      // An old writer with changed state, another owner, or a stale/partial
      // copy never qualifies. Detecting arbitrary replacement of both local
      // DB and trust state still belongs to authenticated restore (#126).
      if (current.writerId != _restored.writerId &&
          current.generation > _restored.generation &&
          current.confirmedRevision >= _restored.confirmedRevision &&
          (current.confirmedRevision > _restored.confirmedRevision ||
              current.remoteFingerprint == _restored.remoteFingerprint) &&
          current.snapshot.merge(_restored.snapshot).encode() ==
              current.snapshot.encode()) {
        return false;
      }
    }
    throw const FormatException(
      'The restored copy changed. Review the original again.',
    );
  }
}

class ManualAcademicWorkspaceState {
  ManualAcademicWorkspaceState({
    required this.status,
    this.accountId,
    String? sessionFingerprint,
    this.view,
    Iterable<ManualAcademicMigrationIssue> migrationIssues = const [],
    Iterable<LegacyAcademicPreferenceCandidate> legacyPreferences = const [],
    this.unsupportedPreferences = 0,
    this.pending = false,
    this.canSync = false,
    this.reminderStatus = ManualAcademicPreviewReminderStatus.unavailable,
  }) : migrationIssues = List.unmodifiable(migrationIssues),
       legacyPreferences = List.unmodifiable(legacyPreferences),
       _sessionFingerprint = sessionFingerprint;
  final ManualAcademicWorkspaceStatus status;
  final String? accountId;
  final String? _sessionFingerprint;
  final ManualAcademicSyncView? view;
  final List<ManualAcademicMigrationIssue> migrationIssues;
  final List<LegacyAcademicPreferenceCandidate> legacyPreferences;
  final int unsupportedPreferences;
  final bool pending, canSync;
  final ManualAcademicPreviewReminderStatus reminderStatus;
}

/// Coordinates explicit local user actions for the gated workspace preview.
/// No automatic pairing, backup, account mutation or network access on load,
/// preparation or CRUD. Network sync needs a separate explicit action and a
/// preconfigured synthetic validation environment; ordinary settings do not
/// authorize it even when the local review preview can be opened.
class ManualAcademicWorkspaceController {
  ManualAcademicWorkspaceController({
    required ClassSyncDatabase database,
    required SecureCredentialStore credentials,
    required ManualAcademicSnapshotRepository repository,
    required ManualAcademicDeviceSyncService sync,
    ManualAcademicPreviewRelay? previewRelay,
    ManualAcademicPreviewReminders? previewReminders,
    ManualAcademicPreviewRecovery? previewRecovery,
  }) : _database = database,
       _credentials = credentials,
       _repository = repository,
       _sync = sync,
       _previewRelay = previewRelay,
       _previewReminders = previewReminders,
       _previewRecovery = previewRecovery;
  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;
  final ManualAcademicSnapshotRepository _repository;
  final ManualAcademicDeviceSyncService _sync;
  final ManualAcademicPreviewRelay? _previewRelay;
  final ManualAcademicPreviewReminders? _previewReminders;
  final ManualAcademicPreviewRecovery? _previewRecovery;

  Future<SyncAccount?> _session() => AcademicAccountGuard.exclusive(() async {
    // A local workspace is independent of even a retained or partial pairing.
    if ((await _database.readSettings()).isLocalAcademicOnly) return null;
    final values = await Future.wait([
      _credentials.read(CredentialKey.syncAccountId),
      _credentials.read(CredentialKey.syncLocalOwnerId),
      _credentials.read(CredentialKey.syncAccountAuthSecret),
      _credentials.read(CredentialKey.syncEncryptionKey),
      _credentials.read(CredentialKey.syncDeviceId),
    ]);
    if (values.first == null || values.first!.isEmpty) return null;
    if (values.any((value) => value == null || value.isEmpty) ||
        values[0] != values[1]) {
      throw const FormatException(
        'The paired academic account changed. Local records were kept.',
      );
    }
    return SyncAccount(
      id: values[0]!,
      authSecret: values[2]!,
      encryptionKey: values[3]!,
      deviceId: values[4]!,
    );
  });

  // An opaque, process-local lifecycle comparison. No credential strings are
  // exposed through the workspace state or written to disk.
  static String _fingerprint(SyncAccount session) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            session.id,
            session.deviceId,
            session.authSecret,
            session.encryptionKey,
          ]),
        ),
      )
      .toString();

  Future<ManualAcademicWorkspaceState> load() async {
    final session = await _session();
    if (session == null) {
      return ManualAcademicWorkspaceState(
        status: ManualAcademicWorkspaceStatus.unpaired,
      );
    }
    _previewRecovery?._requireOwner(session);
    await _repository.verifySession(session);
    final saved = await _database.readAcademicCheckpoint(session.id);
    if (saved == null) {
      if (_previewRecovery != null) {
        throw const FormatException(
          'The reviewed restored checkpoint is missing.',
        );
      }
      await _repository.verifySession(session);
      return ManualAcademicWorkspaceState(
        status: ManualAcademicWorkspaceStatus.needsPreparation,
        accountId: session.id,
        sessionFingerprint: _fingerprint(session),
      );
    }
    try {
      return await _ready(
        session,
        await _repository.read(session.id, expectedSession: session),
      );
    } on ManualAcademicMigrationBlocked catch (error) {
      if (_previewRecovery != null) {
        throw const FormatException(
          'The restored record projection changed. Keep the original copy for review.',
        );
      }
      return _review(session, error);
    }
  }

  Future<ManualAcademicWorkspaceState> prepare(
    ManualAcademicWorkspaceState expected,
  ) async {
    if (_previewRecovery != null) {
      throw const FormatException(
        'Review the restored copy instead of preparing a new workspace.',
      );
    }
    final session = await _session();
    if (session == null ||
        expected.accountId != session.id ||
        expected._sessionFingerprint != _fingerprint(session) ||
        (expected.status != ManualAcademicWorkspaceStatus.needsPreparation &&
            expected.status !=
                ManualAcademicWorkspaceStatus.needsMigrationReview)) {
      throw const FormatException(
        'Reopen the paired academic workspace before preparing.',
      );
    }
    try {
      final view = await _repository.initialize(
        session.id,
        expectedSession: session,
      );
      return await _afterCommit(session, view);
    } on ManualAcademicMigrationBlocked catch (error) {
      return _review(session, error);
    }
  }

  /// Complete the explicit recovery review before any offline edit, sync or
  /// reminder action. The prior writer's causal state and local projection
  /// remain exactly intact on adoption.
  Future<ManualAcademicWorkspaceState> completeWriterRecovery(
    ManualAcademicWorkspaceState expected,
  ) async {
    final recovery = _previewRecovery;
    final session = await _session();
    if (recovery == null ||
        session == null ||
        expected.status != ManualAcademicWorkspaceStatus.needsWriterRecovery ||
        expected.accountId != session.id ||
        expected._sessionFingerprint != _fingerprint(session) ||
        expected.view == null) {
      throw const FormatException('Open the reviewed restored copy first.');
    }
    recovery._requireOwner(session);
    if (!recovery._needsAdoption(expected.view!.checkpoint)) {
      throw const FormatException('The restored copy was already adopted.');
    }
    final renewed = await _repository.renewWriterForRecovery(
      account: session,
      expected: expected.view!,
    );
    if (recovery._needsAdoption(renewed.checkpoint)) {
      throw const FormatException(
        'The restored copy could not adopt a new writer.',
      );
    }
    return _afterCommit(session, renewed);
  }

  Future<ManualAcademicWorkspaceState> _review(
    SyncAccount session,
    ManualAcademicMigrationBlocked error,
  ) async {
    // These are local-only user-visible labels, not transmitted or logged.
    await _repository.verifySession(session);
    final issues = <ManualAcademicMigrationIssue>[];
    for (final key in error.recordKeys) {
      final row = await _database.readAcademicRecord(key);
      if (row != null && ManualAcademicSnapshotCodec.owns(row)) {
        issues.add(
          ManualAcademicMigrationIssue(
            label: row.title,
            kindLabel: row.kind == AcademicRecordKind.grade
                ? 'Manual grade'
                : 'Manual evaluation',
          ),
        );
      } else {
        issues.add(
          const ManualAcademicMigrationIssue(
            label: 'Local record changed or is missing',
            kindLabel: 'Manual record',
          ),
        );
      }
    }
    await _repository.verifySession(session);
    return ManualAcademicWorkspaceState(
      status: ManualAcademicWorkspaceStatus.needsMigrationReview,
      accountId: session.id,
      sessionFingerprint: _fingerprint(session),
      migrationIssues: issues,
    );
  }

  Future<SyncAccount> _requireSession(
    ManualAcademicWorkspaceState expected,
  ) async {
    final session = await _session();
    if (session == null ||
        expected.status != ManualAcademicWorkspaceStatus.ready ||
        expected.accountId != session.id ||
        expected._sessionFingerprint != _fingerprint(session) ||
        expected.view == null) {
      throw const FormatException(
        'Reopen the paired academic workspace before editing.',
      );
    }
    final current = await _database.readAcademicCheckpoint(session.id);
    if (current == null ||
        current.writerId != expected.view!.checkpoint.writerId ||
        current.generation != expected.view!.checkpoint.generation) {
      throw const FormatException(
        'The local workspace changed. Reopen it before editing.',
      );
    }
    final recovery = _previewRecovery;
    if (recovery != null) {
      recovery._requireOwner(session);
      if (recovery._needsAdoption(current)) {
        throw const FormatException(
          'Adopt the restored copy before editing or syncing.',
        );
      }
    }
    await _repository.verifySession(session);
    return session;
  }

  static void _requireManualKind(AcademicSnapshotKind kind) {
    if (kind == AcademicSnapshotKind.userIntent) {
      throw const FormatException(
        'Review this user intent in its own workspace.',
      );
    }
  }

  Future<ManualAcademicWorkspaceState> save({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    String? id,
    required Map<String, Map<String, Object?>> groups,
  }) async {
    _requireManualKind(kind);
    final session = await _requireSession(expected);
    final snapshot = expected.view!.checkpoint.snapshot;
    final key = id ?? 'manual-${const Uuid().v4()}';
    final previous = snapshot.record(kind, key);
    if (id != null && (previous == null || previous.resolvedGroups == null)) {
      throw const FormatException(
        'Review the changed manual record before editing.',
      );
    }
    if (id == null && previous != null) {
      throw const FormatException(
        'Manual record identity already exists. Retry creation.',
      );
    }
    final prior = previous?.resolvedGroups;
    if (prior != null &&
        (prior.length != groups.length ||
            prior.keys.any((group) => !groups.containsKey(group)))) {
      throw const FormatException('Manual changes are incomplete.');
    }
    final changes = {
      for (final entry in groups.entries)
        if (prior == null ||
            !const DeepCollectionEquality().equals(
              entry.value,
              prior[entry.key],
            ))
          entry.key: entry.value,
    };
    if (changes.isEmpty) return load();
    return _mutate(
      session,
      expected,
      (current, writer) =>
          current.edit(kind: kind, id: key, writer: writer, changes: changes),
    );
  }

  Future<ManualAcademicWorkspaceState> remove({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
  }) async {
    _requireManualKind(kind);
    final session = await _requireSession(expected);
    return _mutate(session, expected, (snapshot, writer) {
      final record = snapshot.record(kind, id);
      if (record?.resolvedGroups == null) {
        throw const FormatException(
          'Review the changed manual record before deleting.',
        );
      }
      return snapshot.remove(kind: kind, id: id, writer: writer);
    });
  }

  Future<ManualAcademicWorkspaceState> resolve({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
    required Map<String, Map<String, Object?>> selections,
  }) async {
    _requireManualKind(kind);
    final session = await _requireSession(expected);
    return _mutate(session, expected, (snapshot, writer) {
      final conflict = snapshot.record(kind, id);
      if (conflict == null ||
          conflict.isDeleted ||
          conflict.conflictingGroups.isEmpty ||
          conflict.conflictingGroups.length != selections.length ||
          conflict.conflictingGroups.any(
            (group) => !selections.containsKey(group),
          )) {
        throw const FormatException('The conflict changed. Review it again.');
      }
      for (final entry in selections.entries) {
        if (!conflict
            .valuesFor(entry.key)
            .any(
              (value) =>
                  const DeepCollectionEquality().equals(value, entry.value),
            )) {
          throw const FormatException('Choose one of the recorded versions.');
        }
      }
      return snapshot.edit(
        kind: kind,
        id: id,
        writer: writer,
        changes: selections,
        resolveConflict: true,
      );
    });
  }

  Future<ManualAcademicWorkspaceState> keepDeleted({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
  }) async {
    _requireManualKind(kind);
    final session = await _requireSession(expected);
    return _mutate(session, expected, (snapshot, writer) {
      final record = snapshot.record(kind, id);
      if (record == null ||
          !record.isDeleted ||
          record.conflictingGroups.isEmpty) {
        throw const FormatException('The deletion changed. Review it again.');
      }
      return snapshot.remove(kind: kind, id: id, writer: writer);
    });
  }

  Future<ManualAcademicWorkspaceState> restoreDeleted({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
    required Map<String, Map<String, Object?>> groups,
  }) async {
    _requireManualKind(kind);
    final session = await _requireSession(expected);
    final restored = await _repository.restoreDeletedConflict(
      accountId: session.id,
      expectedGeneration: expected.view!.checkpoint.generation,
      expectedWriterId: expected.view!.checkpoint.writerId,
      kind: kind,
      deletedId: id,
      newId: 'manual-${const Uuid().v4()}',
      groups: groups,
      expectedSession: session,
    );
    return _afterCommit(session, restored);
  }

  static void _requireGlobalIntent(AcademicUserIntent intent) {
    if (intent.type != AcademicUserIntentType.evaluationTypeReminder &&
        intent.type != AcademicUserIntentType.academicUpdates) {
      throw const FormatException(
        'Review the verified local source for this account choice.',
      );
    }
  }

  Future<ManualAcademicWorkspaceState> saveGlobalIntent({
    required ManualAcademicWorkspaceState expected,
    required AcademicUserIntent intent,
    bool createOnly = false,
  }) async {
    _requireGlobalIntent(intent);
    final session = await _requireSession(expected);
    return _mutate(session, expected, (snapshot, writer) {
      if (createOnly &&
          snapshot.record(AcademicSnapshotKind.userIntent, intent.recordId) !=
              null) {
        throw const FormatException(
          'This choice already exists. Review it before editing.',
        );
      }
      return snapshot.editUserIntent(intent, writer);
    });
  }

  Future<ManualAcademicWorkspaceState> resolveGlobalIntent({
    required ManualAcademicWorkspaceState expected,
    required AcademicUserIntent selected,
  }) async {
    _requireGlobalIntent(selected);
    final session = await _requireSession(expected);
    return _mutate(
      session,
      expected,
      (snapshot, writer) => snapshot.resolveUserIntent(selected, writer),
    );
  }

  Future<ManualAcademicWorkspaceState> importLegacyPreference({
    required ManualAcademicWorkspaceState expected,
    required LegacyAcademicPreferenceCandidate candidate,
  }) async {
    _requireGlobalIntent(candidate.intent);
    final session = await _requireSession(expected);
    final view = await _repository.mutate(
      accountId: session.id,
      expectedGeneration: expected.view!.checkpoint.generation,
      expectedWriterId: expected.view!.checkpoint.writerId,
      expectedSession: session,
      validateCurrent: () async {
        final row = await _database.readAcademicRecord(candidate.recordKey);
        final actual = row == null
            ? null
            : LegacyAcademicIntentCandidates.preference(row);
        if (actual == null ||
            !const DeepCollectionEquality().equals(
              actual.toJson(),
              candidate.intent.toJson(),
            )) {
          throw const FormatException(
            'The local preference changed. Review it again.',
          );
        }
      },
      mutation: (snapshot, writer) {
        if (snapshot.record(
              AcademicSnapshotKind.userIntent,
              candidate.intent.recordId,
            ) !=
            null) {
          throw const FormatException(
            'An account choice already exists. Review that choice.',
          );
        }
        // Keep the original local preference intact. A new overlay records
        // only the explicitly reviewed user intent.
        return snapshot.editUserIntent(candidate.intent, writer);
      },
    );
    return _afterCommit(session, view);
  }

  Future<ManualAcademicWorkspaceState> syncNow(
    ManualAcademicWorkspaceState expected,
  ) async {
    final relay = _previewRelay;
    if (relay == null) {
      throw const FormatException('Sync is unavailable in this local review.');
    }
    final session = await _requireSession(expected);
    if (!relay._allows(session)) {
      throw const FormatException(
        'This pairing is not approved for preview sync.',
      );
    }
    late final ManualAcademicDeviceSyncResult result;
    try {
      result = await _sync.synchronize(
        baseUrl: relay._baseUrl,
        account: session,
        expectedWriterId: expected.view!.checkpoint.writerId,
      );
    } catch (_) {
      // A read/merge can already be durable even if a later request failed.
      // Reconcile only the same writer and pairing; keep the sync failure
      // visible and retry from the durable state on reopen.
      if (_previewReminders?._allows(session) == true) {
        try {
          final current = await _repository.read(
            session.id,
            expectedSession: session,
          );
          if (current.checkpoint.writerId ==
              expected.view!.checkpoint.writerId) {
            await _afterCommit(session, current);
          }
        } catch (_) {
          // A stale account, writer or unavailable local adapter is not
          // permission to continue using the old workspace.
        }
      }
      rethrow;
    }
    return _afterCommit(session, result.view);
  }

  Future<ManualAcademicWorkspaceState> _mutate(
    SyncAccount session,
    ManualAcademicWorkspaceState expected,
    AcademicSnapshot Function(AcademicSnapshot, String) mutation,
  ) async {
    final view = await _repository.mutate(
      accountId: session.id,
      expectedGeneration: expected.view!.checkpoint.generation,
      expectedWriterId: expected.view!.checkpoint.writerId,
      mutation: mutation,
      expectedSession: session,
    );
    return _afterCommit(session, view);
  }

  /// A deliberate local retry, or a mounted synthetic preview's lifecycle
  /// check. Never attempts network sync, grants permission, or runs for
  /// unapproved accounts.
  Future<ManualAcademicWorkspaceState> reconcileLocalReminders(
    ManualAcademicWorkspaceState expected,
  ) async {
    final session = await _requireSession(expected);
    if (_previewReminders?._allows(session) != true) {
      throw const FormatException(
        'Reminder checks are unavailable in this review.',
      );
    }
    return _afterCommit(session, expected.view!);
  }

  Future<ManualAcademicWorkspaceState> _afterCommit(
    SyncAccount session,
    ManualAcademicSyncView view,
  ) async {
    final effects = _previewReminders;
    if (effects == null || !effects._allows(session)) {
      return _ready(session, view);
    }
    var outcome = ManualAcademicPreviewReminderStatus.needsCheck;
    try {
      final result = await effects._reconciler.reconcile(
        session,
        expectedWriterId: view.checkpoint.writerId,
        expectedGeneration: view.checkpoint.generation,
      );
      if (result.complete) {
        outcome = ManualAcademicPreviewReminderStatus.checked;
      }
    } catch (_) {
      // A failed OS effect cannot undo the prior commit. Retain the saved
      // record and expose a retry, but never render a newly paired profile.
    }
    final current = await _repository.read(
      session.id,
      expectedSession: session,
    );
    if (current.checkpoint.writerId != view.checkpoint.writerId) {
      throw const FormatException('The local academic workspace changed.');
    }
    if (current.checkpoint.generation != view.checkpoint.generation) {
      outcome = ManualAcademicPreviewReminderStatus.needsCheck;
    }
    return _ready(session, current, reminderStatus: outcome);
  }

  Future<ManualAcademicWorkspaceState> _ready(
    SyncAccount session,
    ManualAcademicSyncView view, {
    ManualAcademicPreviewReminderStatus? reminderStatus,
  }) async {
    final recovery = _previewRecovery;
    if (recovery != null) {
      recovery._requireOwner(session);
      if (recovery._needsAdoption(view.checkpoint)) {
        await _repository.verifySession(
          session,
          expectedWriterId: view.checkpoint.writerId,
        );
        return ManualAcademicWorkspaceState(
          status: ManualAcademicWorkspaceStatus.needsWriterRecovery,
          accountId: session.id,
          sessionFingerprint: _fingerprint(session),
          view: view,
        );
      }
    }
    final legacy = <LegacyAcademicPreferenceCandidate>[];
    var unsupported = 0;
    for (final row in await _database.readAcademicRecords(
      source: AcademicSource.manual,
      kind: AcademicRecordKind.reminderPreference,
    )) {
      final intent = LegacyAcademicIntentCandidates.preference(row);
      if (intent == null) {
        unsupported++;
      } else if (view.checkpoint.snapshot.record(
            AcademicSnapshotKind.userIntent,
            intent.recordId,
          ) ==
          null) {
        legacy.add(
          LegacyAcademicPreferenceCandidate(
            recordKey: row.key,
            label: row.title,
            intent: intent,
          ),
        );
      }
    }
    await _repository.verifySession(
      session,
      expectedWriterId: view.checkpoint.writerId,
    );
    return ManualAcademicWorkspaceState(
      status: ManualAcademicWorkspaceStatus.ready,
      accountId: session.id,
      sessionFingerprint: _fingerprint(session),
      view: view,
      pending: view.checkpoint.pending,
      canSync: _previewRelay?._allows(session) ?? false,
      reminderStatus: _previewReminders?._allows(session) == true
          ? reminderStatus ?? ManualAcademicPreviewReminderStatus.needsCheck
          : ManualAcademicPreviewReminderStatus.unavailable,
      legacyPreferences: legacy,
      unsupportedPreferences: unsupported,
    );
  }
}
