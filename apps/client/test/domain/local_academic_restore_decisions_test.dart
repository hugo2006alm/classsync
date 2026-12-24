import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_restore_comparison.dart';
import 'package:classsync/domain/academic/local_academic_restore_decisions.dart';
import 'package:flutter_test/flutter_test.dart';

final _start = DateTime.utc(2027, 1, 3, 10).toIso8601String();
final _end = DateTime.utc(2027, 1, 3, 12).toIso8601String();
String _taskId(int number) =>
    'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

Map<String, Object?> _evaluation(String id) => {
  'id': id,
  'subjectName': 'Cadeira sintética',
  'subjectIdHint': 'incoming-hint',
  'title': 'Avaliação sintética',
  'type': 'Evaluation',
  'startUtc': _start,
  'endUtc': _end,
  'location': null,
  'reminderMinutes': 0,
};

Map<String, Object?> _grade(String id) => {
  'id': id,
  'subjectName': 'Cadeira sintética',
  'subjectIdHint': null,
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
  'description': 'Descrição sintética',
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

LocalAcademicRestoreBoundary _boundary({
  LocalAcademicRestoreScopeMarker? scope,
  bool eligible = true,
  Set<String> subjects = const {},
  Set<LocalAcademicRestoreIdentity> blocked = const {},
  int slots = 1000,
}) => LocalAcademicRestoreBoundary(
  scope: scope ?? LocalAcademicRestoreScopeMarker(),
  eligibleLocalWorkspace: eligible,
  verifiedSubjectIds: subjects,
  blockedIdentities: blocked,
  availableAdditionSlots: slots,
);

LocalAcademicRestoreReviewedChoices _validate({
  required LocalAcademicBackupPayload target,
  required LocalAcademicBackupPayload incoming,
  required Iterable<LocalAcademicRestoreChoice> choices,
  LocalAcademicRestoreBoundary? boundary,
  LocalAcademicBackupPayload? currentTarget,
  LocalAcademicBackupPayload? currentIncoming,
  LocalAcademicRestoreBoundary? currentBoundary,
}) {
  final reviewed = boundary ?? _boundary();
  return LocalAcademicRestoreReviewedChoices.validate(
    reviewedTarget: target,
    reviewedIncoming: incoming,
    reviewedBoundary: reviewed,
    recheckedTarget: currentTarget ?? target,
    recheckedIncoming: currentIncoming ?? incoming,
    recheckedBoundary: currentBoundary ?? reviewed,
    proposedChoices: choices,
  );
}

const _evaluationKind = LocalAcademicRestoreKind.evaluation;
const _gradeKind = LocalAcademicRestoreKind.grade;
const _taskKind = LocalAcademicRestoreKind.task;
const _retain = LocalAcademicRestoreChoiceKind.retainTarget;
const _use = LocalAcademicRestoreChoiceKind.useIncoming;
const _add = LocalAcademicRestoreChoiceKind.addIncoming;
const _skip = LocalAcademicRestoreChoiceKind.skipIncoming;
const _unlinked = LocalAcademicRestoreSubjectChoice.leaveUnlinked();

LocalAcademicRestoreChoice _choice(
  LocalAcademicRestoreKind kind,
  String id,
  LocalAcademicRestoreChoiceKind choice, {
  LocalAcademicRestoreSubjectChoice? subject,
}) => LocalAcademicRestoreChoice(
  kind: kind,
  id: id,
  choice: choice,
  subject: subject,
);

void main() {
  test(
    'explicit mixed choices are stable, preserve target-only and unchanged',
    () {
      final target = _payload(
        evaluations: [_evaluation('e-target'), _evaluation('e-conflict')],
        grades: [_grade('g-same'), _grade('g-conflict')],
        tasks: [_task(1), _task(2)],
      );
      final incoming = _payload(
        evaluations: [
          _evaluation('e-add'),
          {..._evaluation('e-conflict'), 'title': 'Outra avaliação'},
        ],
        grades: [
          _grade('g-same'),
          {..._grade('g-conflict'), 'value': 14},
          _grade('g-skip'),
        ],
        tasks: [
          {..._task(2), 'status': 'completed'},
          _task(3),
        ],
      );
      final choices = [
        _choice(_taskKind, _taskId(3), _add),
        _choice(_gradeKind, 'g-skip', _skip),
        _choice(_taskKind, _taskId(2), _use),
        _choice(_evaluationKind, 'e-conflict', _retain),
        _choice(_gradeKind, 'g-conflict', _use, subject: _unlinked),
        _choice(
          _evaluationKind,
          'e-add',
          _add,
          subject: const LocalAcademicRestoreSubjectChoice.chooseTarget(
            'verified-target',
          ),
        ),
      ];
      final scope = LocalAcademicRestoreScopeMarker();
      final boundary = _boundary(
        scope: scope,
        subjects: {'verified-target'},
        slots: 2,
      );
      final result = _validate(
        target: target,
        incoming: incoming,
        choices: choices,
        boundary: boundary,
        // A separately supplied exact snapshot and catalog is valid.
        currentTarget: LocalAcademicBackupPayload.fromJson(target.toJson()),
        currentIncoming: LocalAcademicBackupPayload.fromJson(incoming.toJson()),
        currentBoundary: _boundary(
          scope: scope,
          subjects: {'verified-target'},
          slots: 2,
        ),
      );
      expect(result.choices.map((item) => item.identity), [
        (_evaluationKind, 'e-add'),
        (_evaluationKind, 'e-conflict'),
        (_gradeKind, 'g-conflict'),
        (_gradeKind, 'g-skip'),
        (_taskKind, _taskId(2)),
        (_taskKind, _taskId(3)),
      ]);
      expect(result.count(_add), 2);
      expect(result.count(_use), 2);
      expect(result.count(_retain), 1);
      expect(result.count(_skip), 1);
      expect(result.unchangedRecords, 1);
      expect(result.targetOnlyRecords, 2);
      expect(result.choices.first.subject?.targetId, 'verified-target');
      expect(result.choices[2].subject?.targetId, isNull);
      expect(result.choices[2].subject, isNotNull);
    },
  );

  test('empty incoming cannot clear or choose existing records', () {
    final target = _payload(
      evaluations: [_evaluation('e')],
      grades: [_grade('g')],
      tasks: [_task(1)],
    );
    final incoming = _payload();
    final result = _validate(target: target, incoming: incoming, choices: []);
    expect(result.choices, isEmpty);
    expect(result.targetOnlyRecords, 3);
    expect(result.unchangedRecords, 0);
    for (final choice in LocalAcademicRestoreChoiceKind.values) {
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: [_choice(_evaluationKind, 'e', choice)],
        ),
        throwsFormatException,
      );
    }
    final equal = _validate(target: target, incoming: target, choices: []);
    expect(equal.unchangedRecords, 3);
    expect(equal.targetOnlyRecords, 0);
    expect(equal.choices, isEmpty);
    expect(
      () => _validate(
        target: target,
        incoming: target,
        choices: [_choice(_evaluationKind, 'e', _retain)],
      ),
      throwsFormatException,
    );
  });

  test('every conflict needs its own explicit retain or use choice', () {
    final target = _payload(evaluations: [_evaluation('e')]);
    final incoming = _payload(
      evaluations: [
        {..._evaluation('e'), 'title': 'Different synthetic title'},
      ],
    );
    for (final choices in <List<LocalAcademicRestoreChoice>>[
      [],
      [_choice(_evaluationKind, 'e', _add, subject: _unlinked)],
      [_choice(_evaluationKind, 'e', _skip)],
      [_choice(_evaluationKind, 'other', _retain)],
      [_choice(_gradeKind, 'e', _retain)],
      [_choice(_evaluationKind, 'E', _retain)],
      [
        _choice(_evaluationKind, 'e', _retain),
        _choice(_evaluationKind, 'e', _retain),
      ],
      [
        _choice(_evaluationKind, 'e', _retain),
        _choice(_evaluationKind, 'e', _use, subject: _unlinked),
      ],
      [
        _choice(_evaluationKind, 'e', _retain),
        _choice(_gradeKind, 'unknown', _skip),
      ],
    ]) {
      expect(
        () => _validate(target: target, incoming: incoming, choices: choices),
        throwsFormatException,
      );
    }
    for (final choice in [
      _choice(_evaluationKind, 'e', _retain),
      _choice(_evaluationKind, 'e', _use, subject: _unlinked),
    ]) {
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: [choice],
        ).choices.single.choice,
        choice.choice,
      );
    }
  });

  test('incoming-only rows need add or skip, never implicit inclusion', () {
    final target = _payload();
    final incoming = _payload(tasks: [_task(1), _task(2)]);
    final first = _choice(_taskKind, _taskId(1), _add);
    final second = _choice(_taskKind, _taskId(2), _skip);
    for (final choices in <List<LocalAcademicRestoreChoice>>[
      [],
      [first],
      [first, _choice(_taskKind, _taskId(2), _retain)],
      [first, _choice(_taskKind, _taskId(2), _use)],
      [first, second, _choice(_taskKind, _taskId(3), _skip)],
      [first, second, second],
    ]) {
      expect(
        () => _validate(target: target, incoming: incoming, choices: choices),
        throwsFormatException,
      );
    }
    final result = _validate(
      target: target,
      incoming: incoming,
      choices: [second, first],
    );
    expect(result.choices.map((item) => item.choice), [_add, _skip]);
  });

  test(
    'matching portable hint never binds without an explicit verified choice',
    () {
      final target = _payload();
      final incoming = _payload(
        evaluations: [_evaluation('e')],
        grades: [_grade('g')],
      );
      final boundary = _boundary(
        subjects: {'incoming-hint', 'other-verified-target'},
      );
      final choices = [
        _choice(_evaluationKind, 'e', _add),
        _choice(_gradeKind, 'g', _add, subject: _unlinked),
      ];
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: choices,
          boundary: boundary,
        ),
        throwsFormatException,
      );
      for (final id in [
        'foreign-target',
        'INCOMING-HINT',
        ' incoming-hint',
        '',
      ]) {
        expect(
          () => _validate(
            target: target,
            incoming: incoming,
            boundary: boundary,
            choices: [
              _choice(
                _evaluationKind,
                'e',
                _add,
                subject: LocalAcademicRestoreSubjectChoice.chooseTarget(id),
              ),
              choices[1],
            ],
          ),
          throwsFormatException,
        );
      }
      for (final id in ['incoming-hint', 'other-verified-target']) {
        final result = _validate(
          target: target,
          incoming: incoming,
          boundary: boundary,
          choices: [
            _choice(
              _evaluationKind,
              'e',
              _add,
              subject: LocalAcademicRestoreSubjectChoice.chooseTarget(id),
            ),
            choices[1],
          ],
        );
        expect(result.choices.first.subject?.targetId, id);
        expect(result.choices.last.subject, isNotNull);
        expect(result.choices.last.subject?.targetId, isNull);
      }
      // A grade with no hint still requires conscious disposition; no local
      // target catalog is perfectly valid when the user explicitly unlinks.
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: [
            _choice(_evaluationKind, 'e', _add, subject: _unlinked),
            _choice(_gradeKind, 'g', _add),
          ],
        ),
        throwsFormatException,
      );
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: [
            _choice(_evaluationKind, 'e', _add, subject: _unlinked),
            choices[1],
          ],
        ).count(_add),
        2,
      );
    },
  );

  test(
    'retained, skipped and local task choices cannot change subject IDs',
    () {
      final target = _payload(
        evaluations: [_evaluation('e')],
        tasks: [_task(1)],
      );
      final incoming = _payload(
        evaluations: [
          {..._evaluation('e'), 'title': 'Other'},
          _evaluation('new'),
        ],
        tasks: [
          {..._task(1), 'status': 'completed'},
          _task(2),
        ],
      );
      final valid = [
        _choice(_evaluationKind, 'e', _retain),
        _choice(_evaluationKind, 'new', _skip),
        _choice(_taskKind, _taskId(1), _use),
        _choice(_taskKind, _taskId(2), _add),
      ];
      final boundary = _boundary(subjects: {'verified'});
      for (var index = 0; index < valid.length; index++) {
        for (final subject in [
          _unlinked,
          const LocalAcademicRestoreSubjectChoice.chooseTarget('verified'),
        ]) {
          final old = valid[index];
          final invalid = [...valid];
          invalid[index] = _choice(
            old.kind,
            old.id,
            old.choice,
            subject: subject,
          );
          expect(
            () => _validate(
              target: target,
              incoming: incoming,
              boundary: boundary,
              choices: invalid,
            ),
            throwsFormatException,
          );
        }
      }
      expect(
        _validate(
          target: target,
          incoming: incoming,
          boundary: boundary,
          choices: valid,
        ).choices,
        hasLength(4),
      );
    },
  );

  test(
    'stale target or incoming values refuse even unchanged conflict status',
    () {
      final target = _payload(grades: [_grade('g'), _grade('target-only')]);
      final incoming = _payload(
        grades: [
          {..._grade('g'), 'value': 15},
        ],
      );
      final choices = [_choice(_gradeKind, 'g', _use, subject: _unlinked)];
      final changedTarget = _payload(
        grades: [
          {..._grade('g'), 'value': 11},
          _grade('target-only'),
        ],
      );
      final changedIncoming = _payload(
        grades: [
          {..._grade('g'), 'value': 16},
        ],
      );
      expect(
        LocalAcademicRestoreComparison.compare(
          target: changedTarget,
          incoming: changedIncoming,
        ).count(status: LocalAcademicRestoreStatus.conflict),
        1,
      );
      for (final current in [
        changedTarget,
        _payload(grades: [_grade('g')]),
        _payload(
          grades: [_grade('g'), _grade('target-only'), _grade('new-target')],
        ),
        _payload(
          grades: [
            _grade('g'),
            {..._grade('target-only'), 'weight': 0},
          ],
        ),
      ]) {
        expect(
          () => _validate(
            target: target,
            incoming: incoming,
            choices: choices,
            currentTarget: current,
          ),
          throwsFormatException,
        );
      }
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: choices,
          currentIncoming: changedIncoming,
        ),
        throwsFormatException,
      );
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: choices,
        ).count(_use),
        1,
      );
    },
  );

  test(
    'workspace marker, eligibility, catalog, collision scope and capacity recheck exactly',
    () {
      final target = _payload();
      final incoming = _payload(evaluations: [_evaluation('e')]);
      final choices = [
        _choice(
          _evaluationKind,
          'e',
          _add,
          subject: const LocalAcademicRestoreSubjectChoice.chooseTarget('a'),
        ),
      ];
      final scope = LocalAcademicRestoreScopeMarker();
      final prior = _boundary(scope: scope, subjects: {'a', 'b'}, slots: 1);
      for (final current in [
        _boundary(subjects: {'a', 'b'}, slots: 1),
        _boundary(
          scope: scope,
          eligible: false,
          subjects: {'a', 'b'},
          slots: 1,
        ),
        _boundary(scope: scope, subjects: {'a'}, slots: 1),
        _boundary(scope: scope, subjects: {'a', 'b', 'c'}, slots: 1),
        _boundary(scope: scope, subjects: {'a', 'b'}, slots: 0),
        _boundary(scope: scope, subjects: {'a', 'b'}, slots: 2),
        _boundary(
          scope: scope,
          subjects: {'a', 'b'},
          slots: 1,
          blocked: {(_gradeKind, 'other')},
        ),
      ]) {
        expect(
          () => _validate(
            target: target,
            incoming: incoming,
            choices: choices,
            boundary: prior,
            currentBoundary: current,
          ),
          throwsFormatException,
        );
      }
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: choices,
          boundary: _boundary(
            scope: scope,
            eligible: false,
            subjects: {'a', 'b'},
            slots: 1,
          ),
          currentBoundary: prior,
        ),
        throwsFormatException,
      );
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: choices,
          boundary: prior,
          currentBoundary: _boundary(
            scope: scope,
            subjects: {'b', 'a'},
            slots: 1,
          ),
        ).count(_add),
        1,
      );
    },
  );

  test(
    'blocked destination identities refuse only selected incoming choices',
    () {
      final target = _payload(evaluations: [_evaluation('same')]);
      final incoming = _payload(
        evaluations: [
          {..._evaluation('same'), 'title': 'Other'},
        ],
        grades: [_grade('same')],
      );
      final boundary = _boundary(
        blocked: {(_evaluationKind, 'same'), (_gradeKind, 'same')},
      );
      final retain = _choice(_evaluationKind, 'same', _retain);
      final skip = _choice(_gradeKind, 'same', _skip);
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: [retain, skip],
          boundary: boundary,
        ).choices,
        hasLength(2),
      );
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: [
            _choice(_evaluationKind, 'same', _use, subject: _unlinked),
            skip,
          ],
          boundary: boundary,
        ),
        throwsFormatException,
      );
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: [
            retain,
            _choice(_gradeKind, 'same', _add, subject: _unlinked),
          ],
          boundary: boundary,
        ),
        throwsFormatException,
      );
      // Same exact ID in another kind is not blocked by the evaluation key.
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: [
            retain,
            _choice(_gradeKind, 'same', _add, subject: _unlinked),
          ],
          boundary: _boundary(blocked: {(_evaluationKind, 'same')}),
        ).count(_add),
        1,
      );
    },
  );

  test(
    'supplied slot limit counts chosen additions, not retained or replaced rows',
    () {
      final target = _payload(tasks: [_task(1)]);
      final incoming = _payload(
        tasks: [
          {..._task(1), 'status': 'completed'},
          _task(2),
          _task(3),
        ],
      );
      final use = _choice(_taskKind, _taskId(1), _use);
      final add2 = _choice(_taskKind, _taskId(2), _add);
      final add3 = _choice(_taskKind, _taskId(3), _add);
      final skip2 = _choice(_taskKind, _taskId(2), _skip);
      final skip3 = _choice(_taskKind, _taskId(3), _skip);
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: [use, add2, add3],
          boundary: _boundary(slots: 1),
        ),
        throwsFormatException,
      );
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: [use, add2, skip3],
          boundary: _boundary(slots: 1),
        ).count(_add),
        1,
      );
      expect(
        _validate(
          target: target,
          incoming: incoming,
          choices: [use, skip2, skip3],
          boundary: _boundary(slots: 0),
        ).count(_use),
        1,
      );
    },
  );

  test(
    '1,000 explicit decisions and 1,000 preserved rows are never truncated',
    () {
      final target = _payload(
        tasks: [for (var i = 1; i <= 1000; i++) _task(i)],
      );
      final incoming = _payload(
        tasks: [for (var i = 1001; i <= 2000; i++) _task(i)],
      );
      final choices = [
        for (var i = 2000; i >= 1001; i--)
          _choice(_taskKind, _taskId(i), i.isEven ? _add : _skip),
      ];
      final result = _validate(
        target: target,
        incoming: incoming,
        choices: choices,
        boundary: _boundary(slots: 500),
      );
      expect(result.choices, hasLength(1000));
      expect(result.count(_add), 500);
      expect(result.count(_skip), 500);
      expect(result.targetOnlyRecords, 1000);
      expect(result.choices.first.id, _taskId(1001));
      expect(result.choices.last.id, _taskId(2000));
      expect(
        () => _validate(
          target: target,
          incoming: incoming,
          choices: [...choices, choices.last],
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'supplied sets and reviewed choices are immutable and avoid private values',
    () {
      final subjects = {'verified'};
      final blocked = <LocalAcademicRestoreIdentity>{};
      final boundary = _boundary(
        subjects: subjects,
        blocked: blocked,
        slots: 1,
      );
      subjects.clear();
      blocked.add((_evaluationKind, 'e'));
      expect(boundary.verifiedSubjectIds, {'verified'});
      expect(boundary.blockedIdentities, isEmpty);
      expect(() => boundary.verifiedSubjectIds.clear(), throwsUnsupportedError);
      expect(() => boundary.blockedIdentities.clear(), throwsUnsupportedError);

      final incoming = _payload(
        evaluations: [
          {
            ..._evaluation('e'),
            'title': 'synthetic-only-private-title',
            'subjectIdHint': 'synthetic-only-private-hint',
          },
        ],
      );
      final before = incoming.toJson();
      final choices = [
        _choice(
          _evaluationKind,
          'e',
          _add,
          subject: const LocalAcademicRestoreSubjectChoice.chooseTarget(
            'verified',
          ),
        ),
      ];
      final result = _validate(
        target: _payload(),
        incoming: incoming,
        boundary: boundary,
        choices: choices,
      );
      choices.clear();
      expect(result.choices, hasLength(1));
      expect(() => result.choices.clear(), throwsUnsupportedError);
      expect(
        () => result.choices[0] = result.choices[0],
        throwsUnsupportedError,
      );
      expect(incoming.toJson(), before);
      for (final object in [
        result,
        result.choices,
        result.choices.single,
        result.choices.single.subject!,
      ]) {
        expect(object.toString(), isNot(contains('synthetic-only-private')));
        expect(object.toString(), isNot(contains('verified')));
      }

      expect(() => _boundary(slots: -1), throwsFormatException);
      for (final id in ['', ' ', ' padded ', 'bad\u0000id', 'x' * 501]) {
        expect(() => _boundary(subjects: {id}), throwsFormatException);
      }
      expect(
        () =>
            _boundary(subjects: {for (var i = 0; i < 1001; i++) 'subject-$i'}),
        throwsFormatException,
      );
      expect(
        () => _boundary(blocked: {(_gradeKind, '')}),
        throwsFormatException,
      );
      final malformed = String.fromCharCode(0xd800);
      expect(() => _boundary(subjects: {malformed}), throwsFormatException);
      expect(
        () => _boundary(blocked: {(_gradeKind, malformed)}),
        throwsFormatException,
      );
      expect(_boundary(subjects: {'verified-📚'}).verifiedSubjectIds, {
        'verified-📚',
      });
      expect(
        () => _boundary(
          blocked: {for (var i = 0; i < 2001; i++) (_gradeKind, 'grade-$i')},
        ),
        throwsFormatException,
      );
    },
  );
}
