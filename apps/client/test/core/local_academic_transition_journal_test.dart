import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/database/local_academic_transition_journal.dart';
import 'package:classsync/domain/academic/local_academic_transition_state.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const _initial = LocalAcademicTransitionState.initial;
const _kind = LocalAcademicTransitionKind.createAccount;
const _max = LocalAcademicTransitionState.maxEpoch;
const _token = '00000000-0000-4000-8000-000000000001';
final _refuses = throwsA(isA<LocalAcademicTransitionRefused>());

LocalAcademicTransitionState _state(
  int epoch, [
  int phase = 0,
  int? kind,
  String? token,
]) => LocalAcademicTransitionState.decode(
  epoch: epoch,
  phaseCode: phase,
  kindCode: kind,
  operationId: token,
);

Future<int> _count(ClassSyncDatabase db, String table) async =>
    (await db.customSelect('SELECT count(*) AS n FROM $table').getSingle())
        .read<int>('n');

Future<T?> _refusalOr<T>(Future<T> operation) async {
  try {
    return await operation;
  } on LocalAcademicTransitionRefused {
    return null;
  }
}

/// Exact DDL and all nine nonempty synthetic table rows were captured using
/// the prior v12 ClassSyncDatabase at the recorded main SHA. NativeDatabase's
/// raw setup runs before Drift reads the version or begins any migration.
Future<ClassSyncDatabase> _openV12Fixture(
  File file, {
  bool failInitialMarker = false,
  int initialVersion = 12,
  DatabaseSetup? beforeMigration,
  ClassSyncDatabase Function(QueryExecutor)? wrap,
}) async {
  final fixture =
      jsonDecode(
            await File(
              'test/fixtures/local_academic_admission_schema_v12.json',
            ).readAsString(),
          )
          as Map<String, dynamic>;
  expect(fixture['source'], 'edcd0c91c27556aec4a0e4433802e77395009182');
  expect(fixture['version'], 12);
  final executor = NativeDatabase(
    file,
    setup: (raw) {
      for (final item in fixture['tables'] as List) {
        final table = item as Map<String, dynamic>;
        raw.execute(table['sql'] as String);
        final name = table['name'] as String;
        for (final r in table['rows'] as List) {
          final row = r as Map<String, dynamic>;
          raw.execute(
            'INSERT INTO "$name" (${row.keys.map((k) => '"$k"').join(',')}) VALUES (${List.filled(row.length, '?').join(',')})',
            row.values.toList(),
          );
        }
      }
      // Existing historical migration tests cover v4, v6–11 with their
      // own fixtures. Reconstruct the four remaining prior schemas solely
      // from the exact base DDL and the existing ordered migration deltas.
      if (initialVersion < 12) {
        raw.execute('DROP TABLE academic_snapshot_checkpoints');
      }
      for (final (introduced, table, column) in [
        (11, 'sync_jobs', 'publication_attempt_source'),
        (10, 'sync_jobs', 'summary_replacement_json'),
        (9, 'settings_records', 'start_minimized'),
        (8, 'settings_records', 'academic_integrations_enabled'),
        (7, 'settings_records', 'use_ai_classification'),
        (6, 'settings_records', 'display_name'),
        (4, 'sync_jobs', 'summary_partials_json'),
        (4, 'sync_jobs', 'lease_owner'),
        (4, 'sync_jobs', 'lease_expires_at'),
        (3, 'settings_records', 'notifications_enabled'),
        (2, 'sync_jobs', 'reprocess_mode'),
      ]) {
        if (initialVersion < introduced) {
          raw.execute('ALTER TABLE $table DROP COLUMN $column');
        }
      }
      if (initialVersion < 5) {
        raw.execute('DROP TABLE academic_cache_records');
        raw.execute('DROP TABLE academic_change_records');
      }
      raw.execute('PRAGMA user_version = $initialVersion');
      beforeMigration?.call(raw);
    },
  );
  if (wrap != null) return wrap(executor);
  return failInitialMarker
      ? _FailInitialMarkerDatabase(executor)
      : ClassSyncDatabase(executor);
}

/// The v13 migration's first marker insertion fails after its DDL, before
/// any commit. Drift's before-open executor bypasses normal SQL interception;
/// override only the actual seed insert entrypoint in this synthetic DB.
final class _FailInitialMarkerDatabase extends ClassSyncDatabase {
  _FailInitialMarkerDatabase(super.executor);

  bool reached = false;

  @override
  InsertStatement<T, D> into<T extends Table, D>(TableInfo<T, D> table) {
    if (table.actualTableName == 'local_academic_transitions') {
      reached = true;
      throw StateError('Synthetic initial marker failure');
    }
    return super.into(table);
  }
}

/// Capture actual SQLite DDL, physical marker and every synthetic old row
/// (including sequence bookkeeping) before Drift begins its migration.
DatabaseSetup _captureRaw(Map<String, Object?> result) => (raw) {
  final schema = raw.select(
    'SELECT type, name, sql FROM sqlite_master ORDER BY type, name',
  );
  result['version'] = raw.select('PRAGMA user_version').single['user_version'];
  result['schema'] = schema
      .map((row) => Map<String, Object?>.from(row))
      .toList();
  result['rows'] = <String, List<Map<String, Object?>>>{
    for (final row in schema.where((row) => row['type'] == 'table'))
      row['name'] as String: raw
          .select('SELECT * FROM "${row['name']}" ORDER BY rowid')
          .map((data) => Map<String, Object?>.from(data))
          .toList(),
  };
};

/// The physical PRAGMA is successfully assigned inside the transaction, then
/// failure occurs before its commit. Both DDL and that assignment must roll back.
final class _FailAfterVersionAssignmentDatabase extends ClassSyncDatabase {
  _FailAfterVersionAssignmentDatabase(super.executor);

  bool reached = false;

  @override
  Future<void> customStatement(String statement, [List<dynamic>? args]) async {
    await super.customStatement(statement, args);
    if (statement == 'PRAGMA user_version = 13') {
      expect(
        (await customSelect(
          'PRAGMA user_version',
        ).getSingle()).read<int>('user_version'),
        13,
      );
      reached = true;
      throw StateError('Synthetic post-version assignment failure');
    }
  }
}

/// Simulates failure after the actual callback's commit, before Drift's
/// external dynamic-version bookkeeping. The next opener must see v13 DDL
/// and version already committed, not repeat older schema steps.
final class _FailAfterMigrationCallbackDatabase extends ClassSyncDatabase {
  _FailAfterMigrationCallbackDatabase(super.executor);

  bool reached = false;

  @override
  MigrationStrategy get migration {
    final base = super.migration;
    Future<void> failAfter(Future<void> work) async {
      await work;
      reached = true;
      throw StateError('Synthetic failure before Drift external stamp');
    }

    return MigrationStrategy(
      onCreate: (migrator) => failAfter(base.onCreate(migrator)),
      onUpgrade: (migrator, from, to) =>
          failAfter(base.onUpgrade(migrator, from, to)),
      beforeOpen: base.beforeOpen,
    );
  }
}

/// Drift has already selected the old-version migration at this callback.
/// Pause before its own transaction so another connection can finish first.
final class _PauseBeforeMigrationDatabase extends ClassSyncDatabase {
  _PauseBeforeMigrationDatabase(super.executor);

  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  MigrationStrategy get migration {
    final base = super.migration;
    Future<void> pause() async {
      entered.complete();
      await resume.future;
    }

    return MigrationStrategy(
      onCreate: (migrator) async {
        await pause();
        await base.onCreate(migrator);
      },
      onUpgrade: (migrator, from, to) async {
        await pause();
        await base.onUpgrade(migrator, from, to);
      },
      beforeOpen: base.beforeOpen,
    );
  }
}

Future<ClassSyncDatabase> _openSyntheticMigration(
  File file,
  int version,
  Map<String, Object?> captured,
  ClassSyncDatabase Function(QueryExecutor) wrap,
) async {
  final capture = _captureRaw(captured);
  if (version == 0) return wrap(NativeDatabase(file, setup: capture));
  return _openV12Fixture(
    file,
    initialVersion: version,
    beforeMigration: capture,
    wrap: wrap,
  );
}

Future<void> _assertOldRowsRetained(
  ClassSyncDatabase db,
  Map<String, Object?> captured,
) async {
  final tables = captured['rows']! as Map<String, List<Map<String, Object?>>>;
  for (final entry in tables.entries) {
    final table = entry.key;
    final oldRows = entry.value;
    final current =
        (await db.customSelect('SELECT * FROM "$table" ORDER BY rowid').get())
            .map((row) => row.data)
            .toList();
    expect(current.length, oldRows.length, reason: '$table count');
    for (var index = 0; index < oldRows.length; index++) {
      final before = oldRows[index];
      expect(
        {for (final key in before.keys) key: current[index][key]},
        before,
        reason: '$table prior row',
      );
    }
  }
}

Future<void> _assertFixtureRetained(ClassSyncDatabase db) async {
  final fixture =
      jsonDecode(
            await File(
              'test/fixtures/local_academic_admission_schema_v12.json',
            ).readAsString(),
          )
          as Map<String, dynamic>;
  for (final item in fixture['tables'] as List) {
    final t = item as Map<String, dynamic>;
    final name = t['name'] as String;
    expect((t['rows'] as List), isNotEmpty);
    final actualDdl = await db
        .customSelect(
          'SELECT sql FROM sqlite_master WHERE name = ?',
          variables: [Variable(name)],
        )
        .getSingle();
    expect(actualDdl.read<String>('sql'), t['sql'], reason: '$name DDL');
    final rows = await db
        .customSelect('SELECT * FROM "$name" ORDER BY rowid')
        .get();
    expect(
      rows.map((r) => r.data).toList(),
      t['rows'],
      reason: '$name exact old rows',
    );
  }
}

void main() {
  late ClassSyncDatabase db;
  late LocalAcademicTransitionJournal journal;
  setUp(() {
    db = ClassSyncDatabase(NativeDatabase.memory());
    journal = LocalAcademicTransitionJournal(db);
  });
  tearDown(() => db.close());

  test(
    'new DB seeds only ordering marker; read does not create owner/settings/jobs',
    () async {
      expect(await journal.read(), _initial);
      expect(db.schemaVersion, 13);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        13,
      );
      for (final table in [
        'settings_records',
        'sync_jobs',
        'academic_snapshot_checkpoints',
        'academic_cache_records',
        'academic_change_records',
      ]) {
        expect(await _count(db, table), 0);
      }
      expect(await _count(db, 'local_academic_transitions'), 1);
      expect(await journal.read(), _initial);
    },
  );

  test('physical schema mismatch never grants an ordering handle', () async {
    expect(await journal.read(), _initial);
    for (final version in [-1, 0, 12, 14]) {
      await db.customStatement('PRAGMA user_version = $version');
      await expectLater(journal.read(), _refuses);
      await expectLater(
        journal.reserve(expected: _initial, kind: _kind),
        _refuses,
      );
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        version,
      );
      expect(
        (await db
                .customSelect('SELECT epoch FROM local_academic_transitions')
                .getSingle())
            .read<int>('epoch'),
        0,
      );
    }
    await db.customStatement('PRAGMA user_version = 13');
    final reservation = await journal.reserve(expected: _initial, kind: _kind);
    await db.customStatement('PRAGMA user_version = 12');
    await expectLater(journal.start(reservation), _refuses);
    await expectLater(journal.cancelReservation(reservation.state), _refuses);
    await db.customStatement('PRAGMA user_version = 13');
    expect(await journal.read(), reservation.state);
    final started = await journal.start(reservation);
    await db.customStatement('PRAGMA user_version = 14');
    await expectLater(journal.acknowledgeCompleted(started), _refuses);
    await db.customStatement('PRAGMA user_version = 13');
    expect(await journal.read(), started.state);
    expect(await journal.acknowledgeCompleted(started), _state(3));
  });

  test(
    'all exact phases persist; no completion handle recreated or reused',
    () async {
      final reserved = await journal.reserve(
        expected: await journal.read(),
        kind: _kind,
      );
      expect(await journal.read(), reserved.state);
      expect(reserved.state.epoch, 1);
      final another = LocalAcademicTransitionJournal(db);
      await expectLater(another.start(reserved), _refuses);
      final started = await journal.start(reserved);
      expect(started.state, await journal.read());
      await expectLater(another.acknowledgeCompleted(started), _refuses);
      await expectLater(journal.start(reserved), _refuses);
      await expectLater(journal.cancelReservation(started.state), _refuses);
      await expectLater(
        journal.reserve(expected: started.state, kind: _kind),
        _refuses,
      );
      expect(await journal.acknowledgeCompleted(started), _state(3));
      await expectLater(journal.acknowledgeCompleted(started), _refuses);
      final next = await journal.reserve(expected: _state(3), kind: _kind);
      expect(next.state.operationId, isNot(reserved.state.operationId));
      await expectLater(journal.acknowledgeCompleted(started), _refuses);
      expect(await journal.read(), next.state);
    },
  );

  test(
    'full expected tuple and cancellation invalidate stale handle',
    () async {
      final reserved = await journal.reserve(
        expected: await journal.read(),
        kind: _kind,
      );
      for (final stale in [
        _state(1, 1, _kind.code, _token),
        _state(
          1,
          1,
          LocalAcademicTransitionKind.joinAccount.code,
          reserved.state.operationId,
        ),
        _state(2, 1, _kind.code, reserved.state.operationId),
      ]) {
        await expectLater(journal.cancelReservation(stale), _refuses);
        expect(await journal.read(), reserved.state);
      }
      expect(await journal.cancelReservation(reserved.state), _state(2));
      await expectLater(journal.start(reserved), _refuses);
      final next = await journal.reserve(
        expected: _state(2),
        kind: LocalAcademicTransitionKind.disconnectAccount,
      );
      await expectLater(journal.cancelReservation(reserved.state), _refuses);
      await expectLater(journal.start(reserved), _refuses);
      expect(await journal.read(), next.state);
    },
  );

  test(
    'no nested transaction or exclusive callback can mint a durable handle',
    () async {
      expect(await journal.read(), _initial);
      await db.transaction(() async {
        await expectLater(
          journal.reserve(expected: _initial, kind: _kind),
          _refuses,
        );
        expect(await journal.read(), _initial);
      });
      final reserved = await journal.reserve(expected: _initial, kind: _kind);
      await db.transaction(() async {
        await db.transaction(() async {
          await expectLater(journal.start(reserved), _refuses);
          await expectLater(
            journal.cancelReservation(reserved.state),
            _refuses,
          );
        });
      });
      // Exclusively likewise changes the resolved engine, so no transition there.
      await db.exclusively(() async {
        await expectLater(journal.start(reserved), _refuses);
      });
      expect(await journal.read(), reserved.state);
      final started = await journal.start(reserved);
      await db.transaction(() async {
        await expectLater(journal.acknowledgeCompleted(started), _refuses);
        expect(await journal.read(), started.state);
      });
      expect(await journal.acknowledgeCompleted(started), _state(3));
    },
  );

  test(
    'capacity exact near maximum; no integer overflow or new reserve after limit',
    () async {
      await journal.read();
      await db.customStatement(
        'UPDATE local_academic_transitions SET epoch = ?',
        [_max - 3],
      );
      final reserved = await journal.reserve(
        expected: await journal.read(),
        kind: _kind,
      );
      expect(reserved.state.epoch, _max - 2);
      final started = await journal.start(reserved);
      expect(started.state.epoch, _max - 1);
      expect(await journal.acknowledgeCompleted(started), _state(_max));
      await expectLater(
        journal.reserve(expected: _state(_max), kind: _kind),
        _refuses,
      );
      expect(await journal.read(), _state(_max));
    },
  );

  test(
    'sqlite constraints reject impossible persisted shapes without changed row',
    () async {
      await journal.read();
      for (final sql in [
        'UPDATE local_academic_transitions SET id = 2',
        'UPDATE local_academic_transitions SET epoch = -1',
        'UPDATE local_academic_transitions SET epoch = ${_max + 1}',
        'UPDATE local_academic_transitions SET epoch = 0.5',
        'UPDATE local_academic_transitions SET phase = 3',
        'UPDATE local_academic_transitions SET kind = 1',
        'UPDATE local_academic_transitions SET phase = 1, epoch = 1',
        'UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = 1, operation_id = zeroblob(35)',
        "UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = 1, operation_id = '$_token'",
        'UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = NULL, operation_id = zeroblob(36)',
        'UPDATE local_academic_transitions SET phase = 2, epoch = 2, kind = 8, operation_id = zeroblob(36)',
        'UPDATE local_academic_transitions SET phase = 1, epoch = ${_max - 1}, kind = 1, operation_id = zeroblob(36)',
        'UPDATE local_academic_transitions SET phase = 2, epoch = $_max, kind = 1, operation_id = zeroblob(36)',
      ]) {
        await expectLater(
          db.customStatement(sql),
          throwsA(isA<SqliteException>()),
          reason: sql,
        );
        expect(await journal.read(), _initial);
      }
    },
  );

  test(
    'invalid raw storage refuses, bound before materializing large values, no reseed',
    () async {
      await journal.read();
      await db.customStatement('PRAGMA ignore_check_constraints = ON');
      // Synthetic corrupt fixtures only; journal refuses without repair.
      for (final sql in [
        'UPDATE local_academic_transitions SET phase = 3',
        "UPDATE local_academic_transitions SET epoch = 'invalid'",
        'UPDATE local_academic_transitions SET epoch = 0.5',
        'UPDATE local_academic_transitions SET kind = 1',
        'UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = NULL, operation_id = zeroblob(36)',
        "UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = 1, operation_id = '$_token'",
        'UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = 1, operation_id = zeroblob(1000000)',
        'UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = 1, operation_id = zeroblob(36)',
        "UPDATE local_academic_transitions SET phase = 1, epoch = 1, kind = 1, operation_id = x'ff303030303030302d303030302d343030302d383030302d303030303030303030303031'",
      ]) {
        await db.customStatement(sql);
        await expectLater(journal.read(), _refuses, reason: sql);
        await expectLater(
          journal.reserve(expected: _initial, kind: _kind),
          _refuses,
        );
        expect(await _count(db, 'local_academic_transitions'), 1);
        await db.customStatement(
          'UPDATE local_academic_transitions SET id = 1, epoch = 0, phase = 0, kind = NULL, operation_id = NULL',
        );
      }
      await db.customStatement(
        'INSERT INTO local_academic_transitions (id, epoch, phase) VALUES (2, 0, 0)',
      );
      await expectLater(journal.read(), _refuses);
      await expectLater(
        journal.reserve(expected: _initial, kind: _kind),
        _refuses,
      );
      expect(await _count(db, 'local_academic_transitions'), 2);
      await db.customStatement('DELETE FROM local_academic_transitions');
      await expectLater(journal.read(), _refuses);
      await expectLater(
        journal.reserve(expected: _initial, kind: _kind),
        _refuses,
      );
      expect(await _count(db, 'local_academic_transitions'), 0);
    },
  );

  test('readback mismatch rolls back the whole CAS transaction', () async {
    await journal.read();
    await db.customStatement(
      '''CREATE TRIGGER synthetic_unexpected_change AFTER UPDATE ON local_academic_transitions
      BEGIN
        INSERT INTO sync_cursors (source, cursor_at) VALUES ('synthetic-trigger-row', 0);
        UPDATE local_academic_transitions SET epoch=0, phase=0, kind=NULL, operation_id=NULL WHERE id=1;
      END''',
    );
    await expectLater(
      journal.reserve(expected: _initial, kind: _kind),
      _refuses,
    );
    expect(await journal.read(), _initial);
    expect(await _count(db, 'sync_cursors'), 0);
  });

  test(
    'true captured v12 schema upgrades preserving exact nine nonempty old tables',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'classsync-v12-journal-',
      );
      final file = File('${dir.path}/synthetic.sqlite');
      ClassSyncDatabase? migrated;
      try {
        migrated = await _openV12Fixture(file);
        expect(await LocalAcademicTransitionJournal(migrated).read(), _initial);
        expect(
          (await migrated.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          13,
        );
        await _assertFixtureRetained(migrated);
        final reserved = await LocalAcademicTransitionJournal(
          migrated,
        ).reserve(expected: _initial, kind: _kind);
        await migrated.close();
        migrated = ClassSyncDatabase(NativeDatabase(file));
        final reopened = LocalAcademicTransitionJournal(migrated);
        expect(await reopened.read(), reserved.state);
        await _assertFixtureRetained(migrated);
        await expectLater(reopened.start(reserved), _refuses);
        expect(await reopened.cancelReservation(reserved.state), _state(2));
        await _assertFixtureRetained(migrated);
      } finally {
        await migrated?.close();
        await dir.delete(recursive: true);
      }
    },
  );

  for (final version in [1, 2, 3, 5]) {
    test(
      'historical v$version migrates forward through v13 without losing existing work',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'classsync-v$version-journal-',
        );
        final file = File('${dir.path}/synthetic.sqlite');
        ClassSyncDatabase? migrated;
        try {
          migrated = await _openV12Fixture(file, initialVersion: version);
          expect(
            await LocalAcademicTransitionJournal(migrated).read(),
            _initial,
          );
          expect(
            (await migrated.customSelect('PRAGMA user_version').getSingle())
                .read<int>('user_version'),
            13,
          );
          expect(
            (await migrated.readJob('synthetic-job'))?.title,
            'Synthetic lecture',
          );
          expect((await migrated.readSettings()).setupComplete, isTrue);
          expect((await migrated.readSettings()).displayName, isEmpty);
          expect(
            (await migrated.readSubjects()).single.notionId,
            'synthetic-subject',
          );
          expect(
            (await migrated.readCursor(
              'synthetic-cursor',
            ))?.millisecondsSinceEpoch,
            DateTime.utc(2026, 12, 25).millisecondsSinceEpoch,
          );
          expect(await _count(migrated, 'classification_corrections'), 1);
          expect(await _count(migrated, 'job_events'), 1);
          expect(await _count(migrated, 'academic_snapshot_checkpoints'), 0);
          expect(
            await _count(migrated, 'academic_cache_records'),
            version >= 5 ? 2 : 0,
          );
          expect(
            await _count(migrated, 'academic_change_records'),
            version >= 5 ? 1 : 0,
          );
        } finally {
          await migrated?.close();
          await dir.delete(recursive: true);
        }
      },
    );
  }

  for (final version in [0, 1, 11, 12]) {
    for (final atVersionAssignment in [false, true]) {
      final stage = atVersionAssignment
          ? 'after physical marker assignment'
          : 'at journal seed';
      test(
        'v$version failure $stage rolls back whole migration, exact ordinary retry',
        () async {
          final dir = await Directory.systemTemp.createTemp(
            'classsync-v$version-failed-migration-',
          );
          final file = File('${dir.path}/synthetic.sqlite');
          ClassSyncDatabase? connection;
          try {
            final before = <String, Object?>{};
            connection = await _openSyntheticMigration(
              file,
              version,
              before,
              atVersionAssignment
                  ? _FailAfterVersionAssignmentDatabase.new
                  : _FailInitialMarkerDatabase.new,
            );
            await expectLater(
              LocalAcademicTransitionJournal(connection).read(),
              _refuses,
            );
            final failed = connection;
            expect(
              failed is _FailAfterVersionAssignmentDatabase
                  ? failed.reached
                  : (failed as _FailInitialMarkerDatabase).reached,
              isTrue,
            );
            expect(before['version'], version);
            await connection.close();
            final afterFailure = <String, Object?>{};
            connection = ClassSyncDatabase(
              NativeDatabase(
                file,
                setup: (raw) {
                  _captureRaw(afterFailure)(raw);
                  expect(
                    afterFailure,
                    before,
                    reason:
                        'DDL, all old rows, sequence and physical marker unchanged',
                  );
                  expect(
                    raw.select(
                      "SELECT name FROM sqlite_master WHERE name='local_academic_transitions'",
                    ),
                    isEmpty,
                  );
                },
              ),
            );
            expect(
              await LocalAcademicTransitionJournal(connection).read(),
              _initial,
            );
            expect(afterFailure, before);
            expect(
              (await connection.customSelect('PRAGMA user_version').getSingle())
                  .read<int>('user_version'),
              13,
            );
            await _assertOldRowsRetained(connection, before);
            if (version == 12) await _assertFixtureRetained(connection);
            if (version > 0) {
              expect(
                (await connection.readJob('synthetic-job'))?.title,
                'Synthetic lecture',
              );
            }
            expect(await _count(connection, 'local_academic_transitions'), 1);
          } finally {
            await connection?.close();
            await dir.delete(recursive: true);
          }
        },
      );
    }
    test(
      'v$version callback commit already has v13 before Drift repeats marker; reopen safe',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'classsync-v$version-post-commit-',
        );
        final file = File('${dir.path}/synthetic.sqlite');
        ClassSyncDatabase? connection;
        try {
          final before = <String, Object?>{};
          final failed =
              await _openSyntheticMigration(
                    file,
                    version,
                    before,
                    _FailAfterMigrationCallbackDatabase.new,
                  )
                  as _FailAfterMigrationCallbackDatabase;
          connection = failed;
          await expectLater(
            LocalAcademicTransitionJournal(connection).read(),
            _refuses,
          );
          expect(failed.reached, isTrue);
          await connection.close();
          var observed = false;
          connection = ClassSyncDatabase(
            NativeDatabase(
              file,
              setup: (raw) {
                expect(
                  raw.select('PRAGMA user_version').single['user_version'],
                  13,
                  reason:
                      'physical marker shares migration commit, no pre-stamp window',
                );
                final marker = raw
                    .select(
                      'SELECT id, epoch, phase, kind, operation_id FROM local_academic_transitions',
                    )
                    .single;
                expect(marker['id'], 1);
                expect(marker['epoch'], 0);
                expect(marker['phase'], 0);
                expect(marker['kind'], null);
                expect(marker['operation_id'], null);
                observed = true;
              },
            ),
          );
          expect(
            await LocalAcademicTransitionJournal(connection).read(),
            _initial,
          );
          expect(observed, isTrue);
          await _assertOldRowsRetained(connection, before);
          if (version == 12) await _assertFixtureRetained(connection);
          if (version > 0) {
            expect(
              (await connection.readJob('synthetic-job'))?.title,
              'Synthetic lecture',
            );
          }
        } finally {
          await connection?.close();
          await dir.delete(recursive: true);
        }
      },
    );
  }

  for (final version in [0, 1]) {
    test(
      'v$version delayed first-open callback does not replay migration or reseed concurrent winner',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'classsync-v$version-concurrent-migration-',
        );
        final file = File('${dir.path}/synthetic.sqlite');
        _PauseBeforeMigrationDatabase? first;
        ClassSyncDatabase? second;
        Future<LocalAcademicTransitionState>? opening;
        try {
          final before = <String, Object?>{};
          first =
              await _openSyntheticMigration(
                    file,
                    version,
                    before,
                    _PauseBeforeMigrationDatabase.new,
                  )
                  as _PauseBeforeMigrationDatabase;
          final a = LocalAcademicTransitionJournal(first);
          opening = a.read();
          // Install error handler immediately so a failing callback never becomes an unhandled future.
          final resumed = expectLater(
            opening,
            completion(isA<LocalAcademicTransitionState>()),
          );
          await first.entered.future.timeout(const Duration(seconds: 5));
          second = ClassSyncDatabase(NativeDatabase(file));
          final b = LocalAcademicTransitionJournal(second);
          expect(await b.read(), _initial);
          final reserved = await b.reserve(expected: _initial, kind: _kind);
          final started = await b.start(reserved);
          first.resume.complete();
          await resumed;
          expect(await opening, started.state);
          expect(await a.read(), started.state);
          expect(await b.read(), started.state);
          await _assertOldRowsRetained(first, before);
          await expectLater(a.acknowledgeCompleted(started), _refuses);
          expect(await b.acknowledgeCompleted(started), _state(3));
        } finally {
          if (first != null && !first.resume.isCompleted) {
            first.resume.complete();
          }
          if (opening != null) {
            try {
              await opening;
            } catch (_) {}
          }
          await second?.close();
          await first?.close();
          await dir.delete(recursive: true);
        }
      },
    );
  }

  test(
    'interrupted version-marker update preserves pending or missing journal, no reseed',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'classsync-v13-interrupted-',
      );
      final file = File('${dir.path}/synthetic.sqlite');
      ClassSyncDatabase? migrated;
      try {
        migrated = await _openV12Fixture(file);
        var local = LocalAcademicTransitionJournal(migrated);
        final reservation = await local.reserve(
          expected: await local.read(),
          kind: _kind,
        );
        final started = await local.start(reservation);
        await migrated.customStatement('PRAGMA user_version = 12');
        await migrated.close();
        migrated = ClassSyncDatabase(NativeDatabase(file));
        local = LocalAcademicTransitionJournal(migrated);
        expect(await local.read(), started.state);
        await expectLater(local.acknowledgeCompleted(started), _refuses);
        await expectLater(local.cancelReservation(started.state), _refuses);
        await _assertFixtureRetained(migrated);
        await migrated.customStatement(
          'DELETE FROM local_academic_transitions',
        );
        await migrated.customStatement('PRAGMA user_version = 12');
        await migrated.close();
        migrated = ClassSyncDatabase(NativeDatabase(file));
        local = LocalAcademicTransitionJournal(migrated);
        await expectLater(local.read(), _refuses);
        expect(await _count(migrated, 'local_academic_transitions'), 0);
        await _assertFixtureRetained(migrated);
        await migrated.close();
        migrated = ClassSyncDatabase(NativeDatabase(file)); // actual v13 reopen
        await expectLater(
          LocalAcademicTransitionJournal(migrated).read(),
          _refuses,
        );
        expect(await _count(migrated, 'local_academic_transitions'), 0);
      } finally {
        await migrated?.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'negative historical marker refuses reopening instead of guessing a migration',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'classsync-journal-invalid-version-',
      );
      final file = File('${dir.path}/synthetic.sqlite');
      ClassSyncDatabase? connection;
      try {
        final before = <String, Object?>{};
        connection = await _openV12Fixture(
          file,
          initialVersion: 1,
          beforeMigration: (raw) {
            raw.execute('PRAGMA user_version = -1');
            _captureRaw(before)(raw);
          },
        );
        await expectLater(
          LocalAcademicTransitionJournal(connection).read(),
          _refuses,
        );
        expect(before['version'], -1);
        await connection.close();
        final after = <String, Object?>{};
        connection = ClassSyncDatabase(
          NativeDatabase(file, setup: _captureRaw(after)),
        );
        await expectLater(
          LocalAcademicTransitionJournal(connection).read(),
          _refuses,
        );
        expect(
          after,
          before,
          reason: 'negative marker, old DDL and all rows unchanged',
        );
      } finally {
        await connection?.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'future schema reopen refuses downgrade; physical version and all prior rows retained',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'classsync-journal-future-',
      );
      final file = File('${dir.path}/synthetic.sqlite');
      ClassSyncDatabase? connection;
      try {
        final fixture =
            jsonDecode(
                  await File(
                    'test/fixtures/local_academic_admission_schema_v12.json',
                  ).readAsString(),
                )
                as Map<String, dynamic>;
        connection = await _openV12Fixture(file);
        final local = LocalAcademicTransitionJournal(connection);
        final reserved = await local.reserve(
          expected: await local.read(),
          kind: _kind,
        );
        final started = await local.start(reserved);
        await connection.customStatement('PRAGMA user_version = 14');
        await connection.close();
        // Observe actual raw SQLite content before each attempted migrations.
        // Two failed opens prove the first did not rewrite or downgrade it.
        for (var attempt = 0; attempt < 2; attempt++) {
          var observed = false;
          connection = ClassSyncDatabase(
            NativeDatabase(
              file,
              setup: (raw) {
                expect(
                  raw.select('PRAGMA user_version').single['user_version'],
                  14,
                );
                final marker = raw
                    .select('SELECT * FROM local_academic_transitions')
                    .single;
                expect(marker['id'], 1);
                expect(marker['epoch'], started.state.epoch);
                expect(marker['phase'], started.state.phase.code);
                expect(marker['kind'], started.state.kind!.code);
                expect(
                  marker['operation_id'],
                  started.state.operationId!.codeUnits,
                );
                for (final item in fixture['tables'] as List) {
                  final t = item as Map<String, dynamic>;
                  final name = t['name'] as String;
                  expect(
                    raw.select("SELECT sql FROM sqlite_master WHERE name = ?", [
                      name,
                    ]).single['sql'],
                    t['sql'],
                  );
                  expect(
                    raw
                        .select('SELECT * FROM "$name" ORDER BY rowid')
                        .map((r) => Map<String, Object?>.from(r))
                        .toList(),
                    t['rows'],
                  );
                }
                observed = true;
              },
            ),
          );
          await expectLater(
            LocalAcademicTransitionJournal(connection).read(),
            _refuses,
          );
          expect(observed, isTrue);
          await connection.close();
          connection = null;
        }
      } finally {
        await connection?.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'two real connections: one reserve winner, cancel wins then start wins, reopen started',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'classsync-journal-race-',
      );
      final file = File('${dir.path}/synthetic.sqlite');
      final first = ClassSyncDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            raw.execute('PRAGMA journal_mode=WAL');
            raw.execute('PRAGMA busy_timeout=1000');
          },
        ),
      );
      ClassSyncDatabase? second;
      try {
        final a = LocalAcademicTransitionJournal(first);
        expect(await a.read(), _initial);
        second = ClassSyncDatabase(
          NativeDatabase(
            file,
            setup: (raw) {
              raw.execute('PRAGMA busy_timeout=1000');
            },
          ),
        );
        final b = LocalAcademicTransitionJournal(second);
        expect(await b.read(), _initial);
        final candidates = await Future.wait([
          _refusalOr(a.reserve(expected: _initial, kind: _kind)),
          _refusalOr(
            b.reserve(
              expected: _initial,
              kind: LocalAcademicTransitionKind.joinAccount,
            ),
          ),
        ]);
        expect(
          candidates.whereType<LocalAcademicReservedTransition>().length,
          1,
        );
        final winner = candidates
            .whereType<LocalAcademicReservedTransition>()
            .single;
        final owner = candidates.first != null ? a : b;
        final other = candidates.first != null ? b : a;
        expect(await a.read(), winner.state);
        expect(await b.read(), winner.state);
        expect(await other.cancelReservation(winner.state), _state(2));
        await expectLater(owner.start(winner), _refuses);
        final reserve = await a.reserve(expected: _state(2), kind: _kind);
        final started = await a.start(reserve);
        await expectLater(b.cancelReservation(reserve.state), _refuses);
        await expectLater(b.cancelReservation(started.state), _refuses);
        await expectLater(b.acknowledgeCompleted(started), _refuses);
        expect(await b.read(), started.state);
        await second.close();
        second = ClassSyncDatabase(NativeDatabase(file));
        final reopened = LocalAcademicTransitionJournal(second);
        expect(await reopened.read(), started.state);
        await expectLater(reopened.acknowledgeCompleted(started), _refuses);
        await expectLater(reopened.start(reserve), _refuses);
        await expectLater(
          reopened.reserve(expected: started.state, kind: _kind),
          _refuses,
        );
        expect(await a.acknowledgeCompleted(started), _state(5));
        expect(await reopened.read(), _state(5));
      } finally {
        await second?.close();
        await first.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'real WAL write reservation blocks other journal without partial changes',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'classsync-journal-busy-',
      );
      final file = File('${dir.path}/synthetic.sqlite');
      final first = ClassSyncDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            raw.execute('PRAGMA journal_mode=WAL');
          },
        ),
      );
      ClassSyncDatabase? second;
      try {
        final a = LocalAcademicTransitionJournal(first);
        expect(await a.read(), _initial);
        second = ClassSyncDatabase(
          NativeDatabase(
            file,
            setup: (raw) {
              raw.execute('PRAGMA busy_timeout=0');
            },
          ),
        );
        final b = LocalAcademicTransitionJournal(second);
        expect(await b.read(), _initial);
        final entered = Completer<void>();
        final release = Completer<void>();
        final holder = first.transaction(() async {
          await first.customStatement(
            'UPDATE local_academic_transitions SET epoch = 1 WHERE id = 1',
          );
          entered.complete();
          await release.future;
          throw StateError('synthetic rollback');
        });
        final observedHolder = expectLater(holder, throwsStateError);
        await entered.future;
        try {
          await expectLater(
            b.reserve(expected: _initial, kind: _kind),
            _refuses,
          );
          expect(await b.read(), _initial);
        } finally {
          release.complete();
          await observedHolder;
        }
        expect(await a.read(), _initial);
        final reserved = await b.reserve(expected: _initial, kind: _kind);
        expect(await a.read(), reserved.state);
      } finally {
        await second?.close();
        await first.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
