import 'dart:convert';

import 'manual_grade_validation.dart';

/// The in-memory, user-owned data contract of a *future* local academic backup.
/// This is deliberately separate from the account snapshot wire: no owner,
/// writer, clock, credentials, imported source evidence, or relay state.
///
/// This is not a file format or an export/restore operation. The future
/// authenticated envelope must enforce raw input/decoding bounds and reject
/// duplicate JSON keys before passing a parsed object here. User-entered text
/// can itself be private; never write or log this payload as plaintext. A
/// future exporter must verify local ownership and refuse any unsupported row
/// rather than silently omit it. A future restore preview must resolve subject
/// hints explicitly and must not activate providers, account sync or reminders.
final class LocalAcademicBackupPayload {
  LocalAcademicBackupPayload._({
    required this.manualEvaluations,
    required this.manualGrades,
    required this.localTasks,
  });

  static const format = 'classsync-local-academic-payload';
  static const schemaVersion = 1;
  static const maxRecords = 1000;
  static const maxCanonicalBytes = 512 * 1024;

  /// The reserved local task namespace is valid only for the existing exact
  /// canonical UUIDv4 spelling. A raw reader can refuse a malformed reserved
  /// identity before loading its potentially unrelated payload.
  static bool isCanonicalLocalTaskIdentity(String value) =>
      _localTaskId.matchAsPrefix(value)?.end == value.length;

  final List<LocalBackupEvaluation> manualEvaluations;
  final List<LocalBackupGrade> manualGrades;
  final List<LocalBackupTask> localTasks;

  factory LocalAcademicBackupPayload.fromJson(Object? value) {
    final object = _exactObject(value, {
      'format',
      'schemaVersion',
      'manualEvaluations',
      'manualGrades',
      'localTasks',
    });
    if (object['format'] != format ||
        object['schemaVersion'] is! int ||
        object['schemaVersion'] != schemaVersion) {
      throw const FormatException('Unsupported local academic payload.');
    }
    final evaluations = _list(object['manualEvaluations']);
    final grades = _list(object['manualGrades']);
    final tasks = _list(object['localTasks']);
    if (evaluations.length + grades.length + tasks.length > maxRecords) {
      throw const FormatException('Too many local academic records.');
    }
    final result = LocalAcademicBackupPayload._(
      manualEvaluations: _records(evaluations, LocalBackupEvaluation._parse),
      manualGrades: _records(grades, LocalBackupGrade._parse),
      localTasks: _records(tasks, LocalBackupTask._parse),
    );
    result._checkCanonicalSize();
    return result;
  }

  /// Canonical field order and stable ordering within each record kind.
  /// Return fresh containers so the validated value cannot be altered by the
  /// caller mutating the returned object. Not a plaintext export API.
  Map<String, Object?> toJson() => {
    'format': format,
    'schemaVersion': schemaVersion,
    'manualEvaluations': [for (final item in manualEvaluations) item.toJson()],
    'manualGrades': [for (final item in manualGrades) item.toJson()],
    'localTasks': [for (final item in localTasks) item.toJson()],
  };

  void _checkCanonicalSize() {
    // Account for the exact compact JSON envelope and per-record bytes, with
    // commas, without concatenating a potentially oversized payload first.
    var size = utf8
        .encode(
          jsonEncode({
            'format': format,
            'schemaVersion': schemaVersion,
            'manualEvaluations': [],
            'manualGrades': [],
            'localTasks': [],
          }),
        )
        .length;
    for (final records in <List<_LocalBackupIdentity>>[
      manualEvaluations,
      manualGrades,
      localTasks,
    ]) {
      for (var index = 0; index < records.length; index++) {
        size += utf8.encode(jsonEncode(records[index].toJson())).length;
        if (index > 0) size++;
        if (size > maxCanonicalBytes) {
          throw const FormatException('Local academic payload is too large.');
        }
      }
    }
  }
}

/// A manually entered evaluation, not an official exam registration or
/// source-verification receipt. The optional subject reference is a hint only.
final class LocalBackupEvaluation implements _LocalBackupIdentity {
  const LocalBackupEvaluation._({
    required this.id,
    required this.subjectName,
    required this.subjectIdHint,
    required this.title,
    required this.type,
    required this.startUtc,
    required this.endUtc,
    required this.location,
    required this.reminderMinutes,
  });

  @override
  final String id;
  final String subjectName;
  final String? subjectIdHint;
  final String title;
  final String type;
  final DateTime startUtc;
  final DateTime? endUtc;
  final String? location;
  final int? reminderMinutes;

  static LocalBackupEvaluation _parse(Object? value) {
    final object = _exactObject(value, {
      'id',
      'subjectName',
      'subjectIdHint',
      'title',
      'type',
      'startUtc',
      'endUtc',
      'location',
      'reminderMinutes',
    });
    final start = _utcDate(object['startUtc'])!;
    final end = _utcDate(object['endUtc'], nullable: true);
    if (end != null && end.isBefore(start)) {
      throw const FormatException('Local evaluation end precedes start.');
    }
    final reminder = object['reminderMinutes'];
    if (reminder != null &&
        (reminder is! int || reminder < 0 || reminder > 60 * 24 * 365)) {
      throw const FormatException('Invalid local evaluation reminder.');
    }
    return LocalBackupEvaluation._(
      id: _manualId(object['id']),
      subjectName: _text(object['subjectName'], 500)!,
      subjectIdHint: _text(object['subjectIdHint'], 500, nullable: true),
      title: _text(object['title'], 300)!,
      type: _text(object['type'], 100)!,
      startUtc: start,
      endUtc: end,
      location: _text(object['location'], 300, nullable: true),
      reminderMinutes: reminder as int?,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'subjectName': subjectName,
    'subjectIdHint': subjectIdHint,
    'title': title,
    'type': type,
    'startUtc': startUtc.toIso8601String(),
    'endUtc': endUtc?.toIso8601String(),
    'location': location,
    'reminderMinutes': reminderMinutes,
  };
}

/// A provisional user-entered grade. Never an official or inferred mark.
final class LocalBackupGrade implements _LocalBackupIdentity {
  const LocalBackupGrade._({
    required this.id,
    required this.subjectName,
    required this.subjectIdHint,
    required this.name,
    required this.assessmentLabel,
    required this.academicYear,
    required this.value,
    required this.weight,
    required this.minimum,
  });

  @override
  final String id;
  final String subjectName;
  final String? subjectIdHint;
  final String name;
  final String? assessmentLabel;
  final String? academicYear;
  final double? value;
  final double? weight;
  final double? minimum;

  static LocalBackupGrade _parse(Object? value) {
    final object = _exactObject(value, {
      'id',
      'subjectName',
      'subjectIdHint',
      'name',
      'assessmentLabel',
      'academicYear',
      'value',
      'weight',
      'minimum',
    });
    final mark = _optionalNumber(object['value']);
    final weight = _optionalNumber(object['weight']);
    final minimum = _optionalNumber(object['minimum']);
    // Preserve the actual stored manual-grade contract, including an absent or
    // zero weight. Do not apply the stricter interactive form requirement.
    if (!ManualGradeNumbers.validStored(
      value: mark,
      weight: weight,
      minimum: minimum,
    )) {
      throw const FormatException('Invalid local manual grade.');
    }
    return LocalBackupGrade._(
      id: _manualId(object['id']),
      subjectName: _text(object['subjectName'], 500)!,
      subjectIdHint: _text(object['subjectIdHint'], 500, nullable: true),
      name: _text(object['name'], 300)!,
      assessmentLabel: _text(object['assessmentLabel'], 300, nullable: true),
      academicYear: _text(object['academicYear'], 32, nullable: true),
      value: mark,
      weight: weight,
      minimum: minimum,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'subjectName': subjectName,
    'subjectIdHint': subjectIdHint,
    'name': name,
    'assessmentLabel': assessmentLabel,
    'academicYear': academicYear,
    'value': value,
    'weight': weight,
    'minimum': minimum,
  };
}

enum LocalBackupTaskStatus { pending, completed, dismissed }

/// Only an explicitly local manual task, not a Moodle task, lecture suggestion
/// or account-wide job. No lecture/source identity or evidence is represented.
final class LocalBackupTask implements _LocalBackupIdentity {
  const LocalBackupTask._({
    required this.id,
    required this.title,
    required this.subjectName,
    required this.description,
    required this.dueAtUtc,
    required this.status,
  });

  @override
  final String id;
  final String title;
  final String? subjectName;
  final String description;
  final DateTime? dueAtUtc;
  final LocalBackupTaskStatus status;

  static LocalBackupTask _parse(Object? value) {
    final object = _exactObject(value, {
      'id',
      'title',
      'subjectName',
      'description',
      'dueAtUtc',
      'status',
    });
    final id = object['id'];
    if (id is! String ||
        !LocalAcademicBackupPayload.isCanonicalLocalTaskIdentity(id)) {
      throw const FormatException('Invalid local task identity.');
    }
    final status = LocalBackupTaskStatus.values.firstWhere(
      (item) => item.name == object['status'],
      orElse: () => throw const FormatException('Invalid local task status.'),
    );
    return LocalBackupTask._(
      id: id,
      title: _text(object['title'], 300)!,
      subjectName: _text(object['subjectName'], 500, nullable: true),
      description: _text(object['description'], 4000, allowEmpty: true)!,
      dueAtUtc: _utcDate(object['dueAtUtc'], nullable: true),
      status: status,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'subjectName': subjectName,
    'description': description,
    'dueAtUtc': dueAtUtc?.toIso8601String(),
    'status': status.name,
  };
}

abstract interface class _LocalBackupIdentity {
  String get id;
  Map<String, Object?> toJson();
}

List<T> _records<T extends _LocalBackupIdentity>(
  List<Object?> rows,
  T Function(Object?) read,
) {
  final parsed = <T>[];
  final ids = <String>{};
  for (final row in rows) {
    final item = read(row);
    // Legacy record identity includes its kind. Duplicate identities within
    // a kind are ambiguous even if both copies have identical values.
    if (!ids.add(item.id)) {
      throw const FormatException('Duplicate local academic record identity.');
    }
    parsed.add(item);
  }
  parsed.sort((left, right) => left.id.compareTo(right.id));
  return List.unmodifiable(parsed);
}

final _manualIdentity = RegExp(r'[A-Za-z0-9][A-Za-z0-9_-]{0,127}');
final _localTaskId = RegExp(
  r'local-task-[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}',
);

String _manualId(Object? value) {
  if (value is! String ||
      _manualIdentity.matchAsPrefix(value)?.end != value.length) {
    throw const FormatException('Invalid manual academic record identity.');
  }
  return value;
}

Map<String, Object?> _exactObject(Object? value, Set<String> keys) {
  if (value is! Map<String, Object?> ||
      value.length != keys.length ||
      value.keys.any((key) => !keys.contains(key))) {
    throw const FormatException('Unexpected or missing local academic fields.');
  }
  return value;
}

List<Object?> _list(Object? value) {
  if (value is! List<Object?>) {
    throw const FormatException('Invalid local academic collection.');
  }
  return value;
}

String? _text(
  Object? value,
  int maxLength, {
  bool nullable = false,
  bool allowEmpty = false,
}) {
  if (value == null && nullable) return null;
  if (value is! String ||
      (!allowEmpty && value.trim().isEmpty) ||
      value.length > maxLength ||
      value.contains('\u0000') ||
      !_wellFormedUtf16(value)) {
    throw const FormatException('Invalid local academic text.');
  }
  return value;
}

bool _wellFormedUtf16(String value) {
  // Retain valid Unicode (including surrogate pairs) but reject an isolated
  // surrogate instead of letting a later encoder replace user text silently.
  for (var index = 0; index < value.length; index++) {
    final code = value.codeUnitAt(index);
    if (code >= 0xd800 && code <= 0xdbff) {
      if (++index >= value.length) return false;
      final next = value.codeUnitAt(index);
      if (next < 0xdc00 || next > 0xdfff) return false;
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      return false;
    }
  }
  return true;
}

DateTime? _utcDate(Object? value, {bool nullable = false}) {
  if (value == null && nullable) return null;
  final date = value is String && value.length <= 30
      ? DateTime.tryParse(value)
      : null;
  if (date == null || !date.isUtc || date.toIso8601String() != value) {
    throw const FormatException('Invalid local academic UTC timestamp.');
  }
  return date;
}

double? _optionalNumber(Object? value) {
  if (value == null) return null;
  if (value is! num || !value.isFinite) {
    throw const FormatException('Invalid local manual grade number.');
  }
  return value.toDouble();
}
