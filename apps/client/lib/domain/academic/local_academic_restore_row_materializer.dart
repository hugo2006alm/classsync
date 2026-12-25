import 'academic_hub_models.dart';
import 'academic_models.dart';
import 'local_academic_backup_payload.dart';
import 'local_academic_restore_decisions.dart';

/// Builds a canonical local row from one *already selected* portable record.
///
/// A row is neither permission to write nor evidence of ownership, review
/// freshness, collision freedom or capacity. The future caller must
/// independently establish those conditions under its write boundary.
/// The only supported subject disposition is explicitly unlinked.
abstract final class LocalAcademicRestoreRowMaterializer {
  static AcademicRecord evaluation(
    LocalBackupEvaluation selected, {
    required LocalAcademicRestoreSubjectChoice subject,
    required DateTime bookkeepingAt,
  }) {
    _requireUnlinked(subject);
    final event = EvaluationEvent(
      externalId: selected.id,
      title: selected.title,
      type: selected.type,
      subjectName: selected.subjectName,
      start: selected.startUtc,
      end: selected.endUtc,
      location: selected.location,
      reminderMinutes: selected.reminderMinutes,
      provenance: [
        AcademicProvenance(
          source: AcademicSource.manual,
          externalId: selected.id,
        ),
      ],
    );
    return _manualRow(
      kind: AcademicRecordKind.evaluation,
      id: event.externalId,
      title: event.title,
      payload: event.toJson(),
      startsAt: event.start,
      endsAt: event.end,
      bookkeepingAt: bookkeepingAt,
    );
  }

  static AcademicRecord grade(
    LocalBackupGrade selected, {
    required LocalAcademicRestoreSubjectChoice subject,
    required DateTime bookkeepingAt,
  }) {
    _requireUnlinked(subject);
    final component = GradeComponent(
      externalId: selected.id,
      subjectName: selected.subjectName,
      name: selected.name,
      assessmentLabel: selected.assessmentLabel,
      academicYear: selected.academicYear,
      source: GradeValueSource.manual,
      value: selected.value,
      weight: selected.weight,
      minimum: selected.minimum,
    );
    return _manualRow(
      kind: AcademicRecordKind.grade,
      id: component.externalId,
      title: '${component.subjectName} · ${component.name}',
      payload: component.toJson(),
      bookkeepingAt: bookkeepingAt,
    );
  }

  static AcademicRecord task(
    LocalBackupTask selected, {
    required DateTime bookkeepingAt,
  }) {
    final task = LectureTask(
      id: selected.id,
      title: selected.title,
      description: selected.description,
      subjectName: selected.subjectName,
      dueAt: selected.dueAtUtc,
      sourceLectureId: '',
      sourceLectureTitle: '',
      confidence: LectureActionConfidence.certain,
      supportingSegment: '',
      status: switch (selected.status) {
        LocalBackupTaskStatus.pending => LectureTaskStatus.pending,
        LocalBackupTaskStatus.completed => LectureTaskStatus.completed,
        LocalBackupTaskStatus.dismissed => LectureTaskStatus.dismissed,
      },
    );
    return _manualRow(
      kind: AcademicRecordKind.lectureTask,
      id: task.id,
      title: task.title,
      payload: {...task.toJson(), 'userEdited': true},
      startsAt: task.dueAt,
      bookkeepingAt: bookkeepingAt,
    );
  }
}

void _requireUnlinked(LocalAcademicRestoreSubjectChoice subject) {
  if (subject.targetId != null) {
    throw const FormatException('Linked local restore rows are not supported.');
  }
}

/// The current Drift dateTime representation stores integral seconds.
/// Refuse lossy conversion; do not round or modify the portable input.
void _requireWholeSecond(DateTime? time) {
  if (time != null &&
      (!time.isUtc || time.millisecond != 0 || time.microsecond != 0)) {
    throw const FormatException(
      'Local restore row requires whole UTC seconds.',
    );
  }
}

AcademicRecord _manualRow({
  required AcademicRecordKind kind,
  required String id,
  required String title,
  required Map<String, dynamic> payload,
  required DateTime bookkeepingAt,
  DateTime? startsAt,
  DateTime? endsAt,
}) {
  _requireWholeSecond(startsAt);
  _requireWholeSecond(endsAt);
  _requireWholeSecond(bookkeepingAt);
  return AcademicRecord(
    key: AcademicRecord.keyFor(AcademicSource.manual, kind, id),
    source: AcademicSource.manual,
    kind: kind,
    externalId: id,
    title: title,
    payload: payload,
    syncedAt: bookkeepingAt,
    startsAt: startsAt,
    endsAt: endsAt,
  );
}
