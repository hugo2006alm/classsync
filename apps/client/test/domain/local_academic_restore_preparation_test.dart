import 'dart:convert';

import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_backup_projection.dart';
import 'package:classsync/domain/academic/local_academic_restore_comparison.dart';
import 'package:classsync/domain/academic/local_academic_restore_decisions.dart';
import 'package:classsync/domain/academic/local_academic_restore_preparation.dart';
import 'package:classsync/domain/academic/local_academic_restore_row_materializer.dart';
import 'package:flutter_test/flutter_test.dart';

final _bookkeepingAt = DateTime.utc(2027, 1, 1);
const _taskKind = LocalAcademicRestoreKind.task;
const _evaluationKind = LocalAcademicRestoreKind.evaluation;
const _gradeKind = LocalAcademicRestoreKind.grade;
const _add = LocalAcademicRestoreChoiceKind.addIncoming;
const _use = LocalAcademicRestoreChoiceKind.useIncoming;
const _retain = LocalAcademicRestoreChoiceKind.retainTarget;
const _skip = LocalAcademicRestoreChoiceKind.skipIncoming;
const _unlinked = LocalAcademicRestoreSubjectChoice.leaveUnlinked();
const _mapped = LocalAcademicRestoreSubjectChoice.chooseTarget(
  'verified-subject',
);

String _taskId(int number) =>
    'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

Map<String, Object?> _task(int number, {String description = ''}) => {
  'id': _taskId(number),
  'title': ' Tarefa sintética 📚 ',
  'subjectName': 'Cadeira sintética',
  'description': description,
  'dueAtUtc': '2027-01-03T10:00:00.000Z',
  'status': 'pending',
};

Map<String, Object?> _evaluation(String id) => {
  'id': id,
  'subjectName': ' Álgebra 🧮 ',
  'subjectIdHint': 'incoming-hint',
  'title': ' Avaliação sintética ',
  'type': ' Teste ',
  'startUtc': '1969-12-31T23:59:59.000Z',
  'endUtc': '1970-01-01T00:00:00.000Z',
  'location': ' Sala 𝛂 ',
  'reminderMinutes': 0,
};

Map<String, Object?> _grade(String id) => {
  'id': id,
  'subjectName': ' Álgebra 🧮 ',
  'subjectIdHint': 'incoming-hint',
  'name': ' Componente · 1 ',
  'assessmentLabel': ' 1.ª frequência ',
  'academicYear': '2026/27',
  'value': -0.0,
  'weight': 0.0,
  'minimum': null,
};

Map<String, Object?> _json({
  List<Map<String, Object?>> evaluations = const [],
  List<Map<String, Object?>> grades = const [],
  List<Map<String, Object?>> tasks = const [],
}) => {
  'format': LocalAcademicBackupPayload.format,
  'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
  'manualEvaluations': evaluations,
  'manualGrades': grades,
  'localTasks': tasks,
};

LocalAcademicBackupPayload _payload({
  List<Map<String, Object?>> evaluations = const [],
  List<Map<String, Object?>> grades = const [],
  List<Map<String, Object?>> tasks = const [],
}) => LocalAcademicBackupPayload.fromJson(
  _json(evaluations: evaluations, grades: grades, tasks: tasks),
);

int _bytes(Object value) => utf8.encode(jsonEncode(value)).length;

List<Map<String, Object?>> _tasksAtBytes(int size) {
  final tasks = List.generate(130, (index) => _task(index + 1));
  var remaining = size - _bytes(_json(tasks: tasks));
  for (final task in tasks) {
    final take = remaining > 4000 ? 4000 : remaining;
    task['description'] = 'x' * take;
    remaining -= take;
  }
  expect(remaining, 0);
  expect(_bytes(_json(tasks: tasks)), size);
  return tasks;
}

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

LocalAcademicRestoreChoice _addTask(String id) => _choice(_taskKind, id, _add);

LocalAcademicRestorePreparation _prepare({
  required LocalAcademicBackupPayload target,
  required LocalAcademicBackupPayload incoming,
  required Iterable<LocalAcademicRestoreChoice> choices,
  LocalAcademicRestoreBoundary? boundary,
  LocalAcademicBackupPayload? currentTarget,
  LocalAcademicBackupPayload? currentIncoming,
  LocalAcademicRestoreBoundary? currentBoundary,
  DateTime? bookkeepingAt,
}) {
  final reviewed = boundary ?? _boundary();
  return LocalAcademicRestorePreparation.prepare(
    reviewedTarget: target,
    reviewedIncoming: incoming,
    reviewedBoundary: reviewed,
    recheckedTarget: currentTarget ?? target,
    recheckedIncoming: currentIncoming ?? incoming,
    recheckedBoundary: currentBoundary ?? reviewed,
    proposedChoices: choices,
    bookkeepingAt: bookkeepingAt ?? _bookkeepingAt,
  );
}

Matcher _refusal(String message) => throwsA(
  isA<FormatException>()
      .having((error) => error.source, 'no input source', isNull)
      .having((error) => error.message, 'error category', message),
);

void main() {
  test(
    'selected destination beyond canonical byte cap must refuse the whole preparation',
    () {
      final tasks = _tasksAtBytes(
        LocalAcademicBackupPayload.maxCanonicalBytes + 1,
      );
      final target = _payload(tasks: tasks.sublist(0, 65));
      final incoming = _payload(tasks: tasks.sublist(65));
      expect(
        _bytes(target.toJson()),
        lessThan(LocalAcademicBackupPayload.maxCanonicalBytes),
      );
      expect(
        _bytes(incoming.toJson()),
        lessThan(LocalAcademicBackupPayload.maxCanonicalBytes),
      );
      final choices = [
        for (final item in incoming.localTasks) _addTask(item.id),
      ];
      final boundary = _boundary();
      // Existing descriptive review alone cannot validate the combined target.
      final selected = LocalAcademicRestoreReviewedChoices.validate(
        reviewedTarget: target,
        reviewedIncoming: incoming,
        reviewedBoundary: boundary,
        recheckedTarget: target,
        recheckedIncoming: incoming,
        recheckedBoundary: boundary,
        proposedChoices: choices,
      );
      expect(selected.count(_add), 65);
      final materialized = LocalAcademicBackupProjection.fromSuppliedRows([
        for (final item in incoming.localTasks)
          LocalAcademicRestoreRowMaterializer.task(
            item,
            bookkeepingAt: _bookkeepingAt,
          ),
      ]);
      expect(materialized.payload.toJson(), incoming.toJson());
      expect(
        () => _payload(tasks: tasks),
        _refusal('Local academic payload is too large.'),
      );
      expect(
        () => _prepare(
          target: target,
          incoming: incoming,
          choices: choices,
          boundary: boundary,
        ),
        _refusal('Local academic payload is too large.'),
      );
    },
  );

  test('exact combined UTF-8 byte limit succeeds without truncation', () {
    final tasks = _tasksAtBytes(LocalAcademicBackupPayload.maxCanonicalBytes);
    final target = _payload(tasks: tasks.sublist(0, 65));
    final incoming = _payload(tasks: tasks.sublist(65));
    final prepared = _prepare(
      target: target,
      incoming: incoming,
      choices: [
        for (final item in incoming.localTasks.reversed) _addTask(item.id),
      ],
    );
    expect(prepared.selectedAdditions, 65);
    expect(prepared.selectedReplacements, 0);
    expect(
      _bytes(prepared.expectedTarget.toJson()),
      LocalAcademicBackupPayload.maxCanonicalBytes,
    );
    expect(
      jsonEncode(prepared.expectedTarget.toJson()),
      jsonEncode(_payload(tasks: tasks).toJson()),
    );
  });

  test(
    'exact record limit succeeds, excessive caller capacity cannot exceed it',
    () {
      final target = _payload(tasks: List.generate(500, (n) => _task(n + 1)));
      final incoming = _payload(
        tasks: List.generate(501, (n) => _task(n + 501)),
      );
      final selected = [
        for (final item in incoming.localTasks.take(500)) _addTask(item.id),
        _choice(_taskKind, incoming.localTasks.last.id, _skip),
      ];
      final exact = _prepare(
        target: target,
        incoming: incoming,
        choices: selected,
      );
      expect(exact.expectedTarget.localTasks.length, 1000);
      expect(exact.selectedAdditions, 500);
      expect(
        () => _prepare(
          target: target,
          incoming: incoming,
          choices: [
            ...selected.take(500),
            _addTask(incoming.localTasks.last.id),
          ],
        ),
        _refusal('Too many local academic records.'),
      );
    },
  );

  test(
    'mixed choices preserve exact untouched records and materialize unlinked selected values',
    () {
      final targetOnly = {
        ..._evaluation('target-only'),
        'subjectIdHint': 'retained-local-hint',
        'startUtc': '1969-12-31T23:59:59.123456Z',
      };
      final same = {..._grade('same'), 'subjectIdHint': 'same-local-hint'};
      final retained = {
        ..._evaluation('retained'),
        'subjectIdHint': 'retained-hint',
      };
      final replaceEval = {
        ..._evaluation('shared-kind'),
        'title': ' Existing ',
        'subjectIdHint': 'existing-subject',
      };
      final replaceTask = _task(1, description: 'Existing task');
      final target = _payload(
        evaluations: [targetOnly, retained, replaceEval],
        grades: [same],
        tasks: [
          replaceTask,
          _task(2, description: ' untouched '),
        ],
      );
      final chosenEval = {..._evaluation('shared-kind'), 'location': null};
      final chosenGrade = _grade('shared-kind');
      final chosenTask = {
        ..._task(1, description: '  Novo 📚\n  '),
        'status': 'completed',
        'dueAtUtc': null,
      };
      final addedTask = {..._task(3), 'status': 'dismissed'};
      final incoming = _payload(
        evaluations: [
          chosenEval,
          {...retained, 'title': 'Do not select'},
        ],
        grades: [same, chosenGrade, _grade('skip-grade')],
        tasks: [
          chosenTask,
          addedTask,
          {..._task(4), 'dueAtUtc': '2027-01-03T10:00:00.000001Z'},
        ],
      );
      final oldTarget = jsonEncode(target.toJson());
      final oldIncoming = jsonEncode(incoming.toJson());
      final scope = LocalAcademicRestoreScopeMarker();
      final result = _prepare(
        target: target,
        incoming: incoming,
        currentTarget: LocalAcademicBackupPayload.fromJson(target.toJson()),
        currentIncoming: LocalAcademicBackupPayload.fromJson(incoming.toJson()),
        boundary: _boundary(scope: scope, slots: 2),
        currentBoundary: _boundary(scope: scope, slots: 2),
        choices: [
          _choice(_taskKind, _taskId(4), _skip),
          _choice(_taskKind, _taskId(1), _use),
          _choice(_evaluationKind, 'shared-kind', _use, subject: _unlinked),
          _choice(_gradeKind, 'skip-grade', _skip),
          _choice(_evaluationKind, 'retained', _retain),
          _choice(_gradeKind, 'shared-kind', _add, subject: _unlinked),
          _addTask(_taskId(3)),
        ],
      );
      final expected = _payload(
        evaluations: [
          targetOnly,
          retained,
          {...chosenEval, 'subjectIdHint': null},
        ],
        grades: [
          same,
          {...chosenGrade, 'subjectIdHint': null},
        ],
        tasks: [
          chosenTask,
          _task(2, description: ' untouched '),
          addedTask,
        ],
      );
      expect(result.selectedAdditions, 2);
      expect(result.selectedReplacements, 2);
      expect(
        jsonEncode(result.expectedTarget.toJson()),
        jsonEncode(expected.toJson()),
      );
      expect(
        result.expectedTarget.manualGrades.first.value?.isNegative,
        isTrue,
      );
      expect(jsonEncode(target.toJson()), oldTarget);
      expect(jsonEncode(incoming.toJson()), oldIncoming);
      final copy = result.expectedTarget.toJson();
      (copy['manualEvaluations'] as List).clear();
      expect(
        jsonEncode(result.expectedTarget.toJson()),
        jsonEncode(expected.toJson()),
      );
      expect(
        () => result.expectedTarget.localTasks.clear(),
        throwsUnsupportedError,
      );
    },
  );

  test('replacement can free byte headroom for an explicit addition', () {
    final tasks = _tasksAtBytes(LocalAcademicBackupPayload.maxCanonicalBytes);
    final target = _payload(tasks: tasks);
    final incoming = _payload(
      tasks: [
        _task(1, description: 'Small replacement'),
        _task(131, description: 'New'),
      ],
    );
    final result = _prepare(
      target: target,
      incoming: incoming,
      choices: [_choice(_taskKind, _taskId(1), _use), _addTask(_taskId(131))],
    );
    final expected = _payload(
      tasks: [
        _task(1, description: 'Small replacement'),
        ...tasks.skip(1),
        _task(131, description: 'New'),
      ],
    );
    expect(result.selectedReplacements, 1);
    expect(result.selectedAdditions, 1);
    expect(
      _bytes(result.expectedTarget.toJson()),
      lessThan(LocalAcademicBackupPayload.maxCanonicalBytes),
    );
    expect(
      jsonEncode(result.expectedTarget.toJson()),
      jsonEncode(expected.toJson()),
    );
  });

  test(
    'empty incoming and unchanged nonrepresentable target remain untouched',
    () {
      final target = _payload(
        evaluations: [
          {
            ..._evaluation('fractional'),
            'startUtc': '1969-12-31T23:59:59.999999Z',
          },
        ],
        tasks: [
          {..._task(1), 'dueAtUtc': '2027-01-03T10:00:00.001Z'},
        ],
      );
      for (final incoming in [_payload(), target]) {
        final result = _prepare(
          target: target,
          incoming: incoming,
          choices: [],
        );
        expect(result.selectedAdditions, 0);
        expect(result.selectedReplacements, 0);
        expect(
          jsonEncode(result.expectedTarget.toJson()),
          jsonEncode(target.toJson()),
        );
      }
    },
  );

  test(
    'review-valid selected fractional indexed dates and mappings refuse preparation',
    () {
      final cases = <(LocalAcademicBackupPayload, LocalAcademicRestoreChoice)>[
        (
          _payload(
            evaluations: [
              {..._evaluation('e'), 'startUtc': '1969-12-31T23:59:59.000001Z'},
            ],
          ),
          _choice(_evaluationKind, 'e', _add, subject: _unlinked),
        ),
        (
          _payload(
            evaluations: [
              {..._evaluation('e'), 'endUtc': '1970-01-01T00:00:00.001Z'},
            ],
          ),
          _choice(_evaluationKind, 'e', _add, subject: _unlinked),
        ),
        (
          _payload(
            tasks: [
              {..._task(1), 'dueAtUtc': '2027-01-03T10:00:00.000001Z'},
            ],
          ),
          _addTask(_taskId(1)),
        ),
        (
          _payload(evaluations: [_evaluation('e')]),
          _choice(_evaluationKind, 'e', _add, subject: _mapped),
        ),
        (
          _payload(grades: [_grade('g')]),
          _choice(_gradeKind, 'g', _add, subject: _mapped),
        ),
      ];
      final empty = _payload();
      final boundary = _boundary(subjects: {'verified-subject'});
      for (final (incoming, choice) in cases) {
        final review = LocalAcademicRestoreReviewedChoices.validate(
          reviewedTarget: empty,
          reviewedIncoming: incoming,
          reviewedBoundary: boundary,
          recheckedTarget: empty,
          recheckedIncoming: incoming,
          recheckedBoundary: boundary,
          proposedChoices: [choice],
        );
        expect(review.count(_add), 1);
        expect(
          () => _prepare(
            target: empty,
            incoming: incoming,
            choices: [choice],
            boundary: boundary,
          ),
          _refusal(
            choice.subject?.targetId == null
                ? 'Local restore row requires whole UTC seconds.'
                : 'Linked local restore rows are not supported.',
          ),
        );
        final skipped = _prepare(
          target: empty,
          incoming: incoming,
          choices: [_choice(choice.kind, choice.id, _skip)],
          boundary: boundary,
        );
        expect(skipped.expectedTarget.toJson(), empty.toJson());
      }
      for (final timestamp in [
        DateTime(2027, 1, 1),
        DateTime.utc(2027, 1, 1, 0, 0, 0, 1),
      ]) {
        expect(
          () => _prepare(
            target: empty,
            incoming: _payload(tasks: [_task(1)]),
            choices: [_addTask(_taskId(1))],
            bookkeepingAt: timestamp,
          ),
          _refusal('Local restore row requires whole UTC seconds.'),
        );
      }
    },
  );

  test(
    'complete preparation rechecks actual old/new payload and boundary, not just status',
    () {
      final target = _payload(evaluations: [_evaluation('conflict')]);
      final incoming = _payload(
        evaluations: [
          {..._evaluation('conflict'), 'title': ' Incoming '},
        ],
      );
      final choice = _choice(
        _evaluationKind,
        'conflict',
        _use,
        subject: _unlinked,
      );
      final scope = LocalAcademicRestoreScopeMarker();
      final boundary = _boundary(scope: scope);
      expect(
        () => _prepare(
          target: target,
          incoming: incoming,
          choices: [choice],
          boundary: boundary,
          currentTarget: _payload(
            evaluations: [
              {..._evaluation('conflict'), 'title': ' Changed after review '},
            ],
          ),
        ),
        _refusal('Local restore review is stale.'),
      );
      expect(
        () => _prepare(
          target: target,
          incoming: incoming,
          choices: [choice],
          boundary: boundary,
          currentIncoming: _payload(
            evaluations: [
              {..._evaluation('conflict'), 'title': ' Changed file '},
            ],
          ),
        ),
        _refusal('Local restore review is stale.'),
      );
      for (final changed in [
        _boundary(scope: scope, slots: 999),
        _boundary(scope: scope, blocked: {(_evaluationKind, 'conflict')}),
        _boundary(scope: scope, subjects: {'verified-subject'}),
        _boundary(),
        _boundary(scope: scope, eligible: false),
      ]) {
        expect(
          () => _prepare(
            target: target,
            incoming: incoming,
            choices: [choice],
            boundary: boundary,
            currentBoundary: changed,
          ),
          throwsFormatException,
        );
      }
      expect(
        _prepare(
          target: target,
          incoming: incoming,
          choices: [choice],
          boundary: boundary,
        ).selectedReplacements,
        1,
      );
    },
  );

  test(
    'no partial preparation for incomplete, blocked, duplicate or wrong choices',
    () {
      final empty = _payload();
      final incoming = _payload(tasks: [_task(1), _task(2)]);
      final first = _addTask(_taskId(1));
      final second = _addTask(_taskId(2));
      for (final choices in <List<LocalAcademicRestoreChoice>>[
        [first],
        [first, second, first],
        [first, _choice(_taskKind, _taskId(2), _use)],
        [first, second, _addTask(_taskId(3))],
      ]) {
        expect(
          () => _prepare(target: empty, incoming: incoming, choices: choices),
          throwsFormatException,
        );
      }
      expect(
        () => _prepare(
          target: empty,
          incoming: incoming,
          choices: [first, second],
          boundary: _boundary(blocked: {(_taskKind, _taskId(2))}),
        ),
        _refusal('Restore destination identity is blocked.'),
      );
      expect(
        () => _prepare(
          target: empty,
          incoming: incoming,
          choices: [first, second],
          boundary: _boundary(slots: 1),
        ),
        _refusal('Insufficient supplied restore capacity.'),
      );
      final result = _prepare(
        target: empty,
        incoming: incoming,
        choices: [first, _choice(_taskKind, _taskId(2), _skip)],
        boundary: _boundary(blocked: {(_taskKind, _taskId(2))}, slots: 1),
      );
      expect(result.selectedAdditions, 1);
      expect(result.expectedTarget.localTasks.single.id, _taskId(1));
    },
  );
}
