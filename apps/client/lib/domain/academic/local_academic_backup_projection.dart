import 'academic_hub_models.dart';
import 'local_academic_backup_payload.dart';
import 'manual_academic_snapshot_codec.dart';

/// Pure projection of already supplied local academic rows, not a database
/// reader/exporter. The future caller must verify an eligible unpaired local
/// workspace and a consistent snapshot under the appropriate owner/write
/// boundary. This function cannot establish that ownership by itself.
///
/// Include only supported manual evaluation/grade/local task values. Count
/// known exclusions by category without reading their content. A purported
/// included record that is ambiguous, unsupported, duplicated or exceeds the
/// payload limits blocks the whole projection rather than returning a lossy
/// subset. Local sync/change metadata is not portable history; task status is
/// preserved, but its local status/sync timestamps are not restore authority.
final class LocalAcademicBackupProjection {
  LocalAcademicBackupProjection._({
    required this.payload,
    required this.suppliedRows,
    required Map<AcademicSource, int> excludedImportedRows,
    required this.excludedDerivedTasks,
    required Map<AcademicRecordKind, int> excludedOtherManualRows,
  }) : excludedImportedRows = Map.unmodifiable(excludedImportedRows),
       excludedOtherManualRows = Map.unmodifiable(excludedOtherManualRows);

  static const maxSuppliedRows = 10000;

  final LocalAcademicBackupPayload payload;
  final int suppliedRows;
  final Map<AcademicSource, int> excludedImportedRows;
  final int excludedDerivedTasks;
  final Map<AcademicRecordKind, int> excludedOtherManualRows;

  int get includedRecords =>
      payload.manualEvaluations.length +
      payload.manualGrades.length +
      payload.localTasks.length;

  int get excludedRecords =>
      excludedImportedRows.values.fold(0, (a, b) => a + b) +
      excludedDerivedTasks +
      excludedOtherManualRows.values.fold(0, (a, b) => a + b);

  factory LocalAcademicBackupProjection.fromSuppliedRows(
    Iterable<AcademicRecord> rows,
  ) {
    final portable = _PortableRows();
    final imported = <AcademicSource, int>{};
    final otherManual = <AcademicRecordKind, int>{};
    var derivedTasks = 0;
    var count = 0;
    for (final row in rows) {
      if (++count > maxSuppliedRows) {
        throw const FormatException('Too many supplied academic rows.');
      }
      if (row.source != AcademicSource.manual) {
        imported.update(row.source, (value) => value + 1, ifAbsent: () => 1);
        continue;
      }
      switch (row.kind) {
        case AcademicRecordKind.evaluation:
        case AcademicRecordKind.grade:
          portable.add(row);
        case AcademicRecordKind.lectureTask:
          if (_isLocalTask(row)) {
            portable.add(row);
          } else {
            derivedTasks++;
          }
        default:
          otherManual.update(row.kind, (value) => value + 1, ifAbsent: () => 1);
      }
    }
    return _finish(
      portable,
      suppliedRows: count,
      excludedImportedRows: imported,
      excludedOtherManualRows: otherManual,
      excludedDerivedTasks: derivedTasks,
    );
  }

  /// Project only candidate records after the caller has classified excluded
  /// records without materializing their payloads. Counters are not proof of
  /// ownership, source verification or a consistent database snapshot. Never
  /// invent placeholder AcademicRecords for exclusions.
  factory LocalAcademicBackupProjection.fromClassifiedRows({
    required Iterable<AcademicRecord> eligibleRows,
    required int suppliedRows,
    required Map<AcademicSource, int> excludedImportedRows,
    required int excludedDerivedTasks,
    required Map<AcademicRecordKind, int> excludedOtherManualRows,
  }) {
    if (suppliedRows < 0 ||
        suppliedRows > maxSuppliedRows ||
        excludedDerivedTasks < 0 ||
        excludedDerivedTasks > suppliedRows) {
      throw const FormatException('Invalid classified academic row counts.');
    }
    final imported = Map<AcademicSource, int>.of(excludedImportedRows);
    final otherManual = Map<AcademicRecordKind, int>.of(
      excludedOtherManualRows,
    );
    var excluded = excludedDerivedTasks;
    for (final entry in imported.entries) {
      if (entry.key == AcademicSource.manual ||
          entry.value <= 0 ||
          entry.value > suppliedRows) {
        throw const FormatException('Invalid imported academic row counts.');
      }
      excluded += entry.value;
    }
    for (final entry in otherManual.entries) {
      if (_isPortableKind(entry.key) ||
          entry.value <= 0 ||
          entry.value > suppliedRows) {
        throw const FormatException('Invalid excluded manual row counts.');
      }
      excluded += entry.value;
    }
    if (excluded > suppliedRows) {
      throw const FormatException(
        'Inconsistent classified academic row counts.',
      );
    }
    final portable = _PortableRows();
    for (final row in eligibleRows) {
      if (portable.count >= suppliedRows - excluded) {
        throw const FormatException(
          'Inconsistent classified academic row counts.',
        );
      }
      portable.add(row);
    }
    if (portable.count + excluded != suppliedRows) {
      throw const FormatException(
        'Inconsistent classified academic row counts.',
      );
    }
    return _finish(
      portable,
      suppliedRows: suppliedRows,
      excludedImportedRows: imported,
      excludedOtherManualRows: otherManual,
      excludedDerivedTasks: excludedDerivedTasks,
    );
  }

  static LocalAcademicBackupProjection _finish(
    _PortableRows portable, {
    required int suppliedRows,
    required Map<AcademicSource, int> excludedImportedRows,
    required Map<AcademicRecordKind, int> excludedOtherManualRows,
    required int excludedDerivedTasks,
  }) {
    final payload = LocalAcademicBackupPayload.fromJson({
      'format': LocalAcademicBackupPayload.format,
      'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
      'manualEvaluations': portable.evaluations,
      'manualGrades': portable.grades,
      'localTasks': portable.tasks,
    });
    return LocalAcademicBackupProjection._(
      payload: payload,
      suppliedRows: suppliedRows,
      excludedImportedRows: excludedImportedRows,
      excludedDerivedTasks: excludedDerivedTasks,
      excludedOtherManualRows: excludedOtherManualRows,
    );
  }
}

bool _isPortableKind(AcademicRecordKind kind) =>
    kind == AcademicRecordKind.evaluation ||
    kind == AcademicRecordKind.grade ||
    kind == AcademicRecordKind.lectureTask;

final class _PortableRows {
  final evaluations = <Map<String, Object?>>[];
  final grades = <Map<String, Object?>>[];
  final tasks = <Map<String, Object?>>[];

  int get count => evaluations.length + grades.length + tasks.length;

  void add(AcademicRecord row) {
    if (row.source != AcademicSource.manual || !_isPortableKind(row.kind)) {
      throw const FormatException('Invalid classified local academic row.');
    }
    _admitRecord(count);
    switch (row.kind) {
      case AcademicRecordKind.evaluation:
        evaluations.add(_manualEvaluation(row));
      case AcademicRecordKind.grade:
        grades.add(_manualGrade(row));
      case AcademicRecordKind.lectureTask:
        if (!_isLocalTask(row)) {
          throw const FormatException('Derived task is not a local record.');
        }
        tasks.add(_localTask(row));
      default:
        throw const FormatException('Invalid classified local academic row.');
    }
  }
}

void _admitRecord(int currentCount) {
  if (currentCount >= LocalAcademicBackupPayload.maxRecords) {
    throw const FormatException('Too many local academic records.');
  }
}

Map<String, Object?> _manualEvaluation(AcademicRecord row) {
  final groups = ManualAcademicSnapshotCodec.ownedFieldCandidates(row);
  final subject = groups['subject']!;
  final label = groups['label']!;
  final schedule = groups['schedule']!;
  return {
    'id': row.externalId,
    'subjectName': subject['subjectName'],
    'subjectIdHint': subject['subjectId'],
    'title': label['title'],
    'type': label['type'],
    'startUtc': schedule['start'],
    'endUtc': schedule['end'],
    'location': schedule['location'],
    'reminderMinutes': groups['reminder']!['minutes'],
  };
}

Map<String, Object?> _manualGrade(AcademicRecord row) {
  final groups = ManualAcademicSnapshotCodec.ownedFieldCandidates(row);
  final subject = groups['subject']!;
  final label = groups['label']!;
  final mark = groups['mark']!;
  return {
    'id': row.externalId,
    'subjectName': subject['subjectName'],
    'subjectIdHint': subject['subjectId'],
    'name': label['name'],
    'assessmentLabel': label['assessmentLabel'],
    'academicYear': label['academicYear'],
    'value': mark['value'],
    'weight': mark['weight'],
    'minimum': mark['minimum'],
  };
}

/// A task that cannot be classified coherently is not a known exclusion.
/// Refuse the projection instead of guessing that it is local or derived.
bool _isLocalTask(AcademicRecord row) {
  final p = row.payload;
  final payloadId = p['id'];
  if (row.key !=
          AcademicRecord.keyFor(
            AcademicSource.manual,
            AcademicRecordKind.lectureTask,
            row.externalId,
          ) ||
      row.externalId.isEmpty ||
      row.externalId != row.externalId.trim() ||
      payloadId != row.externalId ||
      p['title'] != row.title ||
      p['subjectId'] != row.subjectId) {
    throw const FormatException('Ambiguous manual task identity.');
  }
  // Reserved local identity is case-insensitive for classification, but the
  // final typed payload requires the actual canonical lower-case UUIDv4.
  if (row.externalId.toLowerCase().startsWith('local-task-')) return true;
  final lectureId = p['sourceLectureId'];
  if (lectureId is String &&
      lectureId.isNotEmpty &&
      lectureId == lectureId.trim()) {
    return false;
  }
  throw const FormatException('Ambiguous manual task scope.');
}

Map<String, Object?> _localTask(AcademicRecord row) {
  final p = row.payload;
  const required = {
    'id',
    'title',
    'subjectId',
    'subjectName',
    'description',
    'dueAt',
    'sourceLectureId',
    'sourceLectureTitle',
    'confidence',
    'supportingSegment',
    'timestampSeconds',
    'status',
    'userEdited',
  };
  if (!required.every(p.containsKey) ||
      p.keys.any(
        (key) => !required.contains(key) && key != 'statusUpdatedAt',
      ) ||
      row.subjectId != null ||
      p['subjectId'] != null ||
      row.endsAt != null ||
      p['sourceLectureId'] != '' ||
      p['sourceLectureTitle'] != '' ||
      p['confidence'] != 'certain' ||
      p['supportingSegment'] != '' ||
      p['timestampSeconds'] != null ||
      p['userEdited'] != true) {
    throw const FormatException('Unsupported local task fields or evidence.');
  }
  // This is local UI bookkeeping, not a portable conflict timestamp. Validate
  // an existing marker but do not transfer it as write/merge authority.
  if (p.containsKey('statusUpdatedAt')) {
    final raw = p['statusUpdatedAt'];
    final updatedAt = raw is String && raw.length <= 30
        ? DateTime.tryParse(raw)
        : null;
    if (updatedAt == null ||
        !updatedAt.isUtc ||
        updatedAt.toIso8601String() != raw) {
      throw const FormatException('Invalid local task status timestamp.');
    }
  }
  final due = _verifiedTaskDue(p['dueAt'], row.startsAt);
  return {
    'id': row.externalId,
    'title': p['title'],
    'subjectName': p['subjectName'],
    'description': p['description'],
    'dueAtUtc': due?.toUtc().toIso8601String(),
    'status': p['status'],
  };
}

DateTime? _verifiedTaskDue(Object? raw, DateTime? stored) {
  if (raw == null && stored == null) return null;
  final parsed = raw is String && raw.length <= 30
      ? DateTime.tryParse(raw)
      : null;
  if (parsed == null ||
      stored == null ||
      parsed.toIso8601String() != raw ||
      !parsed.isAtSameMomentAs(stored)) {
    throw const FormatException('Local task deadline needs review.');
  }
  return parsed;
}
