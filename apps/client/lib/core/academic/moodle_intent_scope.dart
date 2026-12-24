import 'dart:convert';

import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_user_intent.dart';
import '../database/classsync_database.dart';
import '../integrations/moodle/moodle_client.dart';
import '../integrations/relay/account_sync_client.dart';
import '../security/secure_credential_store.dart';
import 'academic_account_guard.dart';

/// Process-local scope from a successfully saved, authenticated Moodle feed.
/// Captured provider evidence is not transferred or persisted. An account
/// switch, credential replacement, stale cache row or missing target fails
/// closed, even if another course happens to reuse its numeric ID.
class MoodleIntentScope {
  MoodleIntentScope({
    required ClassSyncDatabase database,
    required SecureCredentialStore credentials,
    required MoodleVerifiedEnrollment enrollment,
    required DateTime? accountEpoch,
  }) : _database = database,
       _credentials = credentials,
       _enrollment = enrollment,
       _accountEpoch = accountEpoch;
  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;
  final MoodleVerifiedEnrollment _enrollment;
  final DateTime? _accountEpoch;
  bool _valid = true;

  /// Invalidate outstanding UI references as well as the service cache.
  void invalidate() => _valid = false;

  /// Use the same validation again inside the guarded write transaction on
  /// eventual UI integration. This method alone is only a local read.
  Future<AcademicScopedTarget?> targetFor({
    required SyncAccount account,
    required AcademicRecord record,
  }) => AcademicAccountGuard.exclusive(
    () => validateInsideGuard(account: account, record: record),
  );

  /// Internal precondition for an already guarded repository transaction.
  /// Do not recursively acquire AcademicAccountGuard from that transaction.
  Future<AcademicScopedTarget?> validateInsideGuard({
    required SyncAccount account,
    required AcademicRecord record,
  }) async {
    if (!_valid ||
        !(await _database.readSettings()).academicIntegrationsEnabled ||
        await _database.readCursor('account_epoch_academic') != _accountEpoch) {
      return null;
    }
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
        return null;
      }
    }
    final token = await _credentials.read(CredentialKey.moodleToken);
    if (!_enrollment.matchesToken(token)) return null;
    final current = await _database.readAcademicRecord(record.key);
    if (current == null ||
        current.source != AcademicSource.moodle ||
        current.kind != record.kind ||
        current.externalId != record.externalId ||
        current.syncedAt != record.syncedAt ||
        current.payload['externalId'] != current.externalId ||
        current.key !=
            AcademicRecord.keyFor(
              current.source,
              current.kind,
              current.externalId,
            )) {
      return null;
    }
    final identity = AcademicOverlayIdentity(
      accountId: account.id,
      key: base64Url.decode(base64Url.normalize(account.encryptionKey)),
    );
    final target = switch (current.kind) {
      AcademicRecordKind.moodleCourse => _enrollment.courseTarget(
        account: identity,
        currentToken: token,
        courseId: current.externalId,
      ),
      AcademicRecordKind.evaluation => _assignmentTarget(
        identity,
        token,
        current,
      ),
      _ => null,
    };
    // Capture may have raced a credential or epoch change in another isolate.
    if (await _database.readCursor('account_epoch_academic') != _accountEpoch ||
        await _credentials.read(CredentialKey.moodleToken) != token) {
      return null;
    }
    for (final entry in session.entries) {
      if (await _credentials.read(entry.key) != entry.value) return null;
    }
    return _valid ? target : null;
  }

  AcademicScopedTarget? _assignmentTarget(
    AcademicOverlayIdentity identity,
    String? token,
    AcademicRecord record,
  ) {
    final course = record.payload['courseId'];
    final module = record.payload['moduleId'];
    if (course is! String || (module != null && module is! String)) return null;
    return _enrollment.assignmentTarget(
      account: identity,
      currentToken: token,
      courseId: course,
      assignmentId: record.externalId,
      moduleId: module as String?,
    );
  }
}
