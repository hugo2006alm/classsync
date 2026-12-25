import 'dart:io';

import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const owner = 'synthetic-owner';
const kind = AcademicSnapshotKind.manualEvaluation;
const id = 'evaluation-a';

Map<String, Map<String, Object?>> data({String title = 'Synthetic exercise'}) =>
    {
      'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
      'label': {'title': title, 'type': 'Test'},
      'schedule': {
        'start': '2027-01-03T10:00:00.000Z',
        'end': null,
        'location': null,
      },
      'reminder': {'minutes': null},
    };

AcademicSnapshot seed(String writer) => AcademicSnapshot.empty(
  owner,
).edit(kind: kind, id: id, writer: writer, changes: data());

Future<AcademicSyncCheckpoint> init(ClassSyncDatabase db) =>
    db.initializeAcademicCheckpoint(accountId: owner, seed: seed);
Future<AcademicSyncCheckpoint> edit(
  ClassSyncDatabase db,
  AcademicSyncCheckpoint expected,
  String title,
) => db.mutateAcademicCheckpoint(
  accountId: owner,
  expectedGeneration: expected.generation,
  mutate: (snapshot, writer) => snapshot.edit(
    kind: kind,
    id: id,
    writer: writer,
    changes: {
      'label': {'title': title, 'type': 'Test'},
    },
  ),
);
Future<AcademicSyncCheckpoint> observe(
  ClassSyncDatabase db,
  int revision,
  AcademicSnapshot snapshot,
) => db.mergeObservedAcademicCheckpoint(
  accountId: owner,
  revision: revision,
  remote: snapshot,
);
String? title(AcademicSyncCheckpoint checkpoint) =>
    checkpoint.snapshot.record(kind, id)?.resolvedValue('label')?['title']
        as String?;

void main() {
  late ClassSyncDatabase db;
  setUp(() async {
    db = ClassSyncDatabase(NativeDatabase.memory());
    await db.initialize();
  });
  tearDown(() => db.close());

  test(
    'explicit seed is atomic and initialized exactly once; owner mismatch refused',
    () async {
      expect(await db.readAcademicCheckpoint(owner), isNull);
      await expectLater(
        db.initializeAcademicCheckpoint(
          accountId: owner,
          seed: (_) =>
              throw const FormatException('Synthetic migration failure'),
        ),
        throwsFormatException,
      );
      expect(await db.readAcademicCheckpoint(owner), isNull);
      final first = await init(db);
      expect(first.writerId, isNotEmpty);
      expect(first.snapshot.clock, {first.writerId: 1});
      final retry = await db.initializeAcademicCheckpoint(
        accountId: owner,
        seed: (_) => throw StateError('Must not reseed existing checkpoint'),
      );
      expect(retry.writerId, first.writerId);
      expect(retry.snapshot.encode(), first.snapshot.encode());
      await expectLater(
        db.readAcademicCheckpoint('other-owner'),
        throwsFormatException,
      );
      await expectLater(
        db.initializeAcademicCheckpoint(
          accountId: 'other-owner',
          seed: AcademicSnapshot.empty,
        ),
        throwsFormatException,
      );
      expect(
        (await db.readAcademicCheckpoint(owner))!.snapshot.encode(),
        first.snapshot.encode(),
      );
    },
  );

  test(
    'seed rejects cross-account/foreign-writer data without creating a row',
    () async {
      await expectLater(
        db.initializeAcademicCheckpoint(
          accountId: owner,
          seed: (_) => AcademicSnapshot.empty('different-owner'),
        ),
        throwsFormatException,
      );
      await expectLater(
        db.initializeAcademicCheckpoint(
          accountId: owner,
          seed: (_) => seed('foreign-writer'),
        ),
        throwsFormatException,
      );
      expect(await db.readAcademicCheckpoint(owner), isNull);
    },
  );

  test(
    'local CAS serializes changes and rejects stale UI generation',
    () async {
      final base = await init(db);
      final results = await Future.wait([
        edit(
          db,
          base,
          'One',
        ).then<Object>((v) => v, onError: (Object error) => error),
        edit(
          db,
          base,
          'Two',
        ).then<Object>((v) => v, onError: (Object error) => error),
      ]);
      final successful = results.whereType<AcademicSyncCheckpoint>().single;
      expect(results.whereType<FormatException>().length, 1);
      expect(successful.generation, base.generation + 1);
      expect(successful.snapshot.clock[base.writerId], 2);
      final saved = (await db.readAcademicCheckpoint(owner))!;
      expect(saved.snapshot.encode(), successful.snapshot.encode());
      await expectLater(edit(db, base, 'Stale'), throwsFormatException);
      expect(
        (await db.readAcademicCheckpoint(owner))!.snapshot.encode(),
        saved.snapshot.encode(),
      );
    },
  );

  test(
    'mutations cannot omit known records, jump counters or inject foreign writer changes',
    () async {
      final base = await init(db);
      Future<AcademicSyncCheckpoint> mutate(
        AcademicSnapshot Function(AcademicSnapshot, String) change,
      ) => db.mutateAcademicCheckpoint(
        accountId: owner,
        expectedGeneration: base.generation,
        mutate: change,
      );
      await expectLater(
        mutate(
          (snapshot, writer) => AcademicSnapshot.empty(owner)
              .edit(kind: kind, id: 'new-a', writer: writer, changes: data())
              .edit(kind: kind, id: 'new-b', writer: writer, changes: data()),
        ),
        throwsFormatException,
      );
      await expectLater(
        mutate(
          (snapshot, writer) => snapshot.edit(
            kind: kind,
            id: 'new-record',
            writer: 'foreign-writer',
            changes: data(),
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        mutate(
          (snapshot, writer) => snapshot
              .edit(kind: kind, id: 'new-a', writer: writer, changes: data())
              .edit(kind: kind, id: 'new-b', writer: writer, changes: data()),
        ),
        throwsFormatException,
      );
      expect(
        (await db.readAcademicCheckpoint(owner))!.snapshot.encode(),
        base.snapshot.encode(),
      );
    },
  );

  test(
    'two SQLite backup copies renew before offline edits and retain old history',
    () async {
      final work = await Directory.systemTemp.createTemp('academic-recovery-');
      addTearDown(() => work.delete(recursive: true));
      final file = File.fromUri(work.uri.resolve('original.sqlite'));
      final primary = ClassSyncDatabase(NativeDatabase(file));
      late final AcademicSyncCheckpoint backedUp;
      const retired = 'previously-deleted-evaluation';
      try {
        final base = await init(primary);
        final second = await primary.mutateAcademicCheckpoint(
          accountId: owner,
          expectedGeneration: base.generation,
          mutate: (snapshot, writer) => snapshot.edit(
            kind: kind,
            id: retired,
            writer: writer,
            changes: data(),
          ),
        );
        final deleted = await primary.mutateAcademicCheckpoint(
          accountId: owner,
          expectedGeneration: second.generation,
          mutate: (snapshot, writer) =>
              snapshot.remove(kind: kind, id: retired, writer: writer),
        );
        backedUp = await observe(primary, 7, deleted.snapshot);
      } finally {
        await primary.close();
      }
      final leftFile = await file.copy(
        work.uri.resolve('left.sqlite').toFilePath(),
      );
      final rightFile = await file.copy(
        work.uri.resolve('right.sqlite').toFilePath(),
      );
      final left = ClassSyncDatabase(NativeDatabase(leftFile));
      final right = ClassSyncDatabase(NativeDatabase(rightFile));
      addTearDown(left.close);
      addTearDown(right.close);
      final a = await left.renewAcademicWriterForRecovery(
        accountId: owner,
        expected: backedUp,
      );
      final b = await right.renewAcademicWriterForRecovery(
        accountId: owner,
        expected: backedUp,
      );
      expect({a.writerId, b.writerId, backedUp.writerId}, hasLength(3));
      for (final (device, renewed) in [(left, a), (right, b)]) {
        expect(renewed.snapshot.encode(), backedUp.snapshot.encode());
        expect(renewed.confirmedRevision, 7);
        expect(renewed.remoteFingerprint, backedUp.remoteFingerprint);
        expect(renewed.generation, backedUp.generation + 1);
        expect(renewed.snapshot.clock[renewed.writerId], isNull);
        expect(renewed.pending, isFalse);
        await expectLater(
          device.renewAcademicWriterForRecovery(
            accountId: owner,
            expected: backedUp,
          ),
          throwsFormatException,
        );
        await expectLater(
          edit(device, backedUp, 'Stale action'),
          throwsFormatException,
        );
      }
      final localA = await edit(left, a, 'Restored left edit');
      final localB = await edit(right, b, 'Restored right edit');
      expect(localA.snapshot.clock[a.writerId], 1);
      expect(localB.snapshot.clock[b.writerId], 1);
      // The original device later uploads a revision past the restored clock.
      // It is a different writer now, so authenticated newer history can merge
      // instead of making the recovered device reuse the old sequence.
      final remote = backedUp.snapshot.edit(
        kind: kind,
        id: id,
        writer: backedUp.writerId,
        changes: {
          'label': {'title': 'Original device edit', 'type': 'Test'},
        },
      );
      final learnedA = await observe(left, 8, remote);
      final learnedB = await observe(right, 8, remote);
      final merged = learnedA.snapshot.merge(learnedB.snapshot);
      expect(
        merged.encode(),
        learnedB.snapshot.merge(learnedA.snapshot).encode(),
      );
      expect(merged.record(kind, retired)!.isDeleted, isTrue);
      expect(
        merged
            .record(kind, id)!
            .valuesFor('label')
            .map((v) => v['title'])
            .toSet(),
        {'Restored left edit', 'Restored right edit', 'Original device edit'},
      );
    },
  );

  test(
    'writer renewal is owner- and checkpoint-bound and never trims saturated history',
    () async {
      final base = await init(db);
      await expectLater(
        db.renewAcademicWriterForRecovery(
          accountId: 'other-owner',
          expected: base,
        ),
        throwsFormatException,
      );
      final altered = AcademicSyncCheckpoint(
        writerId: base.writerId,
        snapshot: AcademicSnapshot.empty(owner),
        confirmedRevision: base.confirmedRevision,
        generation: base.generation,
      );
      await expectLater(
        db.renewAcademicWriterForRecovery(accountId: owner, expected: altered),
        throwsFormatException,
      );
      var full = base.snapshot;
      for (var index = 1; index < AcademicSnapshot.maxWriters; index++) {
        full = full.edit(
          kind: kind,
          id: id,
          writer: 'synthetic-writer-$index',
          changes: {
            'label': {'title': 'Synthetic title $index', 'type': 'Test'},
          },
        );
      }
      final saturated = await observe(db, 3, full);
      await expectLater(
        db.renewAcademicWriterForRecovery(
          accountId: owner,
          expected: saturated,
        ),
        throwsFormatException,
      );
      final saved = (await db.readAcademicCheckpoint(owner))!;
      expect(saved.snapshot.encode(), saturated.snapshot.encode());
      expect(saved.writerId, saturated.writerId);
      expect(saved.generation, saturated.generation);
      expect(saved.confirmedRevision, saturated.confirmedRevision);
      expect(saved.remoteFingerprint, saturated.remoteFingerprint);
    },
  );

  test(
    'confirmed upload after later local edit keeps both local intent and observed revision',
    () async {
      final base = await init(db);
      final later = await edit(db, base, 'Local pending edit');
      final receipt = await observe(db, 1, base.snapshot);
      expect(receipt.confirmedRevision, 1);
      expect(receipt.writerId, later.writerId);
      expect(title(receipt), 'Local pending edit');
      expect(receipt.snapshot.clock[later.writerId], 2);
      // Identical read is idempotent and does not erase the local pending edit.
      final retry = await observe(db, 1, base.snapshot);
      expect(retry.generation, receipt.generation);
      expect(retry.snapshot.encode(), receipt.snapshot.encode());
    },
  );

  test(
    'remote revision is monotonic, same revision cannot change content',
    () async {
      final base = await init(db);
      final remote = base.snapshot.edit(
        kind: kind,
        id: id,
        writer: 'phone',
        changes: {
          'reminder': {'minutes': 30},
        },
      );
      final confirmed = await observe(db, 3, remote);
      expect(confirmed.confirmedRevision, 3);
      final changed = remote.edit(
        kind: kind,
        id: id,
        writer: 'phone',
        changes: {
          'reminder': {'minutes': 5},
        },
      );
      for (final (rev, snapshot) in [
        (2, remote),
        (0, AcademicSnapshot.empty(owner)),
        (3, changed),
        (4, AcademicSnapshot.empty('other-owner')),
      ]) {
        await expectLater(observe(db, rev, snapshot), throwsFormatException);
        expect(
          (await db.readAcademicCheckpoint(owner))!.snapshot.encode(),
          confirmed.snapshot.encode(),
        );
        expect((await db.readAcademicCheckpoint(owner))!.confirmedRevision, 3);
      }
    },
  );

  test(
    'explicit remote absence must not contain data and keeps local state',
    () async {
      final base = await init(db);
      await expectLater(observe(db, 0, base.snapshot), throwsFormatException);
      final empty = await observe(db, 0, AcademicSnapshot.empty(owner));
      expect(empty.snapshot.encode(), base.snapshot.encode());
      expect(empty.generation, base.generation);
    },
  );

  test('restored device with reused writer counter fails closed', () async {
    final base = await init(db);
    final future = base.snapshot.edit(
      kind: kind,
      id: id,
      writer: base.writerId,
      changes: {
        'label': {'title': 'Newer restored writer', 'type': 'Test'},
      },
    );
    await expectLater(observe(db, 1, future), throwsFormatException);
    final saved = (await db.readAcademicCheckpoint(owner))!;
    expect(saved.confirmedRevision, 0);
    expect(saved.snapshot.encode(), base.snapshot.encode());
  });

  test(
    'reopen preserves writer, causal sequence, tombstones and confirmed revision',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'classsync-academic-checkpoint-',
      );
      final file = File('${directory.path}/synthetic.sqlite');
      var persistent = ClassSyncDatabase(NativeDatabase(file));
      try {
        final base = await init(persistent);
        final confirmed = await observe(persistent, 1, base.snapshot);
        final deleted = await persistent.mutateAcademicCheckpoint(
          accountId: owner,
          expectedGeneration: confirmed.generation,
          mutate: (snapshot, writer) =>
              snapshot.remove(kind: kind, id: id, writer: writer),
        );
        await persistent.close();
        persistent = ClassSyncDatabase(NativeDatabase(file));
        final reopened = (await persistent.readAcademicCheckpoint(owner))!;
        expect(reopened.writerId, base.writerId);
        expect(reopened.generation, deleted.generation);
        expect(reopened.confirmedRevision, 1);
        expect(reopened.snapshot.encode(), deleted.snapshot.encode());
        final stale = await observe(persistent, 2, base.snapshot);
        expect(stale.snapshot.record(kind, id)!.isDeleted, isTrue);
        expect(stale.snapshot.record(kind, id)!.valuesFor('label'), isEmpty);
        expect(stale.snapshot.clock[base.writerId], 2);
        final fresh = await persistent.mutateAcademicCheckpoint(
          accountId: owner,
          expectedGeneration: stale.generation,
          mutate: (snapshot, writer) => snapshot.edit(
            kind: kind,
            id: 'restored-new',
            writer: writer,
            changes: data(),
          ),
        );
        expect(fresh.snapshot.clock[base.writerId], 3);
        expect(fresh.snapshot.record(kind, id)!.isDeleted, isTrue);
      } finally {
        await persistent.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'singleton DB constraint and malformed persisted identity fail closed',
    () async {
      final first = await init(db);
      // Even raw local DB writes may not insert a second owner row.
      await expectLater(
        db.customStatement(
          "INSERT INTO academic_snapshot_checkpoints (id, owner_account_id, writer_id, snapshot_json) VALUES (2, 'other-owner', 'writer', '{}')",
        ),
        throwsA(isA<Exception>()),
      );
      expect(
        (await db.readAcademicCheckpoint(owner))!.snapshot.encode(),
        first.snapshot.encode(),
      );
      await db.customStatement(
        "UPDATE academic_snapshot_checkpoints SET writer_id = 'invalid' WHERE id = 1",
      );
      await expectLater(
        db.readAcademicCheckpoint(owner),
        throwsFormatException,
      );
      await expectLater(init(db), throwsFormatException);
    },
  );

  test(
    'v11 upgrade preserves settings, jobs, manual and imported academic rows; seeds nothing',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'classsync-academic-v11-',
      );
      final file = File('${directory.path}/synthetic.sqlite');
      var migrated = ClassSyncDatabase(NativeDatabase(file));
      try {
        final now = DateTime.utc(2026, 12, 23);
        await migrated.initialize();
        await migrated.saveSettings(
          AppSettings.defaults.copyWith(displayName: 'Synthetic owner'),
        );
        await migrated.discoverJob(
          id: 'saved-job',
          firefliesId: 'synthetic-recording',
          title: 'Saved lecture',
          meetingDate: now,
        );
        final rows = [
          AcademicRecord(
            key: 'manual:evaluation:manual-id',
            source: AcademicSource.manual,
            kind: AcademicRecordKind.evaluation,
            externalId: 'manual-id',
            title: 'Manual local',
            payload: const {'title': 'Manual local'},
            syncedAt: now,
          ),
          AcademicRecord(
            key: 'portal:evaluation:official-id',
            source: AcademicSource.portal,
            kind: AcademicRecordKind.evaluation,
            externalId: 'official-id',
            title: 'Official local',
            payload: const {'title': 'Official local'},
            syncedAt: now,
          ),
        ];
        for (final row in rows) {
          await migrated.upsertAcademicRecord(row);
        }
        // Exact v11 schema: v12 adds only this new empty checkpoint table.
        await migrated.customStatement(
          'DROP TABLE academic_snapshot_checkpoints',
        );
        await migrated.customStatement('DROP TABLE local_academic_transitions');
        await migrated.customStatement('PRAGMA user_version=11');
        await migrated.close();
        migrated = ClassSyncDatabase(NativeDatabase(file));
        await migrated.initialize();
        expect((await migrated.readSettings()).displayName, 'Synthetic owner');
        expect((await migrated.readJob('saved-job'))!.title, 'Saved lecture');
        for (final row in rows) {
          expect(
            (await migrated.readAcademicRecord(row.key))!.payload,
            row.payload,
          );
        }
        expect(await migrated.readAcademicCheckpoint(owner), isNull);
        final first = await init(migrated);
        expect(first.snapshot.records.length, 1);
        expect(first.snapshot.records.single.id, id);
        for (final row in rows) {
          expect(
            (await migrated.readAcademicRecord(row.key))!.payload,
            row.payload,
          );
        }
      } finally {
        await migrated.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
