import 'dart:io';

import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ClassSyncDatabase database;

  setUp(() async {
    database = ClassSyncDatabase(NativeDatabase.memory());
    await database.initialize();
  });

  tearDown(() => database.close());

  test('startup choices persist independently', () async {
    for (final launch in [true, false]) {
      for (final minimized in [true, false]) {
        await database.saveSettings(
          AppSettings.defaults.copyWith(
            launchWithWindows: launch,
            startMinimized: minimized,
          ),
        );
        final saved = await database.readSettings();
        expect(saved.launchWithWindows, launch);
        expect(saved.startMinimized, minimized);
      }
    }
  });

  test(
    'version 8 upgrade preserves settings and jobs with hidden login default',
    () async {
      final directory = await Directory.systemTemp.createTemp('classsync-v8-');
      final file = File('${directory.path}/upgrade.sqlite');
      var upgraded = ClassSyncDatabase(NativeDatabase(file));
      try {
        await upgraded.initialize();
        await upgraded.saveSettings(
          AppSettings.defaults.copyWith(
            displayName: 'Saved user',
            launchWithWindows: false,
          ),
        );
        await upgraded.discoverJob(
          id: 'retained',
          firefliesId: 'saved-transcript',
          title: 'Saved lecture',
          meetingDate: DateTime.utc(2026),
        );
        // Recreate the complete v8 schema by removing later columns and table.
        await upgraded.customStatement(
          'ALTER TABLE sync_jobs DROP COLUMN publication_attempt_source',
        );
        await upgraded.customStatement(
          'ALTER TABLE sync_jobs DROP COLUMN summary_replacement_json',
        );
        await upgraded.customStatement(
          'ALTER TABLE settings_records DROP COLUMN start_minimized',
        );
        await upgraded.customStatement(
          'DROP TABLE academic_snapshot_checkpoints',
        );
        await upgraded.customStatement('DROP TABLE local_academic_transitions');
        await upgraded.customStatement('PRAGMA user_version = 8');
        await upgraded.close();
        upgraded = ClassSyncDatabase(NativeDatabase(file));
        await upgraded.initialize();
        final saved = await upgraded.readSettings();
        expect(saved.displayName, 'Saved user');
        expect(saved.launchWithWindows, isFalse);
        expect(saved.startMinimized, isTrue);
        expect((await upgraded.readJob('retained'))?.title, 'Saved lecture');
        await upgraded.saveSettings(saved.copyWith(startMinimized: false));
        await upgraded.close();
        upgraded = ClassSyncDatabase(NativeDatabase(file));
        await upgraded.initialize();
        expect((await upgraded.readSettings()).startMinimized, isFalse);
      } finally {
        await upgraded.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'v9 database opens with existing content and checkpoints survive a reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp('classsync-v9-');
      final file = File('${directory.path}/upgrade.sqlite');
      var db = ClassSyncDatabase(NativeDatabase(file));
      try {
        await db.initialize();
        await db.discoverJob(
          id: 'old',
          firefliesId: 'recording',
          title: 'Saved',
          meetingDate: DateTime.utc(2026),
        );
        await db.saveNotionPage(
          'old',
          'old-page',
          'https://notion.so/old-page',
        );
        await db.saveSummary(
          'old',
          const LectureSummary(
            title: 'Summary',
            context: 'Retained',
            sections: [],
          ),
        );
        final before = (await db.readJob('old'))!;
        await db.customStatement(
          'ALTER TABLE sync_jobs DROP COLUMN publication_attempt_source',
        );
        await db.customStatement(
          'ALTER TABLE sync_jobs DROP COLUMN summary_replacement_json',
        );
        await db.customStatement('DROP TABLE academic_snapshot_checkpoints');
        await db.customStatement('DROP TABLE local_academic_transitions');
        await db.customStatement('PRAGMA user_version=9');
        await db.close();
        db = ClassSyncDatabase(NativeDatabase(file));
        final migrated = (await db.readJob('old'))!;
        expect(migrated.summaryJson, before.summaryJson);
        await db.beginSummaryReplacement(migrated, 'summaries');
        var journal = (await db.readJob('old'))!.summaryReplacement!;
        await db.checkpointSummaryReplacement(
          'old',
          journal,
          newPageId: 'candidate',
        );
        await db.close();
        db = ClassSyncDatabase(NativeDatabase(file));
        final reopened = (await db.readJob('old'))!;
        expect(reopened.notionPageId, isNull);
        journal = reopened.summaryReplacement!;
        expect(journal.oldPageId, 'old-page');
        expect(journal.oldSummaryJson, before.summaryJson);
        expect(journal.newPageId, 'candidate');
        expect(journal.createAttempted, isTrue);
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'v10 interrupted initial publication migrates to lookup-only checkpoint',
    () async {
      final directory = await Directory.systemTemp.createTemp('classsync-v10-');
      final file = File('${directory.path}/upgrade.sqlite');
      var db = ClassSyncDatabase(NativeDatabase(file));
      try {
        await db.initialize();
        await db.saveSettings(
          AppSettings.defaults.copyWith(
            notionSummariesDataSourceId: 'original-source',
          ),
        );
        await db.discoverJob(
          id: 'old',
          firefliesId: 'recording-old',
          title: 'Saved',
          meetingDate: DateTime.utc(2026),
        );
        await db.setJobStatus('old', SyncJobStatus.publishing, 'Interrupted');
        await db.customStatement(
          'ALTER TABLE sync_jobs DROP COLUMN publication_attempt_source',
        );
        await db.customStatement('DROP TABLE academic_snapshot_checkpoints');
        await db.customStatement('DROP TABLE local_academic_transitions');
        await db.customStatement('PRAGMA user_version=10');
        await db.close();
        db = ClassSyncDatabase(NativeDatabase(file));
        expect(
          (await db.readJob('old'))!.publicationAttemptSource,
          'original-source',
        );
        await db.close();
        db = ClassSyncDatabase(NativeDatabase(file));
        expect(
          (await db.readJob('old'))!.publicationAttemptSource,
          'original-source',
        );
        await db.saveNotionPage('old', 'recovered-page', null);
        expect((await db.readJob('old'))!.publicationAttemptSource, isNull);
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'remote snapshot imports a new terminal job instead of queueing it',
    () async {
      final date = DateTime.utc(2026);
      await database.mergeSyncedJob(
        SyncJob(
          id: 'remote',
          firefliesId: 'remote-fireflies',
          title: 'Published',
          meetingDate: date,
          status: SyncJobStatus.success,
          sourceType: 'fireflies',
          attemptCount: 1,
          discoveredAt: date,
          updatedAt: date,
          notionPageId: 'published-page',
        ),
      );
      final job = (await database.readJob('remote'))!;
      expect(job.status, SyncJobStatus.success);
      expect(job.notionPageId, 'published-page');
      expect(job.lastErrorType, isNull);
      expect(
        (await database.watchJobEvents('remote').first).last.message,
        'Status synced from another device: published to Notion',
      );
      expect(await database.claimRunnableJobs(owner: 'local'), isEmpty);
    },
  );

  test('incomplete remote snapshot retains the published page link', () async {
    final date = DateTime.utc(2026);
    SyncJob snapshot(DateTime updatedAt, {String? pageId, String? url}) =>
        SyncJob(
          id: 'published',
          firefliesId: 'meeting-with-note',
          title: 'Lecture',
          meetingDate: date,
          status: SyncJobStatus.duplicate,
          sourceType: 'fireflies',
          attemptCount: 0,
          discoveredAt: date,
          updatedAt: updatedAt,
          notionPageId: pageId,
          notionUrl: url,
        );

    await database.mergeSyncedJob(
      snapshot(date, pageId: 'first-page', url: 'https://notion.so/first'),
    );
    await database.mergeSyncedJob(snapshot(date.add(const Duration(days: 1))));
    final retained = (await database.readJob('published'))!;
    expect(retained.notionPageId, 'first-page');
    expect(retained.notionUrl, 'https://notion.so/first');

    await database.mergeSyncedJob(
      snapshot(date.add(const Duration(days: 2)), pageId: 'second-page'),
    );
    final replaced = (await database.readJob('published'))!;
    expect(replaced.notionPageId, 'second-page');
    expect(replaced.notionUrl, isNull);
  });

  test('remote snapshot cannot erase an active local lease', () async {
    await database.discoverJob(
      id: 'local',
      firefliesId: 'meeting',
      title: 'Local',
      meetingDate: DateTime.utc(2026),
    );
    await database.claimJob(id: 'local', owner: 'worker');
    final date = DateTime.now().toUtc().add(const Duration(minutes: 1));
    await database.mergeSyncedJob(
      SyncJob(
        id: 'remote-id',
        firefliesId: 'meeting',
        title: 'Remote',
        meetingDate: date,
        status: SyncJobStatus.queued,
        sourceType: 'fireflies',
        attemptCount: 0,
        discoveredAt: date,
        updatedAt: date,
      ),
    );
    expect((await database.readJob('local'))!.leaseOwner, 'worker');
  });

  test('active cache filters Done subjects', () async {
    await database.replaceSubjects([
      _subject('active', 'In progress'),
      _subject('done', 'Done'),
    ]);

    final active = await database.readActiveSubjects();

    expect(active.map((subject) => subject.name), ['active']);
    expect((await database.readSubjects()).map((subject) => subject.name), [
      'active',
      'done',
    ]);
  });

  test('initialization preserves completed setup settings', () async {
    final configured = AppSettings.defaults.copyWith(
      setupComplete: true,
      notionSubjectsDataSourceId: 'subjects-source',
      notionSummariesDataSourceId: 'summaries-source',
    );
    await database.saveSettings(configured);

    await database.initialize();
    final restored = await database.readSettings();

    expect(restored.setupComplete, isTrue);
    expect(restored.notionSubjectsDataSourceId, 'subjects-source');
    expect(restored.notionSummariesDataSourceId, 'summaries-source');
  });

  test('deduplicates jobs by Fireflies ID', () async {
    final first = await database.discoverJob(
      id: 'one',
      firefliesId: 'meeting-1',
      title: 'Lecture',
      meetingDate: DateTime.utc(2026),
    );
    final duplicate = await database.discoverJob(
      id: 'two',
      firefliesId: 'meeting-1',
      title: 'Lecture duplicate',
      meetingDate: DateTime.utc(2026),
    );

    expect(first, isTrue);
    expect(duplicate, isFalse);
    expect(await database.watchJobs().first, hasLength(1));
  });

  test('persists queue state and timeline before side effects', () async {
    await database.discoverJob(
      id: 'job',
      firefliesId: 'meeting',
      title: 'Lecture',
      meetingDate: DateTime.utc(2026),
    );
    await database.setJobStatus(
      'job',
      SyncJobStatus.fetchingTranscript,
      'Fetching',
    );

    expect(
      (await database.readJob('job'))?.status,
      SyncJobStatus.fetchingTranscript,
    );
    expect(await database.watchJobEvents('job').first, hasLength(2));
  });

  test('successful transition clears an earlier retryable error', () async {
    await database.discoverJob(
      id: 'recovered',
      firefliesId: 'meeting-recovered',
      title: 'Recovered lecture',
      meetingDate: DateTime.utc(2026),
    );
    await database.markFailure(
      id: 'recovered',
      errorType: 'Gemini.timeout',
      message: 'Gemini is temporarily unavailable.',
      retryable: true,
      nextRetryAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
    );

    await database.setJobStatus(
      'recovered',
      SyncJobStatus.success,
      'Published to Notion',
      terminal: true,
    );

    final job = (await database.readJob('recovered'))!;
    expect(job.lastErrorType, isNull);
    expect(job.lastErrorMessage, isNull);
    expect(job.nextRetryAt, isNull);
  });

  test(
    'published replacement stores prior content but clears active pointers',
    () async {
      await database.discoverJob(
        id: 'manual-subject',
        firefliesId: 'meeting-manual',
        title: 'Lecture',
        meetingDate: DateTime.utc(2026),
      );
      await database.saveClassification(
        'manual-subject',
        const ClassificationResult(
          decision: ClassificationDecision.match,
          subjectId: 'old',
          subjectName: 'Old subject',
          confidence: 0.98,
          candidates: [],
          reasoningSummary: [],
        ),
      );
      await database.saveSummary(
        'manual-subject',
        const LectureSummary(title: 'Old summary', context: '', sections: []),
      );
      await database.saveNotionPage(
        'manual-subject',
        'page-id',
        'https://notion.so/page-id',
      );
      await database.setJobStatus(
        'manual-subject',
        SyncJobStatus.success,
        'Published',
        terminal: true,
      );

      final original = (await database.readJob('manual-subject'))!;
      await database.beginSummaryReplacement(
        original,
        'summaries-source',
        subject: _subject('new', 'In progress'),
      );

      final job = (await database.readJob('manual-subject'))!;
      expect(job.status, SyncJobStatus.queued);
      expect(job.subjectId, 'new');
      expect(job.classificationConfidence, isNull);
      expect(job.classificationCandidatesJson, isNull);
      expect(job.summaryJson, isNull);
      expect(job.reprocessMode, 'replacement');
      expect(job.notionPageId, isNull);
      expect(job.notionUrl, isNull);
      expect(job.summaryReplacement?.oldPageId, 'page-id');
      expect(job.summaryReplacement?.oldSummaryJson, original.summaryJson);
      final outdatedCheckpoint = job.summaryReplacement!;
      await database.purgeStoredContent();
      await database.checkpointSummaryReplacement(job.id, outdatedCheckpoint);
      final purged = (await database.readJob(job.id))!;
      expect(purged.summaryReplacement?.oldPageId, 'page-id');
      expect(purged.summaryReplacement?.oldSummaryJson, isNull);
    },
  );

  test(
    'active lease excludes another worker and expired lease recovers',
    () async {
      await database.discoverJob(
        id: 'leased',
        firefliesId: 'meeting-leased',
        title: 'Lecture',
        meetingDate: DateTime.utc(2026),
      );
      expect(
        await database.claimJob(
          id: 'leased',
          owner: 'worker-a',
          leaseDuration: const Duration(minutes: 1),
        ),
        isTrue,
      );
      expect(await database.claimJob(id: 'leased', owner: 'worker-b'), isFalse);
      await database.setJobStatus(
        'leased',
        SyncJobStatus.summarizing,
        'Summarizing',
      );
      await database.renewLease(
        'leased',
        'worker-a',
        duration: const Duration(seconds: -1),
      );
      expect(await database.claimJob(id: 'leased', owner: 'worker-b'), isTrue);
      expect((await database.readJob('leased'))?.leaseOwner, 'worker-b');
    },
  );

  test('unknown persisted status fails closed', () async {
    await database.discoverJob(
      id: 'corrupt',
      firefliesId: 'meeting-corrupt',
      title: 'Lecture',
      meetingDate: DateTime.utc(2026),
    );
    await database.customStatement(
      "UPDATE sync_jobs SET status = 'future_unknown' WHERE id = 'corrupt'",
    );
    expect((await database.readJob('corrupt'))?.status, SyncJobStatus.corrupt);
    expect(await database.claimJob(id: 'corrupt', owner: 'worker'), isFalse);
  });
}

AcademicSubject _subject(String name, String status) => AcademicSubject(
  notionId: name,
  name: name,
  year: '3º Ano',
  semester: '1º Semestre',
  status: status,
  lastSyncedAt: DateTime.utc(2026),
);
