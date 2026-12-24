import 'dart:convert';

import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_backup_projection.dart';
import 'package:classsync/domain/academic/manual_academic_snapshot_codec.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2027, 1, 1);
final _start = DateTime(2027, 1, 3, 10, 30);
final _end = DateTime(2027, 1, 3, 12);
String _localTaskId(int number) =>
    'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

AcademicRecord _evaluation({
  String id = 'manual-eval',
  String? hint = 'synthetic-hint',
}) {
  final event = EvaluationEvent(
    externalId: id,
    title: 'Avaliação sintética',
    type: 'Evaluation',
    start: _start,
    end: _end,
    subjectName: 'Disciplina sintética',
    subjectId: hint,
    location: 'Sala de teste',
    reminderMinutes: 0,
    provenance: [
      AcademicProvenance(source: AcademicSource.manual, externalId: id),
    ],
  );
  return AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.evaluation,
      id,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.evaluation,
    externalId: id,
    title: event.title,
    subjectId: hint,
    startsAt: _start,
    endsAt: _end,
    payload: event.toJson(),
    syncedAt: _now,
  );
}

AcademicRecord _grade({String id = 'manual-grade', double? weight = 0.125}) {
  final grade = GradeComponent(
    externalId: id,
    subjectName: 'Disciplina sintética',
    name: 'Teste sintético',
    assessmentLabel: 'M1',
    academicYear: '2026/27',
    source: GradeValueSource.manual,
    value: 12.5,
    weight: weight,
    minimum: 8,
  );
  return AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.grade,
      id,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.grade,
    externalId: id,
    title: '${grade.subjectName} · ${grade.name}',
    payload: grade.toJson(),
    syncedAt: _now,
  );
}

AcademicRecord _task({
  int number = 1,
  String? id,
  String lectureId = '',
  LectureTaskStatus status = LectureTaskStatus.pending,
  DateTime? dueAt,
  bool withStatusMarker = false,
}) {
  final externalId = id ?? _localTaskId(number);
  final task = LectureTask(
    id: externalId,
    title: 'Tarefa sintética 📚',
    description: 'Texto de teste',
    sourceLectureId: lectureId,
    sourceLectureTitle: lectureId.isEmpty ? '' : 'Aula excluída',
    subjectName: 'Disciplina manual',
    dueAt: dueAt,
    confidence: LectureActionConfidence.certain,
    supportingSegment: lectureId.isEmpty ? '' : 'synthetic-excluded-evidence',
    status: status,
  );
  return AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.lectureTask,
      externalId,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.lectureTask,
    externalId: externalId,
    title: task.title,
    startsAt: dueAt,
    payload: {
      ...task.toJson(),
      'userEdited': true,
      if (withStatusMarker) 'statusUpdatedAt': _now.toIso8601String(),
    },
    syncedAt: _now,
  );
}

AcademicRecord _excluded(
  AcademicSource source,
  AcademicRecordKind kind,
  String id,
) => AcademicRecord(
  key: AcademicRecord.keyFor(source, kind, id),
  source: source,
  kind: kind,
  externalId: id,
  title: 'Excluded synthetic row',
  payload: {'syntheticExcludedContent': 'not-part-of-portable-payload'},
  syncedAt: _now,
);

AcademicRecord _patch(AcademicRecord row, Map<String, Object?> overrides) =>
    row.copyWith(payload: {...row.payload, ...overrides});

void main() {
  test(
    'classified exclusions match existing projection without placeholder rows',
    () {
      final eligible = [_evaluation(), _grade(), _task()];
      final raw = [
        ...eligible,
        _task(id: 'derived-1', lectureId: 'synthetic-lecture'),
        _excluded(
          AcademicSource.portal,
          AcademicRecordKind.evaluation,
          'official',
        ),
        _excluded(
          AcademicSource.manual,
          AcademicRecordKind.reminderPreference,
          'other',
        ),
      ];
      final expected = LocalAcademicBackupProjection.fromSuppliedRows(raw);
      final imported = {AcademicSource.portal: 1};
      final other = {AcademicRecordKind.reminderPreference: 1};
      final result = LocalAcademicBackupProjection.fromClassifiedRows(
        eligibleRows: eligible,
        suppliedRows: 6,
        excludedImportedRows: imported,
        excludedDerivedTasks: 1,
        excludedOtherManualRows: other,
      );
      expect(result.payload.toJson(), expected.payload.toJson());
      expect(result.excludedImportedRows, expected.excludedImportedRows);
      expect(result.excludedOtherManualRows, expected.excludedOtherManualRows);
      expect(result.excludedDerivedTasks, expected.excludedDerivedTasks);
      expect(result.suppliedRows, expected.suppliedRows);
      expect(result.includedRecords, 3);
      expect(result.excludedRecords, 3);
      imported.clear();
      other.clear();
      expect(result.excludedRecords, 3);
      expect(() => result.excludedImportedRows.clear(), throwsUnsupportedError);
    },
  );

  test(
    'strict classified counts cannot disguise invalid included or excluded rows',
    () {
      LocalAcademicBackupProjection project({
        List<AcademicRecord> rows = const [],
        int supplied = 1,
        Map<AcademicSource, int> imported = const {},
        Map<AcademicRecordKind, int> other = const {},
        int derived = 0,
      }) => LocalAcademicBackupProjection.fromClassifiedRows(
        eligibleRows: rows,
        suppliedRows: supplied,
        excludedImportedRows: imported,
        excludedDerivedTasks: derived,
        excludedOtherManualRows: other,
      );
      for (final call in <Object? Function()>[
        () => project(),
        () => project(supplied: -1),
        () => project(supplied: 10001, derived: 10001),
        () => project(imported: {AcademicSource.manual: 1}),
        () => project(imported: {AcademicSource.portal: 0}),
        () => project(imported: {AcademicSource.portal: -1}),
        () => project(other: {AcademicRecordKind.evaluation: 1}),
        () => project(other: {AcademicRecordKind.lectureTask: 1}),
        () => project(derived: -1),
        () => project(derived: 2),
        () => project(
          rows: [_evaluation()],
          imported: {AcademicSource.portal: 1},
        ),
        () => project(rows: [_evaluation(), _grade()]),
        () => project(
          rows: [
            _excluded(AcademicSource.portal, AcademicRecordKind.grade, 'p'),
          ],
        ),
        () => project(
          rows: [_task(id: 'derived-1', lectureId: 'lecture')],
        ),
        () => project(
          rows: [
            _excluded(
              AcademicSource.manual,
              AcademicRecordKind.reminderPreference,
              'r',
            ),
          ],
        ),
      ]) {
        expect(call, throwsFormatException);
      }
      final atBound = project(
        supplied: 10000,
        imported: {AcademicSource.portal: 10000},
      );
      expect(atBound.excludedRecords, 10000);
      expect(atBound.includedRecords, 0);
    },
  );

  test(
    'pure projection includes supported local records and counts exclusions without copying content',
    () {
      final rows = [
        _evaluation(),
        _grade(),
        _task(dueAt: _end),
        _task(id: 'derived-1', lectureId: 'synthetic-lecture'),
        _excluded(
          AcademicSource.portal,
          AcademicRecordKind.evaluation,
          'official-eval',
        ),
        _excluded(
          AcademicSource.moodle,
          AcademicRecordKind.moodleCourse,
          'moodle-course',
        ),
        _excluded(
          AcademicSource.manual,
          AcademicRecordKind.lessonSummary,
          'summary',
        ),
        _excluded(
          AcademicSource.manual,
          AcademicRecordKind.reminderPreference,
          'reminder',
        ),
      ];
      final before = rows.map((row) => jsonEncode(row.payload)).toList();
      final result = LocalAcademicBackupProjection.fromSuppliedRows(rows);
      expect(result.suppliedRows, 8);
      expect(result.includedRecords, 3);
      expect(result.excludedRecords, 5);
      expect(result.excludedImportedRows, {
        AcademicSource.portal: 1,
        AcademicSource.moodle: 1,
      });
      expect(result.excludedDerivedTasks, 1);
      expect(result.excludedOtherManualRows, {
        AcademicRecordKind.lessonSummary: 1,
        AcademicRecordKind.reminderPreference: 1,
      });
      expect(result.payload.manualEvaluations.single.id, 'manual-eval');
      expect(
        result.payload.manualEvaluations.single.subjectIdHint,
        'synthetic-hint',
      );
      expect(result.payload.manualEvaluations.single.startUtc, _start.toUtc());
      expect(result.payload.manualEvaluations.single.endUtc, _end.toUtc());
      expect(result.payload.manualEvaluations.single.reminderMinutes, 0);
      expect(result.payload.manualGrades.single.weight, 0.125);
      expect(result.payload.localTasks.single.dueAtUtc, _end.toUtc());
      expect(result.payload.localTasks.single.title, 'Tarefa sintética 📚');
      final wire = jsonEncode(result.payload.toJson());
      expect(wire, isNot(contains('synthetic-excluded-evidence')));
      expect(wire, isNot(contains('not-part-of-portable-payload')));
      expect(wire, isNot(contains('synthetic-lecture')));
      expect(wire, isNot(contains('official-eval')));
      expect(rows.map((row) => jsonEncode(row.payload)).toList(), before);
      expect(() => result.excludedImportedRows.clear(), throwsUnsupportedError);
    },
  );

  test(
    'retains task status, null/zero weight, and UTC deadline without local causal markers',
    () {
      final result = LocalAcademicBackupProjection.fromSuppliedRows([
        _task(
          number: 2,
          status: LectureTaskStatus.completed,
          dueAt: _start,
          withStatusMarker: true,
        ),
        _task(
          number: 1,
          status: LectureTaskStatus.dismissed,
          withStatusMarker: true,
        ),
        _grade(id: 'manual-absent', weight: null),
        _grade(id: 'manual-zero', weight: 0),
        _evaluation(hint: null),
      ]);
      expect(result.payload.localTasks.map((task) => task.status), [
        LocalBackupTaskStatus.dismissed,
        LocalBackupTaskStatus.completed,
      ]);
      expect(result.payload.localTasks.first.dueAtUtc, isNull);
      expect(result.payload.localTasks.last.dueAtUtc, _start.toUtc());
      expect(result.payload.manualGrades.map((grade) => grade.weight), [
        null,
        0.0,
      ]);
      expect(result.payload.manualEvaluations.single.subjectIdHint, isNull);
      final wire = jsonEncode(result.payload.toJson());
      expect(wire, isNot(contains('statusUpdatedAt')));
      expect(wire, isNot(contains('syncedAt')));
      expect(wire, isNot(contains('supportingSegment')));
      expect(wire, isNot(contains('sourceLecture')));
    },
  );

  test(
    'shared manual structural boundary returns immutable candidates and keeps equivalence',
    () {
      final row = _evaluation();
      final fields = ManualAcademicSnapshotCodec.ownedFieldCandidates(row);
      expect(fields['subject']!['subjectId'], 'synthetic-hint');
      expect(fields['schedule']!['start'], _start.toUtc().toIso8601String());
      expect(() => fields.clear(), throwsUnsupportedError);
      expect(() => fields['subject']!.clear(), throwsUnsupportedError);
      expect(ManualAcademicSnapshotCodec.equivalent(row, row), isTrue);
    },
  );

  test(
    'manual rows with unsupported evidence or mismatched values block the whole projection',
    () {
      final evaluation = _evaluation();
      final grade = _grade();
      final invalid = [
        _patch(evaluation, {'portalEditionId': 'official-edition'}),
        _patch(evaluation, {'subjectId': 'mismatched-hint'}),
        _patch(evaluation, {'start': _end.toIso8601String()}),
        _patch(evaluation, {'unknown': 'synthetic-private-content'}),
        _patch(evaluation, {
          'provenance': [
            {
              'source': 'portal',
              'externalId': 'official',
              'url': 'synthetic-source',
            },
          ],
        }),
        _patch(grade, {'source': 'officialPortal'}),
        _patch(grade, {'sourceUrl': 'synthetic-source'}),
        _patch(grade, {'value': 21}),
        _patch(grade, {'courseContext': 'unsupported context'}),
        _patch(grade, {
          'assessmentLabel': {'unknown': 'synthetic-private-content'},
        }),
      ];
      for (final row in invalid) {
        expect(
          () => LocalAcademicBackupProjection.fromSuppliedRows([_task(), row]),
          throwsA(
            isA<FormatException>().having(
              (e) => e.toString(),
              'sanitized',
              isNot(contains('synthetic-private-content')),
            ),
          ),
        );
      }
    },
  );

  test(
    'ambiguous task scopes and unsupported local fields are refused, not dropped',
    () {
      final task = _task(dueAt: _end);
      final invalid = [
        _task(id: 'local-task-unknown'),
        _task(id: _localTaskId(1).toUpperCase()),
        _task(id: 'manual-task-without-source'),
        _task(id: 'derived-padded', lectureId: ' synthetic '),
        _task(lectureId: 'unexpected-lecture'),
        _patch(task, {'id': 'wrong-id'}),
        _patch(task, {'sourceLectureTitle': 'unsupported title'}),
        _patch(task, {'supportingSegment': 'unsupported evidence'}),
        _patch(task, {'confidence': 'ambiguous'}),
        _patch(task, {'timestampSeconds': 1}),
        _patch(task, {'userEdited': false}),
        _patch(task, {'dueAt': _start.toIso8601String()}),
        _patch(task, {'statusUpdatedAt': 'invalid'}),
        _patch(task, {'status': 'unknown'}),
        _patch(task, {'unknown': 'private-synthetic'}),
        _patch(task, {'subjectId': 'unexpected-link'}),
        _patch(task, {'title': 'mismatched-title'}),
        task.copyWith(payload: {...task.payload}..remove('sourceLectureId')),
      ];
      for (final row in invalid) {
        expect(
          () => LocalAcademicBackupProjection.fromSuppliedRows([
            _evaluation(),
            row,
          ]),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'duplicate included identities and excessive supplied rows are refused without partial output',
    () {
      expect(
        () => LocalAcademicBackupProjection.fromSuppliedRows([
          _evaluation(),
          _evaluation(),
        ]),
        throwsFormatException,
      );
      expect(
        () =>
            LocalAcademicBackupProjection.fromSuppliedRows([_task(), _task()]),
        throwsFormatException,
      );
      final excluded = _excluded(
        AcademicSource.portal,
        AcademicRecordKind.timetable,
        'excluded',
      );
      expect(
        () => LocalAcademicBackupProjection.fromSuppliedRows(
          List.filled(
            LocalAcademicBackupProjection.maxSuppliedRows + 1,
            excluded,
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Too many supplied'),
          ),
        ),
      );
      expect(
        () => LocalAcademicBackupProjection.fromSuppliedRows(
          List.generate(
            LocalAcademicBackupPayload.maxRecords + 1,
            (i) => _task(number: i + 1),
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Too many local'),
          ),
        ),
      );
    },
  );

  test(
    'empty and excluded-only projections report counts without deletion or fallback records',
    () {
      final empty = LocalAcademicBackupProjection.fromSuppliedRows([]);
      expect(empty.includedRecords, 0);
      expect(empty.excludedRecords, 0);
      final excludedOnly = LocalAcademicBackupProjection.fromSuppliedRows([
        _excluded(AcademicSource.fuc, AcademicRecordKind.fucProfile, 'fuc'),
        _excluded(
          AcademicSource.manual,
          AcademicRecordKind.reminderPreference,
          'local-preference',
        ),
        _task(id: 'derived', lectureId: 'synthetic-lecture'),
      ]);
      expect(excludedOnly.suppliedRows, 3);
      expect(excludedOnly.includedRecords, 0);
      expect(excludedOnly.excludedRecords, 3);
      expect(excludedOnly.payload.manualEvaluations, isEmpty);
      expect(excludedOnly.payload.manualGrades, isEmpty);
      expect(excludedOnly.payload.localTasks, isEmpty);
    },
  );
}
