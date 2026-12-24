import 'dart:convert';

import '../../domain/academic/academic_snapshot.dart';
import '../../domain/academic/academic_user_intent.dart';
import '../integrations/relay/account_sync_client.dart';
import 'manual_academic_snapshot_repository.dart';

/// Guarded durable edit commands. No provider-cache or notification mutation,
/// no production caller, and no new upload on a local edit. Callers must
/// establish exact verified target ownership before saving a scoped intent.
class AcademicUserIntentRepository {
  const AcademicUserIntentRepository(this._repository);
  final ManualAcademicSnapshotRepository _repository;

  Future<ManualAcademicSyncView> save({
    required SyncAccount account,
    required ManualAcademicSyncView expected,
    required AcademicUserIntent intent,
    AcademicScopedTarget? verifiedTarget,
    Future<AcademicScopedTarget?> Function()? reverifyTarget,
  }) {
    _requireScope(account, intent, verifiedTarget);
    final validate = _scopePrecondition(
      account,
      intent,
      verifiedTarget,
      reverifyTarget,
    );
    return _edit(
      account,
      expected,
      (snapshot, writer) => snapshot.editUserIntent(intent, writer),
      validateCurrent: validate,
    );
  }

  /// One deliberate multi-field edit is atomic, including the scope check and
  /// any conflicts. Never split the dialog into independent partial writes.
  Future<ManualAcademicSyncView> saveScopedBatch({
    required SyncAccount account,
    required ManualAcademicSyncView expected,
    required Iterable<AcademicUserIntent> intents,
    required AcademicScopedTarget verifiedTarget,
    required Future<AcademicScopedTarget?> Function() reverifyTarget,
    bool createOnly = false,
  }) {
    final choices = intents.take(9).toList(growable: false);
    if (choices.isEmpty ||
        choices.length > 8 ||
        choices.map((choice) => choice.recordId).toSet().length !=
            choices.length) {
      throw const FormatException('Choose distinct fields for this edit.');
    }
    for (final choice in choices) {
      _requireScope(account, choice, verifiedTarget);
    }
    if (expected.checkpoint.snapshot.accountId != account.id) {
      throw const FormatException('The paired academic account changed.');
    }
    return _repository.mutateSequence(
      accountId: account.id,
      expectedGeneration: expected.checkpoint.generation,
      expectedWriterId: expected.checkpoint.writerId,
      expectedSession: account,
      mutations: choices.map(
        (choice) => (AcademicSnapshot snapshot, String writer) {
          if (createOnly &&
              snapshot.record(
                    AcademicSnapshotKind.userIntent,
                    choice.recordId,
                  ) !=
                  null) {
            throw const FormatException(
              'Review the existing account choice first.',
            );
          }
          return snapshot.editUserIntent(choice, writer);
        },
      ),
      validateCurrent: () async {
        final proof = await reverifyTarget();
        for (final choice in choices) {
          _requireScope(account, choice, proof);
        }
      },
    );
  }

  Future<ManualAcademicSyncView> resolve({
    required SyncAccount account,
    required ManualAcademicSyncView expected,
    required AcademicUserIntent selected,
    AcademicScopedTarget? verifiedTarget,
    Future<AcademicScopedTarget?> Function()? reverifyTarget,
  }) {
    _requireScope(account, selected, verifiedTarget);
    final validate = _scopePrecondition(
      account,
      selected,
      verifiedTarget,
      reverifyTarget,
    );
    return _edit(
      account,
      expected,
      (snapshot, writer) => snapshot.resolveUserIntent(selected, writer),
      validateCurrent: validate,
    );
  }

  /// Scoped changes must revalidate their live local source under the same
  /// transaction guard as the edit (before and after mutation), rather than
  /// trusting a handle from a stale UI. The callback must be read-only and
  /// must not acquire the already-held account guard.
  static Future<void> Function()? _scopePrecondition(
    SyncAccount account,
    AcademicUserIntent intent,
    AcademicScopedTarget? verifiedTarget,
    Future<AcademicScopedTarget?> Function()? reverifyTarget,
  ) {
    if (verifiedTarget == null && reverifyTarget == null) return null;
    if (verifiedTarget == null || reverifyTarget == null) {
      throw const FormatException('Reopen the verified source before saving.');
    }
    return () async => _requireScope(account, intent, await reverifyTarget());
  }

  static void _requireScope(
    SyncAccount account,
    AcademicUserIntent intent,
    AcademicScopedTarget? verifiedTarget,
  ) {
    final scoped =
        intent.type != AcademicUserIntentType.evaluationTypeReminder &&
        intent.type != AcademicUserIntentType.academicUpdates;
    if (!scoped && verifiedTarget == null) return;
    if (!scoped ||
        verifiedTarget == null ||
        !verifiedTarget.authorizes(
          intent,
          account.id,
          base64Url.decode(base64Url.normalize(account.encryptionKey)),
        )) {
      throw const FormatException(
        'Verify the local academic source before editing its intent.',
      );
    }
  }

  Future<ManualAcademicSyncView> _edit(
    SyncAccount account,
    ManualAcademicSyncView expected,
    AcademicSnapshot Function(AcademicSnapshot, String) mutation, {
    Future<void> Function()? validateCurrent,
  }) {
    if (expected.checkpoint.snapshot.accountId != account.id) {
      throw const FormatException('The paired academic account changed.');
    }
    return _repository.mutate(
      accountId: account.id,
      expectedGeneration: expected.checkpoint.generation,
      expectedWriterId: expected.checkpoint.writerId,
      expectedSession: account,
      mutation: mutation,
      validateCurrent: validateCurrent,
    );
  }
}
