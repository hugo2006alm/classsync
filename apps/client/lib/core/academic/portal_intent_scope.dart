import 'dart:convert';

import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_user_intent.dart';
import '../database/classsync_database.dart';
import '../integrations/portal/isep_portal_client.dart';
import '../integrations/relay/account_sync_client.dart';
import '../security/secure_credential_store.dart';
import 'academic_account_guard.dart';

/// The exact verified edition receipt may be preserved by calendar coalescing,
/// but no title/date-only fallback may authorize an overlay. This scope lives
/// only for the current authenticated source/DB account and refresh.
class PortalIntentScope {
  PortalIntentScope({
    required ClassSyncDatabase database,
    required SecureCredentialStore credentials,
    required PortalVerifiedExamFeed feed,
    required DateTime? accountEpoch,
  }) : _database = database,
       _credentials = credentials,
       _feed = feed,
       _accountEpoch = accountEpoch;
  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;
  final PortalVerifiedExamFeed _feed;
  final DateTime? _accountEpoch;
  bool _valid = true;
  void invalidate() => _valid = false;

  Future<AcademicScopedTarget?> targetFor({
    required SyncAccount account,
    required AcademicRecord record,
  }) => AcademicAccountGuard.exclusive(
    () => validateInsideGuard(account: account, record: record),
  );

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
    Future<bool> sameSession() async {
      for (final entry in session.entries) {
        if (entry.value.isEmpty ||
            await _credentials.read(entry.key) != entry.value) {
          return false;
        }
      }
      return true;
    }

    if (!await sameSession()) return null;
    final username = await _credentials.read(CredentialKey.portalUsername);
    final password = await _credentials.read(CredentialKey.portalPassword);
    if (username == null || password == null) return null;
    final credentials = PortalCredentials(
      username: username,
      password: password,
    );
    if (!_feed.matchesCredentials(credentials)) return null;
    final identity = AcademicOverlayIdentity(
      accountId: account.id,
      key: base64Url.decode(base64Url.normalize(account.encryptionKey)),
    );
    final current = await _database.readAcademicRecord(record.key);
    if (current == null ||
        current.source != record.source ||
        current.kind != record.kind ||
        current.externalId != record.externalId ||
        current.syncedAt != record.syncedAt) {
      return null;
    }
    AcademicScopedTarget? fromRecord(AcademicRecord row) {
      if (row.source != AcademicSource.portal ||
          row.kind != AcademicRecordKind.evaluation ||
          row.payload['externalId'] != row.externalId ||
          row.key !=
              AcademicRecord.keyFor(row.source, row.kind, row.externalId)) {
        return null;
      }
      try {
        final event = EvaluationEvent.fromJson(row.payload);
        if (row.startsAt == null ||
            !row.startsAt!.isAtSameMomentAs(event.start)) {
          return null;
        }
        return _feed.targetFor(
          account: identity,
          credentials: credentials,
          event: event,
        );
      } on FormatException {
        return null;
      } on TypeError {
        return null;
      }
    }

    final target = fromRecord(current);
    if (target == null) return null;
    // Same exact proof appearing in two retained calendar copies is ambiguous.
    // The operator cannot select a duplicate row by label or first match.
    final rows = await _database.readAcademicRecords(
      source: AcademicSource.portal,
      kind: AcademicRecordKind.evaluation,
    );
    if (rows.where((row) => fromRecord(row)?.digest == target.digest).length !=
        1) {
      return null;
    }
    if (!await sameSession() ||
        !_valid ||
        !_feed.matchesCredentials(credentials) ||
        await _database.readCursor('account_epoch_academic') != _accountEpoch ||
        await _credentials.read(CredentialKey.portalUsername) != username ||
        await _credentials.read(CredentialKey.portalPassword) != password) {
      return null;
    }
    return target;
  }
}
