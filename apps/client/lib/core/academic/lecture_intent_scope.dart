import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_intent_projection.dart';
import '../../domain/academic/academic_snapshot.dart';
import '../../domain/academic/academic_user_intent.dart';
import '../../domain/sync/sync_models.dart';
import '../database/classsync_database.dart';
import '../integrations/relay/account_sync_client.dart';
import '../security/secure_credential_store.dart';
import 'academic_account_guard.dart';
import 'academic_user_intent_repository.dart';
import 'manual_academic_snapshot_repository.dart';

/// The verified source and its local reading preview are never serialized.
/// Legacy jobs-v2 payloads still carry their compatible baseline; this preview
/// neither overwrites that baseline nor invents intent from `userEdited`.
class LectureIntentReview {
  const LectureIntentReview._(
    this._record,
    this._accountEpoch,
    this._account,
    this._identity,
    this.target,
    this.localBaseline,
  );
  final AcademicRecord _record;
  final DateTime? _accountEpoch;
  final SyncAccount _account;
  final AcademicOverlayIdentity _identity;
  final AcademicScopedTarget target;
  final LectureTask localBaseline;

  static const editableFields = {
    AcademicUserIntentType.lectureTitle,
    AcademicUserIntentType.lectureDescription,
    AcademicUserIntentType.lectureDeadline,
    AcademicUserIntentType.lectureStatus,
  };

  LectureIntentProjection _project(AcademicSnapshot snapshot) =>
      LectureIntentProjection.apply(
        snapshot: snapshot,
        identity: _identity,
        localBaseline: localBaseline,
        sourceIgnored: false,
      );

  AcademicIntentChoice choices(
    AcademicSnapshot snapshot,
    AcademicUserIntentType field,
  ) {
    if (!editableFields.contains(field) ||
        !_identity.matchesAccount(snapshot.accountId)) {
      throw const FormatException('Open the verified lecture task.');
    }
    return AcademicIntentChoice.forTarget(snapshot, field, target.digest);
  }
}

/// Local jobs and tasks are independently synchronized by the legacy scope.
/// Verify their canonical job/task linkage and current account before creating
/// an opaque intent handle. Old or conflicting job aliases remain local.
class LectureIntentScope {
  const LectureIntentScope({
    required ClassSyncDatabase database,
    required SecureCredentialStore credentials,
    required AcademicUserIntentRepository intents,
  }) : _database = database,
       _credentials = credentials,
       _intents = intents;
  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;
  final AcademicUserIntentRepository _intents;

  static final _taskId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );
  static final _manualId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );
  static bool _validJob(SyncJob job) {
    if (job.status != SyncJobStatus.success &&
        job.status != SyncJobStatus.duplicate) {
      return false;
    }
    if (job.isBusyAt(DateTime.now().toUtc()) ||
        job.replacementPending ||
        job.publicationAttemptSource != null ||
        job.firefliesId.isEmpty ||
        job.firefliesId.length > 500) {
      return false;
    }
    if (job.sourceType == 'manual') {
      return _manualId.hasMatch(job.id) &&
          job.firefliesId == 'manual:${job.id}';
    }
    if (job.sourceType != 'fireflies' &&
        !job.sourceType.startsWith('fireflies:')) {
      return false;
    }
    return job.id ==
        const Uuid().v5(Namespace.url.value, 'fireflies:${job.firefliesId}');
  }

  static bool _validTaskLink(SyncJob job, LectureTask task) {
    String? idFor(String title, DateTime? due) {
      final normalized = SubjectMapper.normalize(title);
      if (normalized.isEmpty) return null;
      final deadline = due?.toUtc().toIso8601String() ?? 'undated';
      return const Uuid().v5(
        Namespace.url.value,
        'classsync:task:${job.firefliesId}:$normalized:$deadline',
      );
    }

    if (idFor(task.title, task.dueAt) == task.id) return true;
    // Legacy edits can change title or date while keeping the generated UUID.
    // Verify the exact original action identity from an available local summary;
    // no guessing from userEdited, job title, task names or remote cache alone.
    final summary = job.summaryJson;
    if (summary == null || summary.length > 2000000) return false;
    try {
      final decoded = jsonDecode(summary);
      final actions = decoded is Map ? decoded['actionItems'] : null;
      if (actions is! List || actions.length > 500) return false;
      return actions.whereType<Map>().where((action) {
            final title = action['title'], rawDate = action['dueAt'];
            if (title is! String || (rawDate != null && rawDate is! String)) {
              return false;
            }
            final due = rawDate == null
                ? null
                : DateTime.tryParse(rawDate as String);
            if (rawDate != null && due == null) return false;
            return idFor(title, due) == task.id;
          }).length ==
          1;
    } on FormatException {
      return false;
    }
  }

  Future<bool> _sameSession(SyncAccount account) async {
    final session = <CredentialKey, String>{
      CredentialKey.syncAccountId: account.id,
      CredentialKey.syncLocalOwnerId: account.id,
      CredentialKey.syncAccountAuthSecret: account.authSecret,
      CredentialKey.syncEncryptionKey: account.encryptionKey,
      CredentialKey.syncDeviceId: account.deviceId,
    };
    for (final entry in session.entries) {
      if (entry.value.isEmpty ||
          await _credentials.read(entry.key) != entry.value) {
        return false;
      }
    }
    return true;
  }

  Future<LectureIntentReview?> open({
    required SyncAccount account,
    required AcademicRecord record,
  }) => AcademicAccountGuard.exclusive(
    () async => _readInsideGuard(
      account,
      record,
      await _database.readCursor('account_epoch_academic'),
    ),
  );

  Future<LectureIntentReview?> _readInsideGuard(
    SyncAccount account,
    AcademicRecord record,
    DateTime? epoch,
  ) async {
    if (!await _sameSession(account) ||
        await _database.readCursor('account_epoch_academic') != epoch) {
      return null;
    }
    final current = await _database.readAcademicRecord(record.key);
    if (current == null ||
        current.source != AcademicSource.manual ||
        current.kind != AcademicRecordKind.lectureTask ||
        record.source != current.source ||
        record.kind != current.kind ||
        record.externalId != current.externalId ||
        current.key !=
            AcademicRecord.keyFor(
              current.source,
              current.kind,
              current.externalId,
            ) ||
        current.syncedAt != record.syncedAt ||
        current.fingerprint != record.fingerprint ||
        !_taskId.hasMatch(current.externalId)) {
      return null;
    }
    late final LectureTask task;
    try {
      task = LectureTask.fromJson(current.payload);
      if (task.id != current.externalId ||
          task.subjectId != current.subjectId ||
          task.sourceLectureId.isEmpty ||
          !LectureTaskStatus.values.any(
            (status) => status.name == current.payload['status'],
          ) ||
          (current.payload['dueAt'] != null && task.dueAt == null) ||
          (current.startsAt == null) != (task.dueAt == null) ||
          (current.startsAt != null &&
              !current.startsAt!.isAtSameMomentAs(task.dueAt!))) {
        return null;
      }
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
    final job = await _database.readJob(task.sourceLectureId);
    if (job == null ||
        !_validJob(job) ||
        !_validTaskLink(job, task) ||
        (await _database.readJobByFirefliesId(job.firefliesId))?.id != job.id) {
      return null;
    }
    final identity = AcademicOverlayIdentity(
      accountId: account.id,
      key: base64Url.decode(base64Url.normalize(account.encryptionKey)),
    );
    final target = identity.lectureTask(
      sourceLectureId: job.id,
      taskId: task.id,
    );
    if (!await _sameSession(account) ||
        await _database.readCursor('account_epoch_academic') != epoch) {
      return null;
    }
    return LectureIntentReview._(
      current,
      epoch,
      account,
      identity,
      target,
      task,
    );
  }

  /// Before projecting, re-open the local source; a previously retained
  /// review object cannot revive a task whose lecture was ignored meanwhile.
  Future<LectureIntentProjection?> preview(
    LectureIntentReview review,
    AcademicSnapshot snapshot,
  ) => AcademicAccountGuard.exclusive(() async {
    final actual = await _readInsideGuard(
      review._account,
      review._record,
      review._accountEpoch,
    );
    return actual?._project(snapshot);
  });

  /// Read-only revalidation from inside the paired snapshot transaction. A
  /// deleted/ignored task, changed baseline or account switch blocks the edit.
  Future<AcademicScopedTarget?> reverifyInsideGuard(
    LectureIntentReview review,
  ) async => (await _readInsideGuard(
    review._account,
    review._record,
    review._accountEpoch,
  ))?.target;

  Future<ManualAcademicSyncView> save({
    required LectureIntentReview review,
    required ManualAcademicSyncView expected,
    required Iterable<AcademicUserIntent> choices,
    bool importOnly = false,
  }) => _intents.saveScopedBatch(
    account: review._account,
    expected: expected,
    intents: choices,
    verifiedTarget: review.target,
    reverifyTarget: () => reverifyInsideGuard(review),
    createOnly: importOnly,
  );

  Future<ManualAcademicSyncView> resolve({
    required LectureIntentReview review,
    required ManualAcademicSyncView expected,
    required AcademicUserIntent selected,
  }) => _intents.resolve(
    account: review._account,
    expected: expected,
    selected: selected,
    verifiedTarget: review.target,
    reverifyTarget: () => reverifyInsideGuard(review),
  );
}
