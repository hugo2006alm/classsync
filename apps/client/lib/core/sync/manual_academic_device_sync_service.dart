import '../academic/manual_academic_snapshot_repository.dart';
import '../integrations/integration_exception.dart';
import '../integrations/relay/account_sync_client.dart';

class ManualAcademicDeviceSyncResult {
  ManualAcademicDeviceSyncResult({
    required this.view,
    required this.attempts,
    required this.uploaded,
    required this.pending,
    required Iterable<String> changedEvaluationKeys,
  }) : changedEvaluationKeys = Set.unmodifiable(changedEvaluationKeys);

  final ManualAcademicSyncView view;
  final int attempts;
  final bool uploaded;
  final bool pending;
  final Set<String> changedEvaluationKeys;
}

/// Bounded, opt-in manual academic synchronization. This intentionally has no
/// caller in DeviceSyncService. Current product flows remain unchanged until
/// conflict review, explicit user-owned overlays, and reminder reconciliation
/// are integrated and the supported native candidate has passed QA.
class ManualAcademicDeviceSyncService {
  ManualAcademicDeviceSyncService({
    required ManualAcademicSnapshotRepository repository,
    required AccountSyncClient client,
  }) : _repository = repository,
       _client = client;

  static const maxAttempts = 3;
  final ManualAcademicSnapshotRepository _repository;
  final AccountSyncClient _client;
  Future<void> _tail = Future<void>.value();

  /// Serialize invocations in this service. A user command from a displayed
  /// checkpoint pins its writer before waiting in this queue. Other devices
  /// and isolates still rely on relay revisions and database compare-and-swap.
  Future<ManualAcademicDeviceSyncResult> synchronize({
    required String baseUrl,
    required SyncAccount account,
    String? expectedWriterId,
  }) {
    final operation = _tail.then(
      (_) => _synchronize(baseUrl, account, expectedWriterId),
    );
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Future<ManualAcademicDeviceSyncResult> _synchronize(
    String url,
    SyncAccount account,
    String? expectedWriterId,
  ) async {
    final baseUrl = AccountSyncClient.academicRelayBaseUrl(url);
    var view = await _repository.initialize(
      account.id,
      expectedSession: account,
      expectedWriterId: expectedWriterId,
    );
    final writer = view.checkpoint.writerId;
    final changedEvaluations = <String>{...view.changedEvaluationKeys};
    var uploaded = false;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      await _repository.verifySession(account, expectedWriterId: writer);
      final remote = await _client.readAcademicSnapshot(
        baseUrl: baseUrl,
        account: account,
      );
      view = await _repository.observe(
        accountId: account.id,
        revision: remote.revision,
        remote: remote.snapshot,
        expectedSession: account,
        expectedWriterId: writer,
      );
      changedEvaluations.addAll(view.changedEvaluationKeys);
      final candidate = view.checkpoint.snapshot;
      if (candidate.encode() == remote.snapshot.encode()) {
        return ManualAcademicDeviceSyncResult(
          view: view,
          attempts: attempt,
          uploaded: uploaded,
          pending: false,
          changedEvaluationKeys: changedEvaluations,
        );
      }
      // A changed owner, re-pair, or recovered writer cannot send another
      // request. An in-flight operation may complete remotely, but its result
      // is rejected locally if the session or writer changed in flight.
      await _repository.verifySession(account, expectedWriterId: writer);
      int revision;
      try {
        revision = await _client.writeAcademicSnapshot(
          baseUrl: baseUrl,
          account: account,
          baseRevision: remote.revision,
          snapshot: candidate,
          observed: remote,
        );
      } on IntegrationException catch (error) {
        if (error.statusCode != 409 || attempt == maxAttempts) rethrow;
        // Retry by fetching and merging the actual new revision. Never push a
        // stale candidate with an invented revision or a blind force write.
        continue;
      }
      uploaded = true;
      view = await _repository.observe(
        accountId: account.id,
        revision: revision,
        remote: candidate,
        expectedSession: account,
        expectedWriterId: writer,
      );
      changedEvaluations.addAll(view.changedEvaluationKeys);
      // A local edit may have been committed while the HTTP request was in
      // flight. The receipt merge has kept it; try bounded flush, or expose
      // pending state for the next normal sync trigger.
      final pending = view.checkpoint.snapshot.encode() != candidate.encode();
      if (!pending || attempt == maxAttempts) {
        return ManualAcademicDeviceSyncResult(
          view: view,
          attempts: attempt,
          uploaded: uploaded,
          pending: pending,
          changedEvaluationKeys: changedEvaluations,
        );
      }
    }
    throw StateError('Unreachable academic device sync retry state.');
  }
}
