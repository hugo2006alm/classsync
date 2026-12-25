/// Durable ordering only: neither an idle marker nor a matching operation
/// identifier establishes account ownership, admission or completed effects.
/// Explicit codes are persisted; enum declaration order is not the format.
enum LocalAcademicTransitionPhase {
  idle(0),
  reserved(1),
  started(2);

  const LocalAcademicTransitionPhase(this.code);
  final int code;
}

enum LocalAcademicTransitionKind {
  createAccount(1),
  joinAccount(2),
  disconnectAccount(3),
  workspaceMode(4),
  legacyRelayAccess(5),
  deviceConfiguration(6),
  snapshotReceipt(7);

  const LocalAcademicTransitionKind(this.code);
  final int code;
}

/// Generic refusal, with no stored values or SQLite/native errors in its text.
final class LocalAcademicTransitionRefused implements Exception {
  const LocalAcademicTransitionRefused();
}

final _operationIdPattern = RegExp(
  r'[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}',
);

final class LocalAcademicTransitionState {
  const LocalAcademicTransitionState._(
    this.epoch,
    this.phase,
    this.kind,
    this.operationId,
  );

  // Same portable exact-integer ceiling used by existing academic counters.
  static const maxEpoch = 9007199254740991;
  static const initial = LocalAcademicTransitionState._(
    0,
    LocalAcademicTransitionPhase.idle,
    null,
    null,
  );

  final int epoch;
  final LocalAcademicTransitionPhase phase;
  final LocalAcademicTransitionKind? kind;

  /// Non-secret correlation identifier; not a credential or permission.
  final String? operationId;

  /// Strict interpretation of stored facts. A pending phase has already
  /// consumed one or two epoch increments and must leave room to complete.
  factory LocalAcademicTransitionState.decode({
    required Object? epoch,
    required Object? phaseCode,
    required Object? kindCode,
    required Object? operationId,
  }) {
    if (epoch is! int || epoch < 0 || epoch > maxEpoch || phaseCode is! int) {
      throw const LocalAcademicTransitionRefused();
    }
    if (phaseCode == LocalAcademicTransitionPhase.idle.code) {
      if (kindCode != null || operationId != null) {
        throw const LocalAcademicTransitionRefused();
      }
      return LocalAcademicTransitionState._(
        epoch,
        LocalAcademicTransitionPhase.idle,
        null,
        null,
      );
    }
    final phase = switch (phaseCode) {
      1 when epoch >= 1 && epoch <= maxEpoch - 2 =>
        LocalAcademicTransitionPhase.reserved,
      2 when epoch >= 2 && epoch <= maxEpoch - 1 =>
        LocalAcademicTransitionPhase.started,
      _ => throw const LocalAcademicTransitionRefused(),
    };
    if (kindCode is! int ||
        operationId is! String ||
        operationId.length != 36 ||
        _operationIdPattern.matchAsPrefix(operationId)?.end != 36) {
      throw const LocalAcademicTransitionRefused();
    }
    final kinds = LocalAcademicTransitionKind.values.where(
      (kind) => kind.code == kindCode,
    );
    if (kinds.length != 1) throw const LocalAcademicTransitionRefused();
    return LocalAcademicTransitionState._(
      epoch,
      phase,
      kinds.single,
      operationId,
    );
  }

  /// Reserve only from idle, with capacity to persist both start and finish.
  bool get canReserve =>
      phase == LocalAcademicTransitionPhase.idle && epoch <= maxEpoch - 3;

  LocalAcademicTransitionState reserve(
    LocalAcademicTransitionKind kind,
    String operationId,
  ) {
    if (!canReserve) throw const LocalAcademicTransitionRefused();
    return LocalAcademicTransitionState.decode(
      epoch: epoch + 1,
      phaseCode: LocalAcademicTransitionPhase.reserved.code,
      kindCode: kind.code,
      operationId: operationId,
    );
  }

  /// Persist this BEFORE any possible external or credential side effect.
  LocalAcademicTransitionState start() {
    if (phase != LocalAcademicTransitionPhase.reserved) {
      throw const LocalAcademicTransitionRefused();
    }
    return LocalAcademicTransitionState._(
      epoch + 1,
      LocalAcademicTransitionPhase.started,
      kind,
      operationId,
    );
  }

  /// Cancellation can only win while no effects are permitted to start.
  LocalAcademicTransitionState cancelReservation() {
    if (phase != LocalAcademicTransitionPhase.reserved) {
      throw const LocalAcademicTransitionRefused();
    }
    return _nextIdle();
  }

  /// This models only acknowledgement ordering. A real caller would need
  /// separate live-owner and completed-effect/readback proofs; a persisted
  /// started marker alone can never justify completion after a crash.
  LocalAcademicTransitionState finishStarted() {
    if (phase != LocalAcademicTransitionPhase.started) {
      throw const LocalAcademicTransitionRefused();
    }
    return _nextIdle();
  }

  LocalAcademicTransitionState _nextIdle() => LocalAcademicTransitionState._(
    epoch + 1,
    LocalAcademicTransitionPhase.idle,
    null,
    null,
  );

  @override
  bool operator ==(Object other) =>
      other is LocalAcademicTransitionState &&
      epoch == other.epoch &&
      phase == other.phase &&
      kind == other.kind &&
      operationId == other.operationId;

  @override
  int get hashCode => Object.hash(epoch, phase, kind, operationId);
}
