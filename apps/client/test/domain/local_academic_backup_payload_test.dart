import 'dart:convert';

import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:flutter_test/flutter_test.dart';

final _start = DateTime.utc(2027, 1, 3, 10, 30).toIso8601String();
final _end = DateTime.utc(2027, 1, 3, 12).toIso8601String();
String _taskId(int number) =>
    'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

Map<String, Object?> _evaluation({String id = 'manual-eval-legacy-1'}) => {
  'id': id,
  'subjectName': 'Unidade curricular sintética',
  'subjectIdHint': 'synthetic-reference-only',
  'title': 'Avaliação prática',
  'type': 'Evaluation',
  'startUtc': _start,
  'endUtc': _end,
  'location': 'Sala sintética',
  'reminderMinutes': 0,
};

Map<String, Object?> _grade({String id = 'manual-grade-legacy-1'}) => {
  'id': id,
  'subjectName': 'Unidade curricular sintética',
  'subjectIdHint': null,
  'name': 'Teste 1',
  'assessmentLabel': 'M1',
  'academicYear': '2026/27',
  'value': 12.5,
  'weight': 0.125,
  'minimum': 8.5,
};

Map<String, Object?> _task({int number = 1, String status = 'pending'}) => {
  'id': _taskId(number),
  'title': 'Tarefa sintética 📚',
  'subjectName': null,
  'description': 'Detalhes da tarefa\ncom acentos.',
  'dueAtUtc': _end,
  'status': status,
};

Map<String, Object?> _payload({
  List<Object?>? evaluations,
  List<Object?>? grades,
  List<Object?>? tasks,
}) => {
  'format': LocalAcademicBackupPayload.format,
  'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
  'manualEvaluations': evaluations ?? [_evaluation()],
  'manualGrades': grades ?? [_grade()],
  'localTasks': tasks ?? [_task()],
};

void main() {
  test(
    'round trip preserves typed provisional records and untrusted subject hints',
    () {
      final input = _payload();
      final payload = LocalAcademicBackupPayload.fromJson(input);
      final evaluation = payload.manualEvaluations.single;
      final grade = payload.manualGrades.single;
      final task = payload.localTasks.single;
      expect(evaluation.id, 'manual-eval-legacy-1');
      expect(evaluation.subjectIdHint, 'synthetic-reference-only');
      expect(evaluation.startUtc, DateTime.parse(_start));
      expect(evaluation.endUtc, DateTime.parse(_end));
      expect(evaluation.reminderMinutes, 0);
      expect(grade.value, 12.5);
      expect(grade.weight, 0.125);
      expect(grade.minimum, 8.5);
      expect(grade.subjectIdHint, isNull);
      expect(task.title, 'Tarefa sintética 📚');
      expect(task.description, 'Detalhes da tarefa\ncom acentos.');
      expect(task.status, LocalBackupTaskStatus.pending);
      expect(task.id, _taskId(1));
      expect(task.dueAtUtc, DateTime.parse(_end));
      expect(payload.toJson(), input);
      final roundTrip = LocalAcademicBackupPayload.fromJson(
        jsonDecode(jsonEncode(payload.toJson())),
      );
      expect(roundTrip.toJson(), payload.toJson());
    },
  );

  test(
    'canonical per-kind ordering, immutable records and fresh JSON containers',
    () {
      final e1 = _evaluation(id: 'manual-b');
      final e2 = _evaluation(id: 'manual-a');
      final payload = LocalAcademicBackupPayload.fromJson(
        _payload(
          evaluations: [e1, e2],
          grades: [
            _grade(id: 'manual-b'),
            _grade(id: 'manual-a'),
          ],
          tasks: [_task(number: 3), _task(number: 1), _task(number: 2)],
        ),
      );
      // Legacy key includes kind, so the same ID in a grade and evaluation is
      // not collapsed. Duplicate IDs within a kind are refused below.
      expect(payload.manualEvaluations.map((item) => item.id), [
        'manual-a',
        'manual-b',
      ]);
      expect(payload.manualGrades.map((item) => item.id), [
        'manual-a',
        'manual-b',
      ]);
      expect(payload.localTasks.map((item) => item.id), [
        _taskId(1),
        _taskId(2),
        _taskId(3),
      ]);
      expect(() => payload.manualEvaluations.clear(), throwsUnsupportedError);
      final encoded = payload.toJson();
      (encoded['manualEvaluations'] as List).clear();
      e2['title'] = 'Changed input';
      expect(payload.manualEvaluations, hasLength(2));
      expect(payload.manualEvaluations.first.title, 'Avaliação prática');
      expect((payload.toJson()['manualEvaluations'] as List), hasLength(2));
    },
  );

  test(
    'empty payload and intentionally nullable/zero grade values are valid data',
    () {
      final empty = LocalAcademicBackupPayload.fromJson(
        _payload(evaluations: [], grades: [], tasks: []),
      );
      expect(empty.manualEvaluations, isEmpty);
      expect(empty.manualGrades, isEmpty);
      expect(empty.localTasks, isEmpty);
      final rows = [
        {
          ..._grade(id: 'manual-ungraded'),
          'value': null,
          'weight': null,
          'minimum': null,
          'assessmentLabel': null,
          'academicYear': null,
        },
        {..._grade(id: 'manual-zero'), 'value': 0, 'weight': 0, 'minimum': 20},
        {..._grade(id: 'manual-full'), 'value': 20, 'weight': 1, 'minimum': 0},
      ];
      final result = LocalAcademicBackupPayload.fromJson(
        _payload(grades: rows),
      );
      final absent = result.manualGrades.singleWhere(
        (item) => item.id == 'manual-ungraded',
      );
      final zero = result.manualGrades.singleWhere(
        (item) => item.id == 'manual-zero',
      );
      final full = result.manualGrades.singleWhere(
        (item) => item.id == 'manual-full',
      );
      expect((absent.value, absent.weight, absent.minimum), (null, null, null));
      expect((zero.value, zero.weight, zero.minimum), (0.0, 0.0, 20.0));
      expect((full.value, full.weight, full.minimum), (20.0, 1.0, 0.0));
    },
  );

  test(
    'preserves local task completion/dismissal and absent deadline/description',
    () {
      final result = LocalAcademicBackupPayload.fromJson(
        _payload(
          tasks: [
            _task(number: 1),
            {
              ..._task(number: 2, status: 'completed'),
              'dueAtUtc': null,
              'description': '',
            },
            {
              ..._task(number: 3, status: 'dismissed'),
              'subjectName': 'Disciplina manual',
            },
          ],
          evaluations: [
            {
              ..._evaluation(),
              'endUtc': null,
              'location': null,
              'reminderMinutes': null,
              'subjectIdHint': null,
            },
          ],
        ),
      );
      expect(
        result.localTasks.map((item) => item.status),
        LocalBackupTaskStatus.values,
      );
      expect(result.localTasks[1].dueAtUtc, isNull);
      expect(result.localTasks[1].description, '');
      expect(result.localTasks[2].subjectName, 'Disciplina manual');
      expect(result.manualEvaluations.single.reminderMinutes, isNull);
      expect(result.manualEvaluations.single.endUtc, isNull);
    },
  );

  test(
    'refuses other versions, missing collections and non-owned metadata',
    () {
      final invalid = <Object?>[
        null,
        [],
        {..._payload(), 'format': 'academic'},
        {..._payload(), 'schemaVersion': 2},
        {..._payload(), 'schemaVersion': '1'},
        {..._payload(), 'schemaVersion': 1.0},
        {..._payload(), 'manualGrades': {}},
        {..._payload()}..remove('localTasks'),
        {..._payload(), 'ownerId': 'synthetic-private'},
        {
          ..._payload(),
          'credentials': {'token': 'synthetic-private'},
        },
        {..._payload(), 'sourceCache': []},
      ];
      for (final value in invalid) {
        expect(
          () => LocalAcademicBackupPayload.fromJson(value),
          throwsA(
            isA<FormatException>().having(
              (e) => e.toString(),
              'sanitized',
              isNot(contains('synthetic-private')),
            ),
          ),
        );
      }
    },
  );

  test(
    'strict row allowlists reject unrelated fields, missing fields and nonobjects',
    () {
      final invalid = [
        _payload(
          evaluations: [
            {..._evaluation(), 'portalEditionId': 'synthetic-source'},
          ],
        ),
        _payload(
          evaluations: [
            {..._evaluation(), 'provenance': []},
          ],
        ),
        _payload(evaluations: [_evaluation()..remove('subjectIdHint')]),
        _payload(
          grades: [
            {..._grade(), 'sourceUrl': 'synthetic-source'},
          ],
        ),
        _payload(
          grades: [
            {..._grade(), 'confirmed': true},
          ],
        ),
        _payload(grades: [_grade()..remove('weight')]),
        _payload(
          tasks: [
            {..._task(), 'sourceLectureId': 'synthetic-source'},
          ],
        ),
        _payload(
          tasks: [
            {..._task(), 'supportingSegment': 'synthetic-source'},
          ],
        ),
        _payload(
          tasks: [
            {..._task(), 'statusUpdatedAt': _start},
          ],
        ),
        _payload(tasks: [_task()..remove('description')]),
        _payload(tasks: ['not a record']),
      ];
      for (final value in invalid) {
        expect(
          () => LocalAcademicBackupPayload.fromJson(value),
          throwsFormatException,
        );
      }
    },
  );

  test('duplicates within one kind are refused including identical copies', () {
    for (final value in [
      _payload(evaluations: [_evaluation(), _evaluation()]),
      _payload(
        grades: [
          _grade(),
          {..._grade(), 'value': 1},
        ],
      ),
      _payload(tasks: [_task(), _task()]),
    ]) {
      expect(
        () => LocalAcademicBackupPayload.fromJson(value),
        throwsFormatException,
      );
    }
  });

  test('rejects invalid legacy manual IDs and ambiguous local task IDs', () {
    for (final id in ['', ' bad', 'manual/record', 'manual-a\n', 'x' * 129]) {
      expect(
        () => LocalAcademicBackupPayload.fromJson(
          _payload(
            evaluations: [
              {..._evaluation(), 'id': id},
            ],
          ),
        ),
        throwsFormatException,
      );
    }
    for (final id in [
      '',
      'LOCAL-TASK-00000000-0000-4000-8000-000000000001',
      'local-task-00000000-0000-3000-8000-000000000001',
      'local-task-00000000-0000-4000-7000-000000000001',
      '${_taskId(1)}\n',
      'lecture-task-synthetic',
    ]) {
      expect(
        () => LocalAcademicBackupPayload.fromJson(
          _payload(
            tasks: [
              {..._task(), 'id': id},
            ],
          ),
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'refuses malformed dates, reversed intervals and ineligible reminder values',
    () {
      for (final date in [
        null,
        '2027-01-03T10:30:00',
        '2027-01-03T10:30:00+00:00',
        '2027-02-31T10:30:00.000Z',
        'not date',
        123,
      ]) {
        expect(
          () => LocalAcademicBackupPayload.fromJson(
            _payload(
              evaluations: [
                {..._evaluation(), 'startUtc': date},
              ],
            ),
          ),
          throwsFormatException,
        );
      }
      expect(
        () => LocalAcademicBackupPayload.fromJson(
          _payload(
            evaluations: [
              {..._evaluation(), 'startUtc': _end, 'endUtc': _start},
            ],
          ),
        ),
        throwsFormatException,
      );
      for (final minutes in [-1, 60 * 24 * 365 + 1, '15', 15.0]) {
        expect(
          () => LocalAcademicBackupPayload.fromJson(
            _payload(
              evaluations: [
                {..._evaluation(), 'reminderMinutes': minutes},
              ],
            ),
          ),
          throwsFormatException,
        );
      }
      expect(
        () => LocalAcademicBackupPayload.fromJson(
          _payload(
            tasks: [
              {..._task(), 'dueAtUtc': '2027-01-03'},
            ],
          ),
        ),
        throwsFormatException,
      );
    },
  );

  test('rejects nonfinite, malformed and out-of-range grade data', () {
    for (final value in [-1, 20.1, double.nan, double.infinity, '12', false]) {
      for (final field in ['value', 'minimum']) {
        expect(
          () => LocalAcademicBackupPayload.fromJson(
            _payload(
              grades: [
                {..._grade(), field: value},
              ],
            ),
          ),
          throwsFormatException,
        );
      }
    }
    for (final value in [
      -0.01,
      1.01,
      double.nan,
      double.infinity,
      '0.5',
      true,
    ]) {
      expect(
        () => LocalAcademicBackupPayload.fromJson(
          _payload(
            grades: [
              {..._grade(), 'weight': value},
            ],
          ),
        ),
        throwsFormatException,
      );
    }
  });

  test('strict text validates references, bounds, Unicode and task status', () {
    for (final row in [
      {..._evaluation(), 'subjectName': ''},
      {..._evaluation(), 'subjectIdHint': 'x' * 501},
      {..._evaluation(), 'title': 'x' * 301},
      {..._evaluation(), 'type': ' '},
      {..._evaluation(), 'location': 'a\u0000b'},
      {..._evaluation(), 'title': String.fromCharCode(0xd800)},
      {..._evaluation(), 'title': String.fromCharCode(0xdc00)},
    ]) {
      expect(
        () => LocalAcademicBackupPayload.fromJson(_payload(evaluations: [row])),
        throwsFormatException,
      );
    }
    for (final row in [
      {..._task(), 'title': ''},
      {..._task(), 'description': 'x' * 4001},
      {..._task(), 'description': null},
      {..._task(), 'status': 'unknown'},
      {..._task(), 'status': null},
      {..._task(), 'subjectName': ' '},
    ]) {
      expect(
        () => LocalAcademicBackupPayload.fromJson(_payload(tasks: [row])),
        throwsFormatException,
      );
    }
  });

  test(
    'bounds total record count before decoding and canonical UTF-8 bytes without truncation',
    () {
      expect(
        () => LocalAcademicBackupPayload.fromJson(
          _payload(
            evaluations: List.filled(
              LocalAcademicBackupPayload.maxRecords + 1,
              null,
            ),
            grades: [],
            tasks: [],
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Too many'),
          ),
        ),
      );
      final rows = List.generate(
        70,
        (index) => {..._task(number: index + 1), 'description': 'é' * 4000},
      );
      expect(
        () => LocalAcademicBackupPayload.fromJson(
          _payload(evaluations: [], grades: [], tasks: rows),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('too large'),
          ),
        ),
      );
      final small = LocalAcademicBackupPayload.fromJson(
        _payload(evaluations: [], grades: [], tasks: rows.take(20).toList()),
      );
      expect(small.localTasks, hasLength(20));
      expect(
        utf8.encode(jsonEncode(small.toJson())).length,
        lessThanOrEqualTo(LocalAcademicBackupPayload.maxCanonicalBytes),
      );
    },
  );
}
