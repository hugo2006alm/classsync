import 'dart:convert';

import 'academic_user_intent.dart';

/// Only user-authored evaluations/grades and explicitly typed user intents.
/// Imported caches, lecture evidence, device preferences and credentials have
/// no representation here.
enum AcademicSnapshotKind { manualEvaluation, manualGrade, userIntent }

/// An account-bound, causal multi-value register snapshot. This domain model
/// performs no I/O. The future persistent adapter must commit writer identity,
/// counter, record mutation and materialized UI state atomically.
class AcademicSnapshot {
  // Preserve v1 bytes and fingerprints until an overlay is actually present.
  // v2 explicitly introduces typed user intents; a v1-only peer refuses v2.
  static const schemaVersion = 1;
  static const overlaySchemaVersion = 2;
  static bool supportsSchema(Object? value) =>
      value is int && (value == schemaVersion || value == overlaySchemaVersion);
  int get wireSchemaVersion =>
      _records.values.any((r) => r.kind == AcademicSnapshotKind.userIntent)
      ? overlaySchemaVersion
      : schemaVersion;
  static const scope = 'academic';
  static const maxPlaintextBytes = 512 * 1024;
  static const maxRecords = 1000;
  static const maxWriters = 32;
  static const maxVariants = 32;
  static const _maxCounter =
      9007199254740991; // Portable JSON integer precision.

  AcademicSnapshot._(this.accountId, this._clock, this._records);

  factory AcademicSnapshot.empty(String accountId) =>
      AcademicSnapshot._(_id(accountId), const {}, const {});

  final String accountId;
  final Map<String, int> _clock;
  final Map<String, AcademicSnapshotRecord> _records;

  Map<String, int> get clock => Map.unmodifiable(_clock);

  List<AcademicSnapshotRecord> get records => List.unmodifiable(
    _records.values.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );

  AcademicSnapshotRecord? record(AcademicSnapshotKind kind, String id) =>
      _records['${kind.name}:$id'];

  AcademicSnapshot editUserIntent(AcademicUserIntent intent, String writer) =>
      edit(
        kind: AcademicSnapshotKind.userIntent,
        id: intent.recordId,
        writer: writer,
        changes: {'intent': intent.toJson()},
      );

  AcademicSnapshot resolveUserIntent(
    AcademicUserIntent selected,
    String writer,
  ) => edit(
    kind: AcademicSnapshotKind.userIntent,
    id: selected.recordId,
    writer: writer,
    changes: {'intent': selected.toJson()},
    resolveConflict: true,
  );

  /// A mutation with an empty [changes] is invalid. New records must specify
  /// every group; nullable fields are present as explicit nulls. Existing
  /// records may change independent semantic groups. Changing a conflicted
  /// group requires an explicit user resolution, never passive application.
  AcademicSnapshot edit({
    required AcademicSnapshotKind kind,
    required String id,
    required String writer,
    required Map<String, Map<String, Object?>> changes,
    bool resolveConflict = false,
  }) {
    final key = '${kind.name}:${_id(id)}';
    final old = _records[key];
    if (old?.isDeleted == true) {
      throw const FormatException('Deleted records require a new identity.');
    }
    final expected = _groupsOf(kind);
    if (changes.isEmpty ||
        changes.keys.any((group) => !expected.contains(group)) ||
        (old == null && changes.length != expected.length)) {
      throw const FormatException('Academic change groups are incomplete.');
    }
    if (kind == AcademicSnapshotKind.userIntent) {
      final intent = AcademicUserIntent.fromJson(changes['intent']!);
      if (intent.recordId != id ||
          (resolveConflict &&
              (old == null ||
                  old.conflictingGroups.isEmpty ||
                  !old
                      .valuesFor('intent')
                      .any(
                        (value) =>
                            _canonical(value) == _canonical(intent.toJson()),
                      )))) {
        throw const FormatException(
          'Invalid academic user intent resolution or identity.',
        );
      }
    }
    final nextClock = _advance(_clock, writer);
    final nextGroups = <String, List<_Variant>>{...?old?._groups};
    for (final entry in changes.entries) {
      if (!resolveConflict && (old?.valuesFor(entry.key).length ?? 0) > 1) {
        throw const FormatException(
          'Resolve the academic conflict explicitly.',
        );
      }
      nextGroups[entry.key] = [
        _Variant(nextClock, _validateGroup(kind, entry.key, entry.value)),
      ];
    }
    return _withRecord(
      nextClock,
      AcademicSnapshotRecord._(kind, id, null, nextGroups),
    );
  }

  /// A tombstone never expires or revives an identity. Known old values are
  /// removed from the snapshot; independent concurrent edits are retained for
  /// review, not shown as a live record. Explicit restore is a new identity.
  AcademicSnapshot remove({
    required AcademicSnapshotKind kind,
    required String id,
    required String writer,
  }) {
    if (kind == AcademicSnapshotKind.userIntent) {
      // Reset is a causal inherit value, not permanent deletion of a singleton.
      throw const FormatException('Reset an academic intent using inherit.');
    }
    final old = record(kind, id);
    if (old == null) {
      throw const FormatException('Cannot delete an unknown academic record.');
    }
    if (old.isDeleted && old._groups.isEmpty) return this;
    final nextClock = _advance(_clock, writer);
    return _withRecord(
      nextClock,
      AcademicSnapshotRecord._(kind, old.id, nextClock, const {}),
    );
  }

  AcademicSnapshot _withRecord(
    Map<String, int> nextClock,
    AcademicSnapshotRecord next,
  ) => AcademicSnapshot._(accountId, nextClock, {
    ..._records,
    next.key: next,
  })._checked();

  /// Merge is independent of input order or device wall clocks. Different
  /// groups commute; same-group concurrent values survive for resolution.
  /// Missing rows are never interpreted as deletion.
  AcademicSnapshot merge(AcademicSnapshot other) {
    if (other.accountId != accountId) {
      throw const FormatException(
        'Academic snapshot belongs to another account.',
      );
    }
    final combined = <String, AcademicSnapshotRecord>{..._records};
    for (final incoming in other._records.values) {
      final old = combined[incoming.key];
      combined[incoming.key] = old == null ? incoming : old._merge(incoming);
    }
    return AcademicSnapshot._(
      accountId,
      _join(_clock, other._clock),
      combined,
    )._checked();
  }

  AcademicSnapshot _checked() {
    encode();
    return this;
  }

  /// Strict, deterministic canonical JSON. Reject overflow instead of silently
  /// replacing the prior snapshot with a truncated collection.
  String encode() {
    if (_records.length > maxRecords || _clock.length > maxWriters) {
      throw const FormatException('Academic snapshot exceeds its bounds.');
    }
    final encoded = _canonical({
      'schemaVersion': wireSchemaVersion,
      'scope': scope,
      'accountId': accountId,
      'clock': _clock,
      'records': records.map((record) => record._toJson()).toList(),
    });
    if (utf8.encode(encoded).length > maxPlaintextBytes) {
      throw const FormatException('Academic snapshot exceeds its byte limit.');
    }
    return encoded;
  }

  factory AcademicSnapshot.decode(
    String encoded, {
    required String expectedAccountId,
  }) {
    if (utf8.encode(encoded).length > maxPlaintextBytes) {
      throw const FormatException('Academic snapshot exceeds its byte limit.');
    }
    final value = _object(jsonDecode(encoded));
    _exact(value, {'schemaVersion', 'scope', 'accountId', 'clock', 'records'});
    if (!supportsSchema(value['schemaVersion']) ||
        value['scope'] != scope ||
        value['accountId'] != _id(expectedAccountId)) {
      throw const FormatException('Unsupported academic snapshot or account.');
    }
    final clock = _parseClock(value['clock']);
    final rawRecords = value['records'];
    if (rawRecords is! List || rawRecords.length > maxRecords) {
      throw const FormatException('Invalid academic snapshot records.');
    }
    final records = <String, AcademicSnapshotRecord>{};
    for (final value in rawRecords) {
      final record = AcademicSnapshotRecord._decode(value, clock);
      if (records.containsKey(record.key)) {
        throw const FormatException('Duplicate academic record identity.');
      }
      records[record.key] = record;
    }
    // Every known counter must survive in a maximal version or a tombstone:
    // each edit includes the previous clock, and domination only prunes
    // versions covered by retained metadata. Reject unsupported top-level
    // counters rather than treating unseen mutations as already observed.
    var supportedClock = <String, int>{};
    for (final record in records.values) {
      final deletion = record._deleted;
      if (deletion != null) supportedClock = _join(supportedClock, deletion);
      for (final variants in record._groups.values) {
        for (final variant in variants) {
          supportedClock = _join(supportedClock, variant.clock);
        }
      }
    }
    if (_canonical(supportedClock) != _canonical(clock)) {
      throw const FormatException(
        'Academic clock contains unsupported counters.',
      );
    }
    final snapshot = AcademicSnapshot._(expectedAccountId, clock, records);
    // Our wire protocol is canonical JSON, not arbitrary human-authored JSON.
    // Re-encoding rejects duplicate object keys (which jsonDecode would
    // otherwise silently collapse), ambiguous order and redundant versions.
    if (snapshot.encode() != encoded) {
      throw const FormatException('Academic snapshot is not canonical.');
    }
    return snapshot;
  }

  static Map<String, int> _advance(Map<String, int> clock, String writer) {
    final next = <String, int>{...clock};
    final key = _id(writer);
    final counter = (clock[key] ?? 0) + 1;
    if (counter > _maxCounter) {
      throw const FormatException('Academic writer sequence exhausted.');
    }
    next[key] = counter;
    return _parseClock(next);
  }

  static Map<String, int> _parseClock(Object? value, {bool nonempty = false}) {
    final raw = _object(value);
    if (raw.length > maxWriters || (nonempty && raw.isEmpty)) {
      throw const FormatException('Invalid academic causal clock.');
    }
    final clock = <String, int>{};
    for (final entry in raw.entries) {
      final counter = entry.value;
      if (counter is! int || counter < 1 || counter > _maxCounter) {
        throw const FormatException('Invalid academic writer sequence.');
      }
      clock[_id(entry.key)] = counter;
    }
    return Map.unmodifiable(clock);
  }

  static Map<String, int> _join(Map<String, int> a, Map<String, int> b) =>
      _parseClock({
        ...a,
        for (final entry in b.entries)
          if (entry.value > (a[entry.key] ?? 0)) entry.key: entry.value,
      });

  static bool _covers(Map<String, int> a, Map<String, int> b) =>
      b.entries.every((entry) => (a[entry.key] ?? 0) >= entry.value);
}

class AcademicSnapshotRecord {
  AcademicSnapshotRecord._(this.kind, this.id, this._deleted, this._groups);

  final AcademicSnapshotKind kind;
  final String id;
  final Map<String, int>? _deleted;
  final Map<String, List<_Variant>> _groups;
  String get key => '${kind.name}:$id';
  bool get isDeleted => _deleted != null;

  /// Values are read-only and sorted canonically. On a deleted record these
  /// are only the edits concurrent with deletion, for explicit review.
  List<Map<String, Object?>> valuesFor(String group) {
    if (!_groupsForKind.contains(group)) {
      throw const FormatException('Unknown academic change group.');
    }
    final distinct = <String, Map<String, Object?>>{
      for (final variant in _groups[group] ?? const <_Variant>[])
        _canonical(variant.value): variant.value,
    };
    final keys = distinct.keys.toList()..sort();
    return List.unmodifiable(keys.map((key) => distinct[key]!));
  }

  Set<String> get conflictingGroups => Set.unmodifiable({
    for (final group in _groups.keys)
      if (isDeleted || valuesFor(group).length > 1) group,
  });

  /// Do not project conflicted or deleted values into grades or reminders.
  Map<String, Object?>? resolvedValue(String group) {
    final values = valuesFor(group);
    return !isDeleted && values.length == 1 ? values.single : null;
  }

  /// Whole-record projection is intentionally unavailable while any semantic
  /// group is conflicted. A persistence adapter must not materialize a partially
  /// resolved grade or schedule by substituting default values.
  Map<String, Map<String, Object?>>? get resolvedGroups {
    if (isDeleted || conflictingGroups.isNotEmpty) return null;
    return Map.unmodifiable({
      for (final group in _groupsForKind) group: resolvedValue(group)!,
    });
  }

  Set<String> get _groupsForKind => _groupsOf(kind);

  Map<String, Object?> _toJson() => {
    'kind': kind.name,
    'id': id,
    'deleted': _deleted,
    'groups': {
      for (final entry in _groups.entries)
        entry.key: entry.value.map((variant) => variant.toJson()).toList(),
    },
  };

  factory AcademicSnapshotRecord._decode(
    Object? value,
    Map<String, int> clock,
  ) {
    final raw = _object(value);
    _exact(raw, {'kind', 'id', 'deleted', 'groups'});
    final kind = switch (raw['kind']) {
      'manualEvaluation' => AcademicSnapshotKind.manualEvaluation,
      'manualGrade' => AcademicSnapshotKind.manualGrade,
      'userIntent' => AcademicSnapshotKind.userIntent,
      _ => throw const FormatException('Unsupported academic record kind.'),
    };
    final id = _id(raw['id']);
    final deleted = raw['deleted'] == null
        ? null
        : AcademicSnapshot._parseClock(raw['deleted'], nonempty: true);
    if (deleted != null && kind == AcademicSnapshotKind.userIntent) {
      throw const FormatException('Academic intent cannot be tombstoned.');
    }
    if (deleted != null && !AcademicSnapshot._covers(clock, deleted)) {
      throw const FormatException('Invalid academic tombstone clock.');
    }
    final groups = _object(raw['groups']);
    final expected = _groupsOf(kind);
    if (groups.keys.any((group) => !expected.contains(group)) ||
        (deleted == null && groups.length != expected.length)) {
      throw const FormatException('Invalid academic record groups.');
    }
    final result = <String, List<_Variant>>{};
    for (final entry in groups.entries) {
      final values = entry.value;
      if (values is! List ||
          values.isEmpty ||
          values.length > AcademicSnapshot.maxVariants) {
        throw const FormatException('Invalid academic conflict variants.');
      }
      final variants = <_Variant>[];
      for (final value in values) {
        final raw = _object(value);
        _exact(raw, {'clock', 'value'});
        final version = AcademicSnapshot._parseClock(
          raw['clock'],
          nonempty: true,
        );
        if (!AcademicSnapshot._covers(clock, version)) {
          throw const FormatException('Invalid academic variant clock.');
        }
        final normalized = _validateGroup(
          kind,
          entry.key,
          _object(raw['value']),
        );
        if (kind == AcademicSnapshotKind.userIntent &&
            AcademicUserIntent.fromJson(normalized).recordId != id) {
          throw const FormatException('Invalid academic user intent identity.');
        }
        variants.add(_Variant(version, normalized));
      }
      final maximal = _maximal(variants, deleted);
      if (maximal.isNotEmpty) result[entry.key] = maximal;
    }
    return AcademicSnapshotRecord._(kind, id, deleted, result);
  }

  AcademicSnapshotRecord _merge(AcademicSnapshotRecord other) {
    final deleted = switch ((_deleted, other._deleted)) {
      (final Map<String, int> a, final Map<String, int> b) =>
        AcademicSnapshot._join(a, b),
      (final Map<String, int> a, null) => a,
      (null, final Map<String, int> b) => b,
      (null, null) => null,
    };
    final groups = <String, List<_Variant>>{};
    for (final group in {..._groups.keys, ...other._groups.keys}) {
      final maximal = _maximal([
        ...?_groups[group],
        ...?other._groups[group],
      ], deleted);
      if (maximal.isNotEmpty) groups[group] = maximal;
    }
    return AcademicSnapshotRecord._(kind, id, deleted, groups);
  }

  static List<_Variant> _maximal(
    List<_Variant> candidates,
    Map<String, int>? deleted,
  ) {
    final unique = <String, _Variant>{};
    for (final candidate in candidates) {
      final key = _canonical(candidate.clock);
      final previous = unique[key];
      if (previous != null &&
          _canonical(previous.value) != _canonical(candidate.value)) {
        // A restored or faulty writer reused a causal identity. Refuse silent
        // choice; keep previous persisted good state outside this pure merge.
        throw const FormatException('Academic writer sequence was reused.');
      }
      unique[key] = candidate;
    }
    final maximal = unique.entries.where((entry) {
      final candidate = entry.value;
      if (deleted != null &&
          AcademicSnapshot._covers(deleted, candidate.clock)) {
        return false;
      }
      return !unique.entries.any(
        (other) =>
            other.key != entry.key &&
            AcademicSnapshot._covers(other.value.clock, candidate.clock),
      );
    }).toList()..sort((a, b) => a.key.compareTo(b.key));
    if (maximal.length > AcademicSnapshot.maxVariants) {
      throw const FormatException('Too many concurrent academic changes.');
    }
    return List.unmodifiable(maximal.map((entry) => entry.value));
  }
}

class _Variant {
  const _Variant(this.clock, this.value);
  final Map<String, int> clock;
  final Map<String, Object?> value;
  Map<String, Object?> toJson() => {'clock': clock, 'value': value};
}

Set<String> _groupsOf(AcademicSnapshotKind kind) => switch (kind) {
  AcademicSnapshotKind.manualEvaluation => const {
    'subject',
    'label',
    'schedule',
    'reminder',
  },
  AcademicSnapshotKind.manualGrade => const {'subject', 'label', 'mark'},
  AcademicSnapshotKind.userIntent => const {'intent'},
};

Map<String, Object?> _validateGroup(
  AcademicSnapshotKind kind,
  String group,
  Map<String, Object?> value,
) {
  Map<String, Object?> normalized;
  if (kind == AcademicSnapshotKind.userIntent && group == 'intent') {
    normalized = AcademicUserIntent.fromJson(value).toJson();
  } else if (group == 'subject') {
    _exact(value, {'subjectId', 'subjectName'});
    normalized = {
      'subjectId': _text(value['subjectId'], 500, nullable: true),
      'subjectName': _text(value['subjectName'], 500),
    };
  } else if (kind == AcademicSnapshotKind.manualEvaluation &&
      group == 'label') {
    _exact(value, {'title', 'type'});
    normalized = {
      'title': _text(value['title'], 300),
      'type': _text(value['type'], 100),
    };
  } else if (kind == AcademicSnapshotKind.manualEvaluation &&
      group == 'schedule') {
    _exact(value, {'start', 'end', 'location'});
    final start = _date(value['start'])!;
    final end = _date(value['end'], nullable: true);
    if (end != null && end.isBefore(start)) {
      throw const FormatException('Academic evaluation end precedes start.');
    }
    normalized = {
      'start': start.toIso8601String(),
      'end': end?.toIso8601String(),
      'location': _text(value['location'], 300, nullable: true),
    };
  } else if (kind == AcademicSnapshotKind.manualEvaluation &&
      group == 'reminder') {
    _exact(value, {'minutes'});
    final minutes = value['minutes'];
    if (minutes != null &&
        (minutes is! int || minutes < 0 || minutes > 60 * 24 * 365)) {
      throw const FormatException('Invalid academic reminder time.');
    }
    normalized = {'minutes': minutes};
  } else if (kind == AcademicSnapshotKind.manualGrade && group == 'label') {
    _exact(value, {'name', 'assessmentLabel', 'academicYear'});
    normalized = {
      'name': _text(value['name'], 300),
      'assessmentLabel': _text(value['assessmentLabel'], 300, nullable: true),
      'academicYear': _text(value['academicYear'], 32, nullable: true),
    };
  } else if (kind == AcademicSnapshotKind.manualGrade && group == 'mark') {
    _exact(value, {'value', 'weight', 'minimum'});
    normalized = {
      'value': _number(value['value'], 0, 20),
      'weight': _number(value['weight'], 0, 1),
      'minimum': _number(value['minimum'], 0, 20),
    };
  } else {
    throw const FormatException('Unknown academic change group.');
  }
  return Map.unmodifiable(normalized);
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Invalid academic object.');
  }
  return value;
}

void _exact(Map<String, Object?> value, Set<String> keys) {
  if (value.length != keys.length ||
      value.keys.any((key) => !keys.contains(key))) {
    throw const FormatException('Unexpected or missing academic fields.');
  }
}

String _id(Object? value) {
  if (value is! String ||
      RegExp(r'[A-Za-z0-9][A-Za-z0-9_-]{0,127}').matchAsPrefix(value)?.end !=
          value.length) {
    throw const FormatException('Invalid academic identity.');
  }
  return value;
}

String? _text(Object? value, int maxLength, {bool nullable = false}) {
  if (value == null && nullable) return null;
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > maxLength ||
      value.contains('\u0000')) {
    throw const FormatException('Invalid academic text.');
  }
  return value;
}

DateTime? _date(Object? value, {bool nullable = false}) {
  if (value == null && nullable) return null;
  final date = value is String && value.length <= 30
      ? DateTime.tryParse(value)
      : null;
  if (date == null || !date.isUtc || date.toIso8601String() != value) {
    throw const FormatException('Invalid academic UTC timestamp.');
  }
  return date;
}

double? _number(Object? value, double min, double max) {
  if (value == null) return null;
  if (value is! num || !value.isFinite || value < min || value > max) {
    throw const FormatException('Invalid manual academic grade.');
  }
  return value.toDouble();
}

String _canonical(Object? value) => jsonEncode(_sortJson(value));
Object? _sortJson(Object? value) => switch (value) {
  Map<String, Object?> map => {
    for (final key in (map.keys.toList()..sort())) key: _sortJson(map[key]),
  },
  List list => list.map(_sortJson).toList(),
  _ => value,
};
