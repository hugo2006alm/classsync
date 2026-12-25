import 'package:classsync/domain/academic/local_academic_transition_state.dart';
import 'package:flutter_test/flutter_test.dart';

const _token = '00000000-0000-4000-8000-000000000001';
const _other = '00000000-0000-4000-9000-000000000002';
const _max = LocalAcademicTransitionState.maxEpoch;
const _initial = LocalAcademicTransitionState.initial;
const _kind = LocalAcademicTransitionKind.createAccount;
final _refuses = throwsA(isA<LocalAcademicTransitionRefused>());

LocalAcademicTransitionState state(
  Object? epoch,
  Object? phase, [
  Object? kind,
  Object? operationId,
]) => LocalAcademicTransitionState.decode(
  epoch: epoch,
  phaseCode: phase,
  kindCode: kind,
  operationId: operationId,
);

void main() {
  test('phase and participant kind wire codes are explicit', () {
    expect(LocalAcademicTransitionPhase.values.map((p) => p.code), [0, 1, 2]);
    expect(
      {for (final k in LocalAcademicTransitionKind.values) k.name: k.code},
      {
        'createAccount': 1,
        'joinAccount': 2,
        'disconnectAccount': 3,
        'workspaceMode': 4,
        'legacyRelayAccess': 5,
        'deviceConfiguration': 6,
        'snapshotReceipt': 7,
      },
    );
  });

  for (final kind in LocalAcademicTransitionKind.values) {
    test('${kind.name}: reserve/start/finish and exact fields', () {
      final reserved = _initial.reserve(kind, _token);
      expect(reserved, state(1, 1, kind.code, _token));
      expect(reserved.canReserve, isFalse);
      final started = reserved.start();
      expect(started, state(2, 2, kind.code, _token));
      expect(started.canReserve, isFalse);
      expect(started.finishStarted(), state(3, 0));
      expect(reserved.cancelReservation(), state(2, 0));
      expect(reserved, isNot(state(1, 1, kind.code, _other)));
      expect(reserved.hashCode, state(1, 1, kind.code, _token).hashCode);
      expect(_initial, state(0, 0));
    });
  }

  test('wrong-phase transitions and pending cancellation are refused', () {
    final reserved = _initial.reserve(_kind, _token);
    final started = reserved.start();
    expect(_initial.start, _refuses);
    expect(_initial.cancelReservation, _refuses);
    expect(_initial.finishStarted, _refuses);
    expect(() => reserved.reserve(_kind, _other), _refuses);
    expect(reserved.finishStarted, _refuses);
    expect(() => started.reserve(_kind, _other), _refuses);
    expect(started.start, _refuses);
    expect(started.cancelReservation, _refuses);
  });

  test('absolute bound preserves space for start and finish without wrap', () {
    final last = state(_max - 3, 0);
    expect(last.canReserve, isTrue);
    final reserved = last.reserve(_kind, _token);
    expect(reserved.epoch, _max - 2);
    expect(reserved.start().finishStarted(), state(_max, 0));
    expect(reserved.cancelReservation(), state(_max - 1, 0));
    for (final epoch in [_max - 2, _max - 1, _max]) {
      final idle = state(epoch, 0);
      expect(idle.canReserve, isFalse);
      expect(() => idle.reserve(_kind, _token), _refuses);
    }
  });

  test('malformed epochs, types, phase/kind, shape and capacity refuse', () {
    for (final tuple in <List<Object?>>[
      [null, 0, null, null],
      [-1, 0, null, null],
      [_max + 1, 0, null, null],
      [0.0, 0, null, null],
      ['0', 0, null, null],
      [true, 0, null, null],
      [0, null, null, null],
      [0, 0.0, null, null],
      [0, '0', null, null],
      [0, 3, null, null],
      [0, 0, 1, null],
      [0, 0, null, _token],
      [0, 0, 1, _token],
      [0, 1, 1, _token],
      [1, 2, 1, _token],
      [_max - 1, 1, 1, _token],
      [_max, 2, 1, _token],
      [1, 1, null, _token],
      [1, 1, 0, _token],
      [1, 1, 8, _token],
      [1, 1, '1', _token],
      [1, 1, 1.0, _token],
      [1, 1, 1, null],
      [1, 1, 1, 100],
      [1, 1, 1, false],
    ]) {
      expect(
        () => state(tuple[0], tuple[1], tuple[2], tuple[3]),
        _refuses,
        reason: '$tuple',
      );
    }
  });

  test('operation ID is exact canonical ASCII UUIDv4', () {
    for (final invalid in [
      '',
      ' $_token',
      '$_token\n',
      '\ufeff$_token',
      '00000000-0000-3000-8000-000000000001',
      '00000000-0000-4000-7000-000000000001',
      '00000000-0000-4000-A000-000000000001',
      '00000000-0000-4000-8000-00000000000g',
      '００００００００-0000-4000-8000-000000000001',
    ]) {
      expect(() => state(1, 1, 1, invalid), _refuses);
      expect(() => _initial.reserve(_kind, invalid), _refuses);
    }
    for (final variant in ['8', '9', 'a', 'b']) {
      expect(
        state(
          1,
          1,
          1,
          '00000000-0000-4000-${variant}000-000000000001',
        ).operationId,
        isNotNull,
      );
    }
  });
}
