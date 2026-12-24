import 'local_academic_backup_payload.dart';

/// Kind participates in identity: the same legacy ID may identify separate
/// evaluation and grade records. It is never matched by a title or subject.
enum LocalAcademicRestoreKind { evaluation, grade, task }

/// Descriptive comparison outcomes, not permission to insert or replace.
enum LocalAcademicRestoreStatus {
  incomingOnly,
  unchanged,
  conflict,
  targetOnly,
}

/// A comparison retains only identity and status, not the user-entered values
/// or subject hints. This is not a storage key or a runnable mutation.
final class LocalAcademicRestoreEntry {
  const LocalAcademicRestoreEntry._(this.kind, this.id, this.status);

  final LocalAcademicRestoreKind kind;
  final String id;
  final LocalAcademicRestoreStatus status;
}

/// Pure, bounded comparison of two already validated portable payloads.
///
/// This cannot establish ownership, inspect destination collisions outside the
/// supplied snapshots, resolve subject hints, authorize any write, or establish
/// that a prior comparison is still current. A later restore flow must perform
/// those checks, ask for explicit conflict choices, and revalidate the target
/// before applying anything. In particular a target-only record is preserved,
/// not a deletion, and an incoming-only record is only a possible addition.
final class LocalAcademicRestoreComparison {
  LocalAcademicRestoreComparison._(List<LocalAcademicRestoreEntry> entries)
    : entries = List.unmodifiable(entries);

  /// Enum kind order, then exact lexicographic ID order. Both input payloads
  /// separately enforce their own limits; a comparison can contain up to twice
  /// that record count. It is not a merged backup payload or a capacity promise.
  final List<LocalAcademicRestoreEntry> entries;

  int get targetRecords =>
      entries.length - count(status: LocalAcademicRestoreStatus.incomingOnly);

  int get incomingRecords =>
      entries.length - count(status: LocalAcademicRestoreStatus.targetOnly);

  int count({
    LocalAcademicRestoreKind? kind,
    LocalAcademicRestoreStatus? status,
  }) => entries
      .where(
        (entry) =>
            (kind == null || entry.kind == kind) &&
            (status == null || entry.status == status),
      )
      .length;

  factory LocalAcademicRestoreComparison.compare({
    required LocalAcademicBackupPayload target,
    required LocalAcademicBackupPayload incoming,
  }) {
    final entries = <LocalAcademicRestoreEntry>[];
    _compareKind(
      entries,
      LocalAcademicRestoreKind.evaluation,
      target.manualEvaluations,
      incoming.manualEvaluations,
      id: (item) => item.id,
      fields: (item) => item.toJson(),
    );
    _compareKind(
      entries,
      LocalAcademicRestoreKind.grade,
      target.manualGrades,
      incoming.manualGrades,
      id: (item) => item.id,
      fields: (item) => item.toJson(),
    );
    _compareKind(
      entries,
      LocalAcademicRestoreKind.task,
      target.localTasks,
      incoming.localTasks,
      id: (item) => item.id,
      fields: (item) => item.toJson(),
    );
    return LocalAcademicRestoreComparison._(entries);
  }
}

/// The typed payloads already provide unique, sorted per-kind record lists.
/// Two cursors visit every identity once, without building a combined payload
/// or retaining copies of private fields in the result.
void _compareKind<T>(
  List<LocalAcademicRestoreEntry> entries,
  LocalAcademicRestoreKind kind,
  List<T> target,
  List<T> incoming, {
  required String Function(T) id,
  required Map<String, Object?> Function(T) fields,
}) {
  var targetIndex = 0;
  var incomingIndex = 0;
  while (targetIndex < target.length || incomingIndex < incoming.length) {
    final order = targetIndex == target.length
        ? 1
        : incomingIndex == incoming.length
        ? -1
        : id(target[targetIndex]).compareTo(id(incoming[incomingIndex]));
    if (order < 0) {
      entries.add(
        LocalAcademicRestoreEntry._(
          kind,
          id(target[targetIndex++]),
          LocalAcademicRestoreStatus.targetOnly,
        ),
      );
    } else if (order > 0) {
      entries.add(
        LocalAcademicRestoreEntry._(
          kind,
          id(incoming[incomingIndex++]),
          LocalAcademicRestoreStatus.incomingOnly,
        ),
      );
    } else {
      final left = target[targetIndex++];
      final right = incoming[incomingIndex++];
      entries.add(
        LocalAcademicRestoreEntry._(
          kind,
          id(left),
          _sameScalarFields(fields(left), fields(right))
              ? LocalAcademicRestoreStatus.unchanged
              : LocalAcademicRestoreStatus.conflict,
        ),
      );
    }
  }
}

/// The payload's canonical values are scalars with exact strings and UTC
/// instants. Compare without serializing them, including the distinction
/// between signed zeroes whose canonical JSON representation differs.
/// An optional reference hint is just another value; a difference is never
/// permission to bind a subject. No last-writer or timestamp policy is here.
bool _sameScalarFields(Map<String, Object?> left, Map<String, Object?> right) {
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (!right.containsKey(entry.key)) return false;
    final a = entry.value;
    final b = right[entry.key];
    if (a.runtimeType != b.runtimeType || a != b) return false;
    if (a is double && b is double && a == 0 && a.isNegative != b.isNegative) {
      return false;
    }
  }
  return true;
}
