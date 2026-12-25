import 'dart:async';
import 'dart:convert';

import 'package:classsync/core/academic/academic_sync_service.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/domain/academic/academic_hub_actions.dart';
import 'package:classsync/core/integrations/portal/isep_portal_client.dart';
import 'package:classsync/core/notifications/classsync_notification_service.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ClassSyncDatabase database;
  late _MemoryCredentials credentials;
  late _FakePortal portal;
  late _FakeMoodle moodle;
  late _FakeNotifications notifications;
  late AcademicSyncService service;

  setUp(() async {
    database = ClassSyncDatabase(NativeDatabase.memory());
    await database.initialize();
    await database.replaceSubjects([_subjectOne, _subjectTwo]);
    credentials = _MemoryCredentials({
      CredentialKey.portalUsername: 'student',
      CredentialKey.portalPassword: 'secret',
      CredentialKey.moodleToken: 'token',
    });
    portal = _FakePortal();
    moodle = _FakeMoodle();
    notifications = _FakeNotifications();
    service = AcademicSyncService(
      database: database,
      credentials: credentials,
      portal: portal,
      moodle: moodle,
      notifications: notifications,
    );
  });

  tearDown(() => database.close());

  test(
    'review: partial exam evidence retains distinct homonymous editions',
    () async {
      final date = DateTime(2027, 1, 21, 9);
      final old = EvaluationEvent(
        externalId: 'original-full',
        title: 'Normal · Shared name',
        type: 'Época Normal',
        subjectName: 'Shared name',
        start: date,
        provenance: const [
          AcademicProvenance(
            source: AcademicSource.portal,
            externalId: 'original-full',
          ),
        ],
      );
      portal.examFixture = [old];
      await service.synchronize(onlyStages: {'exams'});
      final oldRow = (await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
      )).single;
      await service.setEvaluationReminder(oldRow, 45);
      await database.replaceAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.enrollment,
        records: [
          for (final id in ['42', '77'])
            AcademicRecord(
              key: 'enrolled-$id',
              source: AcademicSource.portal,
              kind: AcademicRecordKind.enrollment,
              externalId: id,
              title: 'Shared name',
              syncedAt: date,
              payload: {'name': 'Shared name', 'academicYear': '2026/2027'},
            ),
        ],
      );
      portal.examFixture = [
        EvaluationEvent(
          externalId: 'edition-exam:42:normal',
          title: 'Edition 42',
          type: 'Época Normal',
          subjectName: 'Shared name',
          portalEditionId: '42',
          start: date,
          provenance: const [
            AcademicProvenance(
              source: AcademicSource.portal,
              externalId: 'edition-exam:42:normal',
              url:
                  'https://portal.isep.ipp.pt/intranet/educacao/ver_edicoes_disciplina.aspx?id=42',
            ),
          ],
        ),
      ];
      await service.synchronize(onlyStages: {'exams'});
      final rows = await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
      );
      expect(
        rows.map((r) => r.externalId),
        unorderedEquals(['original-full', 'edition-exam:42:normal']),
      );
      expect(
        rows.singleWhere((r) => r.key == oldRow.key).payload['reminderMinutes'],
        45,
      );
      expect(
        await database.readCursor('academic_partial_examSchedule'),
        isNotNull,
      );
    },
  );
  test(
    'a falsely fresh empty legacy enrolment is recovered without forced sync',
    () async {
      final now = DateTime.now().toUtc();
      await database.saveCursor('academic_success_enrollment', now);
      await database.saveCursor('academic_attempt_enrollment', now);
      await service.synchronize(force: false, onlyStages: {'enrollment'});
      final saved = await database.readAcademicRecords(
        kind: AcademicRecordKind.enrollment,
      );
      expect(saved.single.externalId, 'enrollment-1');
      expect(await database.readCursor('academic_problem_enrollment'), isNull);
    },
  );

  test(
    'unverified empty enrolment preserves the saved list and verified timestamp',
    () async {
      await service.synchronize(onlyStages: {'enrollment'});
      final lastGood = await database.readCursor('academic_success_enrollment');
      expect(lastGood, isNotNull);
      portal.emptyEnrollment = true;
      final result = await service.synchronize(onlyStages: {'enrollment'});
      expect(result.errors, isNotEmpty);
      expect(
        await database.readCursor('academic_success_enrollment'),
        lastGood,
      );
      expect(
        await database.readCursor('academic_problem_enrollment'),
        isNotNull,
      );
      expect(
        (await database.readAcademicRecords(
          kind: AcademicRecordKind.enrollment,
        )).single.title,
        'Bases de Dados',
      );
    },
  );

  test(
    'finance failure preserves prior verification without blocking calendar or notices',
    () async {
      await service.synchronize(onlyStages: {'finance'});
      final saved = await database.readCursor('academic_success_finance');
      final charge = (await database.readAcademicRecords(
        kind: AcademicRecordKind.tuitionCharge,
      )).single;
      portal.financeFails = true;
      final result = await service.synchronize(
        onlyStages: {'finance', 'schoolCalendar', 'notices'},
      );
      expect(result.errors, hasLength(1));
      expect(await database.readCursor('academic_success_finance'), saved);
      expect(await database.readCursor('academic_problem_finance'), isNotNull);
      expect(
        await database.readCursor('academic_success_schoolCalendar'),
        isNotNull,
      );
      expect(await database.readCursor('academic_success_notices'), isNotNull);
      expect(await database.readAcademicRecord(charge.key), isNotNull);
    },
  );

  test(
    'removed tuition charge retains cancellation retry identity; paid/update stop old reminders',
    () async {
      await service.synchronize(onlyStages: {'finance'});
      final charge = (await database.readAcademicRecords(
        kind: AcademicRecordKind.tuitionCharge,
      )).single;
      await service.setTuitionReminder(charge, 1440, overdueReminder: true);
      expect(
        notifications.activeReminders.keys,
        containsAll(['${charge.key}:due', '${charge.key}:daily']),
      );
      portal.tuitionCharges = [
        TuitionCharge(
          id: 'fee-1',
          title: 'Tuition fee',
          state: TuitionPaymentState.pending,
          sourceUrl: 'https://portal.isep.ipp.pt/payments',
          amount: 120.5,
          dueAt: DateTime.now().add(const Duration(days: 12)),
        ),
      ];
      await service.synchronize(onlyStages: {'finance'});
      expect(
        notifications.activeReminders['${charge.key}:due'],
        portal.tuitionCharges.single.dueAt!.subtract(const Duration(days: 1)),
      );
      portal.tuitionCharges = [];
      notifications.failCancel = true;
      final failed = await service.synchronize(onlyStages: {'finance'});
      expect(failed.errors, isNotEmpty);
      expect(await database.readAcademicRecord(charge.key), isNotNull);
      notifications.failCancel = false;
      final recovered = await service.synchronize(onlyStages: {'finance'});
      expect(recovered.errors, isEmpty);
      expect(await database.readAcademicRecord(charge.key), isNull);
      expect(notifications.activeReminders, isEmpty);
      await expectLater(
        service.setTuitionReminder(charge, 60, overdueReminder: true),
        throwsA(isA<AcademicActionFailure>()),
      );
    },
  );

  test(
    'offline local repair cancels both tuition reminder variants and preserves other sources',
    () async {
      final bad = AcademicRecord(
        key: 'bad-finance',
        source: AcademicSource.portal,
        kind: AcademicRecordKind.tuitionCharge,
        externalId: 'bad-finance',
        title: 'Malformed charge',
        payload: const {'title': 20262027},
        syncedAt: DateTime.now().toUtc(),
      );
      await database.upsertAcademicRecord(bad);
      await database.saveCursor(
        'academic_success_finance',
        DateTime.now().toUtc(),
      );
      await database.saveCursor(
        'academic_success_schoolCalendar',
        DateTime.now().toUtc(),
      );
      service = AcademicSyncService(
        database: database,
        credentials: credentials,
        portal: portal,
        moodle: moodle,
        notifications: notifications,
        networkAvailable: () => false,
      );
      await service.synchronize(onlyStages: {'finance'});
      expect(portal.authenticationCount, 0);
      expect(await database.readAcademicRecord(bad.key), isNull);
      expect(
        notifications.cancelled,
        containsAll([bad.key, '${bad.key}:due', '${bad.key}:daily']),
      );
      expect(await database.readCursor('academic_success_finance'), isNull);
      expect(
        await database.readCursor('academic_success_schoolCalendar'),
        isNotNull,
      );
    },
  );

  test(
    'official summaries stay separate from ambiguous or date-only local lectures',
    () async {
      final day = DateTime(2026, 10, 5);
      Future<void> localLecture(String id, int hour) async {
        await database.discoverJob(
          id: id,
          firefliesId: 'fixture-$id',
          title: 'Synthetic lecture',
          meetingDate: DateTime(day.year, day.month, day.day, hour),
        );
        await database.prepareManualSubject(id, _subjectOne);
      }

      await localLecture('lecture-a', 10);
      await localLecture('lecture-b', 11);
      await localLecture('lecture-c', 16);
      OfficialLessonSummary summary(String id, int hour) =>
          OfficialLessonSummary(
            id: id,
            subjectCode: 'BDAD',
            subjectName: 'Bases de Dados',
            date: DateTime(day.year, day.month, day.day, hour),
            text: 'Official fixture content',
            sourceUrl: 'https://portal.isep.ipp.pt/summaries',
          );
      portal.summaryFixture = [
        summary('date-only', 0),
        summary('ambiguous', 10),
        summary('unique', 16),
      ];
      final result = await service.synchronize(onlyStages: {'summaries'});
      expect(result.errors, isEmpty);
      final records = await database.readAcademicRecords(
        kind: AcademicRecordKind.lessonSummary,
      );
      expect(records, hasLength(3));
      final byId = {for (final item in records) item.externalId: item.payload};
      expect(byId['date-only']!['matchedLectureId'], isNull);
      expect(byId['ambiguous']!['matchedLectureId'], isNull);
      expect(byId['unique']!['matchedLectureId'], 'lecture-c');
      expect(byId['unique']!['coverageNeedsReview'], isFalse);
      expect(
        (await database.readJobs()).every((job) => job.summaryJson == null),
        isTrue,
      );
    },
  );

  test(
    'disabled ISEP sources make no requests and cancel imported reminders',
    () async {
      final now = DateTime.now().toUtc();
      await database.upsertAcademicRecord(
        AcademicRecord(
          key: 'portal-exam',
          source: AcademicSource.portal,
          kind: AcademicRecordKind.evaluation,
          externalId: 'portal-exam',
          title: 'Portal exam',
          payload: const {},
          syncedAt: now,
        ),
      );
      await database.upsertAcademicRecord(
        AcademicRecord(
          key: 'local-task',
          source: AcademicSource.manual,
          kind: AcademicRecordKind.lectureTask,
          externalId: 'local-task',
          title: 'Local task',
          payload: const {},
          syncedAt: now,
        ),
      );
      final settings = await database.readSettings();
      await database.saveSettings(
        settings.copyWith(academicIntegrationsEnabled: false),
      );
      final result = await service.synchronize();
      expect(result.configured, isFalse);
      expect(portal.authenticationCount, 0);
      expect(moodle.synchronizationCount, 0);
      expect(notifications.cancelled, contains('portal-exam'));
      expect(notifications.cancelled, isNot(contains('local-task')));
      expect(await database.readAcademicRecord('portal-exam'), isNotNull);
    },
  );

  test(
    'cache repair preserves valid and user data and retries reminder cancellation',
    () async {
      final now = DateTime.now().toUtc();
      await database.saveCursor('academic_success_finance', now);
      await database.saveCursor('academic_attempt_finance', now);
      final bad = AcademicRecord(
        key: 'bad',
        source: AcademicSource.portal,
        kind: AcademicRecordKind.tuitionCharge,
        externalId: 'bad',
        title: 'Ano Letivo : 2026/2027',
        payload: {'title': 'Ano Letivo : 2026/2027', 'amount': 20262027.0},
        syncedAt: now,
      );
      await database.upsertAcademicRecord(bad);
      await database.upsertAcademicRecord(
        bad.copyWith(payload: {...bad.payload, 'reminderMinutesBefore': 60}),
      );
      for (final record in [
        AcademicRecord(
          key: 'valid',
          source: AcademicSource.portal,
          kind: AcademicRecordKind.tuitionCharge,
          externalId: 'valid',
          title: 'Propina',
          payload: const TuitionCharge(
            id: 'valid',
            title: 'Propina',
            state: TuitionPaymentState.paid,
            amount: 69.7,
            sourceUrl: 'https://portal.isep.ipp.pt/finance',
          ).toJson(),
          syncedAt: now,
        ),
        AcademicRecord(
          key: 'manual',
          source: AcademicSource.manual,
          kind: AcademicRecordKind.lectureTask,
          externalId: 'manual',
          title: 'Morada EXAMPLE DTO',
          payload: {'status': 'completed'},
          syncedAt: now,
        ),
        AcademicRecord(
          key: 'notice',
          source: AcademicSource.portal,
          kind: AcademicRecordKind.portalNotification,
          externalId: 'notice',
          title: 'Important notice ' * 30,
          payload: {'read': true},
          syncedAt: now,
        ),
      ]) {
        await database.upsertAcademicRecord(record);
      }
      notifications.failCancel = true;
      await service.repairPortalCache();
      expect(await database.readAcademicRecord('bad'), isNotNull);
      notifications.failCancel = false;
      await service.repairPortalCache();
      await service.repairPortalCache();
      expect(
        (await database.readAcademicRecords())
            .map((record) => record.key)
            .toSet(),
        {'valid', 'manual', 'notice'},
      );
      expect(
        (await database.readAcademicRecord('manual'))!.payload['status'],
        'completed',
      );
      expect((await database.watchAcademicChanges().first), isEmpty);
      expect(await database.readCursor('academic_success_finance'), isNull);
      expect(await database.readCursor('academic_attempt_finance'), isNull);
      expect(notifications.cancelled, ['bad', 'bad:due', 'bad:daily']);
    },
  );

  test(
    'repairs registration placeholders without invalidating the exam schedule',
    () async {
      final now = DateTime.utc(2027, 1, 1);
      Future<void> cache(String key, Map<String, dynamic> evidence) =>
          database.upsertAcademicRecord(
            AcademicRecord(
              key: key,
              source: AcademicSource.portal,
              kind: AcademicRecordKind.examRegistration,
              externalId: key,
              title: 'Época Normal · Sample subject',
              payload: {
                'subjectName': 'Sample subject',
                'examType': 'Época Normal',
                'fee': '0,00 EUR',
                'state': 'unknown',
                ...evidence,
              },
              syncedAt: now,
            ),
          );
      await cache('roster-placeholder', {});
      await cache('legacy-dated', {'examAt': '2027-01-15T09:30:00'});
      await cache('legacy-window', {'registrationClosesAt': '2027-01-14'});
      await cache('legacy-registered', {'state': 'registered'});
      for (final cursor in [
        'academic_success_exams',
        'academic_attempt_exams',
        'academic_success_examRegistrations',
        'academic_partial_examRegistrations',
        'academic_success_examSchedule',
      ]) {
        await database.saveCursor(cursor, now);
      }
      await service.repairPortalCache();
      expect(
        (await database.readAcademicRecords()).map((record) => record.key),
        unorderedEquals(['legacy-dated', 'legacy-window', 'legacy-registered']),
      );
      expect(notifications.cancelled, ['roster-placeholder']);
      expect(await database.readCursor('academic_success_exams'), isNull);
      expect(await database.readCursor('academic_attempt_exams'), isNull);
      expect(
        await database.readCursor('academic_success_examRegistrations'),
        isNull,
      );
      expect(
        await database.readCursor('academic_partial_examRegistrations'),
        isNull,
      );
      expect(
        (await database.readCursor('academic_success_examSchedule'))?.toUtc(),
        now,
      );
    },
  );

  test('task state changes are timestamped and sync immediately', () async {
    var syncCalls = 0;
    service = AcademicSyncService(
      database: database,
      credentials: credentials,
      portal: portal,
      moodle: moodle,
      notifications: notifications,
      synchronizeTasks: () async => syncCalls += 1,
    );
    final task = LectureTask(
      id: 'task-sync',
      title: 'Sync me',
      description: '',
      sourceLectureId: 'lecture-sync',
      sourceLectureTitle: 'Lecture',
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
      syncedAt: DateTime.utc(2026, 9, 21),
    );
    await database.upsertAcademicRecord(record);

    await service.updateLectureTask(
      record,
      status: LectureTaskStatus.dismissed,
    );

    final saved = await database.readAcademicRecord(record.key);
    expect(saved!.payload['status'], 'dismissed');
    expect(
      DateTime.tryParse(saved.payload['statusUpdatedAt'] as String),
      isNotNull,
    );
    expect(syncCalls, 1);
  });

  group('stale evaluation reminder intent', () {
    final start = DateTime.now().toUtc().add(const Duration(days: 30));
    final syncedAt = DateTime.utc(2026, 12, 1);
    AcademicRecord row({
      AcademicSource source = AcademicSource.portal,
      String id = 'reminder-evaluation',
      String title = 'Synthetic exam',
      String type = 'Exam',
      String? subjectId = 'subject-1',
      DateTime? at,
      int? minutes,
      ExamRegistrationState registration = ExamRegistrationState.unknown,
      Map<String, dynamic> extra = const {},
      String? topTitle,
      DateTime? endIndex,
    }) {
      final event = EvaluationEvent(
        externalId: id,
        title: title,
        type: type,
        subjectId: subjectId,
        subjectName: 'Synthetic subject',
        start: at ?? start,
        end: (at ?? start).add(const Duration(hours: 2)),
        provenance: [AcademicProvenance(source: source, externalId: id)],
        reminderMinutes: minutes,
        registrationState: registration,
      );
      return AcademicRecord(
        key: AcademicRecord.keyFor(source, AcademicRecordKind.evaluation, id),
        source: source,
        kind: AcademicRecordKind.evaluation,
        externalId: id,
        title: topTitle ?? title,
        subjectId: subjectId,
        startsAt: event.start,
        endsAt: endIndex ?? event.end,
        payload: {...event.toJson(), ...extra},
        syncedAt: syncedAt,
      );
    }

    Future<AcademicRecord> persist(AcademicRecord record) async {
      await database.upsertAcademicRecord(record);
      return (await database.readAcademicRecord(record.key))!;
    }

    Future<AcademicRecord> read(String key) async =>
        (await database.readAcademicRecord(key))!;
    Future<int> history() async =>
        (await database.watchAcademicChanges().first).length;
    Future<void> expectNoEffect(AcademicRecord before, int changes) async {
      final after = await read(before.key);
      expect(after.fingerprint, before.fingerprint);
      expect(after.title, before.title);
      expect(after.subjectId, before.subjectId);
      expect(after.startsAt, before.startsAt);
      expect(after.endsAt, before.endsAt);
      expect(after.syncedAt, before.syncedAt);
      expect(await history(), changes);
      expect(notifications.permissionRequests, 0);
      expect(notifications.cancelled, isEmpty);
      expect(notifications.scheduled, isEmpty);
    }

    test(
      'same-second disjoint registration metadata survives reminder-only edit',
      () async {
        final shown = await persist(row());
        final current = await persist(
          row(
            registration: ExamRegistrationState.registered,
            extra: {
              'unknownExtension': {'preserve': true},
            },
          ),
        );
        expect(shown.syncedAt, current.syncedAt);
        final changes = await history();
        await service.setEvaluationReminder(shown, 60);
        final saved = await read(shown.key);
        expect(saved.payload, {...current.payload, 'reminderMinutes': 60});
        expect(saved.startsAt, current.startsAt);
        expect(saved.endsAt, current.endsAt);
        expect(await history(), changes);
        expect(notifications.permissionRequests, 1);
        expect(notifications.scheduled, [shown.key]);
      },
    );

    for (final changed in [
      'reminder',
      'title',
      'schedule',
      'rawStart',
      'subject',
      'provenance',
      'type',
      'location',
    ]) {
      test(
        'same-second conflicting $changed refuses without local or native effects',
        () async {
          final shown = await persist(row());
          final current = await persist(
            row(
              minutes: changed == 'reminder' ? 1440 : null,
              title: changed == 'title' ? 'Other exam' : 'Synthetic exam',
              at: changed == 'schedule'
                  ? start.add(const Duration(days: 1))
                  : start,
              subjectId: changed == 'subject' ? 'subject-2' : 'subject-1',
              type: changed == 'type' ? 'Test' : 'Exam',
              extra: {
                if (changed == 'rawStart')
                  'start': start
                      .add(const Duration(hours: 1))
                      .toIso8601String(),
                if (changed == 'provenance')
                  'provenance': [
                    {
                      'source': 'portal',
                      'externalId': 'other-evaluation',
                      'url': null,
                    },
                  ],
                if (changed == 'location') 'location': 'Different room',
              },
            ),
          );
          final changes = await history();
          await expectLater(
            service.setEvaluationReminder(shown, 60),
            throwsA(isA<AcademicActionFailure>()),
          );
          await expectNoEffect(current, changes);
        },
      );
    }

    test('deleted row is not resurrected by a reminder edit', () async {
      final shown = await persist(row());
      final changes = await history();
      await database.deleteAcademicRecord(shown.key);
      await expectLater(
        service.setEvaluationReminder(shown, 60),
        throwsA(isA<AcademicActionFailure>()),
      );
      expect(await database.readAcademicRecord(shown.key), isNull);
      expect(await history(), changes);
      expect(notifications.permissionRequests, 0);
      expect(notifications.cancelled, isEmpty);
      expect(notifications.scheduled, isEmpty);
    });

    test(
      'unknown raw source cannot become a manual reminder mutation',
      () async {
        final shown = await persist(row(source: AcademicSource.manual));
        await database.customStatement(
          'UPDATE academic_cache_records SET source = ? WHERE record_key = ?',
          ['unknown-source', shown.key],
        );
        final changes = await history();
        await expectLater(
          service.setEvaluationReminder(shown, 60),
          throwsA(isA<AcademicActionFailure>()),
        );
        final raw = await database
            .customSelect('SELECT source FROM academic_cache_records')
            .getSingle();
        expect(raw.read<String>('source'), 'unknown-source');
        await expectNoEffect(shown, changes);
      },
    );

    test(
      'malformed current payload identity, date or provenance refuses',
      () async {
        for (final extra in <Map<String, dynamic>>[
          {'externalId': 'other-evaluation'},
          {'start': 'not-a-date'},
          {
            'provenance': [
              {'source': 'unknown', 'externalId': 'reminder-evaluation'},
            ],
          },
          {'reminderMinutes': 'sixty'},
        ]) {
          final current = await persist(row(extra: extra));
          final changes = await history();
          await expectLater(
            service.setEvaluationReminder(current, 60),
            throwsA(isA<AcademicActionFailure>()),
          );
          await expectNoEffect(current, changes);
        }
      },
    );

    for (final newer in <int?>[null, 1440]) {
      test(
        'pending permission completion cannot overwrite newer $newer native intent',
        () async {
          final shown = await persist(row());
          final entered = Completer<void>();
          final release = Completer<void>();
          notifications.permissionGate = () async {
            if (!entered.isCompleted) {
              entered.complete();
              await release.future;
            }
          };
          final first = service.setEvaluationReminder(shown, 60);
          final staleCompletion = expectLater(
            first,
            throwsA(isA<AcademicActionFailure>()),
          );
          try {
            await entered.future;
            final committed = await read(shown.key);
            expect(committed.payload['reminderMinutes'], 60);
            await service.setEvaluationReminder(committed, newer);
            final current = await read(shown.key);
            expect(current.payload['reminderMinutes'], newer);
            final priorCancels = List<String>.of(notifications.cancelled);
            final priorSchedules = List<String>.of(notifications.scheduled);
            final priorActive = Map<String, DateTime>.of(
              notifications.activeReminders,
            );
            release.complete();
            await staleCompletion;
            expect(notifications.cancelled, priorCancels);
            expect(notifications.scheduled, priorSchedules);
            expect(notifications.activeReminders, priorActive);
            expect((await read(shown.key)).fingerprint, current.fingerprint);
            if (newer == null) {
              expect(notifications.activeReminders, isEmpty);
            } else {
              expect(
                notifications.activeReminders[shown.key],
                start.subtract(Duration(minutes: newer)),
              );
            }
          } finally {
            if (!release.isCompleted) release.complete();
            await staleCompletion;
          }
        },
      );
    }

    test(
      'same final reminder value does not revive superseded pending permission',
      () async {
        final shown = await persist(row());
        final entered = Completer<void>();
        final release = Completer<void>();
        notifications.permissionGate = () async {
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };
        final first = service.setEvaluationReminder(shown, 60);
        final staleCompletion = expectLater(
          first,
          throwsA(isA<AcademicActionFailure>()),
        );
        try {
          await entered.future;
          await service.setEvaluationReminder(await read(shown.key), null);
          // A separate service against the same DB instance is also a supported
          // same-isolate caller. The latest accepted action owns native effects.
          final secondService = AcademicSyncService(
            database: database,
            credentials: credentials,
            portal: portal,
            moodle: moodle,
            notifications: notifications,
          );
          await secondService.setEvaluationReminder(await read(shown.key), 60);
          final before = await read(shown.key);
          final priorCancels = List<String>.of(notifications.cancelled);
          final priorSchedules = List<String>.of(notifications.scheduled);
          release.complete();
          await staleCompletion;
          expect(notifications.cancelled, priorCancels);
          expect(notifications.scheduled, priorSchedules);
          expect((await read(shown.key)).fingerprint, before.fingerprint);
          expect(
            notifications.activeReminders[shown.key],
            start.subtract(const Duration(minutes: 60)),
          );
        } finally {
          if (!release.isCompleted) release.complete();
          await staleCompletion;
        }
      },
    );

    test(
      'refused newer reminder action does not revoke a legitimate pending choice',
      () async {
        final shown = await persist(row());
        final entered = Completer<void>();
        final release = Completer<void>();
        notifications.permissionGate = () async {
          entered.complete();
          await release.future;
        };
        final first = service.setEvaluationReminder(shown, 60);
        try {
          await entered.future;
          await expectLater(
            service.setEvaluationReminder(shown, 1440),
            throwsA(isA<AcademicActionFailure>()),
          );
          expect(notifications.permissionRequests, 1);
          release.complete();
          await first;
          expect(notifications.cancelled, [shown.key]);
          expect(notifications.scheduled, [shown.key]);
        } finally {
          if (!release.isCompleted) release.complete();
          await first;
        }
      },
    );

    test(
      'failed native permission leaves durable intent and same-value explicit retry schedules once without rewrite',
      () async {
        final shown = await persist(row());
        notifications.permissionGate = () async {
          throw StateError('synthetic permission failure');
        };
        await expectLater(
          service.setEvaluationReminder(shown, 60),
          throwsStateError,
        );
        final current = await read(shown.key);
        expect(current.payload['reminderMinutes'], 60);
        expect(notifications.cancelled, isEmpty);
        expect(notifications.scheduled, isEmpty);
        final changes = await history();
        notifications.permissionGate = null;
        await service.setEvaluationReminder(current, 60);
        expect((await read(current.key)).fingerprint, current.fingerprint);
        expect((await read(current.key)).syncedAt, current.syncedAt);
        expect(await history(), changes);
        expect(notifications.permissionRequests, 2);
        expect(notifications.cancelled, [shown.key]);
        expect(notifications.scheduled, [shown.key]);
      },
    );

    test(
      'disposed pending service does not schedule or revoke a newer service choice',
      () async {
        final shown = await persist(row());
        final entered = Completer<void>();
        final release = Completer<void>();
        notifications.permissionGate = () async {
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };
        final first = service.setEvaluationReminder(shown, 60);
        final staleCompletion = expectLater(
          first,
          throwsA(isA<AcademicActionFailure>()),
        );
        try {
          await entered.future;
          // A successor is allowed to explicitly retry the exact persisted intent.
          final successor = AcademicSyncService(
            database: database,
            credentials: credentials,
            portal: portal,
            moodle: moodle,
            notifications: notifications,
          );
          service.dispose();
          await successor.setEvaluationReminder(await read(shown.key), 60);
          final priorCancels = List<String>.of(notifications.cancelled);
          final priorSchedules = List<String>.of(notifications.scheduled);
          release.complete();
          await staleCompletion;
          expect(notifications.cancelled, priorCancels);
          expect(notifications.scheduled, priorSchedules);
          expect(
            notifications.activeReminders[shown.key],
            start.subtract(const Duration(minutes: 60)),
          );
          successor.dispose();
        } finally {
          if (!release.isCompleted) release.complete();
          await staleCompletion;
        }
      },
    );

    test(
      'legacy numeric Moodle course and empty local provenance remain supported',
      () async {
        final moodleRow = await persist(
          row(
            source: AcademicSource.moodle,
            extra: {
              'courseId': 501,
              'moduleId': 601,
              'submissionState': 'submitted',
            },
          ),
        );
        await service.setEvaluationReminder(moodleRow, 60);
        expect((await read(moodleRow.key)).payload, {
          ...moodleRow.payload,
          'reminderMinutes': 60,
        });
        final local = await persist(
          row(source: AcademicSource.manual, extra: {'provenance': []}),
        );
        await service.setEvaluationReminder(local, 1440);
        expect((await read(local.key)).payload, {
          ...local.payload,
          'reminderMinutes': 1440,
        });
        expect(notifications.scheduled, [moodleRow.key, local.key]);
      },
    );

    test(
      'source deletion while permission is pending does not schedule an old reminder',
      () async {
        final shown = await persist(row());
        final entered = Completer<void>();
        final release = Completer<void>();
        notifications.permissionGate = () async {
          entered.complete();
          await release.future;
        };
        final first = service.setEvaluationReminder(shown, 60);
        final staleCompletion = expectLater(
          first,
          throwsA(isA<AcademicActionFailure>()),
        );
        try {
          await entered.future;
          await database.deleteAcademicRecord(shown.key);
          release.complete();
          await staleCompletion;
          expect(await database.readAcademicRecord(shown.key), isNull);
          expect(notifications.cancelled, isEmpty);
          expect(notifications.scheduled, isEmpty);
        } finally {
          if (!release.isCompleted) release.complete();
          await staleCompletion;
        }
      },
    );

    test(
      'source refresh while permission is pending keeps latest real schedule',
      () async {
        final initial = row();
        portal.examFixture = [EvaluationEvent.fromJson(initial.payload)];
        await service.synchronize(onlyStages: {'exams'});
        final shown = await read(initial.key);
        final entered = Completer<void>();
        final release = Completer<void>();
        notifications.permissionGate = () async {
          entered.complete();
          await release.future;
        };
        final first = service.setEvaluationReminder(shown, 60);
        final staleCompletion = expectLater(
          first,
          throwsA(isA<AcademicActionFailure>()),
        );
        try {
          await entered.future;
          final refreshedAt = start.add(const Duration(days: 2));
          portal.examFixture = [
            EvaluationEvent.fromJson(row(at: refreshedAt).payload),
          ];
          await service.synchronize(onlyStages: {'exams'});
          final current = await read(shown.key);
          expect(current.payload['reminderMinutes'], 60);
          expect(
            notifications.activeReminders[shown.key],
            refreshedAt.subtract(const Duration(minutes: 60)),
          );
          final priorCancels = List<String>.of(notifications.cancelled);
          final priorSchedules = List<String>.of(notifications.scheduled);
          release.complete();
          await staleCompletion;
          expect(notifications.cancelled, priorCancels);
          expect(notifications.scheduled, priorSchedules);
          expect(
            notifications.activeReminders[shown.key],
            refreshedAt.subtract(const Duration(minutes: 60)),
          );
        } finally {
          if (!release.isCompleted) release.complete();
          await staleCompletion;
        }
      },
    );

    test(
      'account replacement with reused identical physical key prevents old permission completion',
      () async {
        final shown = await persist(row());
        final entered = Completer<void>();
        final release = Completer<void>();
        notifications.permissionGate = () async {
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };
        final first = service.setEvaluationReminder(shown, 60);
        final staleCompletion = expectLater(
          first,
          throwsA(isA<AcademicActionFailure>()),
        );
        try {
          await entered.future;
          final previous = await read(shown.key);
          await service.connectPortal(
            username: 'synthetic-new-owner',
            password: 'synthetic-fixture',
          );
          final current = await persist(row(minutes: 60));
          expect(current.fingerprint, previous.fingerprint);
          await service.setEvaluationReminder(current, 60);
          final priorCancels = List<String>.of(notifications.cancelled);
          final priorSchedules = List<String>.of(notifications.scheduled);
          release.complete();
          await staleCompletion;
          expect(notifications.cancelled, priorCancels);
          expect(notifications.scheduled, priorSchedules);
          expect(
            notifications.activeReminders[shown.key],
            start.subtract(const Duration(minutes: 60)),
          );
        } finally {
          if (!release.isCompleted) release.complete();
          await staleCompletion;
        }
      },
    );

    test(
      'stale presentation from a replaced Portal account cannot alter an identical new row',
      () async {
        final fixture = row();
        portal.examFixture = [EvaluationEvent.fromJson(fixture.payload)];
        await service.synchronize(onlyStages: {'exams'});
        final shown = await read(fixture.key);
        final watchedA =
            (await database
                    .watchAcademicRecords(
                      kinds: {AcademicRecordKind.evaluation},
                    )
                    .first)
                .single;
        expect(watchedA.fingerprint, shown.fingerprint);
        await service.connectPortal(
          username: 'synthetic-new-owner',
          password: 'synthetic-fixture',
        );
        await service.synchronize(onlyStages: {'exams'});
        final current = await read(fixture.key);
        expect(current.fingerprint, shown.fingerprint);
        notifications.cancelled.clear();
        final changes = await history();
        for (final stale in [shown, watchedA, current.copyWith()]) {
          await expectLater(
            service.setEvaluationReminder(stale, 60),
            throwsA(isA<AcademicActionFailure>()),
          );
          await expectNoEffect(current, changes);
        }
        // Both an actual newly watched row and the type-default path obtain
        // current persisted physical snapshots, not reconstructed copies.
        final watchedB =
            (await database
                    .watchAcademicRecords(
                      kinds: {AcademicRecordKind.evaluation},
                    )
                    .first)
                .single;
        await service.setEvaluationReminder(watchedB, 60);
        expect((await read(current.key)).payload['reminderMinutes'], 60);
        await service.setEvaluationTypeReminder('Exam', 1440);
        expect((await read(current.key)).payload['reminderMinutes'], 1440);
        expect(notifications.scheduled, [current.key, current.key]);
      },
    );

    test(
      'legitimate persisted Portal coalesced metadata and indexed values are preserved',
      () async {
        final physical = await persist(
          row(
            title: 'Merged edition title',
            topTitle: 'Original primary title',
            endIndex: start.add(const Duration(hours: 1)),
            extra: {
              'provenance': [
                {
                  'source': 'portal',
                  'externalId': 'reminder-evaluation',
                  'url': null,
                },
                {
                  'source': 'portal',
                  'externalId': 'edition-exam:42:normal',
                  'url': null,
                },
              ],
            },
          ),
        );
        await service.setEvaluationReminder(physical, 60);
        final saved = await read(physical.key);
        expect(saved.payload, {...physical.payload, 'reminderMinutes': 60});
        expect(saved.title, physical.title);
        expect(saved.endsAt, physical.endsAt);
        expect(notifications.scheduled, [physical.key]);
      },
    );
  });

  group('field-specific stale lecture task edits', () {
    final sameSecond = DateTime.utc(2027, 1, 1);
    final oldDue = DateTime.utc(2027, 1, 2, 10);
    final laterDue = DateTime.utc(2027, 1, 5, 14);
    const localId = 'local-task-00000000-0000-4000-8000-000000000001';
    var syncCalls = 0;

    setUp(() {
      syncCalls = 0;
      service = AcademicSyncService(
        database: database,
        credentials: credentials,
        portal: portal,
        moodle: moodle,
        notifications: notifications,
        synchronizeTasks: () async => syncCalls++,
      );
    });

    AcademicRecord row({
      String id = 'task-stale',
      String title = 'Read original notes',
      String description = 'Original details',
      DateTime? due,
      LectureTaskStatus status = LectureTaskStatus.pending,
      bool edited = true,
      String lecture = 'synthetic-lecture',
      String evidence = 'Original synthetic evidence',
      String? subjectId = 'synthetic-subject',
      String subjectName = 'Synthetic module',
      Map<String, Object?> extra = const {},
    }) {
      final local = lecture.isEmpty;
      final task = LectureTask(
        id: id,
        title: title,
        description: description,
        sourceLectureId: lecture,
        sourceLectureTitle: local ? '' : 'Lecture',
        subjectId: local ? null : subjectId,
        subjectName: subjectName,
        dueAt: due,
        confidence: LectureActionConfidence.certain,
        supportingSegment: local ? '' : evidence,
        timestampSeconds: local ? null : 12.5,
        status: status,
      );
      return AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.manual,
          AcademicRecordKind.lectureTask,
          id,
        ),
        source: AcademicSource.manual,
        kind: AcademicRecordKind.lectureTask,
        externalId: id,
        title: task.title,
        subjectId: task.subjectId,
        startsAt: due,
        payload: {...task.toJson(), 'userEdited': edited, ...extra},
        syncedAt: sameSecond,
      );
    }

    Future<AcademicRecord> persist(AcademicRecord record) async {
      await database.upsertAcademicRecord(record);
      return (await database.readAcademicRecord(record.key))!;
    }

    Future<List<AcademicChangeRow>> history() =>
        database.watchAcademicChanges().first;

    Future<void> expectUnchanged(
      AcademicRecord current,
      int historyCount,
    ) async {
      final saved = (await database.readAcademicRecord(current.key))!;
      expect(saved.fingerprint, current.fingerprint);
      expect(saved.title, current.title);
      expect(saved.subjectId, current.subjectId);
      expect(saved.startsAt, current.startsAt);
      expect(saved.endsAt, current.endsAt);
      expect(saved.syncedAt, current.syncedAt);
      expect(saved.changedFields, current.changedFields);
      expect(saved.lastChangedAt, current.lastChangedAt);
      expect(await history(), hasLength(historyCount));
      expect(syncCalls, 0);
    }

    test(
      'same-second status edit preserves current disjoint fields and evidence',
      () async {
        final shown = await persist(row(due: oldDue));
        final current = await persist(
          row(
            title: 'Newer title',
            description: 'Newer details',
            due: laterDue,
            evidence: 'Newer synthetic evidence',
            subjectId: 'newer-subject',
            subjectName: 'Newer module',
            extra: {
              'confirmedByUser': true,
              'futureExtension': {
                'preserved': ['opaque', 7],
              },
            },
          ),
        );
        expect(shown.syncedAt, current.syncedAt);
        final count = (await history()).length;

        await service.updateLectureTask(
          shown,
          status: LectureTaskStatus.completed,
        );

        final saved = (await database.readAcademicRecord(shown.key))!;
        expect(saved.title, current.title);
        expect(saved.subjectId, current.subjectId);
        expect(saved.startsAt, current.startsAt);
        final stamp = saved.payload['statusUpdatedAt'];
        expect(stamp, isA<String>());
        expect(DateTime.parse(stamp as String).isUtc, isTrue);
        expect(saved.payload, {
          ...current.payload,
          'status': 'completed',
          'statusUpdatedAt': stamp,
        });
        expect(await history(), hasLength(count));
        expect(syncCalls, 1);
      },
    );

    test(
      'same-second title edit preserves current status, deadline, and history',
      () async {
        final shown = await persist(row(due: oldDue));
        final current = await persist(
          row(
            description: 'Changed elsewhere',
            due: laterDue,
            status: LectureTaskStatus.dismissed,
            evidence: 'Newer evidence',
            extra: {
              'statusUpdatedAt': '2027-01-01T00:00:00.001Z',
              'unrecognizedExtension': {'value': -0.0},
            },
          ),
        );
        final count = (await history()).length;

        await service.updateLectureTask(shown, title: 'User edited title');

        final saved = (await database.readAcademicRecord(shown.key))!;
        expect(saved.title, 'User edited title');
        expect(saved.startsAt, current.startsAt);
        expect(saved.payload, {
          ...current.payload,
          'title': 'User edited title',
        });
        final changes = await history();
        expect(changes, hasLength(count + 1));
        final titleChange = changes.singleWhere(
          (entry) => entry.changedFieldsJson == '["title"]',
        );
        expect(jsonDecode(titleChange.previousPayloadJson), current.payload);
        expect(syncCalls, 1);
      },
    );

    for (final field in [
      'title',
      'description',
      'dueAt',
      'rawDeadline',
      'status',
      'statusMarker',
    ]) {
      test(
        'same-second conflict on $field refuses rather than overwrites',
        () async {
          final shown = await persist(row(due: oldDue));
          final current = await persist(
            row(
              title: field == 'title' ? 'Other title' : shown.title,
              description: field == 'description'
                  ? 'Other details'
                  : 'Original details',
              due: field == 'dueAt' ? laterDue : oldDue,
              status: field == 'status'
                  ? LectureTaskStatus.dismissed
                  : LectureTaskStatus.pending,
              extra: {
                if (field == 'rawDeadline') 'dueAt': '2027-01-02T10:00:00.000',
                if (field == 'statusMarker')
                  'statusUpdatedAt': '2027-01-01T00:00:00.123Z',
              },
            ),
          );
          expect(shown.syncedAt, current.syncedAt);
          final count = (await history()).length;
          final operation = switch (field) {
            'title' => service.updateLectureTask(shown, title: 'Mine'),
            'description' => service.updateLectureTask(
              shown,
              description: 'Mine',
            ),
            'dueAt' ||
            'rawDeadline' => service.updateLectureTask(shown, clearDueAt: true),
            _ => service.updateLectureTask(
              shown,
              status: LectureTaskStatus.completed,
            ),
          };
          await expectLater(operation, throwsA(isA<AcademicActionFailure>()));
          await expectUnchanged(current, count);
        },
      );
    }

    test('stale deleted row cannot be recreated or trigger sync', () async {
      final shown = await persist(row());
      final count = (await history()).length;
      await database.deleteAcademicRecord(shown.key);
      await expectLater(
        service.updateLectureTask(shown, title: 'Accidental resurrection'),
        throwsA(isA<AcademicActionFailure>()),
      );
      expect(await database.readAcademicRecord(shown.key), isNull);
      expect(await history(), hasLength(count));
      expect(syncCalls, 0);
    });

    test(
      'raw invalid source cannot be normalized into a manual mutation',
      () async {
        final shown = await persist(row());
        await database.customStatement(
          'UPDATE academic_cache_records SET source = ? WHERE record_key = ?',
          ['synthetic-invalid-source', shown.key],
        );
        final count = (await history()).length;
        await expectLater(
          service.updateLectureTask(shown, status: LectureTaskStatus.completed),
          throwsA(isA<AcademicActionFailure>()),
        );
        final raw = await database
            .customSelect('SELECT source FROM academic_cache_records')
            .getSingle();
        expect(raw.read<String>('source'), 'synthetic-invalid-source');
        final saved = (await database.readAcademicRecord(shown.key))!;
        expect(saved.fingerprint, shown.fingerprint);
        expect(await history(), hasLength(count));
        expect(syncCalls, 0);
      },
    );

    test(
      'changed source lecture, payload identity, and malformed deadline refuse',
      () async {
        for (final extra in <Map<String, Object?>>[
          {'sourceLectureId': 'other-lecture'},
          {'id': 'wrong-identity'},
          {'dueAt': 'not-a-date'},
          {'dueAt': laterDue.toIso8601String()},
        ]) {
          final shown = await persist(row(due: oldDue));
          final current = await persist(row(due: oldDue, extra: extra));
          final count = (await history()).length;
          await expectLater(
            service.updateLectureTask(
              shown,
              status: LectureTaskStatus.completed,
            ),
            throwsA(isA<AcademicActionFailure>()),
          );
          await expectUnchanged(current, count);
        }
      },
    );

    test(
      'Keep and first edit cannot accept changed suggested evidence',
      () async {
        final shown = await persist(row(edited: false, due: oldDue));
        final current = await persist(
          row(
            edited: false,
            due: oldDue,
            evidence: 'Changed unreviewed evidence',
          ),
        );
        final count = (await history()).length;
        await expectLater(
          service.updateLectureTask(shown, confirm: true),
          throwsA(isA<AcademicActionFailure>()),
        );
        await expectUnchanged(current, count);
        await expectLater(
          service.updateLectureTask(shown, title: 'User approved title'),
          throwsA(isA<AcademicActionFailure>()),
        );
        await expectUnchanged(current, count);

        await service.updateLectureTask(current, confirm: true);
        expect(
          (await database.readAcademicRecord(
            current.key,
          ))!.payload['userEdited'],
          true,
        );
        expect(syncCalls, 1);
      },
    );

    test(
      'canonical local tasks and unchanged edits do not invoke account sync',
      () async {
        final local = await persist(row(id: localId, lecture: '', due: oldDue));
        await service.updateLectureTask(
          local,
          status: LectureTaskStatus.completed,
        );
        final current = (await database.readAcademicRecord(local.key))!;
        expect(current.payload['status'], 'completed');
        expect(current.payload['sourceLectureId'], '');
        expect(syncCalls, 0);

        final count = (await history()).length;
        await service.updateLectureTask(current);
        await expectUnchanged(current, count);

        final derived = await persist(row(due: oldDue));
        final derivedCount = (await history()).length;
        await service.updateLectureTask(derived);
        await expectUnchanged(derived, derivedCount);
        await service.updateLectureTask(
          derived,
          title: derived.title,
          description: derived.payload['description'] as String,
          dueAt: oldDue,
          status: LectureTaskStatus.pending,
        );
        await expectUnchanged(derived, derivedCount);
      },
    );

    test(
      'same-revision disjoint actions both persist and sync only their accepted edits',
      () async {
        final shown = await persist(row(due: oldDue));
        await Future.wait([
          service.updateLectureTask(shown, title: 'Edited title'),
          service.updateLectureTask(shown, description: 'Edited details'),
        ]);
        final saved = (await database.readAcademicRecord(shown.key))!;
        expect(saved.title, 'Edited title');
        expect(saved.payload['description'], 'Edited details');
        expect(saved.startsAt, shown.startsAt);
        expect(syncCalls, 2);
      },
    );

    test(
      'repeat action against the same stale status is refused with one callback',
      () async {
        final shown = await persist(row(due: oldDue));
        final first = service.updateLectureTask(
          shown,
          status: LectureTaskStatus.completed,
        );
        final repeat = expectLater(
          service.updateLectureTask(shown, status: LectureTaskStatus.completed),
          throwsA(isA<AcademicActionFailure>()),
        );
        await Future.wait([first, repeat]);
        final saved = (await database.readAcademicRecord(shown.key))!;
        expect(saved.payload['status'], 'completed');
        expect(syncCalls, 1);
      },
    );

    test('legacy floating deadline remains editable after travel', () async {
      // A Windows/iOS local DateTime picker in New York writes 10 AM without
      // a UTC suffix; Drift independently stores its actual 15:00Z instant.
      // This fixture is reopened in another timezone, not reinterpreted.
      final originalIndex = DateTime.utc(2027, 1, 2, 15);
      const raw = '2027-01-02T10:00:00.000';
      final shown = await persist(
        row(
          id: localId,
          lecture: '',
          due: originalIndex,
          extra: {'dueAt': raw},
        ),
      );
      final count = (await history()).length;
      expect(shown.startsAt!.toUtc(), originalIndex);
      await service.updateLectureTask(shown, title: shown.title);
      await expectUnchanged(shown, count);
      // Sending the same displayed local wall clock must not silently rebase
      // its historical index to the destination timezone.
      await service.updateLectureTask(shown, dueAt: DateTime.parse(raw));
      await expectUnchanged(shown, count);
      await service.updateLectureTask(
        shown,
        status: LectureTaskStatus.completed,
      );
      final saved = (await database.readAcademicRecord(shown.key))!;
      expect(saved.startsAt!.toUtc(), originalIndex);
      expect(saved.payload['dueAt'], raw);
      expect(saved.payload['status'], 'completed');
      expect(syncCalls, 0);
      expect(await history(), hasLength(count));
    });

    test(
      'legacy floating deadline preserves current-zone DST gap and pre-epoch values',
      () async {
        // This wall time is valid in another zone even if the current zone
        // advances its clock past it. The old instant is not reconstructed.
        for (final (raw, index) in [
          ('2027-03-28T01:30:00.000', DateTime.utc(2027, 3, 28, 5, 30)),
          (
            '1970-01-01T04:59:59.999999',
            DateTime.utc(1969, 12, 31, 23, 59, 59, 999, 999),
          ),
        ]) {
          final shown = await persist(
            row(id: localId, lecture: '', due: index, extra: {'dueAt': raw}),
          );
          await service.updateLectureTask(shown, title: 'Edited title');
          final saved = (await database.readAcademicRecord(shown.key))!;
          expect(saved.startsAt, shown.startsAt);
          expect(saved.payload['dueAt'], raw);
          expect(saved.title, 'Edited title');
          expect(syncCalls, 0);
        }
      },
    );

    test(
      'legacy floating deadline rejects corrupt raw/index pair and fractional display index',
      () async {
        for (final (raw, index) in <(String, DateTime?)>[
          ('2027-01-02T10:00:00.000', null),
          ('2027-01-02T10:00:00.000', DateTime.utc(2027, 1, 3, 11)),
          ('2027-02-30T10:00:00.000', DateTime.utc(2027, 3, 2, 10)),
          ('2027-01-02T10:00:00.000+05:00', DateTime.utc(2027, 1, 2, 5)),
          ('2027-01-02T10:00:00.000Z', DateTime.utc(2027, 1, 2, 15)),
        ]) {
          final shown = await persist(
            row(id: localId, lecture: '', due: index, extra: {'dueAt': raw}),
          );
          final count = (await history()).length;
          await expectLater(
            service.updateLectureTask(shown, title: 'Must refuse'),
            throwsA(isA<AcademicActionFailure>()),
          );
          await expectUnchanged(shown, count);
        }
        final fractional = row(
          id: localId,
          lecture: '',
          due: DateTime.utc(2027, 1, 2, 15, 0, 0, 500),
          extra: {'dueAt': '2027-01-02T10:00:00.500'},
        );
        final stored = await persist(fractional);
        final count = (await history()).length;
        await expectLater(
          service.updateLectureTask(
            fractional,
            status: LectureTaskStatus.completed,
          ),
          throwsA(isA<AcademicActionFailure>()),
        );
        await expectUnchanged(stored, count);
      },
    );

    test(
      'legacy floating deadline detects same raw indexed change but merges title',
      () async {
        const raw = '2027-01-02T10:00:00.000';
        final shown = await persist(
          row(
            id: localId,
            lecture: '',
            due: DateTime.utc(2027, 1, 2, 15),
            extra: {'dueAt': raw},
          ),
        );
        final current = await persist(
          row(
            id: localId,
            lecture: '',
            due: DateTime.utc(2027, 1, 2, 14),
            extra: {'dueAt': raw},
          ),
        );
        expect(shown.fingerprint, current.fingerprint);
        final count = (await history()).length;
        await expectLater(
          service.updateLectureTask(shown, clearDueAt: true),
          throwsA(isA<AcademicActionFailure>()),
        );
        await expectUnchanged(current, count);
        await service.updateLectureTask(shown, title: 'Disjoint title');
        final saved = (await database.readAcademicRecord(current.key))!;
        expect(saved.title, 'Disjoint title');
        expect(saved.startsAt, current.startsAt);
        expect(saved.payload['dueAt'], raw);
        expect(syncCalls, 0);
      },
    );

    test(
      'legacy floating deadline replacement writes current picker pair then clears',
      () async {
        final shown = await persist(
          row(
            id: localId,
            lecture: '',
            due: DateTime.utc(2027, 1, 2, 15),
            extra: {'dueAt': '2027-01-02T10:00:00.000'},
          ),
        );
        final replacement = DateTime(2027, 7, 1, 9, 30, 0, 123, 456);
        await service.updateLectureTask(shown, dueAt: replacement);
        final changed = (await database.readAcademicRecord(shown.key))!;
        expect(changed.payload['dueAt'], replacement.toIso8601String());
        expect(
          changed.startsAt!.microsecondsSinceEpoch,
          (replacement.millisecondsSinceEpoch ~/ 1000) *
              Duration.microsecondsPerSecond,
        );
        await service.updateLectureTask(changed, clearDueAt: true);
        final cleared = (await database.readAcademicRecord(shown.key))!;
        expect(cleared.payload['dueAt'], isNull);
        expect(cleared.startsAt, isNull);
        expect(syncCalls, 0);
      },
    );

    test(
      'existing sub-second local deadline stays exact in raw payload on status edit',
      () async {
        final precision = DateTime.utc(1969, 12, 31, 23, 59, 59, 999, 999);
        final shown = await persist(
          row(id: localId, lecture: '', due: precision),
        );
        await service.updateLectureTask(
          shown,
          status: LectureTaskStatus.dismissed,
        );
        final saved = (await database.readAcademicRecord(shown.key))!;
        expect(saved.startsAt, shown.startsAt);
        expect(saved.payload['dueAt'], precision.toIso8601String());
        expect(saved.payload['status'], 'dismissed');
        expect(syncCalls, 0);
      },
    );
  });

  test(
    'cleans screenshot-shaped cached noise even after v1 cleanup and offline',
    () async {
      credentials = _MemoryCredentials({});
      service = AcademicSyncService(
        database: database,
        credentials: credentials,
        portal: portal,
        moodle: moodle,
        notifications: notifications,
      );
      await database.saveCursor(
        'academic_markup_cleanup_v1',
        DateTime.now().toUtc(),
      );
      for (final entry in {
        'year': (AcademicRecordKind.tuitionCharge, 'Ano Letivo : 2026/2027'),
        'address': (AcademicRecordKind.examRegistration, 'Morada EXAMPLE DTO'),
        'form': (
          AcademicRecordKind.examRegistration,
          'Data da Liquidação (aaaa-mm-dd)',
        ),
      }.entries) {
        await database.upsertAcademicRecord(
          AcademicRecord(
            key: entry.key,
            source: AcademicSource.portal,
            kind: entry.value.$1,
            externalId: entry.key,
            title: entry.value.$2,
            payload: {
              'title': entry.value.$2,
              'state': 'unknown',
              'subjectName': entry.value.$2,
              if (entry.key == 'year') 'amount': 20262027.0,
            },
            syncedAt: DateTime.utc(2026),
          ),
        );
      }
      await service.synchronize();
      expect(await database.readAcademicRecords(), isEmpty);
      expect(notifications.cancelled, containsAll(['year', 'address', 'form']));
    },
  );

  test(
    'syncs, joins, maps, and incrementally merges academic sources',
    () async {
      final first = await service.synchronize();
      expect(first.errors, isEmpty);
      expect(first.sources, {AcademicSource.portal, AcademicSource.moodle});
      expect(portal.authenticated, isTrue);

      final evaluations = await database.readAcademicRecords(
        kind: AcademicRecordKind.evaluation,
      );
      final exam = evaluations.singleWhere(
        (item) => item.externalId == 'exam-1',
      );
      expect(
        EvaluationEvent.fromJson(exam.payload).registrationState,
        ExamRegistrationState.registered,
      );
      expect(
        evaluations
            .singleWhere((item) => item.externalId == 'assignment-1')
            .subjectId,
        _subjectOne.notionId,
      );
      final charge = (await database.readAcademicRecords(
        kind: AcademicRecordKind.tuitionCharge,
      )).single;
      expect(charge.payload['paymentReferenceAvailable'], isTrue);
      expect(charge.payload.values.join(' '), isNot(contains('123456789')));
      await service.setTuitionReminder(charge, 1440, overdueReminder: true);
      expect(
        notifications.scheduled,
        containsAll(['${charge.key}:due', '${charge.key}:daily']),
      );
      expect(notifications.daily, contains('${charge.key}:daily'));
      portal.tuitionCharges = [
        const TuitionCharge(
          id: 'fee-1',
          title: 'Tuition fee',
          state: TuitionPaymentState.paid,
          sourceUrl: 'https://portal.isep.ipp.pt/payments',
          installment: 'Installment 1',
          amount: 120.5,
          outstandingAmount: 0,
        ),
      ];
      await service.synchronize();
      expect(
        notifications.cancelled,
        containsAll([charge.key, '${charge.key}:due', '${charge.key}:daily']),
      );

      final formulaRecord = (await database.readAcademicRecords(
        kind: AcademicRecordKind.gradeFormula,
      )).single;
      expect(
        AssessmentFormula.fromJson(formulaRecord.payload).confirmed,
        isFalse,
      );
      await service.confirmFormula(formulaRecord);
      expect(
        AssessmentFormula.fromJson(
          (await database.readAcademicRecord(formulaRecord.key))!.payload,
        ).confirmed,
        isTrue,
      );

      final course = (await database.readAcademicRecords(
        kind: AcademicRecordKind.moodleCourse,
      )).single;
      await service.setMoodleCourseSubject(course, _subjectTwo);
      expect(
        (await database.readAcademicRecord(course.key))!.subjectId,
        _subjectTwo.notionId,
      );
      expect(
        (await database.readAcademicRecords(
          source: AcademicSource.moodle,
          kind: AcademicRecordKind.evaluation,
        )).every((item) => item.subjectId == _subjectTwo.notionId),
        isTrue,
      );

      await service.setEvaluationTypeReminder('Exam', 60);
      expect(notifications.scheduled, contains(exam.key));
      await service.setEvaluationReminder(
        (await database.readAcademicRecord(exam.key))!,
        null,
      );
      expect(notifications.cancelled, contains(exam.key));

      await service.addManualEvaluation(
        EvaluationEvent(
          externalId: 'manual-event',
          title: 'Presentation',
          type: 'Presentation',
          subjectId: _subjectOne.notionId,
          start: DateTime.now().add(const Duration(days: 10)),
          provenance: const [
            AcademicProvenance(
              source: AcademicSource.manual,
              externalId: 'manual-event',
            ),
          ],
        ),
      );
      await service.addManualGrade(
        const GradeComponent(
          externalId: 'manual-grade',
          subjectName: 'Bases de Dados',
          subjectId: 'subject-1',
          name: 'Project',
          value: 16,
          weight: 0.6,
          source: GradeValueSource.manual,
        ),
      );

      moodle.incremental = true;
      await service.synchronize();
      expect(moodle.lastSince, isNotNull);
      final moodleEvents = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      expect(
        moodleEvents.map((item) => item.externalId),
        containsAll(['assignment-1', 'assignment-2']),
      );
    },
  );

  test(
    'connection actions validate before replacing secure credentials',
    () async {
      await service.connectPortal(
        username: 'new-student',
        password: 'new-secret',
      );
      expect(credentials.values[CredentialKey.portalUsername], 'new-student');
      expect(credentials.values[CredentialKey.portalPassword], 'new-secret');
      expect(await service.readPortalUsername(), 'new-student');

      await service.connectPortal(
        username: '1234567@isep.ipp.pt',
        password: 'new-secret',
      );
      expect(
        credentials.values[CredentialKey.portalUsername],
        '1234567@isep.ipp.pt',
      );
      expect(portal.lastUsername, '1234567@isep.ipp.pt');

      await service.connectPortal(username: '1234567@isep.ipp.pt');
      expect(credentials.values[CredentialKey.portalPassword], 'new-secret');
      expect(portal.lastPassword, 'new-secret');

      await service.connectMoodle(
        username: 'new-student',
        password: 'moodle-secret',
      );
      expect(credentials.values[CredentialKey.moodleToken], 'new-token');
      expect(moodle.testedToken, 'new-token');
      expect(moodle.authenticatedUsername, 'new-student');
      expect(moodle.authenticatedPassword, 'moodle-secret');

      await service.connectMoodle(
        username: '1234567@isep.ipp.pt',
        password: '',
      );
      expect(moodle.authenticatedPassword, 'new-secret');
    },
  );

  test(
    'automatic refresh reuses fresh stages and follows section priority',
    () async {
      await service.synchronize(force: false);
      expect(portal.authenticationCount, 1);
      expect(moodle.synchronizationCount, 1);

      await service.synchronize(force: false);
      expect(portal.authenticationCount, 1);
      expect(moodle.synchronizationCount, 1);
      expect(academicStagePriority(5).first, 'finance');
      expect(academicStagePriority(1).first, 'moodle');
      expect(academicRefreshAge('timetable'), const Duration(minutes: 30));
      expect(academicRefreshAge('grades'), const Duration(hours: 6));
    },
  );

  test('section refresh requests only its owning stages', () async {
    await service.synchronize(
      onlyStages: academicStagesForSection(0),
      timetableFrom: DateTime(2026, 10, 7),
    );

    expect(portal.authenticationCount, 1);
    expect(portal.requests, ['timetable']);
    expect(portal.timetableFrom, DateTime(2026, 10, 5));
    expect(portal.timetableWeeks, 1);
    expect(moodle.synchronizationCount, 0);
    expect(academicStagesForSection(1), {'moodle'});
    await service.synchronize(onlyStages: academicStagesForSection(1));
    expect(moodle.synchronizationCount, 1);
    expect(portal.requests, ['timetable']);
    expect(academicStagesForSection(4), {
      'grades',
      'history',
      'enrollment',
      'formulas',
      'context',
    });
    expect(academicStagesForSection(2), {'exams', 'moodle'});
    expect(academicStagesForSection(5), {'finance'});
  });

  test(
    'cold / warm / expired empty weeks read only the visible week',
    () async {
      portal.emptyWeek = true;
      final week = DateTime(2026, 12, 14);
      Future<AcademicSyncResult> open(DateTime from) => service.synchronize(
        force: false,
        onlyStages: {'timetable'},
        timetableFrom: from,
      );
      await open(week);
      expect(portal.requests, ['timetable']);
      expect(portal.timetableWeeks, 1);
      expect(await database.readCursor(academicWeekKey(week)), isNotNull);
      await open(week.add(const Duration(days: 2)));
      expect(portal.authenticationCount, 1);
      expect(portal.requests, ['timetable']);
      final past = DateTime.now().toUtc().subtract(const Duration(hours: 2));
      await database.saveCursor(academicWeekKey(week), past);
      await database.saveCursor(
        'academic_attempt_${academicWeekKey(week)}',
        past,
      );
      await open(week);
      expect(
        portal.authenticationCount,
        1,
      ); // The same account's verified session was reused.
      expect(portal.requests.length, 2);
      await open(week.add(const Duration(days: 7)));
      expect(portal.requests.length, 3);
    },
  );

  test(
    'verified timetable is retained offline on a semester rollover',
    () async {
      var online = true;
      service = AcademicSyncService(
        database: database,
        credentials: credentials,
        portal: portal,
        moodle: moodle,
        notifications: notifications,
        networkAvailable: () => online,
      );
      final oldWeek = DateTime(2026, 12, 28);
      final newWeek = DateTime(2027, 1, 4);
      portal.timetableFixture = [
        TimetableSlot(
          externalId: 'old-slot',
          subjectCode: 'SYN',
          subjectName: 'Synthetic module',
          start: DateTime(2026, 12, 29, 9),
          end: DateTime(2026, 12, 29, 10),
        ),
      ];
      Future<AcademicSyncResult> load(DateTime week, {bool force = true}) =>
          service.synchronize(
            onlyStages: {'timetable'},
            timetableFrom: week,
            force: force,
          );
      await load(oldWeek);
      final verified = await database.readCursor(academicWeekKey(oldWeek));
      expect(verified, isNotNull);
      portal.timetableFails = true;
      expect((await load(oldWeek)).errors, isNotEmpty);
      expect(await database.readCursor(academicWeekKey(oldWeek)), verified);
      final requestCount = portal.requests.length;
      online = false;
      await load(newWeek, force: false);
      expect(portal.requests.length, requestCount);
      expect(await database.readCursor(academicWeekKey(newWeek)), isNull);
      expect(
        (await database.readAcademicRecords(
          kind: AcademicRecordKind.timetable,
        )).single.externalId,
        'old-slot',
      );
      online = true;
      portal.timetableFails = false;
      portal.timetableFixture = [];
      await load(newWeek);
      expect(portal.timetableFrom, newWeek);
      expect(portal.timetableWeeks, 1);
      expect(await database.readCursor(academicWeekKey(newWeek)), isNotNull);
      expect(
        (await database.readAcademicRecords(
          kind: AcademicRecordKind.timetable,
        )).single.externalId,
        'old-slot',
      );
    },
  );

  test('identical overlapping refreshes share one network request', () async {
    portal.timetableGate = Completer<void>();
    final week = DateTime(2026, 12, 14);
    Future<AcademicSyncResult> open() =>
        service.synchronize(onlyStages: {'timetable'}, timetableFrom: week);
    final a = open();
    await portal.timetableStarted.future;
    final b = open();
    portal.timetableGate!.complete();
    await Future.wait([a, b]);
    expect(portal.authenticationCount, 1);
    expect(portal.requests, ['timetable']);
  });

  test(
    'one transient registration read recovers before reporting an issue',
    () async {
      final delays = <Duration>[];
      service = AcademicSyncService(
        database: database,
        credentials: credentials,
        portal: portal,
        moodle: moodle,
        notifications: notifications,
        delay: (value) async => delays.add(value),
      );
      portal.transientRegistrationFailures = 1;
      final result = await service.synchronize(
        force: false,
        onlyStages: {'exams'},
      );
      expect(result.errors, isEmpty);
      expect(portal.registrationReads, 2);
      expect(delays, [const Duration(milliseconds: 450)]);
      expect(await database.readCursor('academic_problem_exams'), isNull);
      expect(await database.readCursor('academic_success_exams'), isNotNull);
    },
  );

  test(
    'unresolved partial source auto-recovers on reconnection without refetching healthy Moodle',
    () async {
      var online = true;
      service = AcademicSyncService(
        database: database,
        credentials: credentials,
        portal: portal,
        moodle: moodle,
        notifications: notifications,
        networkAvailable: () => online,
        delay: (_) async {},
      );
      service.focusedSection = 2;
      portal.transientRegistrationFailures = 2;
      await service.recoverVisible();
      expect(portal.registrationReads, 2);
      expect(await database.readCursor('academic_problem_exams'), isNotNull);
      expect(moodle.synchronizationCount, 1);
      online = false;
      await service.recoverVisible();
      expect(portal.registrationReads, 2);
      online = true;
      await Future.wait([
        service.recoverVisible(reconnected: true),
        service.recoverVisible(reconnected: true),
      ]);
      expect(portal.registrationReads, 3);
      expect(portal.authenticationCount, 1);
      expect(portal.validations, 1);
      expect(moodle.synchronizationCount, 1);
      expect(await database.readCursor('academic_problem_exams'), isNull);
      expect(await database.readCursor('academic_success_exams'), isNotNull);
      await service.recoverVisible();
      expect(portal.registrationReads, 3);
    },
  );

  test(
    'failed sign-in is never retried by the recover/reconnect path',
    () async {
      final delays = <Duration>[];
      service = AcademicSyncService(
        database: database,
        credentials: credentials,
        portal: portal,
        moodle: moodle,
        notifications: notifications,
        delay: (value) async => delays.add(value),
      );
      portal.denyAuth = true;
      await service.recoverVisible();
      await service.recoverVisible(reconnected: true);
      expect(portal.authenticationCount, 1);
      expect(portal.requests, isEmpty);
      expect(delays, isEmpty);
      expect(
        await database.readCursor('academic_authrefused_portal'),
        isNotNull,
      );
    },
  );

  test(
    'matching course and type alone do not prove this exam registration',
    () async {
      portal.wrongExamPeriod = true;
      await service.synchronize(onlyStages: {'exams'});
      final saved = (await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
      )).single;
      expect(
        EvaluationEvent.fromJson(saved.payload).registrationState,
        ExamRegistrationState.unknown,
      );
      expect(
        (await database.readAcademicRecords(
          kind: AcademicRecordKind.examRegistration,
        )).single.externalId,
        'different-period',
      );
    },
  );

  test(
    'one failed source keeps previous registration and its verification date',
    () async {
      await service.synchronize(onlyStages: {'exams'});
      final before = await database.readCursor('academic_success_exams');
      portal.registrationFails = true;
      final result = await service.synchronize(onlyStages: {'exams', 'grades'});
      expect(result.errors.join(' '), contains('Exam registrations'));
      expect(await database.readCursor('academic_success_exams'), before);
      expect(await database.readCursor('academic_problem_exams'), isNotNull);
      expect(
        await database.readCursor('academic_problem_examRegistrations'),
        isNotNull,
      );
      expect(
        await database.readCursor('academic_success_examRegistrations'),
        isNotNull,
      );
      expect(await database.readCursor('academic_success_grades'), isNotNull);
      expect(
        (await database.readAcademicRecords(
          kind: AcademicRecordKind.examRegistration,
        )).single.externalId,
        'exam-1',
      );
      portal.registrationFails = false;
      await service.synchronize(onlyStages: {'exams'});
      expect(await database.readCursor('academic_problem_exams'), isNull);
    },
  );

  test(
    'partial season evidence never replaces the full check or saved rows',
    () async {
      await service.synchronize(onlyStages: {'exams'});
      final lastGood = await database.readCursor(
        'academic_success_examRegistrations',
      );
      portal.partialRegistrationFixture = [
        ExamRegistration(
          externalId: 'special-only',
          subjectCode: 'BDAD',
          subjectName: 'Bases de Dados',
          examType: 'Época Especial de Setembro',
          state: ExamRegistrationState.registered,
          sourceUrl:
              'https://portal.isep.ipp.pt/intranet/exames/inscricao.aspx',
          examAt: DateTime(2027, 9, 15, 9, 30),
        ),
      ];
      final result = await service.synchronize(onlyStages: {'exams'});
      final partial = await database.readCursor(
        'academic_partial_examRegistrations',
      );
      expect(partial, isNotNull);
      expect(
        result.errors.single,
        contains('confirmed only some exam registration seasons'),
      );
      expect(
        await database.readCursor('academic_success_examRegistrations'),
        lastGood,
      );
      final rows = await database.readAcademicRecords(
        kind: AcademicRecordKind.examRegistration,
      );
      expect(
        rows.map((row) => row.externalId),
        unorderedEquals(['exam-1', 'special-only']),
      );
      final health = AcademicSectionHealth(
        updated: lastGood,
        failed: partial,
        registrationPartial: partial,
        maxAge: const Duration(minutes: 30),
      );
      expect(
        health.at(partial!),
        'Some registrations checked · full list unconfirmed',
      );
      expect(
        health.at(partial.add(const Duration(minutes: 30))),
        'Saved registrations · full list unconfirmed',
      );
      portal.partialRegistrationFixture = null;
      final recovered = await service.synchronize(onlyStages: {'exams'});
      expect(recovered.errors, isEmpty);
      expect(
        await database.readCursor('academic_partial_examRegistrations'),
        isNull,
      );
      expect(
        await database.readCursor('academic_problem_examRegistrations'),
        isNull,
      );
    },
  );

  test(
    'account replacement purges source data and never uses an old password for a new identity',
    () async {
      await service.synchronize();
      final charge = (await database.readAcademicRecords(
        kind: AcademicRecordKind.tuitionCharge,
      )).single;
      await service.setTuitionReminder(charge, 1440, overdueReminder: true);
      final old = (await database.readAcademicRecords(
        kind: AcademicRecordKind.grade,
      )).single;
      await database.upsertAcademicRecord(
        old.copyWith(payload: {...old.payload, 'value': 1}),
      );
      await service.addManualGrade(
        const GradeComponent(
          externalId: 'manual',
          subjectName: 'Sample',
          name: 'Practice',
          source: GradeValueSource.manual,
        ),
      );
      await expectLater(
        service.connectPortal(username: 'other'),
        throwsA(isA<AcademicActionFailure>()),
      );
      expect(await database.readAcademicRecord(old.key), isNotNull);
      await service.connectPortal(username: 'other', password: 'test-password');
      expect(
        await database.readAcademicRecords(source: AcademicSource.portal),
        isEmpty,
      );
      expect(
        await database.readAcademicRecords(source: AcademicSource.fuc),
        isEmpty,
      );
      expect(
        (await database.watchAcademicChanges().first).where(
          (row) => row.recordKey.startsWith('portal:'),
        ),
        isEmpty,
      );
      expect(
        await database.readAcademicRecords(source: AcademicSource.manual),
        isNotEmpty,
      );
      expect(
        await database.readAcademicRecords(source: AcademicSource.moodle),
        isNotEmpty,
      );
      expect(await database.readCursor('academic_success_grades'), isNull);
      expect(await database.readCursor('academic_success_finance'), isNull);
      expect(
        notifications.activeReminders.keys,
        isNot(contains('${charge.key}:due')),
      );
      expect(
        notifications.activeReminders.keys,
        isNot(contains('${charge.key}:daily')),
      );
      await expectLater(
        service.setTuitionReminder(charge, 60, overdueReminder: true),
        throwsA(isA<AcademicActionFailure>()),
      );
      expect(await database.readCursor('academic_success_moodle'), isNotNull);
    },
  );

  test(
    'evaluation refresh keeps full-calendar and verified timetable evidence distinct',
    () async {
      portal.timetableExam = true;
      portal.registrationFails = true;
      await service.synchronize(onlyStages: {'exams'});
      final partial = await database.readCursor(
        'academic_partial_examSchedule',
      );
      final failure = await database.readCursor(
        'academic_problem_examSchedule',
      );
      expect(partial, isNotNull);
      expect(
        await database.readCursor('academic_success_examSchedule'),
        isNull,
      );
      final records = await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
      );
      expect(records.single.externalId, 'exam-1');
      expect(
        AcademicSectionHealth(
          updated: null,
          failed: failure,
          timetableChecked: partial,
          maxAge: const Duration(hours: 6),
        ).at(DateTime.now().toUtc()),
        'Some exams checked · full calendar unconfirmed',
      );
      portal.timetableExam = false;
      portal.registrationFails = false;
      await service.synchronize(onlyStages: {'exams'});
      expect(
        await database.readCursor('academic_success_examSchedule'),
        isNotNull,
      );
      expect(
        await database.readCursor('academic_partial_examSchedule'),
        isNull,
      );
    },
  );

  test(
    'edition exam fallback keeps verified calendar and its reminder keys',
    () async {
      portal.seasonRegistration = true;
      await service.synchronize(onlyStages: {'exams'});
      final fullTimestamp = await database.readCursor(
        'academic_success_examSchedule',
      );
      expect(fullTimestamp, isNotNull);
      final first = (await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
      )).single;
      await service.setEvaluationReminder(first, 45);
      EvaluationEvent edition(
        String season,
        DateTime start,
        String id,
      ) => EvaluationEvent(
        externalId: id,
        title: season,
        type: season,
        subjectCode: 'BDAD',
        start: start,
        provenance: [
          AcademicProvenance(
            source: AcademicSource.portal,
            externalId: id,
            url:
                'https://portal.isep.ipp.pt/intranet/educacao/ver_edicoes_disciplina.aspx?id=42',
          ),
        ],
      );
      final date = EvaluationEvent.fromJson(first.payload).start;
      portal.examFixture = [
        edition('Época Normal', date, 'edition-duplicate'),
        edition(
          'Época de Recurso',
          date.add(const Duration(days: 14)),
          'edition-extra',
        ),
      ];
      await service.synchronize(onlyStages: {'exams'});
      final rows = await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
      );
      expect(
        rows.map((row) => row.externalId),
        unorderedEquals(['exam-1', 'edition-extra']),
      );
      expect(
        rows
            .singleWhere((row) => row.key == first.key)
            .payload['reminderMinutes'],
        45,
      );
      expect(
        await database.readCursor('academic_partial_examSchedule'),
        isNotNull,
      );
      expect(
        await database.readCursor('academic_success_examSchedule'),
        fullTimestamp,
      );
    },
  );

  test(
    'matches a named Portal registration to its coded exam and season',
    () async {
      portal.seasonRegistration = true;
      portal.timetableExam = true;
      await service.synchronize(onlyStages: {'enrollment'});
      await service.synchronize(onlyStages: {'exams'});
      Future<ExamRegistrationState> registrationState() async {
        final rows = await database.readAcademicRecords(
          source: AcademicSource.portal,
          kind: AcademicRecordKind.evaluation,
        );
        return EvaluationEvent.fromJson(rows.single.payload).registrationState;
      }

      expect(await registrationState(), ExamRegistrationState.registered);
      portal.wrongExamPeriod = true;
      await service.synchronize(onlyStages: {'exams'});
      expect(await registrationState(), ExamRegistrationState.unknown);
    },
  );

  test(
    'exact registration ID cannot override conflicting subject/season/date',
    () async {
      final date = DateTime(2027, 1, 15, 9);
      portal.examFixture = [
        EvaluationEvent(
          externalId: 'shared-provider-id',
          title: 'Synthetic exam',
          type: 'Exame · Época Normal',
          subjectCode: 'BDAD',
          subjectName: 'Bases de Dados',
          start: date,
          provenance: const [
            AcademicProvenance(
              source: AcademicSource.portal,
              externalId: 'shared-provider-id',
            ),
          ],
        ),
      ];
      ExamRegistration row({
        String code = 'BDAD',
        String type = 'Normal',
        DateTime? at,
      }) => ExamRegistration(
        externalId: 'shared-provider-id',
        subjectCode: code,
        subjectName: 'Bases de Dados',
        examType: type,
        examAt: at ?? date,
        state: ExamRegistrationState.registered,
        sourceUrl: 'https://portal.isep.ipp.pt/intranet/exames/inscricao.aspx',
      );
      Future<ExamRegistrationState> state(List<ExamRegistration> rows) async {
        portal.registrationFixture = rows;
        await service.synchronize(onlyStages: {'exams'});
        final saved = await database.readAcademicRecords(
          source: AcademicSource.portal,
          kind: AcademicRecordKind.evaluation,
        );
        return EvaluationEvent.fromJson(saved.single.payload).registrationState;
      }

      expect(await state([row()]), ExamRegistrationState.registered);
      expect(
        await state([row(type: 'Época de Recurso')]),
        ExamRegistrationState.unknown,
      );
      expect(
        await state([row(type: 'Época Especial')]),
        ExamRegistrationState.unknown,
      );
      expect(await state([row(code: 'OTHER')]), ExamRegistrationState.unknown);
      expect(
        await state([row(at: date.add(const Duration(days: 1)))]),
        ExamRegistrationState.unknown,
      );
      expect(
        await state([row(at: date.add(const Duration(hours: 2)))]),
        ExamRegistrationState.unknown,
      );
    },
  );

  test(
    'date-only registration cannot choose between two same-day exam sittings',
    () async {
      final day = DateTime(2027, 1, 15);
      portal.examFixture = [
        for (final hour in [9, 14])
          EvaluationEvent(
            externalId: 'sitting-$hour',
            title: 'Synthetic exam',
            type: 'Época Normal',
            subjectCode: 'BDAD',
            subjectName: 'Bases de Dados',
            start: day.add(Duration(hours: hour)),
            provenance: [
              AcademicProvenance(
                source: AcademicSource.portal,
                externalId: 'sitting-$hour',
              ),
            ],
          ),
      ];
      ExamRegistration row(DateTime at) => ExamRegistration(
        externalId: 'registration-only',
        subjectCode: 'BDAD',
        subjectName: 'Bases de Dados',
        examType: 'Normal',
        examAt: at,
        state: ExamRegistrationState.registered,
        sourceUrl: 'https://portal.isep.ipp.pt/intranet/exames/inscricao.aspx',
      );
      Future<List<ExamRegistrationState>> states(DateTime at) async {
        portal.registrationFixture = [row(at)];
        await service.synchronize(onlyStages: {'exams'});
        final saved = await database.readAcademicRecords(
          source: AcademicSource.portal,
          kind: AcademicRecordKind.evaluation,
        );
        return saved
            .map((r) => EvaluationEvent.fromJson(r.payload).registrationState)
            .toList();
      }

      expect(await states(day), [
        ExamRegistrationState.unknown,
        ExamRegistrationState.unknown,
      ]);
      expect(
        await states(day.add(const Duration(hours: 9))),
        unorderedEquals([
          ExamRegistrationState.registered,
          ExamRegistrationState.unknown,
        ]),
      );
    },
  );

  test(
    'opening Absences after a background poll runs the full plan on upgrade',
    () async {
      portal.aggregateAttendance = true;
      await service.synchronize(onlyStages: {'absences', 'grades'});
      await database.saveCursor(
        'academic_attempt_attendancePlan_v2',
        DateTime.now().toUtc(),
      );
      service.focusedSection = 3;
      await service.synchronize(force: false, onlyStages: {'absences'});
      final row = (await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.absence,
      )).single;
      expect(
        AbsenceSummary.fromJson(row.payload).byType.single.plannedClasses,
        14,
      );
      expect(
        await database.readCursor('academic_attempt_attendancePlan_v3'),
        isNotNull,
      );
    },
  );

  test(
    'a routine sync retains known timetable limits but never stale missed counts',
    () async {
      portal.aggregateAttendance = true;
      await service.synchronize(onlyStages: {'absences'});
      final original = (await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.absence,
      )).single;
      expect(AbsenceSummary.fromJson(original.payload).byType.single.limit, 4);
      await service.synchronize(onlyStages: {'absences', 'grades'});
      final cached = (await database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.absence,
      )).single;
      final row = AbsenceSummary.fromJson(cached.payload).byType.single;
      expect(row.missedClasses, isNull);
      expect(row.plannedClasses, 14);
      expect(row.limit, 4);
      expect(
        cached.payload['attendancePlanCheckedAt'],
        original.payload['attendancePlanCheckedAt'],
      );
    },
  );

  test(
    'a failed explicit plan recheck does not reaffirm a stale plan',
    () async {
      portal.aggregateAttendance = true;
      await service.synchronize(onlyStages: {'absences'});
      portal.planAvailable = false;
      await service.synchronize(onlyStages: {'absences'});
      final cached = (await database.readAcademicRecords(
        kind: AcademicRecordKind.absence,
      )).single;
      final row = AbsenceSummary.fromJson(cached.payload).byType.single;
      expect(row.missedClasses, 3);
      expect(row.plannedClasses, isNull);
      expect(cached.payload['attendancePlanCheckedAt'], isNull);
      expect(
        await database.readCursor('academic_incomplete_attendancePlan'),
        isNotNull,
      );
    },
  );

  test('old attendance IDs migrate only a same-edition proven plan', () async {
    portal.aggregateAttendance = true;
    await service.synchronize(onlyStages: {'absences'});
    final original = (await database.readAcademicRecords(
      kind: AcademicRecordKind.absence,
    )).single;
    portal.attendanceId = 'attendance-1:991';
    await service.synchronize(onlyStages: {'absences', 'grades'});
    final updated = (await database.readAcademicRecords(
      kind: AcademicRecordKind.absence,
    )).single;
    expect(updated.externalId, 'attendance-1:991');
    expect(
      AbsenceSummary.fromJson(updated.payload).byType.single.plannedClasses,
      14,
    );
    expect(
      AbsenceSummary.fromJson(updated.payload).byType.single.missedClasses,
      isNull,
    );
    expect(
      updated.payload['attendancePlanCheckedAt'],
      original.payload['attendancePlanCheckedAt'],
    );
  });

  test('semester rollover never inherits a prior term denominator', () async {
    portal.aggregateAttendance = true;
    await service.synchronize(onlyStages: {'absences'});
    portal.attendancePeriod = '2';
    await service.synchronize(onlyStages: {'absences', 'grades'});
    final cached = (await database.readAcademicRecords(
      kind: AcademicRecordKind.absence,
    )).single;
    expect(AbsenceSummary.fromJson(cached.payload).byType, isEmpty);
    expect(cached.payload['attendancePlanCheckedAt'], isNull);
  });

  test('week keys use calendar days across a daylight saving transition', () {
    expect(academicWeekKey(DateTime(2026, 10, 26)), 'academic_week_2026_10_26');
    expect(academicWeekKey(DateTime(2027, 3, 28)), 'academic_week_2027_3_22');
  });

  test(
    'Moodle mark updates one assignment and disappears only after a verified withdrawal',
    () async {
      Future<List<AcademicRecord>> rows() => database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      moodle.mark = const MoodleAssignmentMark(value: 16, maximum: 20);
      moodle.markChecked = true;
      await service.synchronize(onlyStages: {'moodle'});
      var row = (await rows()).single;
      expect(row.payload['moodleMark'], {'value': 16, 'maximum': 20});
      final key = row.key;
      moodle.mark = null;
      moodle.markChecked = false;
      await service.synchronize(onlyStages: {'moodle'});
      expect((await rows()).single.payload['moodleMark'], isNotNull);
      moodle.markChecked = true;
      await service.synchronize(onlyStages: {'moodle'});
      row = (await rows()).single;
      expect(row.key, key);
      expect(row.payload.containsKey('moodleMark'), isFalse);
    },
  );

  test(
    'Moodle partial receipt retains deadlines without certifying a full list',
    () async {
      moodle.assignmentsVerified = false;
      final result = await service.synchronize(onlyStages: {'moodle'});
      final saved = await database.readCursor('academic_partial_moodle');
      expect(saved, isNotNull);
      expect(await database.readCursor('academic_success_moodle'), isNull);
      expect(result.errors.single, contains('Verified changes were saved'));
      final records = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      expect(records.single.externalId, 'assignment-1');
      String health(DateTime now) => AcademicSectionHealth(
        updated: null,
        failed: now,
        moodlePartial: saved,
        maxAge: const Duration(hours: 24),
      ).at(now);
      expect(
        health(saved!),
        'Some assignments checked · full list unconfirmed',
      );
      expect(
        health(saved.add(const Duration(hours: 24))),
        'Partial assignment copy · refresh due',
      );
      moodle.assignmentsVerified = true;
      final recovered = await service.synchronize(onlyStages: {'moodle'});
      expect(recovered.errors, isEmpty);
      expect(await database.readCursor('academic_partial_moodle'), isNull);
      expect(await database.readCursor('academic_problem_moodle'), isNull);
      expect(await database.readCursor('academic_success_moodle'), isNotNull);
    },
  );

  test(
    'complete Moodle primary snapshot replaces removed deadlines; partial keeps old',
    () async {
      moodle.completeSnapshot = true;
      await service.synchronize(onlyStages: {'moodle'});
      final first = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      expect(first.single.externalId, 'assignment-1');
      moodle.incremental = true;
      moodle.assignmentsVerified = false;
      await service.synchronize(onlyStages: {'moodle'});
      final partial = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      expect(partial.map((r) => r.externalId).toSet(), {
        'assignment-1',
        'assignment-2',
      });
      moodle.assignmentsVerified = true;
      final verified = await service.synchronize(onlyStages: {'moodle'});
      expect(verified.errors, isEmpty);
      final current = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      expect(current.single.externalId, 'assignment-2');
    },
  );

  test(
    'optional forum outage does not advance news watermark; recovered announcement alerts once',
    () async {
      await service.synchronize(onlyStages: {'moodle'});
      await database.saveCursor(
        'academic_success_moodleAnnouncements',
        DateTime.now().toUtc().subtract(const Duration(hours: 2)),
      );
      final verifiedNews = (await database.readCursor(
        'academic_success_moodleAnnouncements',
      ))!;
      moodle.announcementsVerified = false;
      moodle.announcementsOverride = [];
      await service.synchronize(onlyStages: {'moodle'});
      expect(
        await database.readCursor('academic_success_moodleAnnouncements'),
        verifiedNews,
      );
      expect(
        await database.readCursor('academic_problem_moodleAnnouncements'),
        isNotNull,
      );
      final assignmentCursor = await database.readCursor('moodle_academic');
      expect(assignmentCursor!.isAfter(verifiedNews), isTrue);
      moodle.announcementsVerified = true;
      moodle.announcementsOverride = [
        MoodleAnnouncement(
          externalId: 'news-recovered',
          courseId: 'course-1',
          title: 'Recovered notice',
          createdAt: verifiedNews.add(const Duration(minutes: 15)),
          url: 'https://moodle.isep.ipp.pt/mod/forum/discuss.php?d=81',
        ),
      ];
      await service.synchronize(onlyStages: {'moodle'});
      final news = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.announcement,
      );
      expect(news.map((r) => r.externalId).toSet(), {
        'news-1',
        'news-recovered',
      });
      expect(notifications.shown, [
        news.singleWhere((r) => r.externalId == 'news-recovered').key,
      ]);
      expect(
        await database.readCursor('academic_problem_moodleAnnouncements'),
        isNull,
      );
      await service.synchronize(onlyStages: {'moodle'});
      expect(notifications.shown, hasLength(1));
    },
  );

  test(
    'optional expired token saves primary receipt but does not certify fresh Moodle connection',
    () async {
      await service.synchronize(onlyStages: {'moodle'});
      final lastGood = await database.readCursor('academic_success_moodle');
      final lastCursor = await database.readCursor('moodle_academic');
      moodle.incremental = true;
      moodle.completeSnapshot = true;
      moodle.announcementsVerified = false;
      moodle.authenticationFailure = const IntegrationException(
        integration: 'Moodle',
        code: 'invalidtoken',
        userMessage: 'Moodle access expired. Reconnect in Settings.',
        retryable: false,
      );
      final result = await service.synchronize(onlyStages: {'moodle'});
      expect(result.errors.single, contains('Reconnect'));
      expect(
        await database.readCursor('academic_authrefused_moodle'),
        isNotNull,
      );
      expect(await database.readCursor('academic_success_moodle'), lastGood);
      expect(await database.readCursor('moodle_academic'), lastCursor);
      final stored = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      expect(stored.single.externalId, 'assignment-2');
    },
  );

  test(
    'update-notification preference is not an evaluation reminder duration',
    () async {
      await service.setAcademicUpdateNotifications('moodleAnnouncement', false);
      await service.setEvaluationTypeReminder('Assignment', 60);
      final result = await service.synchronize(onlyStages: {'moodle'});
      expect(result.errors, isEmpty);
      final records = await database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      );
      expect(records.single.payload['reminderMinutes'], 60);
      expect(notifications.scheduled, contains(records.single.key));
      final prefs = await database.readAcademicRecords(
        source: AcademicSource.manual,
        kind: AcademicRecordKind.reminderPreference,
      );
      expect(
        prefs
            .singleWhere(
              (item) => item.externalId == 'updates:moodleAnnouncement',
            )
            .payload['enabled'],
        false,
      );
    },
  );

  test(
    'section provenance separates never verified, stale, failed and verified',
    () {
      final now = DateTime.utc(2026, 12, 18, 12);
      String state(DateTime? saved, DateTime? failed) => AcademicSectionHealth(
        updated: saved,
        failed: failed,
        maxAge: const Duration(hours: 6),
      ).at(now);
      expect(state(null, null), 'Not verified yet');
      expect(state(null, now), 'Could not verify');
      expect(state(now, null), 'Checked');
      expect(
        state(now.subtract(const Duration(hours: 6)), null),
        contains('refresh due'),
      );
      expect(state(now, now), contains('update failed'));
    },
  );

  test(
    'late refresh cannot repopulate private records after account replacement',
    () async {
      final ready = Completer<void>(), resume = Completer<void>();
      final candidate = AcademicRecord(
        key: 'portal:grade:old',
        source: AcademicSource.portal,
        kind: AcademicRecordKind.grade,
        externalId: 'old',
        title: 'Private fixture',
        payload: const {},
        syncedAt: DateTime.now().toUtc(),
      );
      final oldRequest = database.withAcademicAccountEpoch(() async {
        ready.complete();
        await resume.future;
        await database.replaceAcademicRecords(
          source: AcademicSource.portal,
          kind: AcademicRecordKind.grade,
          records: [candidate],
        );
      });
      await ready.future;
      await database.clearAcademicSourceCache(portal: true);
      final rejected = expectLater(oldRequest, throwsStateError);
      resume.complete();
      await rejected;
      expect(await database.readAcademicRecord(candidate.key), isNull);
    },
  );

  test('manual section reload runs after an in-flight refresh', () async {
    portal.timetableGate = Completer<void>();
    final timetable = service.synchronize(
      onlyStages: academicStagesForSection(0),
    );
    await portal.timetableStarted.future;

    final grades = service.synchronize(onlyStages: academicStagesForSection(4));
    portal.timetableGate!.complete();
    await timetable;
    await grades;

    expect(
      portal.authenticationCount,
      1,
    ); // The same account's verified session was reused.
    final records = await database.readAcademicRecords();
    expect(
      records.where((record) => record.kind == AcademicRecordKind.grade),
      isNotEmpty,
    );
    expect(
      records.where(
        (record) => record.kind == AcademicRecordKind.academicHistory,
      ),
      isNotEmpty,
    );
  });
}

final _subjectOne = AcademicSubject(
  notionId: 'subject-1',
  name: 'Bases de Dados',
  year: '3º',
  semester: '1º Semestre',
  status: 'In progress',
  aliases: const ['BDAD'],
  lastSyncedAt: DateTime.utc(2026, 9, 1),
);

final _subjectTwo = AcademicSubject(
  notionId: 'subject-2',
  name: 'Sistemas Operativos',
  year: '3º',
  semester: '1º Semestre',
  status: 'In progress',
  aliases: const ['SO'],
  lastSyncedAt: DateTime.utc(2026, 9, 1),
);

class _MemoryCredentials extends SecureCredentialStore {
  _MemoryCredentials(this.values);

  final Map<CredentialKey, String> values;

  @override
  Future<String?> read(CredentialKey key) async => values[key];

  @override
  Future<void> write(CredentialKey key, String value) async {
    values[key] = value.trim();
  }
}

class _FakePortal implements PortalAdapter {
  bool authenticated = false;
  bool emptyWeek = false;
  bool emptyEnrollment = false;
  bool financeFails = false;
  List<OfficialLessonSummary> summaryFixture = [];
  bool registrationFails = false;
  List<ExamRegistration>? partialRegistrationFixture;
  List<ExamRegistration>? registrationFixture;
  int transientRegistrationFailures = 0;
  int registrationReads = 0;
  bool wrongExamPeriod = false;
  bool seasonRegistration = false;
  bool denyAuth = false;
  int validations = 0;
  int authenticationCount = 0;
  String? lastUsername;
  String? lastPassword;
  final requests = <String>[];
  final timetableStarted = Completer<void>();
  bool timetableExam = false;
  bool timetableFails = false;
  List<TimetableSlot>? timetableFixture;
  List<EvaluationEvent>? examFixture;
  bool aggregateAttendance = false;
  bool planAvailable = true;
  String attendancePeriod = '1';
  String attendanceId = 'attendance-1';
  Completer<void>? timetableGate;
  DateTime? timetableFrom;
  int? timetableWeeks;
  List<TuitionCharge> tuitionCharges = [
    TuitionCharge(
      id: 'fee-1',
      title: 'Tuition fee',
      state: TuitionPaymentState.pending,
      sourceUrl: 'https://portal.isep.ipp.pt/payments',
      installment: 'Installment 1',
      amount: 120.5,
      outstandingAmount: 120.5,
      dueAt: DateTime.now().add(const Duration(days: 8)),
      paymentReferenceAvailable: true,
      paymentReferenceHint: '•••• 6789',
    ),
  ];

  @override
  Future<PortalProfile> authenticate(PortalCredentials credentials) async {
    authenticationCount++;
    if (denyAuth) {
      throw const IntegrationException(
        integration: 'fixture',
        code: 'invalid_credentials',
        userMessage: 'Sign in again.',
        retryable: false,
        statusCode: 401,
      );
    }
    authenticated = true;
    lastUsername = credentials.username;
    lastPassword = credentials.password;
    return const PortalProfile(displayName: 'Student');
  }

  @override
  Future<bool> validateSession() async {
    validations++;
    return authenticated;
  }

  @override
  Future<List<EnrollmentSubject>> getEnrollment() async => emptyEnrollment
      ? []
      : const [
          EnrollmentSubject(
            externalId: 'enrollment-1',
            code: 'BDAD',
            name: 'Bases de Dados',
            academicYear: '2026/2027',
            semester: '1',
          ),
        ];

  @override
  Future<List<TimetableSlot>> getTimetable({
    DateTime? from,
    int weeks = 1,
  }) async {
    requests.add('timetable');
    timetableFrom = from;
    timetableWeeks = weeks;
    if (!timetableStarted.isCompleted) timetableStarted.complete();
    await timetableGate?.future;
    if (timetableFails) {
      throw const IntegrationException(
        integration: 'fixture',
        code: 'fixture_unverified_week',
        userMessage: 'Synthetic unverified week',
        retryable: false,
      );
    }
    if (timetableFixture != null) return timetableFixture!;
    if (emptyWeek) return [];
    return [
      TimetableSlot(
        externalId: 'slot-1',
        subjectCode: 'BDAD',
        subjectName: 'Bases de Dados',
        start: DateTime.now().add(const Duration(days: 1)),
        end: DateTime.now().add(const Duration(days: 1, hours: 1)),
      ),
    ];
  }

  @override
  Future<List<EvaluationEvent>> getExams() async =>
      examFixture ??
      [
        EvaluationEvent(
          externalId: 'exam-1',
          title: 'Exam · Bases de Dados',
          type: seasonRegistration ? 'Exame · Época Normal' : 'Exam',
          subjectCode: 'BDAD',
          subjectName: seasonRegistration ? 'BDAD' : 'Bases de Dados',
          start: DateTime.now().add(const Duration(days: 5)),
          provenance: [
            AcademicProvenance(
              source: AcademicSource.portal,
              externalId: 'exam-1',
              url: timetableExam
                  ? 'https://portal.isep.ipp.pt/intranet/ver_horario/ver_horario.aspx?user=42'
                  : null,
            ),
          ],
        ),
      ];

  @override
  Future<List<ExamRegistration>> getExamRegistrations() async {
    registrationReads++;
    if (partialRegistrationFixture case final partial?) {
      throw PartialExamRegistrationRead(partial);
    }
    if (transientRegistrationFailures > 0) {
      transientRegistrationFailures--;
      throw const IntegrationException(
        integration: 'fixture',
        code: 'timeout',
        userMessage: 'Temporary read timeout.',
        retryable: true,
      );
    }
    if (registrationFails) {
      throw const IntegrationException(
        integration: 'Portal',
        code: 'unverified_fixture',
        userMessage: 'Cannot verify registration.',
        retryable: false,
      );
    }
    if (registrationFixture case final fixture?) return fixture;
    if (seasonRegistration) {
      return [
        ExamRegistration(
          externalId: 'official-list-row',
          subjectCode: '',
          subjectName: 'Bases de Dados',
          examType: wrongExamPeriod ? 'Época de Recurso' : 'Normal',
          examAt: DateTime.now().add(const Duration(days: 5)),
          state: ExamRegistrationState.registered,
          sourceUrl:
              'https://portal.isep.ipp.pt/intranet/exames/inscricao.aspx',
        ),
      ];
    }
    if (wrongExamPeriod) {
      return [
        ExamRegistration(
          externalId: 'different-period',
          subjectCode: 'BDAD',
          subjectName: 'Bases de Dados',
          examType: 'Exam',
          examAt: DateTime.now().add(const Duration(days: 45)),
          state: ExamRegistrationState.registered,
          sourceUrl: 'https://portal.isep.ipp.pt/registration',
        ),
      ];
    }
    return const [
      ExamRegistration(
        externalId: 'exam-1',
        subjectCode: 'BDAD',
        subjectName: 'Bases de Dados',
        examType: 'Exam',
        state: ExamRegistrationState.registered,
        sourceUrl: 'https://portal.isep.ipp.pt/registration',
      ),
    ];
  }

  @override
  Future<List<GradeComponent>> getGrades() async => const [
    GradeComponent(
      externalId: 'grade-1',
      subjectCode: 'BDAD',
      subjectName: 'Bases de Dados',
      name: 'Test',
      value: 14,
      weight: 0.4,
      source: GradeValueSource.officialPortal,
    ),
  ];

  @override
  Future<List<GradeComponent>> getAcademicHistory() async => const [
    GradeComponent(
      externalId: 'history-1',
      subjectCode: 'BDAD',
      subjectName: 'Bases de Dados',
      name: 'Final',
      value: 15,
      isFinal: true,
      isHistorical: true,
      ects: 6,
      source: GradeValueSource.officialPortal,
    ),
  ];

  @override
  Future<List<AssessmentFormula>> getFucFormulas() async => const [
    AssessmentFormula(
      id: 'bdad:continuous',
      label: 'Continuous',
      subjectCode: 'BDAD',
      subjectName: 'Bases de Dados',
      confirmed: false,
      source: GradeValueSource.fuc,
      components: [
        GradeComponent(
          externalId: 'formula-test',
          subjectName: 'Bases de Dados',
          name: 'Test',
          weight: 0.4,
          source: GradeValueSource.fuc,
          confirmed: false,
        ),
        GradeComponent(
          externalId: 'formula-project',
          subjectName: 'Bases de Dados',
          name: 'Project',
          weight: 0.6,
          source: GradeValueSource.fuc,
          confirmed: false,
        ),
      ],
    ),
  ];

  @override
  Future<List<FucProfile>> getFucProfiles() async => const [];

  @override
  Future<List<PortalNotification>> getNotifications() async => const [];

  @override
  Future<List<OfficialLessonSummary>> getLessonSummaries() async =>
      summaryFixture;

  @override
  Future<List<TuitionCharge>> getTuitionCharges() async {
    if (financeFails) {
      throw const IntegrationException(
        integration: 'fixture',
        code: 'portal_layout_changed',
        userMessage: 'Finance could not be verified.',
        retryable: false,
      );
    }
    return tuitionCharges;
  }

  @override
  Future<List<AbsenceSummary>> getAbsences({
    bool estimateTotals = false,
  }) async => aggregateAttendance
      ? [
          AbsenceSummary(
            id: attendanceId,
            subjectName: 'Synthetic module',
            subjectCode: '991',
            academicYear: '2026/2027',
            teachingPeriod: attendancePeriod,
            absences: 2,
            sourceUrl:
                'https://portal.isep.ipp.pt/intranet/areapessoal/estudante.aspx',
            byType: estimateTotals && !planAvailable
                ? const [
                    AttendanceByType(
                      type: AttendanceLessonType.laboratory,
                      missedClasses: 3,
                    ),
                  ]
                : estimateTotals
                ? const [
                    AttendanceByType(
                      type: AttendanceLessonType.laboratory,
                      fromTimetable: true,
                      plannedClasses: 14,
                      missedClasses: 2,
                    ),
                  ]
                : const [],
          ),
        ]
      : const [
          AbsenceSummary(
            id: 'bdad:2026',
            subjectName: 'Bases de Dados',
            subjectCode: 'BDAD',
            absences: 2,
            totalPlannedClasses: 30,
            sourceUrl:
                'https://portal.isep.ipp.pt/intranet/areapessoal/estudante.aspx',
          ),
        ];

  @override
  Future<List<SchoolCalendarEntry>> getSchoolCalendar() async => [
    SchoolCalendarEntry(
      id: 'semester-1',
      title: 'First semester classes',
      start: DateTime(2026, 9, 14),
      end: DateTime(2026, 12, 19),
      sourceUrl:
          'https://portal.isep.ipp.pt/intranet/educacao/ver_calendario_escolar.aspx',
    ),
  ];
}

class _FakeMoodle extends MoodleClient {
  bool assignmentsVerified = true;
  bool completeSnapshot = false;
  bool announcementsVerified = true;
  IntegrationException? authenticationFailure;
  List<MoodleAnnouncement>? announcementsOverride;
  MoodleAssignmentMark? mark;
  bool markChecked = false;
  bool incremental = false;
  int synchronizationCount = 0;
  DateTime? lastSince;
  String? testedToken;
  String? authenticatedUsername;
  String? authenticatedPassword;

  @override
  Future<String> authenticate({
    required String username,
    required String password,
  }) async {
    authenticatedUsername = username;
    authenticatedPassword = password;
    return 'new-token';
  }

  @override
  Future<String> testConnection(String token) async {
    testedToken = token;
    return 'Moodle ISEP';
  }

  @override
  Future<MoodleSyncBundle> synchronize(
    String token, {
    DateTime? since,
    Future<void> Function(List<MoodleCourse>)? onCourses,
  }) async {
    synchronizationCount++;
    lastSince = since;
    const courses = [
      MoodleCourse(
        externalId: 'course-1',
        name: 'Bases de Dados',
        shortName: 'BDAD',
        url: 'https://moodle.isep.ipp.pt/course/view.php?id=1',
      ),
    ];
    await onCourses?.call(courses);
    return MoodleSyncBundle(
      courses: courses,
      assignmentsVerified: assignmentsVerified,
      assignmentSnapshotComplete: completeSnapshot,
      announcementsVerified: announcementsVerified,
      authenticationFailure: authenticationFailure,
      assignments: [
        MoodleAssignment(
          externalId: incremental ? 'assignment-2' : 'assignment-1',
          courseId: 'course-1',
          name: incremental ? 'Second project' : 'First project',
          mark: mark,
          markChecked: markChecked,
          dueAt: DateTime.now().add(const Duration(days: 7)),
          url: 'https://moodle.isep.ipp.pt/mod/assign/view.php?id=1',
        ),
      ],
      announcements:
          announcementsOverride ??
          [
            MoodleAnnouncement(
              externalId: incremental ? 'news-2' : 'news-1',
              courseId: 'course-1',
              title: 'News',
              createdAt: DateTime.now(),
              url: 'https://moodle.isep.ipp.pt/mod/forum/discuss.php?d=1',
            ),
          ],
    );
  }
}

class _FakeNotifications extends ClassSyncNotificationService {
  bool failCancel = false;
  int permissionRequests = 0;
  Future<void> Function()? permissionGate;
  final scheduled = <String>[];
  final activeReminders = <String, DateTime>{};
  final daily = <String>[];
  final cancelled = <String>[];
  final shown = <String>[];

  @override
  Future<void> requestPermissions() async {
    permissionRequests++;
    await permissionGate?.call();
  }

  @override
  Future<void> scheduleAcademicReminder({
    required String id,
    required String title,
    required DateTime scheduledAt,
    int section = 2,
    bool repeatDaily = false,
  }) async {
    scheduled.add(id);
    activeReminders[id] = scheduledAt;
    if (repeatDaily) daily.add(id);
  }

  @override
  Future<void> cancelAcademicReminder(String id) async {
    if (failCancel) throw StateError('Notification service unavailable');
    cancelled.add(id);
    activeReminders.remove(id);
  }

  @override
  Future<void> showAcademicUpdate({
    required String id,
    required String title,
    required String body,
    int section = 4,
  }) async {
    shown.add(id);
  }
}
