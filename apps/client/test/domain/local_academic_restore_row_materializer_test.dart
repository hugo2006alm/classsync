import 'dart:convert';

import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_backup_projection.dart';
import 'package:classsync/domain/academic/local_academic_restore_decisions.dart';
import 'package:classsync/domain/academic/local_academic_restore_row_materializer.dart';
import 'package:flutter_test/flutter_test.dart';

final _bookkeepingAt = DateTime.utc(2027, 1, 1);
const _unlinked = LocalAcademicRestoreSubjectChoice.leaveUnlinked();

LocalAcademicBackupPayload _payload({
  List<Map<String, Object?>> evaluations = const [],
  List<Map<String, Object?>> grades = const [],
  List<Map<String, Object?>> tasks = const [],
}) => LocalAcademicBackupPayload.fromJson({
  'format': LocalAcademicBackupPayload.format,
  'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
  'manualEvaluations': evaluations,
  'manualGrades': grades,
  'localTasks': tasks,
});

Map<String, Object?> _evaluation({
  String? hint = 'portable-only-subject-hint',
  String start = '1969-12-31T23:59:59.000Z',
  String? end = '1970-01-01T00:00:00.000Z',
  String? location = ' Sala 𝛂 ',
  int? reminder = 0,
}) => {
  'id': 'manual-same-id',
  'subjectName': ' Álgebra 🧮 ',
  'subjectIdHint': hint,
  'title': ' Avaliação sintética ',
  'type': ' Teste ',
  'startUtc': start,
  'endUtc': end,
  'location': location,
  'reminderMinutes': reminder,
};

Map<String, Object?> _grade({
  String? hint = 'portable-only-subject-hint',
  double? value = -0.0,
  double? weight = 0.0,
  double? minimum = 0.0,
  String? assessmentLabel = ' 1.ª frequência ',
  String? academicYear = '2026/27',
}) => {
  'id': 'manual-same-id',
  'subjectName': ' Álgebra 🧮 ',
  'subjectIdHint': hint,
  'name': ' Componente · 1 ',
  'assessmentLabel': assessmentLabel,
  'academicYear': academicYear,
  'value': value,
  'weight': weight,
  'minimum': minimum,
};

const _taskId = 'local-task-00000000-0000-4000-8000-000000000001';

Map<String, Object?> _task({
  String status = 'pending',
  String? due = '1970-01-01T00:00:01.000Z',
  String? subjectName = ' Métodos ',
  String description = '  Rever a matéria 📚\n  Notas  ',
}) => {
  'id': _taskId,
  'title': ' Tarefa sintética ',
  'subjectName': subjectName,
  'description': description,
  'dueAtUtc': due,
  'status': status,
};

void main() {
  test('selected evaluation makes an exact unlinked provisional row', () {
    final supplied = _evaluation();
    final selected = _payload(evaluations: [supplied]).manualEvaluations.single;
    final row = LocalAcademicRestoreRowMaterializer.evaluation(
      selected,
      subject: _unlinked,
      bookkeepingAt: _bookkeepingAt,
    );

    expect(row.key, 'manual:evaluation:manual-same-id');
    expect(row.source, AcademicSource.manual);
    expect(row.kind, AcademicRecordKind.evaluation);
    expect(row.externalId, 'manual-same-id');
    expect(row.title, ' Avaliação sintética ');
    expect(row.subjectId, isNull);
    expect(row.startsAt, DateTime.utc(1969, 12, 31, 23, 59, 59));
    expect(row.endsAt, DateTime.utc(1970));
    expect(row.syncedAt, _bookkeepingAt);
    expect(row.changedFields, isEmpty);
    expect(row.lastChangedAt, isNull);
    expect(row.payload, {
      'externalId': 'manual-same-id',
      'title': ' Avaliação sintética ',
      'type': ' Teste ',
      'subjectCode': null,
      'subjectName': ' Álgebra 🧮 ',
      'subjectId': null,
      'start': '1969-12-31T23:59:59.000Z',
      'end': '1970-01-01T00:00:00.000Z',
      'location': ' Sala 𝛂 ',
      'registrationState': 'unknown',
      'provenance': [
        {'source': 'manual', 'externalId': 'manual-same-id', 'url': null},
      ],
      'reminderMinutes': 0,
    });
    final reprojection = LocalAcademicBackupProjection.fromSuppliedRows([row]);
    expect(
      jsonEncode(reprojection.payload.manualEvaluations.single.toJson()),
      jsonEncode({...supplied, 'subjectIdHint': null}),
    );
    expect(selected.subjectIdHint, 'portable-only-subject-hint');
  });

  test('selected grade preserves signed zero without provider evidence', () {
    final supplied = _grade();
    final selected = _payload(grades: [supplied]).manualGrades.single;
    final row = LocalAcademicRestoreRowMaterializer.grade(
      selected,
      subject: _unlinked,
      bookkeepingAt: _bookkeepingAt,
    );

    expect(row.key, 'manual:grade:manual-same-id');
    expect(row.externalId, 'manual-same-id');
    expect(row.kind, AcademicRecordKind.grade);
    expect(row.source, AcademicSource.manual);
    expect(row.title, ' Álgebra 🧮  ·  Componente · 1 ');
    expect(row.subjectId, isNull);
    expect(row.startsAt, isNull);
    expect(row.endsAt, isNull);
    expect(row.syncedAt, _bookkeepingAt);
    expect(row.payload, {
      'externalId': 'manual-same-id',
      'subjectCode': null,
      'subjectName': ' Álgebra 🧮 ',
      'subjectId': null,
      'name': ' Componente · 1 ',
      'assessmentLabel': ' 1.ª frequência ',
      'value': -0.0,
      'weight': 0.0,
      'minimum': 0.0,
      'academicYear': '2026/27',
      'isFinal': false,
      'isHistorical': false,
      'ects': null,
      'academicStatus': null,
      'courseContext': null,
      'source': 'manual',
      'confirmed': true,
      'sourceUrl': null,
    });
    final reprojection = LocalAcademicBackupProjection.fromSuppliedRows([row]);
    expect(
      jsonEncode(reprojection.payload.manualGrades.single.toJson()),
      jsonEncode({...supplied, 'subjectIdHint': null}),
    );
    expect((row.payload['value'] as double).isNegative, isTrue);
    expect((row.payload['weight'] as double).isNegative, isFalse);
    expect(selected.subjectIdHint, 'portable-only-subject-hint');
  });

  test(
    'unknown grade fields stay null and cross-kind identities stay distinct',
    () {
      final grade = _grade(
        hint: null,
        value: null,
        weight: null,
        minimum: null,
        assessmentLabel: null,
        academicYear: null,
      );
      final evaluation = _evaluation(
        hint: null,
        end: null,
        location: null,
        reminder: null,
      );
      final selected = _payload(evaluations: [evaluation], grades: [grade]);
      final evaluationRow = LocalAcademicRestoreRowMaterializer.evaluation(
        selected.manualEvaluations.single,
        subject: _unlinked,
        bookkeepingAt: _bookkeepingAt,
      );
      final gradeRow = LocalAcademicRestoreRowMaterializer.grade(
        selected.manualGrades.single,
        subject: _unlinked,
        bookkeepingAt: _bookkeepingAt,
      );

      expect(evaluationRow.externalId, gradeRow.externalId);
      expect(evaluationRow.key, isNot(gradeRow.key));
      for (final key in ['value', 'weight', 'minimum', 'academicYear']) {
        expect(gradeRow.payload, containsPair(key, null));
      }
      expect(gradeRow.payload.containsKey('assessmentLabel'), isFalse);
      expect(evaluationRow.endsAt, isNull);
      expect(evaluationRow.payload, containsPair('reminderMinutes', null));
      final projection = LocalAcademicBackupProjection.fromSuppliedRows([
        gradeRow,
        evaluationRow,
      ]);
      expect(projection.includedRecords, 2);
      expect(
        jsonEncode(projection.payload.toJson()),
        jsonEncode(selected.toJson()),
      );
    },
  );

  test('selected tasks retain each status and only local task evidence', () {
    // Enumerate the finite status × deadline boundary domain without adding
    // a property-testing dependency. The existing projection is the inverse.
    const statuses = ['pending', 'completed', 'dismissed'];
    final deadlines = [
      null,
      DateTime.utc(1969, 12, 31, 23, 59, 59),
      DateTime.utc(1970),
      DateTime.utc(1970, 1, 1, 0, 0, 1),
    ];
    for (final status in statuses) {
      for (final due in deadlines) {
        final raw = _task(
          status: status,
          due: due?.toIso8601String(),
          subjectName: due == null ? null : ' Métodos ',
          description: due == null ? '' : '  Rever a matéria 📚  ',
        );
        final selected = _payload(tasks: [raw]).localTasks.single;
        final row = LocalAcademicRestoreRowMaterializer.task(
          selected,
          bookkeepingAt: _bookkeepingAt,
        );

        expect(row.key, 'manual:lectureTask:$_taskId');
        expect(row.externalId, _taskId);
        expect(row.kind, AcademicRecordKind.lectureTask);
        expect(row.source, AcademicSource.manual);
        expect(row.title, ' Tarefa sintética ');
        expect(row.subjectId, isNull);
        expect(row.startsAt, due);
        expect(row.endsAt, isNull);
        expect(row.syncedAt, _bookkeepingAt);
        expect(row.payload, {
          'id': _taskId,
          'title': ' Tarefa sintética ',
          'description': raw['description'],
          'sourceLectureId': '',
          'sourceLectureTitle': '',
          'subjectId': null,
          'subjectName': raw['subjectName'],
          'dueAt': raw['dueAtUtc'],
          'confidence': 'certain',
          'supportingSegment': '',
          'timestampSeconds': null,
          'status': status,
          'userEdited': true,
        });

        final reprojection = LocalAcademicBackupProjection.fromSuppliedRows([
          row,
        ]);
        expect(
          jsonEncode(reprojection.payload.localTasks.single.toJson()),
          jsonEncode(raw),
        );
      }
    }
  });

  test(
    'unsupported mappings refuse both kinds rather than silently unlinking',
    () {
      const link = LocalAcademicRestoreSubjectChoice.chooseTarget(
        'private-target',
      );
      final selected = _payload(
        evaluations: [_evaluation(hint: null)],
        grades: [_grade()],
      );
      final refuses = isA<FormatException>()
          .having(
            (error) => error.message,
            'message',
            isNot(contains('private-target')),
          )
          .having((error) => error.source, 'source', isNull);
      expect(
        () => LocalAcademicRestoreRowMaterializer.evaluation(
          selected.manualEvaluations.single,
          subject: link,
          bookkeepingAt: _bookkeepingAt,
        ),
        throwsA(refuses),
      );
      expect(
        () => LocalAcademicRestoreRowMaterializer.grade(
          selected.manualGrades.single,
          subject: link,
          bookkeepingAt: _bookkeepingAt,
        ),
        throwsA(refuses),
      );
    },
  );

  for (final (label, fractional) in [
    ('pre-epoch microsecond', '1969-12-31T23:59:59.999999Z'),
    ('post-epoch millisecond', '1970-01-01T00:00:00.001Z'),
  ]) {
    test('$label cannot be truncated from any indexed portable date', () {
      final start = _payload(
        evaluations: [_evaluation(start: fractional, end: null)],
      );
      final end = _payload(
        evaluations: [
          _evaluation(start: '1969-12-31T23:59:58.000Z', end: fractional),
        ],
      );
      final task = _payload(tasks: [_task(due: fractional)]);
      final data = [start, end, task];
      final original = [for (final item in data) jsonEncode(item.toJson())];
      final precisionError = throwsA(
        isA<FormatException>()
            .having(
              (error) => error.message,
              'message',
              contains('whole UTC seconds'),
            )
            .having((error) => error.source, 'source', isNull),
      );

      for (final item in [start, end]) {
        expect(
          () => LocalAcademicRestoreRowMaterializer.evaluation(
            item.manualEvaluations.single,
            subject: _unlinked,
            bookkeepingAt: _bookkeepingAt,
          ),
          precisionError,
        );
      }
      expect(
        () => LocalAcademicRestoreRowMaterializer.task(
          task.localTasks.single,
          bookkeepingAt: _bookkeepingAt,
        ),
        precisionError,
      );
      expect([for (final item in data) jsonEncode(item.toJson())], original);
    });
  }

  test(
    'caller bookkeeping is required to be UTC and exactly representable',
    () {
      final inputs = _payload(
        evaluations: [_evaluation()],
        grades: [_grade()],
        tasks: [_task()],
      );
      for (final invalid in [
        DateTime(2027, 1, 1),
        _bookkeepingAt.add(const Duration(microseconds: 1)),
        DateTime.utc(1970).subtract(const Duration(milliseconds: 1)),
      ]) {
        expect(
          () => LocalAcademicRestoreRowMaterializer.evaluation(
            inputs.manualEvaluations.single,
            subject: _unlinked,
            bookkeepingAt: invalid,
          ),
          throwsFormatException,
        );
        expect(
          () => LocalAcademicRestoreRowMaterializer.grade(
            inputs.manualGrades.single,
            subject: _unlinked,
            bookkeepingAt: invalid,
          ),
          throwsFormatException,
        );
        expect(
          () => LocalAcademicRestoreRowMaterializer.task(
            inputs.localTasks.single,
            bookkeepingAt: invalid,
          ),
          throwsFormatException,
        );
      }
      final preEpoch = DateTime.utc(1969, 12, 31, 23, 59, 59);
      expect(
        LocalAcademicRestoreRowMaterializer.task(
          inputs.localTasks.single,
          bookkeepingAt: preEpoch,
        ).syncedAt,
        preEpoch,
      );
    },
  );

  test(
    'repeated row construction does not alias portable input or evidence',
    () {
      final selected = _payload(
        evaluations: [_evaluation()],
      ).manualEvaluations.single;
      final before = jsonEncode(selected.toJson());
      AcademicRecord materialize() =>
          LocalAcademicRestoreRowMaterializer.evaluation(
            selected,
            subject: _unlinked,
            bookkeepingAt: _bookkeepingAt,
          );

      final first = materialize();
      final expected = jsonEncode(first.payload);
      final provenance =
          first.payload['provenance'] as List<Map<String, dynamic>>;
      provenance.single['externalId'] = 'edited-test-output';
      provenance.clear();
      first.payload['title'] = 'edited-test-output';

      expect(jsonEncode(materialize().payload), expected);
      expect(jsonEncode(selected.toJson()), before);
    },
  );
}
