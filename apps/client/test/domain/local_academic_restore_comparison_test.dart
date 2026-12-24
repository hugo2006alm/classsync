import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_restore_comparison.dart';
import 'package:flutter_test/flutter_test.dart';

final _start = DateTime.utc(2027, 1, 3, 10).toIso8601String();
final _middle = DateTime.utc(2027, 1, 3, 11).toIso8601String();
final _end = DateTime.utc(2027, 1, 3, 12).toIso8601String();
String _taskId(int number) =>
    'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

Map<String, Object?> _evaluation(String id) => {
  'id': id,
  'subjectName': 'Cadeira sintética',
  'subjectIdHint': 'unresolved-synthetic-hint',
  'title': 'Avaliação sintética',
  'type': 'Evaluation',
  'startUtc': _start,
  'endUtc': _end,
  'location': 'Sala sintética',
  'reminderMinutes': 0,
};

Map<String, Object?> _grade(String id) => {
  'id': id,
  'subjectName': 'Cadeira sintética',
  'subjectIdHint': 'unresolved-synthetic-hint',
  'name': 'Teste sintético',
  'assessmentLabel': 'M1',
  'academicYear': '2026/27',
  'value': 12.5,
  'weight': 0.125,
  'minimum': 8.5,
};

Map<String, Object?> _task(int number) => {
  'id': _taskId(number),
  'title': 'Tarefa sintética 📚',
  'subjectName': 'Cadeira sintética',
  'description': 'Descrição sintética\nsem dados reais',
  'dueAtUtc': _end,
  'status': 'pending',
};

LocalAcademicBackupPayload _payload({
  List<Object?> evaluations = const [],
  List<Object?> grades = const [],
  List<Object?> tasks = const [],
}) => LocalAcademicBackupPayload.fromJson({
  'format': LocalAcademicBackupPayload.format,
  'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
  'manualEvaluations': evaluations,
  'manualGrades': grades,
  'localTasks': tasks,
});

LocalAcademicRestoreComparison _compare(
  LocalAcademicBackupPayload target,
  LocalAcademicBackupPayload incoming,
) => LocalAcademicRestoreComparison.compare(target: target, incoming: incoming);

typedef _Entry = (LocalAcademicRestoreKind, String, LocalAcademicRestoreStatus);

List<_Entry> _entries(LocalAcademicRestoreComparison comparison) => [
  for (final entry in comparison.entries) (entry.kind, entry.id, entry.status),
];

const _evaluationKind = LocalAcademicRestoreKind.evaluation;
const _gradeKind = LocalAcademicRestoreKind.grade;
const _taskKind = LocalAcademicRestoreKind.task;
const _incoming = LocalAcademicRestoreStatus.incomingOnly;
const _unchanged = LocalAcademicRestoreStatus.unchanged;
const _conflict = LocalAcademicRestoreStatus.conflict;
const _target = LocalAcademicRestoreStatus.targetOnly;

void main() {
  test('empty payloads never imply deletion or an authorized addition', () {
    final empty = _payload();
    final data = _payload(
      evaluations: [_evaluation('e1')],
      grades: [_grade('g1')],
      tasks: [_task(1)],
    );
    final bothEmpty = _compare(empty, empty);
    expect(bothEmpty.entries, isEmpty);
    expect(bothEmpty.count(), 0);
    expect(bothEmpty.targetRecords, 0);
    expect(bothEmpty.incomingRecords, 0);

    final onlyIncoming = _compare(empty, data);
    expect(_entries(onlyIncoming), [
      (_evaluationKind, 'e1', _incoming),
      (_gradeKind, 'g1', _incoming),
      (_taskKind, _taskId(1), _incoming),
    ]);
    expect(onlyIncoming.targetRecords, 0);
    expect(onlyIncoming.incomingRecords, 3);

    final onlyTarget = _compare(data, empty);
    expect(_entries(onlyTarget), [
      (_evaluationKind, 'e1', _target),
      (_gradeKind, 'g1', _target),
      (_taskKind, _taskId(1), _target),
    ]);
    expect(onlyTarget.targetRecords, 3);
    expect(onlyTarget.incomingRecords, 0);
    expect(onlyTarget.count(status: _incoming), 0);
    expect(onlyTarget.count(status: _conflict), 0);
  });

  test('mixed rows classify once per identity in deterministic kind order', () {
    final target = _payload(
      evaluations: [_evaluation('d'), _evaluation('c'), _evaluation('a')],
      grades: [_grade('d'), _grade('c'), _grade('a')],
      tasks: [_task(4), _task(3), _task(1)],
    );
    final incoming = _payload(
      evaluations: [
        _evaluation('b'),
        _evaluation('a'),
        {..._evaluation('c'), 'title': 'Outra avaliação'},
      ],
      grades: [
        {..._grade('c'), 'value': 15},
        _grade('b'),
        _grade('a'),
      ],
      tasks: [
        {..._task(3), 'status': 'completed'},
        _task(1),
        _task(2),
      ],
    );
    final comparison = _compare(target, incoming);
    expect(_entries(comparison), [
      (_evaluationKind, 'a', _unchanged),
      (_evaluationKind, 'b', _incoming),
      (_evaluationKind, 'c', _conflict),
      (_evaluationKind, 'd', _target),
      (_gradeKind, 'a', _unchanged),
      (_gradeKind, 'b', _incoming),
      (_gradeKind, 'c', _conflict),
      (_gradeKind, 'd', _target),
      (_taskKind, _taskId(1), _unchanged),
      (_taskKind, _taskId(2), _incoming),
      (_taskKind, _taskId(3), _conflict),
      (_taskKind, _taskId(4), _target),
    ]);
    expect(comparison.count(), 12);
    expect(comparison.targetRecords, 9);
    expect(comparison.incomingRecords, 9);
    for (final status in LocalAcademicRestoreStatus.values) {
      expect(comparison.count(status: status), 3);
      for (final kind in LocalAcademicRestoreKind.values) {
        expect(comparison.count(kind: kind, status: status), 1);
      }
    }
    for (final kind in LocalAcademicRestoreKind.values) {
      expect(comparison.count(kind: kind), 4);
    }
    final reversed = _compare(incoming, target);
    expect(
      _entries(reversed),
      _entries(comparison)
          .map(
            (entry) => (
              entry.$1,
              entry.$2,
              switch (entry.$3) {
                _incoming => _target,
                _target => _incoming,
                _unchanged => _unchanged,
                _conflict => _conflict,
              },
            ),
          )
          .toList(),
    );
  });

  test('exact kind and ID do not infer identity from text or case', () {
    final target = _payload(
      evaluations: [_evaluation('Shared'), _evaluation('same-title-one')],
      grades: [_grade('Shared')],
      tasks: [_task(1)],
    );
    final incoming = _payload(
      evaluations: [_evaluation('shared'), _evaluation('same-title-two')],
      grades: [_grade('Shared')],
      tasks: [_task(2)],
    );
    expect(_entries(_compare(target, incoming)), [
      (_evaluationKind, 'Shared', _target),
      (_evaluationKind, 'same-title-one', _target),
      (_evaluationKind, 'same-title-two', _incoming),
      (_evaluationKind, 'shared', _incoming),
      (_gradeKind, 'Shared', _unchanged),
      (_taskKind, _taskId(1), _target),
      (_taskKind, _taskId(2), _incoming),
    ]);
  });

  test('every owned evaluation field difference is a conflict', () {
    final original = _evaluation('e');
    final target = _payload(evaluations: [original]);
    final changes = <String, Object?>{
      'subjectName': 'Outra cadeira',
      'subjectIdHint': null,
      'title': 'Avaliação sintética ',
      'type': 'Exam',
      'startUtc': _middle,
      'endUtc': null,
      'location': null,
      'reminderMinutes': null,
    };
    for (final change in changes.entries) {
      final incoming = _payload(
        evaluations: [
          {...original, change.key: change.value},
        ],
      );
      expect(_entries(_compare(target, incoming)), [
        (_evaluationKind, 'e', _conflict),
      ], reason: change.key);
    }
    // A replacement local hint also stays a conflict, not a subject binding.
    final otherHint = _payload(
      evaluations: [
        {...original, 'subjectIdHint': 'other-unresolved-hint'},
      ],
    );
    expect(_entries(_compare(target, otherHint)), [
      (_evaluationKind, 'e', _conflict),
    ]);
  });

  test('every owned grade field difference is a conflict', () {
    final original = _grade('g');
    final target = _payload(grades: [original]);
    final changes = <String, Object?>{
      'subjectName': 'Outra cadeira',
      'subjectIdHint': null,
      'name': 'Teste Sintético',
      'assessmentLabel': null,
      'academicYear': null,
      'value': 13,
      'weight': 0.25,
      'minimum': 0,
    };
    for (final change in changes.entries) {
      final incoming = _payload(
        grades: [
          {...original, change.key: change.value},
        ],
      );
      expect(_entries(_compare(target, incoming)), [
        (_gradeKind, 'g', _conflict),
      ], reason: change.key);
    }
  });

  test('nullable marks and exact signed zeroes are not silently conflated', () {
    final original = _grade('g');
    for (final field in ['value', 'weight', 'minimum']) {
      final absent = _payload(
        grades: [
          {...original, field: null},
        ],
      );
      final zero = _payload(
        grades: [
          {...original, field: 0},
        ],
      );
      final decimalZero = _payload(
        grades: [
          {...original, field: 0.0},
        ],
      );
      final negativeZero = _payload(
        grades: [
          {...original, field: -0.0},
        ],
      );
      expect(_entries(_compare(absent, zero)), [
        (_gradeKind, 'g', _conflict),
      ], reason: field);
      expect(_entries(_compare(zero, decimalZero)), [
        (_gradeKind, 'g', _unchanged),
      ], reason: field);
      expect(_entries(_compare(zero, negativeZero)), [
        (_gradeKind, 'g', _conflict),
      ], reason: field);
    }
  });

  test('every owned task field differs without status or date precedence', () {
    final original = _task(1);
    final target = _payload(tasks: [original]);
    final changes = <String, Object?>{
      'title': 'Tarefa sintética 📖',
      'subjectName': null,
      'description': '',
      'dueAtUtc': _middle,
      'status': 'completed',
    };
    for (final change in changes.entries) {
      final incoming = _payload(
        tasks: [
          {...original, change.key: change.value},
        ],
      );
      expect(_entries(_compare(target, incoming)), [
        (_taskKind, _taskId(1), _conflict),
      ], reason: change.key);
    }
    final dismissed = _payload(
      tasks: [
        {...original, 'status': 'dismissed'},
      ],
    );
    final laterDeadline = _payload(
      tasks: [
        {...original, 'dueAtUtc': DateTime.utc(2027, 1, 4).toIso8601String()},
      ],
    );
    final noDeadline = _payload(
      tasks: [
        {...original, 'dueAtUtc': null},
      ],
    );
    for (final alternative in [dismissed, laterDeadline, noDeadline]) {
      expect(_entries(_compare(target, alternative)), [
        (_taskKind, _taskId(1), _conflict),
      ]);
      expect(_entries(_compare(alternative, target)), [
        (_taskKind, _taskId(1), _conflict),
      ]);
    }
  });

  test('canonical UTC and Unicode comparisons do not infer equivalence', () {
    final target = _payload(
      tasks: [
        {..._task(1), 'description': 'Café'},
      ],
      evaluations: [_evaluation('e')],
    );
    final identical = LocalAcademicBackupPayload.fromJson(target.toJson());
    expect(_compare(target, identical).count(status: _unchanged), 2);
    final decomposed = _payload(
      tasks: [
        {..._task(1), 'description': 'Cafe\u0301'},
      ],
      evaluations: [_evaluation('e')],
    );
    expect(_entries(_compare(target, decomposed)), [
      (_evaluationKind, 'e', _unchanged),
      (_taskKind, _taskId(1), _conflict),
    ]);
    final distinctInstant = _payload(
      tasks: [
        {..._task(1), 'description': 'Café'},
      ],
      evaluations: [
        {..._evaluation('e'), 'startUtc': _middle},
      ],
    );
    expect(_entries(_compare(target, distinctInstant)), [
      (_evaluationKind, 'e', _conflict),
      (_taskKind, _taskId(1), _unchanged),
    ]);
  });

  test('1,000 + 1,000 identities remain a complete bounded comparison', () {
    final left = _payload(
      evaluations: [
        for (var i = 999; i >= 0; i--)
          _evaluation('a-${i.toString().padLeft(4, '0')}'),
      ],
    );
    final right = _payload(
      evaluations: [
        for (var i = 999; i >= 0; i--)
          _evaluation('b-${i.toString().padLeft(4, '0')}'),
      ],
    );
    final comparison = _compare(left, right);
    expect(comparison.entries, hasLength(2000));
    expect(comparison.targetRecords, 1000);
    expect(comparison.incomingRecords, 1000);
    expect(comparison.count(status: _target), 1000);
    expect(comparison.count(status: _incoming), 1000);
    expect(comparison.count(status: _conflict), 0);
    expect(comparison.count(status: _unchanged), 0);
    expect(
      comparison.entries.map((entry) => entry.id).toSet(),
      hasLength(2000),
    );
    expect(comparison.entries.first.id, 'a-0000');
    expect(comparison.entries.last.id, 'b-0999');
    final same = _compare(
      left,
      LocalAcademicBackupPayload.fromJson(left.toJson()),
    );
    expect(same.entries, hasLength(1000));
    expect(same.count(status: _unchanged), 1000);
    expect(same.targetRecords, 1000);
    expect(same.incomingRecords, 1000);
  });

  test('fidelity and result immutability without private display values', () {
    final targetMap = {
      ..._task(1),
      'title': 'synthetic-only-private-title',
      'description': 'synthetic-only-private-description é',
    };
    final target = _payload(tasks: [targetMap]);
    final incoming = _payload(
      tasks: [
        {
          ...targetMap,
          'description': 'synthetic-only-other-description e\u0301',
        },
      ],
    );
    final beforeTarget = target.toJson();
    final beforeIncoming = incoming.toJson();
    final comparison = _compare(target, incoming);
    expect(_entries(comparison), [(_taskKind, _taskId(1), _conflict)]);
    expect(() => comparison.entries.clear(), throwsUnsupportedError);
    expect(
      () => comparison.entries[0] = comparison.entries[0],
      throwsUnsupportedError,
    );
    targetMap['title'] = 'Changed outside typed payload';
    expect(target.toJson(), beforeTarget);
    expect(incoming.toJson(), beforeIncoming);
    expect(_entries(_compare(target, incoming)), _entries(comparison));
    for (final object in [
      comparison,
      comparison.entries,
      comparison.entries.single,
    ]) {
      final display = object.toString();
      expect(display, isNot(contains('synthetic-only-private')));
      expect(display, isNot(contains('synthetic-only-other')));
      expect(display, isNot(contains(_taskId(1))));
    }
  });
}
