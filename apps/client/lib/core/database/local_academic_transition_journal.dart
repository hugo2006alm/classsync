import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/academic/local_academic_transition_state.dart';
import 'classsync_database.dart';

/// Live reservation from a successful reserve commit. Persisted observations
/// may cancel an exactly matching reservation, but never reconstruct this
/// handle to start side effects after a restart.
final class LocalAcademicReservedTransition {
  const LocalAcademicReservedTransition._(this._journal, this.state);

  final LocalAcademicTransitionJournal _journal;
  final LocalAcademicTransitionState state;
}

/// A live ordering acknowledgement minted only by a successful start commit
/// on this journal instance. Not proof that effects ran or that an owner is
/// permitted; no construction from a persisted marker or recovery API.
final class LocalAcademicStartedTransition {
  const LocalAcademicStartedTransition._(this._journal, this.state);

  final LocalAcademicTransitionJournal _journal;
  final LocalAcademicTransitionState state;
}

/// Dormant durable CAS primitive. No runtime consumer, account operation,
/// secure-store access, effect execution, expiry or recovery/takeover policy.
final class LocalAcademicTransitionJournal {
  LocalAcademicTransitionJournal(this._database);

  final ClassSyncDatabase _database;

  Future<LocalAcademicTransitionState> read() async {
    try {
      return await _readState();
    } catch (_) {
      throw const LocalAcademicTransitionRefused();
    }
  }

  Future<LocalAcademicReservedTransition> reserve({
    required LocalAcademicTransitionState expected,
    required LocalAcademicTransitionKind kind,
  }) async {
    try {
      if (!expected.canReserve) throw const LocalAcademicTransitionRefused();
      return LocalAcademicReservedTransition._(
        this,
        await _advance(expected, expected.reserve(kind, const Uuid().v4())),
      );
    } catch (_) {
      throw const LocalAcademicTransitionRefused();
    }
  }

  Future<LocalAcademicStartedTransition> start(
    LocalAcademicReservedTransition reserved,
  ) async {
    if (!identical(reserved._journal, this)) {
      throw const LocalAcademicTransitionRefused();
    }
    return LocalAcademicStartedTransition._(
      this,
      await _advance(reserved.state, reserved.state.start()),
    );
  }

  Future<LocalAcademicTransitionState> cancelReservation(
    LocalAcademicTransitionState expected,
  ) async => _advance(expected, expected.cancelReservation());

  /// Future live participant must independently prove completion and readback.
  /// A reopened started row cannot supply this live handle. No API turns a
  /// read state into a started handle or clears an uncertain started row.
  Future<LocalAcademicTransitionState> acknowledgeCompleted(
    LocalAcademicStartedTransition started,
  ) async {
    if (!identical(started._journal, this)) {
      throw const LocalAcademicTransitionRefused();
    }
    return _advance(started.state, started.state.finishStarted());
  }

  Future<LocalAcademicTransitionState> _readState() async {
    // Limit corrupt extra rows and never materialize malformed large values.
    // Read exact SQLite integer storage, not permissive Drift type coercion.
    // UUID ASCII BLOBs avoid the driver's leading-BOM text normalization.
    final rows = await _database
        .customSelect(
          '''
      SELECT
        (SELECT user_version FROM pragma_user_version) AS schema_version,
        CASE WHEN typeof(id) = 'integer' THEN id END AS id,
        CASE WHEN typeof(epoch) = 'integer' THEN epoch END AS epoch,
        CASE WHEN typeof(phase) = 'integer' THEN phase END AS phase,
        kind IS NULL AS kind_absent,
        CASE WHEN typeof(kind) = 'integer' THEN kind END AS kind,
        operation_id IS NULL AS operation_absent,
        CASE WHEN typeof(operation_id) = 'blob' AND length(operation_id) = 36
          THEN operation_id END AS operation_id
      FROM local_academic_transitions LIMIT 2
      ''',
          readsFrom: {_database.localAcademicTransitions},
        )
        .get();
    if (rows.length != 1) throw const LocalAcademicTransitionRefused();
    final facts = rows.single.data;
    if (facts['schema_version'] is! int ||
        facts['schema_version'] != 13 ||
        facts['id'] != 1 ||
        facts['id'] is! int) {
      throw const LocalAcademicTransitionRefused();
    }
    final kind = facts['kind'];
    final bytes = facts['operation_id'];
    if (!_matchesPresence(facts['kind_absent'], kind) ||
        !_matchesPresence(facts['operation_absent'], bytes) ||
        (bytes != null &&
            (bytes is! Uint8List ||
                bytes.length != 36 ||
                bytes.any((value) => value > 127)))) {
      throw const LocalAcademicTransitionRefused();
    }
    return LocalAcademicTransitionState.decode(
      epoch: facts['epoch'],
      phaseCode: facts['phase'],
      kindCode: kind,
      operationId: bytes == null
          ? null
          : String.fromCharCodes(bytes as Uint8List),
    );
  }

  static bool _matchesPresence(Object? absent, Object? value) =>
      absent is int && absent == (value == null ? 1 : 0);

  Future<LocalAcademicTransitionState> _advance(
    LocalAcademicTransitionState expected,
    LocalAcademicTransitionState next,
  ) async {
    try {
      // A nested Drift transaction releases only a savepoint, not a durable
      // commit. For the pinned Drift 2.36 API, resolvedEngine is the current
      // zone-specific engine and differs inside any transaction/exclusive
      // callback. Refuse rather than return a pre-commit start handle.
      // ignore: invalid_use_of_internal_member
      if (!identical(_database.resolvedEngine, _database)) {
        throw const LocalAcademicTransitionRefused();
      }
      return await _database.transaction(() async {
        if (await _readState() != expected) {
          throw const LocalAcademicTransitionRefused();
        }
        final changed =
            await (_database.update(_database.localAcademicTransitions)..where(
                  (row) =>
                      row.id.equals(1) &
                      row.epoch.equals(expected.epoch) &
                      row.phase.equals(expected.phase.code) &
                      (expected.kind == null
                          ? row.kind.isNull()
                          : row.kind.equals(expected.kind!.code)) &
                      (expected.operationId == null
                          ? row.operationId.isNull()
                          : row.operationId.equals(
                              _bytes(expected.operationId!),
                            )),
                ))
                .write(
                  LocalAcademicTransitionsCompanion(
                    epoch: Value(next.epoch),
                    phase: Value(next.phase.code),
                    kind: Value(next.kind?.code),
                    operationId: Value(
                      next.operationId == null
                          ? null
                          : _bytes(next.operationId!),
                    ),
                  ),
                );
        if (changed != 1 || await _readState() != next) {
          throw const LocalAcademicTransitionRefused();
        }
        return next;
      });
    } catch (_) {
      throw const LocalAcademicTransitionRefused();
    }
  }

  static Uint8List _bytes(String id) => Uint8List.fromList(id.codeUnits);
}
