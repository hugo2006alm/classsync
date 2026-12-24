import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

void main() {
  test(
    'local foreground, stale account, lecture and library entry points fail closed',
    () async {
      final fixture = AcademicOnlyFixture();
      await fixture.initialize();
      try {
        await fixture.database.saveSettings(
          localAcademicSettings.copyWith(backgroundMobileSync: true),
        );
        for (final key in [
          CredentialKey.syncAccountId,
          CredentialKey.syncLocalOwnerId,
          CredentialKey.syncAccountAuthSecret,
          CredentialKey.syncEncryptionKey,
          CredentialKey.syncDeviceId,
          CredentialKey.relayDeviceToken,
          CredentialKey.notionToken,
          CredentialKey.geminiApiKey,
          CredentialKey.firefliesApiKey,
        ]) {
          fixture.credentials.values[key] = 'synthetic-stale';
        }
        final controller = fixture.container.read(
          syncControllerProvider.notifier,
        );
        for (final reason in SyncReason.values) {
          await controller.run(reason);
          final result = fixture.container.read(syncControllerProvider);
          expect(result.hasError, isFalse, reason: reason.name);
          expect(result.valueOrNull, isNull);
        }
        final device = fixture.container.read(deviceSyncServiceProvider);
        expect((await device.synchronize()).connected, isFalse);
        await device.pushConfiguration();
        await expectLater(
          device.restoreConfiguration(baseUrl: 'https://invalid.example'),
          throwsFormatException,
        );
        final coordinator = fixture.container.read(syncCoordinatorProvider);
        final denied = throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'lecture_not_configured',
          ),
        );
        await expectLater(coordinator.run(SyncReason.manual), denied);
        await expectLater(
          coordinator.importTranscript(
            title: 'Synthetic',
            transcriptText: 'synthetic transcript',
          ),
          denied,
        );
        await expectLater(
          coordinator.readTranscriptForDisplay('synthetic'),
          denied,
        );
        await expectLater(coordinator.retryJob('synthetic'), denied);
        final settingsSubscription = fixture.container.listen(
          settingsProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(settingsSubscription.close);
        expect(
          (await fixture.container.read(
            settingsProvider.future,
          )).isLocalAcademicOnly,
          isTrue,
        );
        await expectLater(
          fixture.container.read(notionLibraryProvider.future),
          throwsStateError,
        );
        await expectLater(
          fixture.container.read(notionPageContentProvider('synthetic').future),
          throwsStateError,
        );
        expect(
          await fixture.container.read(
            notionSubjectSummariesProvider('synthetic').future,
          ),
          isEmpty,
        );
        expect(await fixture.database.readCursor('sync_run_started'), isNull);
        final jobs = await fixture.database
            .customSelect('SELECT COUNT(*) AS count FROM sync_jobs')
            .getSingle();
        expect(jobs.read<int>('count'), 0);
        expect(
          fixture.credentials.reads.where(
            (key) => fixture.credentials.values.containsKey(key),
          ),
          isEmpty,
        );
        expect(fixture.credentials.writes, isEmpty);
        expect(fixture.requests, isEmpty);
        // A manual educational record remains available without lecture/account.
        final actions = fixture.container.read(academicHubActionsProvider);
        await actions.addManualEvaluation(
          EvaluationEvent(
            externalId: 'demo',
            title: 'Synthetic exam',
            type: 'Exam',
            start: DateTime.utc(2027, 1, 2),
            provenance: const [],
          ),
        );
        final records = await fixture.database.watchAcademicRecords().first;
        expect(
          records.singleWhere((record) => record.externalId == 'demo').title,
          'Synthetic exam',
        );
        final task = LectureTask(
          id: 'synthetic-task',
          title: 'Local study task',
          description: '',
          sourceLectureId: 'local-example',
          sourceLectureTitle: 'Local example',
          confidence: LectureActionConfidence.certain,
          supportingSegment: '',
          status: LectureTaskStatus.pending,
        );
        final record = AcademicRecord(
          key: AcademicRecord.keyFor(
            AcademicSource.manual,
            AcademicRecordKind.lectureTask,
            task.id,
          ),
          source: AcademicSource.manual,
          kind: AcademicRecordKind.lectureTask,
          externalId: task.id,
          title: task.title,
          payload: task.toJson(),
          syncedAt: DateTime.utc(2027, 1, 1),
        );
        await fixture.database.upsertAcademicRecord(record);
        await actions.updateLectureTask(
          record,
          status: LectureTaskStatus.completed,
        );
        final updated = (await fixture.database.watchAcademicRecords().first)
            .singleWhere((r) => r.key == record.key);
        expect(
          LectureTask.fromJson(updated.payload).status,
          LectureTaskStatus.completed,
        );
        expect(fixture.requests, isEmpty);
        expect(fixture.credentials.writes, isEmpty);
      } finally {
        fixture.container.dispose();
        await fixture.database.close();
      }
    },
  );
}
