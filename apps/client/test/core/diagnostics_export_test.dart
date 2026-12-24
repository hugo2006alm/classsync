import 'dart:convert';

import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/logging/diagnostics_export.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _NextSchemaDatabase extends ClassSyncDatabase {
  _NextSchemaDatabase() : super(NativeDatabase.memory());

  @override
  int get schemaVersion => super.schemaVersion + 1;
}

Future<Map<String, dynamic>> _report(
  ClassSyncDatabase database, {
  List<SyncJob>? jobs,
  AppSettings settings = AppSettings.defaults,
}) async =>
    jsonDecode(
          await buildDiagnosticsExport(
            database: database,
            settings: settings,
            jobs: jobs,
            version: '0.0.0-fixture',
            platform: 'synthetic',
            generatedAt: DateTime.utc(2026, 12, 24),
          ),
        )
        as Map<String, dynamic>;

SyncJob _job(
  int index, {
  String sourceType = 'fireflies:private-source-canary',
  String? errorType = 'Gemini.rate_limited',
}) => SyncJob(
  id: 'private-id-$index',
  firefliesId: 'private-recording-$index',
  title: 'private-title-$index',
  meetingDate: DateTime.utc(2026, 12, 1),
  status: SyncJobStatus.failedRetryable,
  sourceType: sourceType,
  attemptCount: 2,
  discoveredAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 2),
  transcriptJson: '{"text":"private-transcript-canary"}',
  summaryJson: '{"body":"private-summary-canary"}',
  firefliesUrl: 'https://private-url-canary.invalid',
  subjectId: 'private-subject-canary',
  subjectName: 'A private class',
  notionPageId: 'private-notion-page',
  notionUrl: 'https://private-notion-url.invalid',
  lastErrorType: errorType,
  lastErrorMessage: 'Arbitrary "private" error body with no credential label',
  leaseOwner: 'private-lease-canary',
);

void main() {
  test(
    'reported actual schema follows a synthetic next schema version',
    () async {
      final database = _NextSchemaDatabase();
      addTearDown(database.close);
      await database.initialize();
      final physical =
          (await database.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version');
      expect(physical, database.schemaVersion);
      final output = await _report(database, jobs: []);
      expect(output['database'], {
        'status': 'ready',
        'schemaVersion': physical,
        'expectedSchemaVersion': database.schemaVersion,
      });
      expect(output['queueStatus'], 'ready');
      expect(output['queueEntries'], 0);
    },
  );

  test('report distinguishes mismatched actual schema from target', () async {
    final database = ClassSyncDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await database.initialize();
    final simulatedOld = database.schemaVersion - 1;
    // Only the disposable in-memory fixture changes its user_version.
    await database.customStatement('PRAGMA user_version = $simulatedOld');
    final output = await _report(database, jobs: []);
    expect(output['database'], {
      'status': 'schema_mismatch',
      'schemaVersion': simulatedOld,
      'expectedSchemaVersion': database.schemaVersion,
    });
    expect(
      (await database.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version'),
      simulatedOld,
      reason: 'export must not change the stored schema marker',
    );
  });

  test(
    'unavailable database/queue report unknown, not ready or empty',
    () async {
      final database = ClassSyncDatabase(NativeDatabase.memory());
      await database.initialize();
      final expected = database.schemaVersion;
      await database.close();
      final output = await _report(database);
      expect(output['database'], {
        'status': 'unavailable',
        'schemaVersion': null,
        'expectedSchemaVersion': expected,
      });
      expect(output['queueStatus'], 'unavailable');
      expect(output['queueEntries'], isNull);
      expect(output['jobs'], isEmpty);
    },
  );

  test(
    'bounded allowlisted report retains counts without raw records',
    () async {
      final database = ClassSyncDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.initialize();
      final jobs = [
        _job(0, sourceType: 'manual', errorType: null),
        _job(1),
        _job(
          2,
          sourceType: 'arbitrary-private-source',
          errorType: 'Gemini.private-error',
        ),
        _job(3, errorType: 'private-integration.rate_limited'),
        for (var index = 4; index < 105; index++) _job(index),
      ];
      final output = await _report(
        database,
        jobs: jobs,
        settings: AppSettings.defaults.copyWith(
          relayBaseUrl: 'https://private-relay-url.invalid',
          notionSubjectsDataSourceId: 'private-subjects-source',
          notionSummariesDataSourceId: 'private-summaries-source',
        ),
      );
      expect(output['diagnosticsFormatVersion'], 2);
      expect(output['queueEntries'], jobs.length);
      expect(output['jobsTruncated'], isTrue);
      expect(output['relayConfigured'], isTrue);
      expect(output['notionSubjectsMapped'], isTrue);
      expect(output['notionSummariesMapped'], isTrue);
      final records = (output['jobs'] as List).cast<Map>();
      expect(records, hasLength(100));
      expect(records.first.keys.toSet(), {
        'entry',
        'status',
        'sourceType',
        'attemptCount',
        'lastErrorType',
        'updatedAt',
      });
      expect(records.first['entry'], 1);
      expect(records.last['entry'], 100);
      expect(records[0]['sourceType'], 'manual');
      expect(records[0]['lastErrorType'], isNull);
      expect(records[1]['sourceType'], 'fireflies');
      expect(records[1]['lastErrorType'], 'Gemini.rate_limited');
      expect(records[2]['sourceType'], 'other');
      expect(records[2]['lastErrorType'], 'unclassified');
      expect(records[3]['lastErrorType'], 'unclassified');
      expect(jsonEncode(output), isNot(contains('private')));
    },
  );
}
