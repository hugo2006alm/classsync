import 'academic_hub_models.dart';
import 'academic_snapshot.dart';
import 'academic_user_intent.dart';

/// Missing, inherit, explicit null, and unresolved concurrent values are
/// distinct. The receiving device must not invent a default or choose a mark
/// from a conflict. Resolve against its own current verified local target.
class AcademicIntentChoice {
  AcademicIntentChoice(Iterable<AcademicUserIntent> alternatives)
    : alternatives = List.unmodifiable(alternatives);
  final List<AcademicUserIntent> alternatives;
  bool get requiresReview => alternatives.length > 1;
  AcademicUserIntent? get resolved =>
      alternatives.length == 1 ? alternatives.single : null;
  bool get hasOverride => resolved?.mode == AcademicUserIntentMode.set;
  Object? get value => hasOverride ? resolved!.value : null;

  static AcademicIntentChoice forTarget(
    AcademicSnapshot snapshot,
    AcademicUserIntentType type,
    String verifiedTarget,
  ) {
    final id = AcademicUserIntent.inherit(type, verifiedTarget).recordId;
    final record = snapshot.record(AcademicSnapshotKind.userIntent, id);
    return AcademicIntentChoice(
      record?.valuesFor('intent').map(AcademicUserIntent.fromJson) ?? const [],
    );
  }
}

/// Overrides are a view over an independently available generated task, not
/// a replacement provider or lecture-cache record. This method never creates
/// a row in another workspace, and never strips/moves its local evidence.
class LectureIntentProjection {
  const LectureIntentProjection({required this.task, required this.conflicts});
  final LectureTask? task;
  final List<AcademicUserIntentType> conflicts;

  static LectureIntentProjection apply({
    required AcademicSnapshot snapshot,
    required AcademicOverlayIdentity identity,
    required LectureTask localBaseline,
    required bool sourceIgnored,
  }) {
    if (!identity.matchesAccount(snapshot.accountId)) {
      throw const FormatException(
        'Academic overlay belongs to another account.',
      );
    }
    // A user ignored this recording; stale task edits must not revive it.
    if (sourceIgnored) {
      return const LectureIntentProjection(task: null, conflicts: []);
    }
    final target = identity
        .lectureTask(
          sourceLectureId: localBaseline.sourceLectureId,
          taskId: localBaseline.id,
        )
        .digest;
    final choices = {
      for (final type in const [
        AcademicUserIntentType.lectureTitle,
        AcademicUserIntentType.lectureDescription,
        AcademicUserIntentType.lectureDeadline,
        AcademicUserIntentType.lectureStatus,
      ])
        type: AcademicIntentChoice.forTarget(snapshot, type, target),
    };
    final conflicts = choices.entries
        .where((e) => e.value.requiresReview)
        .map((e) => e.key)
        .toList();
    if (conflicts.isNotEmpty) {
      return LectureIntentProjection(
        task: null,
        conflicts: List.unmodifiable(conflicts),
      );
    }
    final deadline = choices[AcademicUserIntentType.lectureDeadline]!;
    final status = choices[AcademicUserIntentType.lectureStatus]!;
    final date = deadline.value as String?;
    final task = localBaseline.copyWith(
      title: choices[AcademicUserIntentType.lectureTitle]!.value as String?,
      description:
          choices[AcademicUserIntentType.lectureDescription]!.value as String?,
      dueAt: date == null ? null : DateTime.parse(date),
      clearDueAt: deadline.hasOverride && date == null,
      status: status.hasOverride
          ? LectureTaskStatus.values.singleWhere((s) => s.name == status.value)
          : null,
    );
    return LectureIntentProjection(task: task, conflicts: const []);
  }
}

class MoodleSubjectIntentProjection {
  const MoodleSubjectIntentProjection({
    required this.subjectId,
    required this.hasOverride,
    required this.requiresReview,
  });
  final String? subjectId;
  final bool hasOverride, requiresReview;

  static MoodleSubjectIntentProjection apply({
    required AcademicSnapshot snapshot,
    required AcademicOverlayIdentity identity,
    required Uri site,
    required String verifiedUserId,
    required String verifiedCourseId,
    required Set<String> locallyAvailableSubjectIds,
  }) {
    if (!identity.matchesAccount(snapshot.accountId)) {
      throw const FormatException(
        'Academic overlay belongs to another account.',
      );
    }
    final verifiedCourseTarget = identity
        .moodleCourse(
          site: site,
          verifiedUserId: verifiedUserId,
          courseId: verifiedCourseId,
        )
        .digest;
    final choice = AcademicIntentChoice.forTarget(
      snapshot,
      AcademicUserIntentType.moodleCourseSubject,
      verifiedCourseTarget,
    );
    final id = choice.value as String?;
    if (choice.requiresReview ||
        (id != null && !locallyAvailableSubjectIds.contains(id))) {
      // Keep local cache separate; a remote target cannot establish local
      // provider ownership or create a missing Notion subject.
      return const MoodleSubjectIntentProjection(
        subjectId: null,
        hasOverride: false,
        requiresReview: true,
      );
    }
    return MoodleSubjectIntentProjection(
      subjectId: id,
      hasOverride: choice.hasOverride,
      requiresReview: false,
    );
  }
}

/// Only keys that the legacy UI wrote as explicit preferences are eligible
/// automatic candidates. Missing legacy rows are not "off" or "inherit".
/// Lecture userEdited, imported mapping flags and reminders do not identify
/// which fields the user authored; migrate those via explicit review only.
abstract final class LegacyAcademicIntentCandidates {
  static AcademicUserIntent? preference(AcademicRecord row) {
    if (row.source != AcademicSource.manual ||
        row.kind != AcademicRecordKind.reminderPreference ||
        row.key !=
            AcademicRecord.keyFor(row.source, row.kind, row.externalId)) {
      return null;
    }
    final payload = row.payload;
    if (payload.length != 2) return null;
    try {
      if (payload.containsKey('source') && payload.containsKey('enabled')) {
        final source = payload['source'];
        if (source is! String || row.externalId != 'updates:$source') {
          return null;
        }
        return AcademicUserIntent.set(
          AcademicUserIntentType.academicUpdates,
          source,
          payload['enabled'],
        );
      }
      if (payload.containsKey('type') && payload.containsKey('minutes')) {
        final type = payload['type'];
        if (type is! String ||
            payload['minutes'] is! int ||
            row.externalId != SubjectMapper.normalize(type)) {
          return null;
        }
        return AcademicUserIntent.set(
          AcademicUserIntentType.evaluationTypeReminder,
          type,
          payload['minutes'],
        );
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
