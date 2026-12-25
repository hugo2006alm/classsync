import 'dart:convert';
import 'dart:io';

import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/database/local_academic_backup_reader.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_backup_projection.dart';
import 'package:classsync/domain/academic/local_academic_restore_comparison.dart';
import 'package:classsync/domain/academic/local_academic_restore_decisions.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2027, 1, 1);
const _excludedSentinel = 'synthetic-excluded-payload-sentinel';
final _moment = DateTime.utc(2027, 1, 3, 10, 30);

AcademicRecord _evaluation({
  String id = 'manual-eval',
  DateTime? start,
  String title = 'Avaliação sintética 📚',
  String? hint = 'hint-only',
}) {
  final event = EvaluationEvent(
    externalId: id,
    title: title,
    type: 'Evaluation',
    start: start ?? _moment,
    subjectName: 'Disciplina sintética',
    subjectId: hint,
    reminderMinutes: 0,
    provenance: [
      AcademicProvenance(source: AcademicSource.manual, externalId: id),
    ],
  );
  return AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.evaluation,
      id,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.evaluation,
    externalId: id,
    title: event.title,
    subjectId: event.subjectId,
    startsAt: event.start,
    payload: event.toJson(),
    syncedAt: _now,
  );
}

AcademicRecord _grade({String id = 'manual-grade'}) {
  final grade = GradeComponent(
    externalId: id,
    subjectName: 'Disciplina sintética',
    name: 'Teste sintético',
    source: GradeValueSource.manual,
    value: -0.0,
    weight: 0.125,
    minimum: 8,
  );
  return AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.grade,
      id,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.grade,
    externalId: id,
    title: '${grade.subjectName} · ${grade.name}',
    payload: grade.toJson(),
    syncedAt: _now,
  );
}

AcademicRecord _task(
  int n, {
  String? id,
  String lectureId = '',
  String? subjectId,
  DateTime? due,
  String description = 'Ação 📚',
}) {
  final externalId =
      id ??
      'local-task-00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';
  final task = LectureTask(
    id: externalId,
    title: 'Tarefa sintética',
    description: description,
    subjectName: 'Disciplina',
    subjectId: subjectId,
    sourceLectureId: lectureId,
    sourceLectureTitle: lectureId.isEmpty ? '' : 'Aula',
    confidence: LectureActionConfidence.certain,
    supportingSegment: lectureId.isEmpty ? '' : _excludedSentinel,
    status: LectureTaskStatus.pending,
    dueAt: due,
  );
  return AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.lectureTask,
      externalId,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.lectureTask,
    externalId: externalId,
    title: task.title,
    subjectId: subjectId,
    startsAt: due,
    payload: {...task.toJson(), 'userEdited': true},
    syncedAt: _now,
  );
}

AcademicRecord _excluded(
  AcademicSource source,
  AcademicRecordKind kind,
  int n,
) {
  final id = 'excluded-$n';
  return AcademicRecord(
    key: AcademicRecord.keyFor(source, kind, id),
    source: source,
    kind: kind,
    externalId: id,
    title: _excludedSentinel,
    payload: {'excluded': _excludedSentinel},
    syncedAt: _now,
  );
}

AcademicCacheRecordsCompanion _seed(
  AcademicRecord row, {
  String? rawSource,
  String? rawKind,
  String? rawKey,
  String? rawPayload,
  String? title,
}) => AcademicCacheRecordsCompanion.insert(
  recordKey: rawKey ?? row.key,
  source: rawSource ?? row.source.name,
  kind: rawKind ?? row.kind.name,
  externalId: row.externalId,
  title: title ?? row.title,
  subjectId: Value(row.subjectId),
  startsAt: Value(row.startsAt),
  endsAt: Value(row.endsAt),
  payloadJson: rawPayload ?? jsonEncode(row.payload),
  fingerprint: _excludedSentinel,
  changedFieldsJson: const Value(_excludedSentinel),
  syncedAt: row.syncedAt,
);

/// Observe query shape/results, not their data. No user account or real DB.
final class _ReadAudit extends QueryInterceptor {
  bool active = false;
  final sql = <String>[];
  final keys = <Set<String>>[];
  final sizes = <int>[];
  bool returnedExcludedPayload = false;
  int writeCount = 0;
  int transactionCount = 0;
  bool refuseNativeJson = false;
  bool refuseInventory = false;
  Future<void> Function()? beforeInventory;

  void start() {
    active = true;
    sql.clear();
    keys.clear();
    sizes.clear();
    returnedExcludedPayload = false;
    writeCount = 0;
    transactionCount = 0;
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    if (active) transactionCount++;
    return super.beginTransaction(parent);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (active) {
      sql.add(statement);
      if (statement.contains('WITH incoming_keys')) {
        if (refuseInventory) throw StateError(_excludedSentinel);
        final before = beforeInventory;
        beforeInventory = null;
        if (before != null) await before();
      }
      if (refuseNativeJson && statement.contains('json_valid')) {
        // Simulate native JSON capability failure without any fallback query.
        throw StateError(_excludedSentinel);
      }
    }
    final rows = await executor.runSelect(statement, args);
    if (active) {
      keys.add(rows.expand((row) => row.keys).toSet());
      sizes.add(rows.length);
      returnedExcludedPayload |= rows.any(
        (row) => row.values.any(
          (value) =>
              (value is String && value.contains(_excludedSentinel)) ||
              (value is Uint8List &&
                  utf8
                      .decode(value, allowMalformed: true)
                      .contains(_excludedSentinel)),
        ),
      );
    }
    return rows;
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writeCount++;
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writeCount++;
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writeCount++;
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    if (active) writeCount++;
    return super.runBatched(executor, statements);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active &&
        RegExp(
          r'^\s*(INSERT|UPDATE|DELETE|REPLACE|CREATE|DROP|ALTER)',
          caseSensitive: false,
        ).hasMatch(statement)) {
      writeCount++;
    }
    return super.runCustom(executor, statement, args);
  }
}

void main() {
  late ClassSyncDatabase db;
  late _ReadAudit audit;
  late LocalAcademicBackupReader reader;

  setUp(() async {
    audit = _ReadAudit();
    db = ClassSyncDatabase(NativeDatabase.memory().interceptWith(audit));
    await db.initialize();
    reader = LocalAcademicBackupReader(db);
  });

  tearDown(() async {
    audit.active = false;
    await db.close();
  });

  Future<void> seed(List<AcademicCacheRecordsCompanion> fixtures) =>
      db.batch((b) => b.insertAll(db.academicCacheRecords, fixtures));

  Future<LocalAcademicBackupProjection> read() async {
    audit.start();
    try {
      return await reader.readSnapshot();
    } finally {
      audit.active = false;
      expect(audit.writeCount, 0);
      expect(audit.transactionCount, 1);
    }
  }

  Future<LocalAcademicRestoreTargetInventory> inventory(
    LocalAcademicBackupPayload incoming,
  ) async {
    audit.start();
    try {
      return await reader.readRestoreTargetInventory(incoming);
    } finally {
      audit.active = false;
      expect(audit.writeCount, 0);
      expect(audit.transactionCount, 1);
      expect(audit.returnedExcludedPayload, isFalse);
    }
  }

  LocalAcademicBackupPayload portable(List<AcademicRecord> rows) =>
      LocalAcademicBackupProjection.fromSuppliedRows(rows).payload;

  Future<void> refuse() async {
    await expectLater(
      read(),
      throwsA(
        isA<FormatException>()
            .having((e) => e.source, 'no input source', isNull)
            .having(
              (e) => e.toString(),
              'no private values',
              isNot(contains(_excludedSentinel)),
            ),
      ),
    );
  }

  test(
    'physical excluded collision must not be offered as a safe addition',
    () async {
      final candidate = _evaluation(id: 'incoming-collision', hint: null);
      final incoming = LocalAcademicBackupProjection.fromSuppliedRows([
        candidate,
      ]).payload;
      // The existing writer accepts record.key independently of the row source/id.
      await db.upsertAcademicRecord(
        AcademicRecord(
          key: candidate.key,
          source: AcademicSource.portal,
          kind: AcademicRecordKind.evaluation,
          externalId: _excludedSentinel,
          title: _excludedSentinel,
          payload: {'excluded': _excludedSentinel},
          syncedAt: _now,
        ),
      );
      final observed = await inventory(incoming);
      expect(observed.target.includedRecords, 0);
      expect(observed.target.excludedImportedRows, {AcademicSource.portal: 1});
      expect(observed.availableAdditionSlots, 1000);
      expect(observed.blockedIdentities, {
        (LocalAcademicRestoreKind.evaluation, candidate.externalId),
      });
      expect(() => observed.blockedIdentities.clear(), throwsUnsupportedError);
      expect(audit.keys.last, {'slot', 'occupancy'});
      final comparison = LocalAcademicRestoreComparison.compare(
        target: observed.target.payload,
        incoming: incoming,
      );
      expect(
        comparison.entries.single.status,
        LocalAcademicRestoreStatus.incomingOnly,
      );
      // The portable projection alone says incomingOnly. Supply the actual
      // physical inventory to the descriptive choice validator.
      final boundary = LocalAcademicRestoreBoundary(
        scope: LocalAcademicRestoreScopeMarker(),
        eligibleLocalWorkspace: true,
        verifiedSubjectIds: {},
        blockedIdentities: observed.blockedIdentities,
        availableAdditionSlots: observed.availableAdditionSlots,
      );
      expect(
        () => LocalAcademicRestoreReviewedChoices.validate(
          reviewedTarget: observed.target.payload,
          reviewedIncoming: incoming,
          reviewedBoundary: boundary,
          recheckedTarget: observed.target.payload,
          recheckedIncoming: incoming,
          recheckedBoundary: boundary,
          proposedChoices: [
            LocalAcademicRestoreChoice(
              kind: LocalAcademicRestoreKind.evaluation,
              id: candidate.externalId,
              choice: LocalAcademicRestoreChoiceKind.addIncoming,
              subject: const LocalAcademicRestoreSubjectChoice.leaveUnlinked(),
            ),
          ],
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'inventory checks exact kind/key not names or excluded source IDs',
    () async {
      final existing = _grade(id: 'shared-kind-id');
      final collidingEvaluation = _evaluation(id: 'shared-kind-id', hint: null);
      final collidingGrade = _grade(id: 'grade_A-123');
      final collidingTask = _task(7);
      final freeEvaluation = _evaluation(id: 'same-provider-external-id');
      final freeTask = _task(8);
      await seed([
        _seed(existing),
        _seed(
          _excluded(AcademicSource.portal, AcademicRecordKind.grade, 1),
          rawKey: collidingEvaluation.key,
          rawPayload: 'invalid $_excludedSentinel${'x' * 100000}',
        ),
        _seed(
          _excluded(
            AcademicSource.manual,
            AcademicRecordKind.reminderPreference,
            2,
          ),
          rawKey: collidingGrade.key,
          rawPayload: _excludedSentinel,
        ),
        _seed(
          _excluded(AcademicSource.moodle, AcademicRecordKind.lectureTask, 3),
          rawKey: collidingTask.key,
          rawPayload: _excludedSentinel,
        ),
        _seed(
          AcademicRecord(
            key: AcademicRecord.keyFor(
              AcademicSource.portal,
              AcademicRecordKind.evaluation,
              freeEvaluation.externalId,
            ),
            source: AcademicSource.portal,
            kind: AcademicRecordKind.evaluation,
            externalId: freeEvaluation.externalId,
            title: _excludedSentinel,
            payload: {'excluded': _excludedSentinel},
            syncedAt: _now,
          ),
        ),
      ]);
      final result = await inventory(
        portable([
          existing,
          collidingEvaluation,
          collidingGrade,
          collidingTask,
          freeEvaluation,
          freeTask,
        ]),
      );
      expect(result.target.includedRecords, 1);
      expect(
        result.target.payload.manualGrades.single.toJson(),
        portable([existing]).manualGrades.single.toJson(),
      );
      expect(result.target.suppliedRows, 5);
      expect(result.availableAdditionSlots, 999);
      expect(result.blockedIdentities, {
        (LocalAcademicRestoreKind.evaluation, collidingEvaluation.externalId),
        (LocalAcademicRestoreKind.grade, collidingGrade.externalId),
        (LocalAcademicRestoreKind.task, collidingTask.externalId),
      });
      expect(audit.keys.last, {'slot', 'occupancy'});
      expect(audit.sizes.last, 6);
      expect(audit.sql.last, isNot(contains('payload_json')));
      expect(audit.sql.last, isNot(contains('title')));
    },
  );

  test(
    'raw BLOB key alias blocks candidate and ambiguous double match refuses',
    () async {
      final candidate = _evaluation(id: 'blob-alias');
      await seed([
        _seed(
          _excluded(AcademicSource.portal, AcademicRecordKind.evaluation, 1),
          rawKey: candidate.key,
        ),
      ]);
      await db.customStatement(
        'UPDATE academic_cache_records SET record_key = CAST(record_key AS BLOB) WHERE record_key = ?',
        [candidate.key],
      );
      final incoming = portable([candidate]);
      final result = await inventory(incoming);
      expect(result.target.includedRecords, 0);
      expect(result.blockedIdentities, {
        (LocalAcademicRestoreKind.evaluation, candidate.externalId),
      });
      await seed([_seed(candidate)]);
      await expectLater(inventory(incoming), throwsFormatException);
    },
  );

  test(
    'unknown target categories and driver errors refuse without raw output',
    () async {
      final candidate = _task(5);
      final incoming = portable([candidate]);
      final refusal = throwsA(
        isA<FormatException>()
            .having((e) => e.source, 'no input source', isNull)
            .having(
              (e) => e.toString(),
              'no private values',
              isNot(contains(_excludedSentinel)),
            ),
      );
      await seed([
        _seed(
          _excluded(AcademicSource.portal, AcademicRecordKind.evaluation, 1),
          rawSource: _excludedSentinel,
        ),
      ]);
      await expectLater(inventory(incoming), refusal);
      expect(audit.sql.length, 1);
      await db.delete(db.academicCacheRecords).go();
      audit.refuseInventory = true;
      await expectLater(inventory(incoming), refusal);
      expect(audit.sql.last, contains('WITH incoming_keys'));
    },
  );

  test(
    'empty incoming and maximum payload use bounded occupancy queries',
    () async {
      final empty = await inventory(portable([]));
      expect(empty.blockedIdentities, isEmpty);
      expect(empty.availableAdditionSlots, 1000);
      expect(audit.sql.length, 2);
      final candidates = List.generate(
        1000,
        (i) => _task(i + 1, description: ''),
      );
      // Occupied first/last records in several parameter batches.
      final selected = [
        candidates[0],
        candidates[199],
        candidates[200],
        candidates[999],
      ];
      await seed([
        for (var i = 0; i < selected.length; i++)
          _seed(
            _excluded(AcademicSource.portal, AcademicRecordKind.lectureTask, i),
            rawKey: selected[i].key,
          ),
      ]);
      final result = await inventory(portable(candidates));
      expect(result.blockedIdentities, {
        for (final item in selected)
          (LocalAcademicRestoreKind.task, item.externalId),
      });
      expect(audit.sql.length, 7);
      expect(audit.keys.skip(2), everyElement({'slot', 'occupancy'}));
      expect(audit.sizes.skip(2), everyElement(200));
    },
  );

  test(
    'independent WAL writer cannot split inventory; recheck sees later hidden collision',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'classsync-inventory-synthetic-',
      );
      final file = File('${dir.path}/cache.sqlite');
      final priorWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      // These are intentionally independent NativeDatabase connections.
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final writer = ClassSyncDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            raw.execute('PRAGMA journal_mode=WAL');
            raw.execute('PRAGMA busy_timeout=1000');
          },
        ),
      );
      final fileAudit = _ReadAudit();
      final observer = ClassSyncDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            raw.execute('PRAGMA busy_timeout=1000');
          },
        ).interceptWith(fileAudit),
      );
      try {
        await writer.initialize();
        await observer.initialize();
        final candidate = _evaluation(id: 'concurrent-candidate');
        final excluded = _excluded(
          AcademicSource.portal,
          AcademicRecordKind.evaluation,
          1,
        );
        final input = portable([candidate]);
        final fileReader = LocalAcademicBackupReader(observer);
        var writeContended = false;
        fileAudit.beforeInventory = () async {
          // Pinned Drift NativeDatabase uses BEGIN IMMEDIATE even for
          // application-level read-only transactions. Actual WAL contention
          // is expected: a second connection cannot commit between these reads.
          try {
            await writer
                .into(writer.academicCacheRecords)
                .insert(_seed(excluded, rawKey: candidate.key));
          } catch (error) {
            expect(error.toString(), contains('database is locked'));
            writeContended = true;
          }
        };
        fileAudit.start();
        final prior = await fileReader.readRestoreTargetInventory(input);
        fileAudit.active = false;
        expect(writeContended, isTrue);
        expect(fileAudit.transactionCount, 1);
        expect(fileAudit.writeCount, 0);
        expect(prior.target.suppliedRows, 0);
        expect(prior.blockedIdentities, isEmpty);
        // After the read transaction completes this same other connection
        // can commit. A fresh read detects the collision, though the portable
        // projection and record count headroom have not changed.
        await writer
            .into(writer.academicCacheRecords)
            .insert(_seed(excluded, rawKey: candidate.key));
        final after = await fileReader.readRestoreTargetInventory(input);
        expect(after.target.suppliedRows, 1);
        expect(after.blockedIdentities, {
          (LocalAcademicRestoreKind.evaluation, candidate.externalId),
        });
        expect(after.target.payload.toJson(), prior.target.payload.toJson());
        expect(after.availableAdditionSlots, prior.availableAdditionSlots);
        final scope = LocalAcademicRestoreScopeMarker();
        LocalAcademicRestoreBoundary boundary(
          LocalAcademicRestoreTargetInventory observation,
        ) => LocalAcademicRestoreBoundary(
          scope: scope,
          eligibleLocalWorkspace:
              true, // Synthetic choice check, not admission.
          verifiedSubjectIds: {},
          blockedIdentities: observation.blockedIdentities,
          availableAdditionSlots: observation.availableAdditionSlots,
        );
        expect(
          () => LocalAcademicRestoreReviewedChoices.requireCurrentReview(
            reviewedTarget: prior.target.payload,
            reviewedIncoming: input,
            reviewedBoundary: boundary(prior),
            recheckedTarget: after.target.payload,
            recheckedIncoming: input,
            recheckedBoundary: boundary(after),
          ),
          throwsFormatException,
        );
      } finally {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = priorWarning;
        fileAudit.active = false;
        await observer.close();
        await writer.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'empty snapshot is coherent and requires no native JSON payload query',
    () async {
      audit.refuseNativeJson = true;
      final result = await read();
      expect(result.suppliedRows, 0);
      expect(result.includedRecords, 0);
      expect(result.excludedRecords, 0);
      expect(audit.sql.length, 2);
    },
  );

  test(
    'unavailable native JSON capability fails closed without legacy fallback',
    () async {
      await seed([_seed(_evaluation())]);
      audit.refuseNativeJson = true;
      await refuse();
      expect(audit.sql.length, 3);
      expect(audit.sql.last, contains('json_tree'));
      expect(audit.returnedExcludedPayload, isFalse);
    },
  );

  test(
    'actual read matches supplied projection; excluded malformed payloads never materialize',
    () async {
      final eval = _evaluation(id: 'shared-kind-id');
      final grade = _grade(id: 'shared-kind-id');
      final task = _task(1, due: _moment);
      final derived = _task(
        2,
        id: 'derived-task',
        lectureId: 'synthetic-lecture',
      );
      final excluded = [
        _excluded(AcademicSource.portal, AcademicRecordKind.evaluation, 1),
        _excluded(AcademicSource.moodle, AcademicRecordKind.lectureTask, 2),
        _excluded(AcademicSource.fuc, AcademicRecordKind.grade, 3),
        _excluded(
          AcademicSource.manual,
          AcademicRecordKind.reminderPreference,
          4,
        ),
      ];
      await seed([
        _seed(
          eval,
          rawPayload: const JsonEncoder.withIndent('  ').convert(eval.payload),
        ),
        _seed(grade),
        _seed(task),
        _seed(derived),
        for (final row in excluded)
          _seed(row, rawPayload: 'not JSON $_excludedSentinel${'x' * 100000}'),
      ]);
      final expected = LocalAcademicBackupProjection.fromSuppliedRows([
        eval,
        grade,
        task,
        derived,
        ...excluded,
      ]);
      final actual = await read();
      expect(actual.payload.toJson(), expected.payload.toJson());
      expect(actual.suppliedRows, 8);
      expect(actual.includedRecords, 3);
      expect(actual.excludedImportedRows, expected.excludedImportedRows);
      expect(actual.excludedOtherManualRows, expected.excludedOtherManualRows);
      expect(actual.excludedDerivedTasks, 1);
      expect(audit.returnedExcludedPayload, isFalse);
      expect(audit.sql.length, 4);
      expect(audit.sql.first, isNot(contains('payload_json')));
      expect(audit.keys.first, {'known_source', 'known_kind'});
      expect(audit.sql[1], contains("WHERE source = 'manual'"));
      expect(audit.keys[1], isNot(contains('payload_json')));
      expect(audit.keys[2], {'record_key', 'lecture_id'});
      expect(
        audit.sql[2],
        contains("WHERE source = 'manual' AND kind = 'lectureTask'"),
      );
      expect(audit.sql[3], contains("WHERE source = 'manual'"));
      expect(audit.sizes[3], 3);
      expect(audit.keys[3], contains('verified_payload'));
      expect(audit.keys[3], isNot(contains('fingerprint')));
      expect(audit.keys[3], isNot(contains('changed_fields_json')));
    },
  );

  test(
    'unknown raw source or kind refuses before inspecting any manual candidate',
    () async {
      for (final invalid in [
        _seed(_evaluation(), rawSource: 'unknown-$_excludedSentinel'),
        _seed(
          _excluded(AcademicSource.portal, AcademicRecordKind.evaluation, 1),
          rawKind: 'wrong-kind',
        ),
      ]) {
        await seed([invalid]);
        await refuse();
        expect(audit.sql.length, 1);
        expect(audit.returnedExcludedPayload, isFalse);
        await db.delete(db.academicCacheRecords).go();
      }
    },
  );

  test('exact 10000 classification rows, +1 refused before raw read', () async {
    await seed(
      List.generate(
        10000,
        (i) => _seed(
          _excluded(AcademicSource.portal, AcademicRecordKind.evaluation, i),
          rawPayload: _excludedSentinel,
        ),
      ),
    );
    final atBound = await read();
    expect(atBound.suppliedRows, 10000);
    expect(atBound.excludedRecords, 10000);
    expect(atBound.includedRecords, 0);
    expect(audit.sql.length, 2);
    expect(audit.returnedExcludedPayload, isFalse);
    final atBoundInventory = await inventory(portable([_evaluation()]));
    expect(atBoundInventory.availableAdditionSlots, 0);
    expect(atBoundInventory.blockedIdentities, isEmpty);
    await seed([
      _seed(
        _excluded(AcademicSource.portal, AcademicRecordKind.evaluation, 10000),
      ),
    ]);
    await refuse();
    expect(audit.sql.length, 1);
    expect(audit.sizes.single, 10001);
  });

  test(
    'exact 1000 eligible candidates, +1 fails before any payload materialization',
    () async {
      await seed(
        List.generate(1000, (i) => _seed(_task(i + 1, description: ''))),
      );
      final result = await read();
      expect(result.includedRecords, 1000);
      expect(
        audit.sql.length,
        7,
      ); // two classifications + five bounded batches.
      expect(audit.sizes.skip(2), everyElement(200));
      final atBoundInventory = await inventory(portable([_task(1001)]));
      expect(atBoundInventory.availableAdditionSlots, 0);
      expect(atBoundInventory.blockedIdentities, isEmpty);
      await seed([_seed(_task(1001))]);
      await refuse();
      expect(audit.sql.length, 2);
    },
  );

  String rawAtSize(AcademicRecord record, int bytes) {
    final raw = jsonEncode(record.payload);
    final padding =
        bytes -
        utf8.encode(raw).length -
        utf8.encode(record.title).length -
        utf8.encode(record.subjectId ?? '').length;
    assert(padding >= 0);
    return ' ' * padding + raw;
  }

  test(
    'raw candidate per-row bound accepted; +1 refused before JSON read',
    () async {
      final task = _task(1, description: 'x' * 4000);
      final bound = LocalAcademicBackupReader.maxEligibleRawRowBytes;
      await seed([_seed(task, rawPayload: rawAtSize(task, bound))]);
      final result = await read();
      expect(result.payload.localTasks.single.description.length, 4000);
      await db.delete(db.academicCacheRecords).go();
      await seed([_seed(task, rawPayload: rawAtSize(task, bound + 1))]);
      await refuse();
      expect(audit.sql.length, 2);
    },
  );

  test(
    'raw eligible aggregate exact 4MiB and +1 blocked before materialization',
    () async {
      final bound = LocalAcademicBackupReader.maxEligibleRawRowBytes;
      final count = LocalAcademicBackupReader.maxEligibleRawBytes ~/ bound;
      final tasks = List.generate(count, (i) => _task(i + 1));
      await seed(
        tasks
            .map((task) => _seed(task, rawPayload: rawAtSize(task, bound)))
            .toList(),
      );
      expect((await read()).includedRecords, count);
      await db.delete(db.academicCacheRecords).go();
      final last = _task(count + 1);
      await seed([
        for (final task in tasks)
          _seed(task, rawPayload: rawAtSize(task, bound)),
        _seed(last),
      ]);
      await refuse();
      expect(audit.sql.length, 2);
    },
  );

  test(
    'eligible malformed JSON, duplicate plain/escaped or nested keys are refused',
    () async {
      final eval = _evaluation();
      final canonical = jsonEncode(eval.payload);
      final duplicate = canonical.replaceFirst(
        '"externalId":"manual-eval"',
        '"externalId":"manual-eval","externalId":"manual-eval"',
      );
      final escapedDuplicate = canonical.replaceFirst(
        '"externalId":"manual-eval"',
        r'"externalId":"manual-eval","external\u0049d":"manual-eval"',
      );
      final nestedDuplicate = canonical.replaceFirst(
        '"source":"manual"',
        '"source":"manual","source":"manual"',
      );
      for (final raw in [
        duplicate,
        escapedDuplicate,
        nestedDuplicate,
        'bad $_excludedSentinel',
        '[]',
      ]) {
        expect(raw == canonical, isFalse);
        await seed([_seed(eval, rawPayload: raw)]);
        await refuse();
        expect(audit.returnedExcludedPayload, isFalse);
        await db.delete(db.academicCacheRecords).go();
      }
    },
  );

  test(
    'valid derived null/absent and exact linked subject proof; no derived evidence returned',
    () async {
      final absent = _task(1, id: 'derived-1', lectureId: 'lecture-a');
      final nullSubject = _task(2, id: 'derived-2', lectureId: 'lecture-b');
      final linked = _task(
        3,
        id: 'derived-3',
        lectureId: 'lecture-c',
        subjectId: 'synthetic-link',
      );
      await seed([
        _seed(
          absent,
          rawPayload: jsonEncode({...absent.payload}..remove('subjectId')),
        ),
        _seed(nullSubject),
        _seed(linked),
      ]);
      final result = await read();
      expect(result.excludedDerivedTasks, 3);
      expect(result.includedRecords, 0);
      expect(audit.keys.last, {'record_key', 'lecture_id'});
      expect(audit.returnedExcludedPayload, isFalse);
    },
  );

  test(
    'ambiguous derived metadata types, duplicates, identities and links refuse',
    () async {
      final task = _task(1, id: 'derived-1', lectureId: 'lecture-a');
      final raw = jsonEncode(task.payload);
      final duplicate = raw.replaceFirst(
        '"sourceLectureId":"lecture-a"',
        '"sourceLectureId":"lecture-a","sourceLectureId":"lecture-a"',
      );
      final escapedDuplicate = raw.replaceFirst(
        '"sourceLectureId":"lecture-a"',
        r'"sourceLectureId":"lecture-a","sourceLecture\u0049d":"lecture-a"',
      );
      final duplicateSubject = raw.replaceFirst(
        '"subjectId":null',
        '"subjectId":null,"subjectId":null',
      );
      final duplicateId = raw.replaceFirst(
        '"id":"derived-1"',
        '"id":"derived-1","id":"derived-1"',
      );
      final duplicateTitle = raw.replaceFirst(
        '"title":"Tarefa sintética"',
        '"title":"Tarefa sintética","title":"Tarefa sintética"',
      );
      for (final invalid in [
        _seed(task, rawPayload: duplicate),
        _seed(task, rawPayload: escapedDuplicate),
        _seed(task, rawPayload: duplicateSubject),
        _seed(task, rawPayload: duplicateId),
        _seed(task, rawPayload: duplicateTitle),
        _seed(
          task,
          rawPayload: jsonEncode({...task.payload}..remove('sourceLectureId')),
        ),
        for (final value in [
          '',
          ' lecture-a ',
          '\u00a0lecture-a',
          1,
          null,
          'lecture\u0000a',
        ])
          _seed(
            task,
            rawPayload: jsonEncode({...task.payload, 'sourceLectureId': value}),
          ),
        _seed(task, rawPayload: jsonEncode({...task.payload, 'id': 1})),
        _seed(task, rawPayload: jsonEncode({...task.payload, 'id': 'wrong'})),
        _seed(
          task,
          rawPayload: jsonEncode({
            ...task.payload,
            'id': 'derived-1\u0000suffix',
          }),
        ),
        _seed(
          task,
          rawPayload: jsonEncode({...task.payload, 'title': 'wrong'}),
        ),
        _seed(
          task,
          rawPayload: jsonEncode({
            ...task.payload,
            'title': 'Tarefa sintética\u0000suffix',
          }),
        ),
        _seed(
          task,
          rawPayload: jsonEncode({...task.payload, 'subjectId': 'wrong'}),
        ),
        _seed(task, rawPayload: 'invalid JSON'),
        _seed(task, rawKey: 'wrong-key'),
        _seed(_task(2, id: 'LOCAL-TASK-INVALID', lectureId: 'lecture-a')),
      ]) {
        await seed([invalid]);
        await refuse();
        expect(audit.returnedExcludedPayload, isFalse);
        await db.delete(db.academicCacheRecords).go();
      }
    },
  );

  test('derived raw max row bound enforced before native JSON proof', () async {
    final task = _task(1, id: 'derived-1', lectureId: 'lecture-a');
    final bound = LocalAcademicBackupReader.maxDerivedRawRowBytes;
    await seed([_seed(task, rawPayload: rawAtSize(task, bound))]);
    expect((await read()).excludedDerivedTasks, 1);
    await db.delete(db.academicCacheRecords).go();
    await seed([_seed(task, rawPayload: rawAtSize(task, bound + 1))]);
    await refuse();
    expect(audit.sql.length, 2);
  });

  test(
    'actual portable 512KiB exact, +1 refused without dropping rows',
    () async {
      final initial = List.generate(130, (i) => _task(i + 1, description: ''));
      final emptyBytes = utf8
          .encode(
            jsonEncode(
              LocalAcademicBackupProjection.fromSuppliedRows(
                initial,
              ).payload.toJson(),
            ),
          )
          .length;
      var remaining = LocalAcademicBackupPayload.maxCanonicalBytes - emptyBytes;
      final tasks = <AcademicRecord>[];
      for (var index = 0; index < initial.length; index++) {
        final size = remaining > 4000 ? 4000 : remaining;
        tasks.add(_task(index + 1, description: 'x' * size));
        remaining -= size;
      }
      expect(remaining, 0);
      await seed(tasks.map(_seed).toList());
      final accepted = await read();
      expect(
        utf8.encode(jsonEncode(accepted.payload.toJson())).length,
        LocalAcademicBackupPayload.maxCanonicalBytes,
      );
      final last = tasks.last;
      final extra = _task(
        tasks.length,
        description: "${last.payload['description']}x",
      );
      await db.delete(db.academicCacheRecords).go();
      await seed([...tasks.take(tasks.length - 1).map(_seed), _seed(extra)]);
      await refuse();
    },
  );

  test(
    'raw derived aggregate exact 32MiB; extra fails before native JSON proof',
    () async {
      final bound = LocalAcademicBackupReader.maxDerivedRawRowBytes;
      final count = LocalAcademicBackupReader.maxDerivedRawBytes ~/ bound;
      final tasks = List.generate(
        count,
        (i) => _task(i + 1, id: 'derived-$i', lectureId: 'lecture-$i'),
      );
      await seed(
        tasks
            .map((task) => _seed(task, rawPayload: rawAtSize(task, bound)))
            .toList(),
      );
      final result = await read();
      expect(result.excludedDerivedTasks, count);
      expect(audit.returnedExcludedPayload, isFalse);
      await seed([
        _seed(
          _task(count + 1, id: 'derived-extra', lectureId: 'lecture-extra'),
        ),
      ]);
      await refuse();
      expect(audit.sql.length, 2);
    },
  );

  test(
    'derived leading Unicode BOM refuses exactly as typed projection',
    () async {
      final task = _task(
        1,
        id: 'derived-unicode',
        lectureId: '\ufefflecture-a',
      );
      expect(
        () => LocalAcademicBackupProjection.fromSuppliedRows([task]),
        throwsFormatException,
      );
      await seed([_seed(task)]);
      await refuse();
    },
  );

  test(
    'interior Unicode BOM in valid derived metadata is preserved without reclassification',
    () async {
      final task = _task(1, id: 'derived-\ufeff中', lectureId: 'aula-\ufeff📚');
      final expected = LocalAcademicBackupProjection.fromSuppliedRows([task]);
      await seed([_seed(task)]);
      final actual = await read();
      expect(expected.excludedDerivedTasks, 1);
      expect(actual.excludedDerivedTasks, expected.excludedDerivedTasks);
      expect(actual.includedRecords, 0);
      expect(audit.returnedExcludedPayload, isFalse);
      await db.delete(db.academicCacheRecords).go();
      final padded = _task(2, id: '\ufeffderived-id', lectureId: 'lecture-a');
      expect(
        () => LocalAcademicBackupProjection.fromSuppliedRows([padded]),
        throwsFormatException,
      );
      await seed([_seed(padded)]);
      await refuse();
    },
  );

  test(
    'valid leading Unicode BOM in owned title and hint must not be lost',
    () async {
      final evaluation = _evaluation(
        title: '\ufeffAvaliação sintética 📚',
        hint: '\ufeffsubject-hint',
      );
      final expected = LocalAcademicBackupProjection.fromSuppliedRows([
        evaluation,
      ]);
      await seed([_seed(evaluation)]);
      final actual = await read();
      expect(actual.payload.toJson(), expected.payload.toJson());
      expect(
        actual.payload.manualEvaluations.single.title,
        '\ufeffAvaliação sintética 📚',
      );
      expect(
        actual.payload.manualEvaluations.single.subjectIdHint,
        '\ufeffsubject-hint',
      );
    },
  );

  test('ambiguous derived Unicode and oversized identities refuse', () async {
    final task = _task(1, id: 'derived-1', lectureId: 'lecture-a');
    final raw = jsonEncode(task.payload);
    final badSurrogate = raw.replaceFirst(
      '"sourceLectureId":"lecture-a"',
      r'"sourceLectureId":"\ud800"',
    );
    for (final fixture in [
      _seed(task, rawPayload: badSurrogate),
      _seed(
        _task(
          2,
          id: 'd' * (LocalAcademicBackupReader.maxRawIdentityBytes + 1),
          lectureId: 'lecture-a',
        ),
      ),
    ]) {
      await seed([fixture]);
      await refuse();
      expect(audit.returnedExcludedPayload, isFalse);
      await db.delete(db.academicCacheRecords).go();
    }
  });

  test(
    'actual persisted index precision refuses lossy timestamp, whole pre-epoch survives',
    () async {
      final whole = DateTime.utc(1969, 12, 31, 23, 59, 59);
      await seed([_seed(_evaluation(start: whole))]);
      final preserved = await read();
      expect(preserved.payload.manualEvaluations.single.startUtc, whole);
      await db.delete(db.academicCacheRecords).go();
      for (final subsecond in [
        whole.add(const Duration(microseconds: 1)),
        _moment.add(const Duration(microseconds: 1)),
      ]) {
        await seed([_seed(_evaluation(start: subsecond))]);
        await refuse();
        await db.delete(db.academicCacheRecords).go();
      }
    },
  );
}
