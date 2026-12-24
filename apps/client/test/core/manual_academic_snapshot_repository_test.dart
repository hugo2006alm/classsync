import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/academic/manual_academic_snapshot_codec.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const owner = 'synthetic-owner';
const evaluationKind = AcademicSnapshotKind.manualEvaluation;
const gradeKind = AcademicSnapshotKind.manualGrade;
const evaluationId = 'manual-legacy-evaluation';
const gradeId = 'manual-legacy-grade';
const evaluationKey = 'manual:evaluation:$evaluationId';
const gradeKey = 'manual:grade:$gradeId';
final originalTime = DateTime.utc(2026, 12, 23);

AcademicRecord evaluation({
  String id = evaluationId,
  String title = 'Synthetic exercise',
  int? reminder = 30,
  AcademicSource source = AcademicSource.manual,
  Map<String, dynamic> extra = const {},
  String? key,
  DateTime? storedStart,
}) {
  final event = EvaluationEvent(
    externalId: id,
    title: title,
    type: 'Test',
    subjectName: 'Synthetic subject',
    subjectId: 'subject-a',
    start: DateTime.utc(2027, 1, 3, 10),
    end: DateTime.utc(2027, 1, 3, 11),
    location: 'Room one',
    reminderMinutes: reminder,
    provenance: [AcademicProvenance(source: source, externalId: id)],
  );
  return AcademicRecord(
    key:
        key ?? AcademicRecord.keyFor(source, AcademicRecordKind.evaluation, id),
    source: source,
    kind: AcademicRecordKind.evaluation,
    externalId: id,
    title: title,
    subjectId: event.subjectId,
    startsAt: storedStart ?? event.start,
    endsAt: event.end,
    payload: {...event.toJson(), ...extra},
    syncedAt: originalTime,
  );
}

AcademicRecord grade({
  String id = gradeId,
  double? value,
  Map<String, dynamic> extra = const {},
}) {
  final component = GradeComponent(
    externalId: id,
    subjectName: 'Synthetic subject',
    subjectId: 'subject-a',
    name: 'Project',
    assessmentLabel: 'Milestone',
    academicYear: '2026/27',
    source: GradeValueSource.manual,
    value: value,
    weight: 0.4,
    minimum: null,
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
    title: '${component.subjectName} · ${component.name}',
    subjectId: component.subjectId,
    payload: {...component.toJson(), ...extra},
    syncedAt: originalTime,
  );
}

Map<String, Map<String, Object?>> evaluationGroups({
  String title = 'Remote exercise',
  int? reminder,
}) => {
  'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
  'label': {'title': title, 'type': 'Test'},
  'schedule': {
    'start': '2027-01-03T10:00:00.000Z',
    'end': null,
    'location': null,
  },
  'reminder': {'minutes': reminder},
};
Map<String, Map<String, Object?>> gradeGroups({double? value}) => {
  'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
  'label': {'name': 'Project', 'assessmentLabel': null, 'academicYear': null},
  'mark': {'value': value, 'weight': 0.4, 'minimum': null},
};
AcademicSnapshot seed(List<AcademicRecord> rows) =>
    ManualAcademicSnapshotCodec.seed(
      accountId: owner,
      writerId: 'synthetic-writer',
      localRows: rows,
    );
AcademicRecord ignoredLecture() => AcademicRecord(
  key: 'manual:lectureTask:lecture-a',
  source: AcademicSource.manual,
  kind: AcademicRecordKind.lectureTask,
  externalId: 'lecture-a',
  title: 'Private transcript task',
  payload: const {'supportingSegment': 'synthetic transcript evidence'},
  syncedAt: originalTime,
);

class _MemoryCredentials extends SecureCredentialStore {
  String account = owner;
  String localOwner = owner;
  int reads = 0;
  int? switchAfterReads;
  @override
  Future<String?> read(CredentialKey key) async {
    if (switchAfterReads != null && reads++ >= switchAfterReads!) {
      account = 'other-owner';
    }
    return switch (key) {
      CredentialKey.syncAccountId => account,
      CredentialKey.syncLocalOwnerId => localOwner,
      _ => null,
    };
  }
}

void main() {
  group('manual codec', () {
    test(
      'seed only explicit user-owned rows and round-trip exact semantics',
      () {
        final eval = evaluation();
        final manualGrade = grade();
        final portal = evaluation(
          id: 'portal-id',
          source: AcademicSource.portal,
          title: 'Sensitive official exam',
        );
        final snapshot = seed([eval, manualGrade, portal, ignoredLecture()]);
        expect(snapshot.records.length, 2);
        expect(snapshot.encode(), isNot(contains('Sensitive official exam')));
        expect(
          snapshot.encode(),
          isNot(contains('synthetic transcript evidence')),
        );
        expect(snapshot.encode(), isNot(contains('portal-id')));
        final decoded = AcademicSnapshot.decode(
          snapshot.encode(),
          expectedAccountId: owner,
        );
        final projection = ManualAcademicSnapshotCodec.project(
          decoded,
          projectedAt: originalTime,
        );
        expect(projection.hiddenKeys, isEmpty);
        expect(projection.conflicts, isEmpty);
        final byKey = {for (final row in projection.visible) row.key: row};
        expect(
          ManualAcademicSnapshotCodec.equivalent(eval, byKey[evaluationKey]!),
          isTrue,
        );
        expect(
          ManualAcademicSnapshotCodec.equivalent(manualGrade, byKey[gradeKey]!),
          isTrue,
        );
        expect(byKey[gradeKey]!.payload['value'], isNull);
        expect(byKey[evaluationKey]!.payload['registrationState'], 'unknown');
        expect(
          (byKey[evaluationKey]!.payload['provenance'] as List)
              .single['source'],
          'manual',
        );
      },
    );

    test(
      'bad legacy rows fail the whole seed, retain local-only review handles',
      () {
        final records = [
          evaluation(
            id: 'official-claim',
            extra: {'registrationState': 'registered'},
          ),
          evaluation(
            id: 'provenance-leak',
            extra: {
              'provenance': [
                {
                  'source': 'portal',
                  'externalId': 'private',
                  'url': 'https://example.test/secret',
                },
              ],
            },
          ),
          evaluation(
            id: 'secret-field',
            extra: {'supportingSegment': 'secret'},
          ),
          evaluation(
            id: 'date-mismatch',
            storedStart: DateTime.utc(2027, 1, 4),
          ),
          grade(
            id: 'unknown-grade-source',
            extra: {'source': 'officialPortal'},
          ),
          grade(id: 'unconfirmed', extra: {'confirmed': false}),
          grade(id: 'linked-subject-code', extra: {'subjectCode': 'OFFICIAL'}),
          grade(id: 'bad-number', extra: {'value': 21}),
          grade(id: 'malformed-id', extra: {'externalId': 'another'}),
        ];
        expect(
          () => seed([evaluation(), grade(), ...records]),
          throwsA(
            isA<ManualAcademicMigrationBlocked>().having(
              (e) => e.recordKeys.toSet(),
              'keys',
              records.map((r) => r.key).toSet(),
            ),
          ),
        );
        expect(
          () => seed([evaluation(), evaluation()]),
          throwsA(isA<ManualAcademicMigrationBlocked>()),
        );
        expect(
          ManualAcademicMigrationBlocked(['private-id']).toString(),
          isNot(contains('private-id')),
        );
      },
    );

    test(
      'projection holds conflicted or deleted records outside ordinary grades and evaluations',
      () {
        final base = seed([evaluation(), grade(value: 0)]);
        final a = base.edit(
          kind: evaluationKind,
          id: evaluationId,
          writer: 'win',
          changes: {
            'label': {'title': 'A', 'type': 'Test'},
          },
        );
        final b = base.edit(
          kind: evaluationKind,
          id: evaluationId,
          writer: 'ios',
          changes: {
            'label': {'title': 'B', 'type': 'Test'},
          },
        );
        final conflicted = a
            .merge(b)
            .remove(kind: gradeKind, id: gradeId, writer: 'win');
        final projection = ManualAcademicSnapshotCodec.project(
          conflicted,
          projectedAt: originalTime,
        );
        expect(projection.visible, isEmpty);
        expect(projection.hiddenKeys, {evaluationKey, gradeKey});
        expect(
          projection.conflicts.single
              .valuesFor('label')
              .map((v) => v['title'])
              .toSet(),
          {'A', 'B'},
        );
        expect(conflicted.record(gradeKind, gradeId)!.isDeleted, isTrue);
      },
    );
  });

  group('guarded atomic projection', () {
    late ClassSyncDatabase db;
    late _MemoryCredentials credentials;
    late ManualAcademicSnapshotRepository repository;
    setUp(() async {
      db = ClassSyncDatabase(NativeDatabase.memory());
      await db.initialize();
      credentials = _MemoryCredentials();
      repository = ManualAcademicSnapshotRepository(
        database: db,
        credentials: credentials,
        now: () => DateTime.utc(2027, 1, 1),
      );
    });
    tearDown(() => db.close());

    test(
      'migration does not rewrite existing rows or touch provider and lecture data',
      () async {
        final input = [
          evaluation(),
          grade(),
          evaluation(id: 'portal', source: AcademicSource.portal),
          ignoredLecture(),
        ];
        for (final row in input) {
          await db.upsertAcademicRecord(row);
        }
        final view = await repository.initialize(owner);
        expect(view.checkpoint.snapshot.records.length, 2);
        expect(view.conflicts, isEmpty);
        expect(view.changedEvaluationKeys, isEmpty);
        for (final row in input) {
          final saved = (await db.readAcademicRecord(row.key))!;
          expect(saved.payload, row.payload);
          expect(saved.syncedAt.isAtSameMomentAs(row.syncedAt), isTrue);
        }
        expect(
          (await repository.initialize(owner)).checkpoint.generation,
          view.checkpoint.generation,
        );
      },
    );

    test(
      'malformed eligible row aborts seeding and no valid data is discarded',
      () async {
        final rows = [
          evaluation(),
          grade(id: 'invalid', extra: {'confirmed': false}),
        ];
        for (final row in rows) {
          await db.upsertAcademicRecord(row);
        }
        await expectLater(
          repository.initialize(owner),
          throwsA(isA<ManualAcademicMigrationBlocked>()),
        );
        expect(await db.readAcademicCheckpoint(owner), isNull);
        for (final row in rows) {
          expect((await db.readAcademicRecord(row.key))!.payload, row.payload);
        }
      },
    );

    test(
      'local create/edit/delete checkpoint and cache update atomically, reminder keys stable',
      () async {
        final view = await repository.initialize(owner);
        final created = await repository.mutate(
          accountId: owner,
          expectedGeneration: view.checkpoint.generation,
          mutation: (snapshot, writer) => snapshot.edit(
            kind: evaluationKind,
            id: evaluationId,
            writer: writer,
            changes: evaluationGroups(reminder: 30),
          ),
        );
        expect(created.changedEvaluationKeys, {evaluationKey});
        expect(
          (await db.readAcademicRecord(
            evaluationKey,
          ))!.payload['reminderMinutes'],
          30,
        );
        final graded = await repository.mutate(
          accountId: owner,
          expectedGeneration: created.checkpoint.generation,
          mutation: (snapshot, writer) => snapshot.edit(
            kind: gradeKind,
            id: gradeId,
            writer: writer,
            changes: gradeGroups(value: 0),
          ),
        );
        expect(graded.changedEvaluationKeys, isEmpty);
        expect((await db.readAcademicRecord(gradeKey))!.payload['value'], 0.0);
        final updated = await repository.mutate(
          accountId: owner,
          expectedGeneration: graded.checkpoint.generation,
          mutation: (snapshot, writer) => snapshot.edit(
            kind: evaluationKind,
            id: evaluationId,
            writer: writer,
            changes: {
              'reminder': {'minutes': null},
            },
          ),
        );
        expect(updated.changedEvaluationKeys, {evaluationKey});
        expect(
          (await db.readAcademicRecord(
            evaluationKey,
          ))!.payload['reminderMinutes'],
          isNull,
        );
        final deleted = await repository.mutate(
          accountId: owner,
          expectedGeneration: updated.checkpoint.generation,
          mutation: (snapshot, writer) => snapshot.remove(
            kind: evaluationKind,
            id: evaluationId,
            writer: writer,
          ),
        );
        expect(deleted.changedEvaluationKeys, {evaluationKey});
        expect(await db.readAcademicRecord(evaluationKey), isNull);
        expect(
          deleted.checkpoint.snapshot
              .record(evaluationKind, evaluationId)!
              .isDeleted,
          isTrue,
        );
        await expectLater(
          repository.mutate(
            accountId: owner,
            expectedGeneration: updated.checkpoint.generation,
            mutation: (snapshot, writer) => snapshot.edit(
              kind: gradeKind,
              id: gradeId,
              writer: writer,
              changes: {
                'mark': {'value': 15, 'weight': 0.4, 'minimum': null},
              },
            ),
          ),
          throwsFormatException,
        );
        expect((await db.readAcademicRecord(gradeKey))!.payload['value'], 0.0);
      },
    );

    test(
      'concurrent conflict retained durably, hidden from normal cache, explicitly resolved',
      () async {
        await db.upsertAcademicRecord(evaluation());
        final initial = await repository.initialize(owner);
        final offline = initial.checkpoint.snapshot.edit(
          kind: evaluationKind,
          id: evaluationId,
          writer: 'phone',
          changes: {
            'label': {'title': 'Phone version', 'type': 'Test'},
          },
        );
        final local = await repository.mutate(
          accountId: owner,
          expectedGeneration: initial.checkpoint.generation,
          mutation: (snapshot, writer) => snapshot.edit(
            kind: evaluationKind,
            id: evaluationId,
            writer: writer,
            changes: {
              'label': {'title': 'PC version', 'type': 'Test'},
            },
          ),
        );
        final merged = await repository.observe(
          accountId: owner,
          revision: 1,
          remote: offline,
        );
        expect(
          merged.conflicts.single
              .valuesFor('label')
              .map((v) => v['title'])
              .toSet(),
          {'Phone version', 'PC version'},
        );
        expect(await db.readAcademicRecord(evaluationKey), isNull);
        expect(merged.changedEvaluationKeys, {evaluationKey});
        expect(
          (await repository.read(
            owner,
          )).conflicts.single.valuesFor('label').length,
          2,
        );
        expect(
          merged.checkpoint.generation,
          greaterThan(local.checkpoint.generation),
        );
        final selected = await repository.mutate(
          accountId: owner,
          expectedGeneration: merged.checkpoint.generation,
          mutation: (snapshot, writer) => snapshot.edit(
            kind: evaluationKind,
            id: evaluationId,
            writer: writer,
            changes: {
              'label': {'title': 'Chosen version', 'type': 'Test'},
            },
            resolveConflict: true,
          ),
        );
        expect(selected.conflicts, isEmpty);
        expect(
          (await db.readAcademicRecord(evaluationKey))!.title,
          'Chosen version',
        );
      },
    );

    test(
      'explicit remote deletion and stale snapshot do not resurrect local evaluation',
      () async {
        await db.upsertAcademicRecord(evaluation());
        final base = await repository.initialize(owner);
        final deleted = base.checkpoint.snapshot.remove(
          kind: evaluationKind,
          id: evaluationId,
          writer: 'phone',
        );
        final merged = await repository.observe(
          accountId: owner,
          revision: 1,
          remote: deleted,
        );
        expect(merged.changedEvaluationKeys, {evaluationKey});
        expect(await db.readAcademicRecord(evaluationKey), isNull);
        final stale = await repository.observe(
          accountId: owner,
          revision: 2,
          remote: base.checkpoint.snapshot,
        );
        expect(
          stale.checkpoint.snapshot
              .record(evaluationKind, evaluationId)!
              .isDeleted,
          isTrue,
        );
        expect(await db.readAcademicRecord(evaluationKey), isNull);
      },
    );

    test(
      'untracked legacy cache edit blocks projection; neither local nor checkpoint overwritten',
      () async {
        await db.upsertAcademicRecord(evaluation());
        final first = await repository.initialize(owner);
        await db.upsertAcademicRecord(evaluation(title: 'Legacy app edit'));
        await expectLater(
          repository.observe(
            accountId: owner,
            revision: 1,
            remote: first.checkpoint.snapshot,
          ),
          throwsA(isA<ManualAcademicMigrationBlocked>()),
        );
        expect(
          (await db.readAcademicRecord(evaluationKey))!.title,
          'Legacy app edit',
        );
        expect(
          (await db.readAcademicCheckpoint(owner))!.snapshot.encode(),
          first.checkpoint.snapshot.encode(),
        );
        expect((await db.readAcademicCheckpoint(owner))!.confirmedRevision, 0);
      },
    );

    test(
      'projection identity collision rolls checkpoint and imported row back together',
      () async {
        final imported = evaluation(
          id: evaluationId,
          source: AcademicSource.portal,
          key: evaluationKey,
          title: 'Official collision',
        );
        await db.upsertAcademicRecord(imported);
        final base = await repository.initialize(owner);
        final remote = base.checkpoint.snapshot.edit(
          kind: evaluationKind,
          id: evaluationId,
          writer: 'phone',
          changes: evaluationGroups(),
        );
        await expectLater(
          repository.observe(accountId: owner, revision: 1, remote: remote),
          throwsFormatException,
        );
        expect(
          (await db.readAcademicRecord(evaluationKey))!.source,
          AcademicSource.portal,
        );
        expect(
          (await db.readAcademicRecord(evaluationKey))!.title,
          'Official collision',
        );
        expect(
          (await db.readAcademicCheckpoint(owner))!.snapshot.encode(),
          base.checkpoint.snapshot.encode(),
        );
        expect((await db.readAcademicCheckpoint(owner))!.confirmedRevision, 0);
      },
    );

    test(
      'wrong or changing paired owner aborts before committing any checkpoint',
      () async {
        await db.upsertAcademicRecord(evaluation());
        credentials.localOwner = 'other-owner';
        await expectLater(repository.initialize(owner), throwsFormatException);
        expect(await db.readAcademicCheckpoint(owner), isNull);
        credentials.localOwner = owner;
        credentials.switchAfterReads = 4;
        credentials.reads = 0;
        await expectLater(repository.initialize(owner), throwsFormatException);
        expect(await db.readAcademicCheckpoint(owner), isNull);
        expect(
          (await db.readAcademicRecord(evaluationKey))!.title,
          'Synthetic exercise',
        );
      },
    );
  });
}
