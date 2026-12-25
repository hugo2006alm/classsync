import 'academic_hub_models.dart';
import 'local_academic_backup_payload.dart';
import 'local_academic_backup_projection.dart';
import 'local_academic_restore_comparison.dart';
import 'local_academic_restore_decisions.dart';
import 'local_academic_restore_row_materializer.dart';

/// Pure dry run of a complete local restore review. A successful result is
/// the expected *portable* destination only, not a row write plan, proof of
/// ownership, actual SQLite readback, storage capacity or permission to apply.
///
/// Recheck the supplied review and boundary, materialize only selected
/// incoming records and verify their exact portable roundtrip (with an
/// explicit unlinked subject). Preserve all untouched target records and
/// enforce the existing whole-payload record and byte limits. The temporary
/// rows are never returned or written; the eventual guarded writer must
/// independently repeat admission, actual collision/history and raw row
/// checks, preparation and transactional readback.
final class LocalAcademicRestorePreparation {
  const LocalAcademicRestorePreparation._({
    required this.expectedTarget,
    required this.selectedAdditions,
    required this.selectedReplacements,
  });

  final LocalAcademicBackupPayload expectedTarget;

  /// Counts of explicit choices, not actual database writes.
  final int selectedAdditions;
  final int selectedReplacements;

  factory LocalAcademicRestorePreparation.prepare({
    required LocalAcademicBackupPayload reviewedTarget,
    required LocalAcademicBackupPayload reviewedIncoming,
    required LocalAcademicRestoreBoundary reviewedBoundary,
    required LocalAcademicBackupPayload recheckedTarget,
    required LocalAcademicBackupPayload recheckedIncoming,
    required LocalAcademicRestoreBoundary recheckedBoundary,
    required Iterable<LocalAcademicRestoreChoice> proposedChoices,
    required DateTime bookkeepingAt,
  }) {
    final reviewed = LocalAcademicRestoreReviewedChoices.validate(
      reviewedTarget: reviewedTarget,
      reviewedIncoming: reviewedIncoming,
      reviewedBoundary: reviewedBoundary,
      recheckedTarget: recheckedTarget,
      recheckedIncoming: recheckedIncoming,
      recheckedBoundary: recheckedBoundary,
      proposedChoices: proposedChoices,
    );

    final evaluations = {
      for (final item in recheckedIncoming.manualEvaluations) item.id: item,
    };
    final grades = {
      for (final item in recheckedIncoming.manualGrades) item.id: item,
    };
    final tasks = {
      for (final item in recheckedIncoming.localTasks) item.id: item,
    };
    final evaluationFields = <Map<String, Object?>>[];
    final gradeFields = <Map<String, Object?>>[];
    final taskFields = <Map<String, Object?>>[];
    final rows = <AcademicRecord>[];
    for (final item in reviewed.choices) {
      if (item.choice != LocalAcademicRestoreChoiceKind.addIncoming &&
          item.choice != LocalAcademicRestoreChoiceKind.useIncoming) {
        continue;
      }
      switch (item.kind) {
        case LocalAcademicRestoreKind.evaluation:
          final selected = evaluations[item.id]!;
          rows.add(
            LocalAcademicRestoreRowMaterializer.evaluation(
              selected,
              subject: item.subject!,
              bookkeepingAt: bookkeepingAt,
            ),
          );
          evaluationFields.add({...selected.toJson(), 'subjectIdHint': null});
        case LocalAcademicRestoreKind.grade:
          final selected = grades[item.id]!;
          rows.add(
            LocalAcademicRestoreRowMaterializer.grade(
              selected,
              subject: item.subject!,
              bookkeepingAt: bookkeepingAt,
            ),
          );
          gradeFields.add({...selected.toJson(), 'subjectIdHint': null});
        case LocalAcademicRestoreKind.task:
          final selected = tasks[item.id]!;
          rows.add(
            LocalAcademicRestoreRowMaterializer.task(
              selected,
              bookkeepingAt: bookkeepingAt,
            ),
          );
          taskFields.add(selected.toJson());
      }
    }

    // Check the actual per-kind inverse against the consciously selected
    // portable values. Neither a normalized/malformed row nor a silently
    // omitted selected record is a successful preparation.
    final selected = LocalAcademicBackupProjection.fromSuppliedRows(
      rows,
    ).payload;
    final intended = _payload(
      evaluations: evaluationFields,
      grades: gradeFields,
      tasks: taskFields,
    );
    final comparison = LocalAcademicRestoreComparison.compare(
      target: intended,
      incoming: selected,
    );
    if (comparison.entries.any(
      (entry) => entry.status != LocalAcademicRestoreStatus.unchanged,
    )) {
      throw const FormatException(
        'Selected local restore representation changed.',
      );
    }

    // Input payloads have been validated separately, but their chosen
    // destination can be over the portable count or UTF-8 byte limit. Reuse
    // the existing typed factory for the complete hypothetical target. No
    // target-only, retained or unchanged record is materialized or dropped.
    return LocalAcademicRestorePreparation._(
      expectedTarget: _payload(
        evaluations: _merge(
          recheckedTarget.manualEvaluations.map((item) => item.toJson()),
          selected.manualEvaluations.map((item) => item.toJson()),
        ),
        grades: _merge(
          recheckedTarget.manualGrades.map((item) => item.toJson()),
          selected.manualGrades.map((item) => item.toJson()),
        ),
        tasks: _merge(
          recheckedTarget.localTasks.map((item) => item.toJson()),
          selected.localTasks.map((item) => item.toJson()),
        ),
      ),
      selectedAdditions: reviewed.count(
        LocalAcademicRestoreChoiceKind.addIncoming,
      ),
      selectedReplacements: reviewed.count(
        LocalAcademicRestoreChoiceKind.useIncoming,
      ),
    );
  }
}

List<Map<String, Object?>> _merge(
  Iterable<Map<String, Object?>> target,
  Iterable<Map<String, Object?>> selected,
) => <String, Map<String, Object?>>{
  for (final item in target) item['id']! as String: item,
  for (final item in selected) item['id']! as String: item,
}.values.toList();

LocalAcademicBackupPayload _payload({
  required List<Map<String, Object?>> evaluations,
  required List<Map<String, Object?>> grades,
  required List<Map<String, Object?>> tasks,
}) => LocalAcademicBackupPayload.fromJson({
  'format': LocalAcademicBackupPayload.format,
  'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
  'manualEvaluations': evaluations,
  'manualGrades': grades,
  'localTasks': tasks,
});
