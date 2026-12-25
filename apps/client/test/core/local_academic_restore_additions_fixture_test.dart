import 'dart:convert';
import 'dart:io';

import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/database/local_academic_backup_reader.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_restore_comparison.dart';
import 'package:classsync/domain/academic/local_academic_restore_decisions.dart';
import 'package:classsync/domain/academic/local_academic_restore_preparation.dart';
import 'package:classsync/domain/academic/local_academic_restore_row_materializer.dart';
import 'package:collection/collection.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

// All rows, files, evidence and operations in this test are synthetic. The
// exercise uses a newly-created disposable file, not a production profile,
// runtime restore helper, account, credential, provider or notification.
final _bookkeepingAt = DateTime.utc(2027, 1, 1);
final _priorAt = DateTime.utc(2026, 12, 1);
const _unlinked = LocalAcademicRestoreSubjectChoice.leaveUnlinked();
const _opaque = 'synthetic-opaque-excluded-evidence';
const _evaluation = LocalAcademicRestoreKind.evaluation;
const _grade = LocalAcademicRestoreKind.grade;
const _task = LocalAcademicRestoreKind.task;
const _add = LocalAcademicRestoreChoiceKind.addIncoming;
const _use = LocalAcademicRestoreChoiceKind.useIncoming;
const _retain = LocalAcademicRestoreChoiceKind.retainTarget;
const _skip = LocalAcademicRestoreChoiceKind.skipIncoming;

String _taskId(int number) =>
    'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

Map<String, Object?> _evalFields(String id) => {
  'id': id,
  'subjectName': ' Álgebra 🧮 ',
  'subjectIdHint': 'incoming-hint',
  'title': ' Avaliação sintética ',
  'type': ' Teste ',
  'startUtc': '1969-12-31T23:59:59.000Z',
  'endUtc': '1970-01-01T00:00:00.000Z',
  'location': ' Sala 𝛂 ',
  'reminderMinutes': 0,
};

Map<String, Object?> _gradeFields(String id) => {
  'id': id,
  'subjectName': ' Álgebra 🧮 ',
  'subjectIdHint': 'incoming-hint',
  'name': ' Componente · 1 ',
  'assessmentLabel': ' 1.ª frequência ',
  'academicYear': '2026/27',
  'value': -0.0,
  'weight': 0.0,
  'minimum': null,
};

Map<String, Object?> _taskFields(int number) => {
  'id': _taskId(number),
  'title': ' Tarefa sintética 📚 ',
  'subjectName': ' Métodos ',
  'description': '  Rever a matéria\n  Notas  ',
  'dueAtUtc': '1970-01-01T00:00:01.000Z',
  'status': 'pending',
};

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

LocalAcademicRestoreChoice _choice(
  LocalAcademicRestoreKind kind,
  String id,
  LocalAcademicRestoreChoiceKind choice, {
  LocalAcademicRestoreSubjectChoice? subject,
}) => LocalAcademicRestoreChoice(
  kind: kind,
  id: id,
  choice: choice,
  subject: subject,
);

String _canonical(LocalAcademicBackupPayload payload) =>
    jsonEncode(payload.toJson());

LocalAcademicRestoreBoundary _boundary(
  LocalAcademicRestoreTargetInventory inventory,
  LocalAcademicRestoreScopeMarker scope,
) => LocalAcademicRestoreBoundary(
  scope: scope,
  eligibleLocalWorkspace: true, // Synthetic fixture, NOT owner admission.
  verifiedSubjectIds: {},
  blockedIdentities: inventory.blockedIdentities,
  availableAdditionSlots: inventory.availableAdditionSlots,
);

AcademicRecord _selected(
  LocalAcademicBackupPayload incoming,
  LocalAcademicRestoreChoice choice,
) => switch (choice.kind) {
  _evaluation => LocalAcademicRestoreRowMaterializer.evaluation(
    incoming.manualEvaluations.singleWhere((item) => item.id == choice.id),
    subject: choice.subject!,
    bookkeepingAt: _bookkeepingAt,
  ),
  _grade => LocalAcademicRestoreRowMaterializer.grade(
    incoming.manualGrades.singleWhere((item) => item.id == choice.id),
    subject: choice.subject!,
    bookkeepingAt: _bookkeepingAt,
  ),
  _task => LocalAcademicRestoreRowMaterializer.task(
    incoming.localTasks.singleWhere((item) => item.id == choice.id),
    bookkeepingAt: _bookkeepingAt,
  ),
};

AcademicCacheRecordsCompanion _canonicalInsert(AcademicRecord row) =>
    AcademicCacheRecordsCompanion.insert(
      recordKey: row.key,
      source: row.source.name,
      kind: row.kind.name,
      externalId: row.externalId,
      title: row.title,
      subjectId: Value(row.subjectId),
      startsAt: Value(row.startsAt),
      endsAt: Value(row.endsAt),
      payloadJson: jsonEncode(row.payload),
      fingerprint: row.fingerprint,
      changedFieldsJson: const Value('[]'),
      lastChangedAt: const Value(null),
      syncedAt: row.syncedAt,
    );

AcademicCacheRecordsCompanion _existing(AcademicRecord row) =>
    AcademicCacheRecordsCompanion.insert(
      recordKey: row.key,
      source: row.source.name,
      kind: row.kind.name,
      externalId: row.externalId,
      title: row.title,
      subjectId: Value(row.subjectId),
      startsAt: Value(row.startsAt),
      endsAt: Value(row.endsAt),
      // Preserve exact existing formatting, author bookkeeping and opaque
      // fingerprint rather than treating a portable projection as the raw row.
      payloadJson: const JsonEncoder.withIndent('  ').convert(row.payload),
      fingerprint: 'synthetic-prior-fingerprint',
      changedFieldsJson: const Value('["subjectName","title"]'),
      lastChangedAt: Value(_priorAt),
      syncedAt: _priorAt,
    );

AcademicCacheRecordsCompanion _excluded(
  AcademicSource source,
  AcademicRecordKind kind,
  String id, {
  String? key,
}) => AcademicCacheRecordsCompanion.insert(
  recordKey: key ?? AcademicRecord.keyFor(source, kind, id),
  source: source.name,
  kind: kind.name,
  externalId: id,
  title: ' $_opaque ',
  payloadJson: '\uFEFFopaque not-JSON $_opaque',
  fingerprint: '$_opaque-fingerprint',
  changedFieldsJson: const Value('$_opaque-changed'),
  lastChangedAt: Value(_priorAt),
  syncedAt: _priorAt,
);

class _FixtureRefusal implements Exception {
  const _FixtureRefusal(this.reason);
  final String reason;
}

/// Test-local exercise of the storage hypothesis only. No library/runtime
/// writer, and no replacement/history policy is implemented. This additions
/// fixture excludes exact TEXT-key history for its new keys; history aliases,
/// ownership and retention are outside the synthetic hypothesis.
Future<LocalAcademicRestorePreparation> _exerciseFixtureAdditions(
  ClassSyncDatabase db, {
  required LocalAcademicRestoreTargetInventory reviewed,
  required LocalAcademicBackupPayload incoming,
  required LocalAcademicRestoreScopeMarker scope,
  required List<LocalAcademicRestoreChoice> choices,
  Future<void> Function(AcademicRecord, int)? afterInsert,
  Future<void> Function()? afterAll,
}) => db.transaction(() async {
  final reader = LocalAcademicBackupReader(db);
  final current = await reader.readRestoreTargetInventory(incoming);
  final preparation = LocalAcademicRestorePreparation.prepare(
    reviewedTarget: reviewed.target.payload,
    reviewedIncoming: incoming,
    reviewedBoundary: _boundary(reviewed, scope),
    recheckedTarget: current.target.payload,
    recheckedIncoming: incoming,
    recheckedBoundary: _boundary(current, scope),
    proposedChoices: choices,
    bookkeepingAt: _bookkeepingAt,
  );
  if (preparation.selectedReplacements != 0) {
    throw const _FixtureRefusal('replacements outside fixture scope');
  }

  final additions = choices.where((choice) => choice.choice == _add).toList();
  if (additions.length != preparation.selectedAdditions) {
    throw const _FixtureRefusal('unexpected fixture selection');
  }
  // Test-observe the actual raw disposable file inside the outer write
  // transaction. Portable equality alone cannot prove these cells survived.
  final before = await _physical(db);
  var inserted = 0;
  for (final choice in additions) {
    final row = _selected(incoming, choice);
    // Explicit limitation of the synthetic hypothesis: no exact TEXT-key
    // history for this selected new key. This is not a runtime policy or
    // evidence about BLOB/other aliases or ownership.
    final history = await db
        .customSelect(
          'SELECT count(*) AS n FROM academic_change_records WHERE record_key = ?',
          variables: [Variable<String>(row.key)],
        )
        .getSingle();
    if (history.read<int>('n') != 0) {
      throw const _FixtureRefusal('history outside fixture scope');
    }
    await db.into(db.academicCacheRecords).insert(_canonicalInsert(row));
    inserted++;
    await afterInsert?.call(row, inserted);
  }
  await afterAll?.call();
  final reread = await reader.readSnapshot();
  if (_canonical(reread.payload) != _canonical(preparation.expectedTarget)) {
    throw const _FixtureRefusal('projected destination mismatch');
  }
  if (!_onlyAddedRows(before, await _physical(db), inserted)) {
    throw const _FixtureRefusal('existing fixture cells changed');
  }
  await _requireCanonicalStorage(db, incoming, choices);
  return preparation;
});

// The following raw comparison is exclusively a test observation of the
// disposable fixture file. It sees every raw cell as SQLite type + hex,
// avoiding text-decoder normalization (including a leading BOM) and proving
// retained bytes rather than relying solely on portable projection equality.
const _tables = [
  'cached_subjects',
  'sync_jobs',
  'job_events',
  'sync_cursors',
  'settings_records',
  'classification_corrections',
  'academic_cache_records',
  'academic_change_records',
  'academic_snapshot_checkpoints',
  'local_academic_transitions',
  'sqlite_sequence',
  'sqlite_master',
];
typedef _PhysicalRows = Map<int, Map<String, Object?>>;
typedef _PhysicalSnapshot = Map<String, _PhysicalRows>;

List<String> _rawCellExpressions(Iterable<String> columns) => [
  for (final column in columns) ...[
    'typeof("$column") AS "type_$column"',
    'hex(CAST("$column" AS BLOB)) AS "hex_$column"',
  ],
];

Future<List<String>> _physicalColumns(
  ClassSyncDatabase db,
  String table,
) async {
  final info = await db.customSelect('PRAGMA table_info("$table")').get();
  expect(info, isNotEmpty);
  return [for (final row in info) row.read<String>('name')];
}

Future<_PhysicalSnapshot> _physical(ClassSyncDatabase db) async {
  final result = <String, _PhysicalRows>{};
  for (final table in _tables) {
    final expressions = _rawCellExpressions(await _physicalColumns(db, table));
    final rows = await db
        .customSelect(
          'SELECT rowid AS fixture_rowid, ${expressions.join(', ')} FROM "$table" ORDER BY rowid',
        )
        .get();
    result[table] = {
      for (final row in rows) row.read<int>('fixture_rowid'): Map.of(row.data),
    };
  }
  return result;
}

Future<int> _count(ClassSyncDatabase db) async =>
    (await db
            .customSelect('SELECT count(*) AS n FROM academic_cache_records')
            .getSingle())
        .read<int>('n');

bool _onlyAddedRows(
  _PhysicalSnapshot before,
  _PhysicalSnapshot after,
  int added,
) {
  const equality = DeepCollectionEquality();
  for (final table in _tables) {
    if (table != 'academic_cache_records') {
      if (!equality.equals(after[table], before[table])) return false;
      continue;
    }
    if (after[table]!.length != before[table]!.length + added) return false;
    for (final entry in before[table]!.entries) {
      if (!equality.equals(after[table]![entry.key], entry.value)) {
        return false;
      }
    }
  }
  return true;
}

void _expectOnlyAddedRows(
  _PhysicalSnapshot before,
  _PhysicalSnapshot after,
  int added,
) {
  for (final table in _tables) {
    if (table != 'academic_cache_records') {
      expect(after[table], before[table], reason: table);
      continue;
    }
    expect(after[table]!.length, before[table]!.length + added);
    for (final entry in before[table]!.entries) {
      expect(after[table]![entry.key], entry.value);
    }
  }
}

Future<void> _requireCanonicalStorage(
  ClassSyncDatabase db,
  LocalAcademicBackupPayload incoming,
  List<LocalAcademicRestoreChoice> choices,
) async {
  // SQLite's TEXT decoder can consume a leading UTF-8 BOM. As with all
  // prior rows, observe only raw storage types and bytes for every physical
  // column. Expected values are computed independently from the canonical
  // synthetic row, not read through a decoder or from the database itself.
  final expressions = _rawCellExpressions(
    await _physicalColumns(db, 'academic_cache_records'),
  );
  for (final choice in choices.where((choice) => choice.choice == _add)) {
    final intended = _selected(incoming, choice);
    final raw = await db
        .customSelect(
          'SELECT ${expressions.join(', ')} FROM academic_cache_records WHERE record_key = ?',
          variables: [Variable<String>(intended.key)],
        )
        .getSingle();
    final expected = <String, Object?>{
      'record_key': intended.key,
      'source': 'manual',
      'kind': intended.kind.name,
      'external_id': intended.externalId,
      'subject_id': null,
      'title': intended.title,
      'starts_at': intended.startsAt == null
          ? null
          : intended.startsAt!.millisecondsSinceEpoch ~/ 1000,
      'ends_at': intended.endsAt == null
          ? null
          : intended.endsAt!.millisecondsSinceEpoch ~/ 1000,
      'payload_json': jsonEncode(intended.payload),
      'fingerprint': intended.fingerprint,
      'changed_fields_json': '[]',
      'last_changed_at': null,
      'synced_at': _bookkeepingAt.millisecondsSinceEpoch ~/ 1000,
    };
    if (!const DeepCollectionEquality().equals(
      raw.data,
      _rawExpectedCells(expected),
    )) {
      throw const _FixtureRefusal('selected fixture row changed');
    }
  }
}

/// This disposable new database is explicitly verified UTF-8. SQLite's CAST
/// of the expected integral index values to BLOB is their decimal text bytes;
/// type tags distinguish such values from TEXT with the same bytes and
/// distinguish NULL from an empty string. No floating-point/raw BLOB value is
/// expected among the canonical new cache fields.
Map<String, Object?> _rawExpectedCells(Map<String, Object?> expected) {
  final result = <String, Object?>{};
  for (final entry in expected.entries) {
    final value = entry.value;
    result['type_${entry.key}'] = switch (value) {
      null => 'null',
      int() => 'integer',
      String() => 'text',
      _ => throw const _FixtureRefusal('unexpected fixture cell type'),
    };
    result['hex_${entry.key}'] = value == null
        ? ''
        : utf8
              .encode(value.toString())
              .map(
                (byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase(),
              )
              .join();
  }
  return result;
}

Future<void> _requireUtf8Fixture(ClassSyncDatabase db) async {
  final encoding = await db.customSelect('PRAGMA encoding').getSingle();
  expect(encoding.read<String>('encoding'), 'UTF-8');
}

Future<void> _seed(ClassSyncDatabase db) async {
  // Existing local linked evaluation and grade are deliberately not
  // materialized for restore; raw target shape remains exactly as seeded.
  final existingEval = _selected(
    _payload(evaluations: [_evalFields('retained-eval')]),
    _choice(_evaluation, 'retained-eval', _add, subject: _unlinked),
  );
  final linkedEval = existingEval.copyWith(
    subjectId: 'target-local-evaluation-subject',
    payload: {
      ...existingEval.payload,
      'subjectId': 'target-local-evaluation-subject',
    },
  );
  final existingGrade = _selected(
    _payload(grades: [_gradeFields('unchanged-grade')]),
    _choice(_grade, 'unchanged-grade', _add, subject: _unlinked),
  );
  final linkedGrade = existingGrade.copyWith(
    subjectId: 'target-local-grade-subject',
    payload: {
      ...existingGrade.payload,
      'subjectId': 'target-local-grade-subject',
    },
  );
  final existingTask = _selected(
    _payload(
      tasks: [
        {..._taskFields(10), 'status': 'completed'},
      ],
    ),
    _choice(_task, _taskId(10), _add),
  );
  final taskWithLocalHistory = existingTask.copyWith(
    payload: {
      ...existingTask.payload,
      'statusUpdatedAt': _priorAt.toIso8601String(),
    },
  );
  final derivedTask = LectureTask(
    id: 'synthetic-derived-task',
    title: _opaque,
    description: _opaque,
    subjectName: 'Synthetic subject',
    sourceLectureId: 'synthetic-lecture',
    sourceLectureTitle: 'Synthetic lecture',
    confidence: LectureActionConfidence.certain,
    supportingSegment: _opaque,
    status: LectureTaskStatus.pending,
  );
  final derived = AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.lectureTask,
      derivedTask.id,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.lectureTask,
    externalId: derivedTask.id,
    title: derivedTask.title,
    payload: derivedTask.toJson(),
    syncedAt: _priorAt,
  );
  final blockedKey = AcademicRecord.keyFor(
    AcademicSource.manual,
    AcademicRecordKind.evaluation,
    'blocked-evaluation',
  );
  await db.batch(
    (batch) => batch.insertAll(db.academicCacheRecords, [
      _existing(linkedEval),
      _existing(linkedGrade),
      _existing(taskWithLocalHistory),
      _existing(derived),
      _excluded(
        AcademicSource.portal,
        AcademicRecordKind.evaluation,
        'opaque-portal',
      ),
      _excluded(
        AcademicSource.moodle,
        AcademicRecordKind.lectureTask,
        'opaque-moodle',
      ),
      _excluded(
        AcademicSource.manual,
        AcademicRecordKind.reminderPreference,
        'opaque-preference',
      ),
      _excluded(
        AcademicSource.fuc,
        AcademicRecordKind.grade,
        'opaque-fuc',
        key: blockedKey,
      ),
    ]),
  );
  // Existing excluded data may be opaque even at the SQLite cell type
  // level. The restore fixture never decodes or overwrites it.
  await db.customStatement(
    'UPDATE academic_cache_records SET external_id = CAST(external_id AS BLOB), title = CAST(title AS BLOB) WHERE record_key = ?',
    ['portal:evaluation:opaque-portal'],
  );
  for (final key in [
    linkedEval.key,
    derived.key,
    'portal:evaluation:opaque-portal',
    'manual:evaluation:synthetic-unrelated-orphan',
  ]) {
    await db
        .into(db.academicChangeRecords)
        .insert(
          AcademicChangeRecordsCompanion.insert(
            recordKey: key,
            kind: 'synthetic-history-kind',
            previousPayloadJson: 'opaque history $_opaque',
            changedFieldsJson: 'opaque changed $_opaque',
            changedAt: _priorAt,
          ),
        );
  }
  await db
      .into(db.syncCursors)
      .insert(
        SyncCursorsCompanion.insert(
          source: 'synthetic-prior-cursor',
          cursorAt: _priorAt,
        ),
      );
}

LocalAcademicBackupPayload _incoming() => _payload(
  evaluations: [
    _evalFields('synthetic-shared'),
    {
      ..._evalFields('retained-eval'),
      'title': 'Do not replace existing evaluation',
    },
    _evalFields('blocked-evaluation'),
  ],
  grades: [
    _gradeFields('synthetic-shared'),
    {
      ..._gradeFields('unchanged-grade'),
      'subjectIdHint': 'target-local-grade-subject',
    },
  ],
  tasks: [
    _taskFields(1),
    {..._taskFields(2), 'status': 'completed', 'dueAtUtc': null},
    {
      ..._taskFields(3),
      'status': 'dismissed',
      'dueAtUtc': '1969-12-31T23:59:59.000Z',
    },
    {..._taskFields(99), 'dueAtUtc': '2027-01-01T00:00:00.000001Z'},
  ],
);

List<LocalAcademicRestoreChoice> _choices() => [
  _choice(_evaluation, 'synthetic-shared', _add, subject: _unlinked),
  _choice(_evaluation, 'retained-eval', _retain),
  _choice(_evaluation, 'blocked-evaluation', _skip),
  _choice(_grade, 'synthetic-shared', _add, subject: _unlinked),
  _choice(_task, _taskId(1), _add),
  _choice(_task, _taskId(2), _add),
  _choice(_task, _taskId(3), _add),
  _choice(_task, _taskId(99), _skip),
];

Matcher _fixtureRefusal(String reason) =>
    throwsA(isA<_FixtureRefusal>().having((e) => e.reason, 'reason', reason));

void main() {
  late Directory dir;
  late File file;
  late ClassSyncDatabase db;
  late LocalAcademicBackupPayload incoming;
  late LocalAcademicRestoreTargetInventory reviewed;
  late LocalAcademicRestoreScopeMarker scope;
  late _PhysicalSnapshot baseline;
  late bool oldWarning;

  Future<LocalAcademicRestorePreparation> exercise({
    List<LocalAcademicRestoreChoice>? choices,
    Future<void> Function(AcademicRecord, int)? afterInsert,
    Future<void> Function()? afterAll,
  }) => _exerciseFixtureAdditions(
    db,
    reviewed: reviewed,
    incoming: incoming,
    scope: scope,
    choices: choices ?? _choices(),
    afterInsert: afterInsert,
    afterAll: afterAll,
  );

  Future<void> reopen() async {
    await db.close();
    db = ClassSyncDatabase(NativeDatabase(file));
    // Open with a harmless SELECT, not initialize() that could repair a row.
    await db.customSelect('SELECT 1').getSingle();
    await _requireUtf8Fixture(db);
    expect(
      (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
        'user_version',
      ),
      13,
    );
  }

  Future<void> expectRollback(
    _PhysicalSnapshot before,
    LocalAcademicBackupPayload portable,
  ) async {
    expect(await _physical(db), before);
    expect(
      _canonical((await LocalAcademicBackupReader(db).readSnapshot()).payload),
      _canonical(portable),
    );
    await reopen();
    expect(await _physical(db), before);
    expect(
      _canonical((await LocalAcademicBackupReader(db).readSnapshot()).payload),
      _canonical(portable),
    );
  }

  setUp(() async {
    oldWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    dir = await Directory.systemTemp.createTemp('classsync-additions-fixture-');
    file = File('${dir.path}/synthetic.sqlite');
    db = ClassSyncDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          raw.execute('PRAGMA journal_mode=WAL');
          raw.execute('PRAGMA busy_timeout=1000');
        },
      ),
    );
    await db.initialize();
    await _requireUtf8Fixture(db);
    await _seed(db);
    incoming = _incoming();
    scope = LocalAcademicRestoreScopeMarker();
    reviewed = await LocalAcademicBackupReader(
      db,
    ).readRestoreTargetInventory(incoming);
    expect(reviewed.target.includedRecords, 3);
    expect(reviewed.target.excludedRecords, 5);
    expect(reviewed.blockedIdentities, {(_evaluation, 'blocked-evaluation')});
    baseline = await _physical(db);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = oldWarning;
  });

  test(
    'fixture additions commit atomically, exact representation after reopen and retained raw cells unchanged',
    () async {
      final count = await _count(db);
      final observer = ClassSyncDatabase(NativeDatabase(file));
      var observerClosed = false;
      try {
        expect(await _count(observer), count);
        final result = await exercise(
          afterInsert: (row, inserted) async {
            expect(await _count(db), count + inserted);
            expect(
              await _count(observer),
              count,
            ); // WAL cannot see uncommitted changes.
          },
        );
        expect(result.selectedAdditions, 5);
        expect(result.selectedReplacements, 0);
        expect(await _count(observer), count + 5);
        final expected = _payload(
          evaluations: [
            ...reviewed.target.payload.manualEvaluations.map(
              (item) => item.toJson(),
            ),
            {..._evalFields('synthetic-shared'), 'subjectIdHint': null},
          ],
          grades: [
            ...reviewed.target.payload.manualGrades.map(
              (item) => item.toJson(),
            ),
            {..._gradeFields('synthetic-shared'), 'subjectIdHint': null},
          ],
          tasks: [
            ...reviewed.target.payload.localTasks.map((item) => item.toJson()),
            _taskFields(1),
            {..._taskFields(2), 'status': 'completed', 'dueAtUtc': null},
            {
              ..._taskFields(3),
              'status': 'dismissed',
              'dueAtUtc': '1969-12-31T23:59:59.000Z',
            },
          ],
        );
        expect(_canonical(result.expectedTarget), _canonical(expected));
        await _requireCanonicalStorage(db, incoming, _choices());
        _expectOnlyAddedRows(baseline, await _physical(db), 5);
        await observer.close();
        observerClosed = true;
        await reopen();
        final actual = await LocalAcademicBackupReader(db).readSnapshot();
        expect(_canonical(actual.payload), _canonical(expected));
        expect(
          actual.payload.manualGrades
              .singleWhere((item) => item.id == 'synthetic-shared')
              .value!
              .isNegative,
          isTrue,
        );
        expect(
          actual.excludedImportedRows,
          reviewed.target.excludedImportedRows,
        );
        expect(
          actual.excludedDerivedTasks,
          reviewed.target.excludedDerivedTasks,
        );
        expect(
          actual.excludedOtherManualRows,
          reviewed.target.excludedOtherManualRows,
        );
        await _requireCanonicalStorage(db, incoming, _choices());
        _expectOnlyAddedRows(baseline, await _physical(db), 5);
      } finally {
        if (!observerClosed) await observer.close();
      }
    },
  );

  test(
    'forced abort after first real insert rolls back every raw cell and portable projection',
    () async {
      final beforeCount = await _count(db);
      var attempted = 0;
      await expectLater(
        exercise(
          afterInsert: (row, n) async {
            attempted = n;
            expect(await _count(db), beforeCount + 1);
            throw const _FixtureRefusal('forced abort after insert');
          },
        ),
        _fixtureRefusal('forced abort after insert'),
      );
      expect(attempted, 1);
      await expectRollback(baseline, reviewed.target.payload);
    },
  );

  test(
    'actual duplicate primary key error after first insert rolls back outer transaction',
    () async {
      var attempted = 0;
      await expectLater(
        exercise(
          afterInsert: (row, n) async {
            attempted = n;
            await db
                .into(db.academicCacheRecords)
                .insert(_canonicalInsert(row));
          },
        ),
        throwsA(
          predicate<Object>(
            (error) => error.toString().contains('UNIQUE constraint failed'),
          ),
        ),
      );
      expect(attempted, 1);
      await expectRollback(baseline, reviewed.target.payload);
    },
  );

  test(
    'coherent but different reread refuses after all inserts and rolls back',
    () async {
      var attempted = 0;
      var sawValidDifferent = false;
      await expectLater(
        exercise(
          afterInsert: (row, n) async {
            attempted = n;
          },
          afterAll: () async {
            final chosen = _selected(
              incoming,
              _choice(_task, _taskId(1), _add),
            );
            // Change both indexed title and payload title to keep the reader valid.
            final changed = {
              ...chosen.payload,
              'title': 'Synthetic different title',
            };
            await (db.update(
              db.academicCacheRecords,
            )..where((row) => row.recordKey.equals(chosen.key))).write(
              AcademicCacheRecordsCompanion(
                title: const Value('Synthetic different title'),
                payloadJson: Value(jsonEncode(changed)),
              ),
            );
            final valid = await LocalAcademicBackupReader(db).readSnapshot();
            sawValidDifferent =
                valid.payload.localTasks
                    .singleWhere((item) => item.id == chosen.externalId)
                    .title ==
                'Synthetic different title';
          },
        ),
        _fixtureRefusal('projected destination mismatch'),
      );
      expect(attempted, 5);
      expect(sawValidDifferent, isTrue);
      await expectRollback(baseline, reviewed.target.payload);
    },
  );

  test(
    'malformed reread after all inserts refuses and rolls back all rows',
    () async {
      var attempted = 0;
      await expectLater(
        exercise(
          afterInsert: (row, n) async {
            attempted = n;
          },
          afterAll: () async {
            final chosen = _selected(
              incoming,
              _choice(_task, _taskId(3), _add),
            );
            await (db.update(
              db.academicCacheRecords,
            )..where((row) => row.recordKey.equals(chosen.key))).write(
              const AcademicCacheRecordsCompanion(
                payloadJson: Value('invalid synthetic payload'),
              ),
            );
          },
        ),
        throwsA(
          isA<FormatException>()
              .having(
                (e) => e.message,
                'message',
                'Invalid local academic candidate.',
              )
              .having((e) => e.source, 'no input source', isNull),
        ),
      );
      expect(attempted, 5);
      await expectRollback(baseline, reviewed.target.payload);
    },
  );

  test(
    'late hidden collision refuses before fixture insert and keeps prior rows',
    () async {
      final chosen = _selected(
        incoming,
        _choice(_grade, 'synthetic-shared', _add, subject: _unlinked),
      );
      await db
          .into(db.academicCacheRecords)
          .insert(
            _excluded(
              AcademicSource.portal,
              AcademicRecordKind.grade,
              'late-synthetic-collision',
              key: chosen.key,
            ),
          );
      final later = await _physical(db);
      var attempted = 0;
      await expectLater(
        exercise(
          afterInsert: (row, n) async {
            attempted = n;
          },
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Local restore target boundary changed.',
          ),
        ),
      );
      expect(attempted, 0);
      await expectRollback(later, reviewed.target.payload);
    },
  );

  test(
    'explicit replacement choice is outside additions-only storage fixture',
    () async {
      final choices = [
        for (final choice in _choices())
          if (choice.choice == _retain)
            _choice(choice.kind, choice.id, _use, subject: _unlinked)
          else
            choice,
      ];
      var attempted = 0;
      await expectLater(
        exercise(
          choices: choices,
          afterInsert: (row, n) async {
            attempted = n;
          },
        ),
        _fixtureRefusal('replacements outside fixture scope'),
      );
      expect(attempted, 0);
      await expectRollback(baseline, reviewed.target.payload);
    },
  );

  test(
    'selected key with orphan history is outside the synthetic storage hypothesis',
    () async {
      final chosen = _selected(
        incoming,
        _choice(_grade, 'synthetic-shared', _add, subject: _unlinked),
      );
      await db
          .into(db.academicChangeRecords)
          .insert(
            AcademicChangeRecordsCompanion.insert(
              recordKey: chosen.key,
              kind: 'synthetic-orphan-history',
              previousPayloadJson: 'opaque synthetic orphan $_opaque',
              changedFieldsJson: 'opaque changed $_opaque',
              changedAt: _priorAt,
            ),
          );
      final includingOrphan = await _physical(db);
      final current = await LocalAcademicBackupReader(
        db,
      ).readRestoreTargetInventory(incoming);
      expect(current.blockedIdentities, reviewed.blockedIdentities);
      expect(
        _canonical(current.target.payload),
        _canonical(reviewed.target.payload),
      );
      // The test fails closed on this unproved history case, even after an
      // earlier selected row inserted. This does not decide actual history
      // ownership or promise that the future writer will use this policy.
      var attempted = 0;
      await expectLater(
        exercise(
          afterInsert: (row, n) async {
            attempted = n;
          },
        ),
        _fixtureRefusal('history outside fixture scope'),
      );
      expect(attempted, 1);
      await expectRollback(includingOrphan, reviewed.target.payload);
    },
  );

  test(
    'unrepresentable last selected addition refuses preparation before any insert',
    () async {
      final choices = [
        for (final choice in _choices())
          if (choice.id == _taskId(99))
            _choice(choice.kind, choice.id, _add)
          else
            choice,
      ];
      var attempted = 0;
      await expectLater(
        exercise(
          choices: choices,
          afterInsert: (row, n) async {
            attempted = n;
          },
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Local restore row requires whole UTC seconds.',
          ),
        ),
      );
      expect(attempted, 0);
      await expectRollback(baseline, reviewed.target.payload);
    },
  );

  test(
    'portable-equal corruption of opaque or bookkeeping cells still rolls back outer fixture transaction',
    () async {
      // All four mutations are intentionally outside the portable projection.
      // The test-only raw observation detects them before the outer commit.
      final cases = <(String, Future<void> Function())>[
        (
          'existing fixture cells changed',
          () async {
            await (db.update(db.academicCacheRecords)..where(
                  (row) =>
                      row.recordKey.equals('portal:evaluation:opaque-portal'),
                ))
                .write(
                  const AcademicCacheRecordsCompanion(
                    payloadJson: Value('synthetic altered opaque bytes'),
                  ),
                );
          },
        ),
        (
          'existing fixture cells changed',
          () async {
            await (db.update(db.academicChangeRecords)..where(
                  (row) => row.recordKey.equals(
                    'manual:evaluation:synthetic-unrelated-orphan',
                  ),
                ))
                .write(
                  const AcademicChangeRecordsCompanion(
                    previousPayloadJson: Value('synthetic altered history'),
                  ),
                );
          },
        ),
        (
          'existing fixture cells changed',
          () async {
            await (db.update(db.academicCacheRecords)..where(
                  (row) =>
                      row.recordKey.equals('manual:evaluation:retained-eval'),
                ))
                .write(
                  const AcademicCacheRecordsCompanion(
                    fingerprint: Value('synthetic altered retained metadata'),
                  ),
                );
          },
        ),
        (
          'selected fixture row changed',
          () async {
            await (db.update(db.academicCacheRecords)..where(
                  (row) =>
                      row.recordKey.equals('manual:grade:synthetic-shared'),
                ))
                .write(
                  const AcademicCacheRecordsCompanion(
                    fingerprint: Value('synthetic altered new metadata'),
                  ),
                );
          },
        ),
        (
          'selected fixture row changed',
          () async {
            const key = 'manual:grade:synthetic-shared';
            await db.customStatement(
              'UPDATE academic_cache_records SET fingerprint = char(65279) || fingerprint WHERE record_key = ?',
              [key],
            );
            final raw = await db
                .customSelect(
                  'SELECT hex(CAST(fingerprint AS BLOB)) AS bytes FROM academic_cache_records WHERE record_key = ?',
                  variables: [const Variable<String>(key)],
                )
                .getSingle();
            expect(raw.read<String>('bytes'), startsWith('EFBBBF'));
          },
        ),
      ];
      for (final (reason, mutate) in cases) {
        var attempted = 0;
        var portableEqual = false;
        await expectLater(
          exercise(
            afterInsert: (row, n) async {
              attempted = n;
            },
            afterAll: () async {
              final reader = LocalAcademicBackupReader(db);
              final before = await reader.readSnapshot();
              await mutate();
              final after = await reader.readSnapshot();
              portableEqual =
                  _canonical(before.payload) == _canonical(after.payload);
            },
          ),
          _fixtureRefusal(reason),
        );
        expect(attempted, 5);
        expect(portableEqual, isTrue);
        await expectRollback(baseline, reviewed.target.payload);
      }
    },
  );
}
