import 'package:collection/collection.dart';

import 'academic_hub_models.dart';
import 'academic_snapshot.dart';

/// The keys are local-only review handles. Never put them into relay errors,
/// remote diagnostics, logs or the snapshot itself.
class ManualAcademicMigrationBlocked implements Exception {
  ManualAcademicMigrationBlocked(Iterable<String> keys)
    : recordKeys = List.unmodifiable(keys.toSet().toList()..sort());

  final List<String> recordKeys;
  @override
  String toString() =>
      'Some local manual academic records need review before synchronization.';
}

class ManualAcademicProjection {
  ManualAcademicProjection({
    required Iterable<AcademicRecord> visible,
    required Iterable<String> hiddenKeys,
    required Iterable<AcademicSnapshotRecord> conflicts,
  }) : visible = List.unmodifiable(visible),
       hiddenKeys = Set.unmodifiable(hiddenKeys),
       conflicts = List.unmodifiable(conflicts);

  final List<AcademicRecord> visible;
  final Set<String> hiddenKeys;
  final List<AcademicSnapshotRecord> conflicts;
}

/// Explicit compatibility boundary between legacy manual academic rows and the
/// new protocol. Never serialize general AcademicRecord payloads to the relay.
abstract final class ManualAcademicSnapshotCodec {
  static bool owns(AcademicRecord row) =>
      row.source == AcademicSource.manual &&
      (row.kind == AcademicRecordKind.evaluation ||
          row.kind == AcademicRecordKind.grade);

  /// Structural identity/evidence allowlist for a supplied manual row. The
  /// semantic values remain candidates: callers must validate their own typed
  /// schema and bounds (account wire and local portable payload are distinct).
  /// Return isolated scalar containers, never a reference to unknown nested
  /// content. No account, DB or provider operation is performed.
  static Map<String, Map<String, Object?>> ownedFieldCandidates(
    AcademicRecord row,
  ) {
    final groups = _groupsFor(row);
    if (groups.values
        .expand((group) => group.values)
        .any((value) => value != null && value is! String && value is! num)) {
      throw const FormatException('Unsupported manual academic field value.');
    }
    return Map.unmodifiable({
      for (final entry in groups.entries)
        entry.key: Map<String, Object?>.unmodifiable(entry.value),
    });
  }

  static AcademicSnapshotKind _kind(AcademicRecordKind kind) => switch (kind) {
    AcademicRecordKind.evaluation => AcademicSnapshotKind.manualEvaluation,
    AcademicRecordKind.grade => AcademicSnapshotKind.manualGrade,
    _ => throw const FormatException('Unsupported manual academic record.'),
  };

  static AcademicRecordKind _cacheKind(AcademicSnapshotKind kind) =>
      switch (kind) {
        AcademicSnapshotKind.manualEvaluation => AcademicRecordKind.evaluation,
        AcademicSnapshotKind.manualGrade => AcademicRecordKind.grade,
        AcademicSnapshotKind.userIntent => throw const FormatException(
          'User intent is not a manual cache record.',
        ),
      };

  static String keyFor(AcademicSnapshotRecord record) => AcademicRecord.keyFor(
    AcademicSource.manual,
    _cacheKind(record.kind),
    record.id,
  );

  /// All-or-nothing migration: malformed or unsupported manual records remain
  /// local for review. In particular never return a truncated valid subset.
  /// Imported caches, lecture evidence, and later overlay kinds are not inputs.
  static AcademicSnapshot seed({
    required String accountId,
    required String writerId,
    required Iterable<AcademicRecord> localRows,
  }) {
    final rows = localRows.where(owns).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    var snapshot = AcademicSnapshot.empty(accountId);
    final seen = <String>{};
    final blocked = <String>[];
    for (final row in rows) {
      if (!seen.add(row.key)) {
        blocked.add(row.key);
        continue;
      }
      try {
        snapshot = snapshot.edit(
          kind: _kind(row.kind),
          id: row.externalId,
          writer: writerId,
          changes: _groupsFor(row),
        );
      } on FormatException {
        blocked.add(row.key);
      }
    }
    if (blocked.isNotEmpty) throw ManualAcademicMigrationBlocked(blocked);
    return snapshot;
  }

  /// Compare exactly the supported user-owned fields, including nullable grades
  /// and exact reminder choices. Retain the old cache representation whenever
  /// equivalent, so repeat projections do not alter freshness or history.
  static bool equivalent(AcademicRecord left, AcademicRecord right) {
    if (left.key != right.key ||
        left.source != right.source ||
        left.kind != right.kind ||
        left.externalId != right.externalId) {
      return false;
    }
    return const DeepCollectionEquality().equals(
      _groupsFor(left),
      _groupsFor(right),
    );
  }

  /// Conflicted records (including concurrent deletion) are withheld from
  /// ordinary academic views/calculation. The entire typed causal record stays
  /// in the checkpoint for explicit review. Activation requires a visible UI
  /// for these conflicts; do not silently substitute stale/cache values.
  static ManualAcademicProjection project(
    AcademicSnapshot snapshot, {
    required DateTime projectedAt,
  }) {
    final visible = <AcademicRecord>[];
    final hidden = <String>{};
    final conflicts = <AcademicSnapshotRecord>[];
    for (final record in snapshot.records) {
      if (record.kind == AcademicSnapshotKind.userIntent) continue;
      final groups = record.resolvedGroups;
      if (groups == null) {
        hidden.add(keyFor(record));
        if (record.conflictingGroups.isNotEmpty) conflicts.add(record);
        continue;
      }
      final subject = groups['subject']!;
      final label = groups['label']!;
      final subjectId = subject['subjectId'] as String?;
      final subjectName = subject['subjectName'] as String;
      switch (record.kind) {
        case AcademicSnapshotKind.userIntent:
          throw StateError('User intent is not a manual cache record.');
        case AcademicSnapshotKind.manualEvaluation:
          final schedule = groups['schedule']!;
          final start = DateTime.parse(schedule['start'] as String).toUtc();
          final end = schedule['end'] == null
              ? null
              : DateTime.parse(schedule['end'] as String).toUtc();
          final event = EvaluationEvent(
            externalId: record.id,
            title: label['title'] as String,
            type: label['type'] as String,
            subjectName: subjectName,
            subjectId: subjectId,
            start: start,
            end: end,
            location: schedule['location'] as String?,
            reminderMinutes: groups['reminder']!['minutes'] as int?,
            // Manual only; no official registration, edition or provider proof.
            provenance: [
              AcademicProvenance(
                source: AcademicSource.manual,
                externalId: record.id,
              ),
            ],
          );
          visible.add(
            AcademicRecord(
              key: keyFor(record),
              source: AcademicSource.manual,
              kind: AcademicRecordKind.evaluation,
              externalId: record.id,
              title: event.title,
              subjectId: subjectId,
              startsAt: start,
              endsAt: end,
              payload: event.toJson(),
              syncedAt: projectedAt.toUtc(),
            ),
          );
        case AcademicSnapshotKind.manualGrade:
          final mark = groups['mark']!;
          final grade = GradeComponent(
            externalId: record.id,
            subjectName: subjectName,
            subjectId: subjectId,
            name: label['name'] as String,
            assessmentLabel: label['assessmentLabel'] as String?,
            academicYear: label['academicYear'] as String?,
            source: GradeValueSource.manual,
            value: mark['value'] as double?,
            weight: mark['weight'] as double?,
            minimum: mark['minimum'] as double?,
          );
          visible.add(
            AcademicRecord(
              key: keyFor(record),
              source: AcademicSource.manual,
              kind: AcademicRecordKind.grade,
              externalId: record.id,
              title: '$subjectName · ${grade.name}',
              subjectId: subjectId,
              payload: grade.toJson(),
              syncedAt: projectedAt.toUtc(),
            ),
          );
      }
    }
    return ManualAcademicProjection(
      visible: visible,
      hiddenKeys: hidden,
      conflicts: conflicts,
    );
  }

  static Map<String, Map<String, Object?>> _groupsFor(AcademicRecord row) {
    if (!owns(row) ||
        row.key !=
            AcademicRecord.keyFor(
              AcademicSource.manual,
              row.kind,
              row.externalId,
            ) ||
        row.payload['externalId'] != row.externalId ||
        row.payload['subjectId'] != row.subjectId) {
      throw const FormatException('Invalid manual academic row identity.');
    }
    final p = row.payload;
    final subject = <String, Object?>{
      'subjectId': p['subjectId'],
      'subjectName': p['subjectName'],
    };
    // Legacy manual UI does not create these provider-linked fields. If they
    // contain data, keep the record locally rather than omitting or exporting it.
    if (p['subjectCode'] != null) {
      throw const FormatException('Unsupported linked manual subject data.');
    }
    switch (row.kind) {
      case AcademicRecordKind.evaluation:
        _allow(p, {
          'externalId',
          'title',
          'type',
          'portalEditionId',
          'subjectCode',
          'subjectName',
          'subjectId',
          'start',
          'end',
          'location',
          'registrationState',
          'provenance',
          'reminderMinutes',
        });
        if (p['portalEditionId'] != null ||
            (p.containsKey('registrationState') &&
                p['registrationState'] != 'unknown') ||
            p['title'] != row.title) {
          throw const FormatException(
            'Unsupported official evaluation evidence.',
          );
        }
        final provenance = p['provenance'];
        if (provenance != null) {
          if (provenance is! List || provenance.length > 1) {
            throw const FormatException(
              'Unsupported manual evaluation provenance.',
            );
          }
          for (final value in provenance) {
            if (value is! Map<String, dynamic> ||
                value['source'] != 'manual' ||
                value['externalId'] != row.externalId ||
                value['url'] != null) {
              throw const FormatException(
                'Unsupported official evaluation evidence.',
              );
            }
            _allow(value, {'source', 'externalId', 'url'});
          }
        }
        final start = _verifiedDate(p['start'], row.startsAt, required: true)!;
        final end = _verifiedDate(p['end'], row.endsAt);
        return {
          'subject': subject,
          'label': {'title': p['title'], 'type': p['type']},
          'schedule': {
            'start': start.toUtc().toIso8601String(),
            'end': end?.toUtc().toIso8601String(),
            'location': p['location'],
          },
          'reminder': {'minutes': p['reminderMinutes']},
        };
      case AcademicRecordKind.grade:
        _allow(p, {
          'externalId',
          'subjectCode',
          'subjectName',
          'subjectId',
          'name',
          'assessmentLabel',
          'value',
          'weight',
          'minimum',
          'academicYear',
          'isFinal',
          'isHistorical',
          'ects',
          'academicStatus',
          'courseContext',
          'source',
          'confirmed',
          'sourceUrl',
        });
        if (p['source'] != 'manual' ||
            (p.containsKey('confirmed') && p['confirmed'] != true) ||
            (p.containsKey('isFinal') && p['isFinal'] != false) ||
            (p.containsKey('isHistorical') && p['isHistorical'] != false) ||
            p['ects'] != null ||
            p['academicStatus'] != null ||
            p['courseContext'] != null ||
            p['sourceUrl'] != null ||
            row.startsAt != null ||
            row.endsAt != null ||
            row.title != '${p['subjectName']} · ${p['name']}') {
          throw const FormatException('Unsupported grade evidence or state.');
        }
        return {
          'subject': subject,
          'label': {
            'name': p['name'],
            'assessmentLabel': p['assessmentLabel'],
            'academicYear': p['academicYear'],
          },
          'mark': {
            'value': p['value'],
            'weight': p['weight'],
            'minimum': p['minimum'],
          },
        };
      default:
        throw const FormatException('Unsupported manual academic row.');
    }
  }

  static DateTime? _verifiedDate(
    Object? raw,
    DateTime? stored, {
    bool required = false,
  }) {
    if (raw == null && stored == null && !required) return null;
    final parsed = raw is String && raw.length <= 30
        ? DateTime.tryParse(raw)
        : null;
    if (parsed == null ||
        stored == null ||
        parsed.toIso8601String() != raw ||
        !parsed.isAtSameMomentAs(stored)) {
      throw const FormatException('Manual evaluation time needs review.');
    }
    return parsed;
  }

  static void _allow(Map<String, dynamic> payload, Set<String> allowed) {
    if (payload.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unsupported local manual academic fields.');
    }
  }
}
