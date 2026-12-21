import 'dart:async';

import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/integrations/notion/notion_client.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/academic/academic_hub_actions.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/domain/settings/fireflies_connection.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:classsync/features/classes/class_detail_screen.dart';
import 'package:classsync/features/classes/classes_screen.dart';
import 'package:classsync/features/academic/academic_screen.dart';
import 'package:classsync/features/overview/overview_screen.dart';
import 'package:classsync/features/library/library_screen.dart';
import 'package:classsync/features/settings/settings_screen.dart';
import 'package:classsync/features/sync/job_detail_screen.dart';
import 'package:classsync/features/sync/sync_screen.dart';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ClassSyncDatabase database;

  setUp(() async {
    database = ClassSyncDatabase(NativeDatabase.memory());
    await database.initialize();
  });

  tearDown(() => database.close());

  testWidgets('phone overview keeps routine status compact', (tester) async {
    _usePhoneViewport(tester);
    await database.replaceSubjects([_subject]);

    await tester.pumpWidget(
      _app(database, const OverviewScreen(), subjects: [_subject]),
    );
    await tester.pumpAndSettle();

    expect(find.text('1 active class'), findsOneWidget);
    expect(find.text('Sync healthy'), findsOneWidget);
    expect(find.text('Active classes'), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('overview leads with class starting within four days', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final start = DateTime.now().add(const Duration(hours: 2));
    await _saveTimetableSlot(
      database,
      TimetableSlot(
        externalId: 'next-class',
        subjectCode: 'SO',
        subjectName: 'Operating Systems',
        start: start,
        end: start.add(const Duration(hours: 2)),
        className: '3DA',
        lessonType: 'TP',
        room: 'B301',
        lecturer: 'Jane Teacher',
      ),
    );

    await tester.pumpWidget(_app(database, const OverviewScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Next class'), findsOneWidget);
    expect(find.text('Operating Systems'), findsOneWidget);
    expect(find.textContaining('Room B301'), findsOneWidget);
    expect(find.textContaining('Teacher Jane Teacher'), findsOneWidget);
    final nextClassY = tester.getTopLeft(find.text('Next class')).dy;
    final generalY = tester.getTopLeft(find.text('General')).dy;
    expect(nextClassY, lessThan(generalY));
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('overview retains manual choice and redraws at boundaries', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final firstStart = DateTime(2026, 11, 24, 10);
    var clock = firstStart.subtract(const Duration(minutes: 5));
    final firstEnd = firstStart.add(const Duration(minutes: 110));
    final secondStart = firstStart.add(const Duration(hours: 2));
    await _saveTimetableSlot(
      database,
      TimetableSlot(
        externalId: 'first',
        subjectCode: 'CS',
        subjectName: 'First lesson',
        start: firstStart,
        end: firstEnd,
        room: 'B301',
      ),
    );
    await _saveTimetableSlot(
      database,
      TimetableSlot(
        externalId: 'second',
        subjectCode: 'CS',
        subjectName: 'Second lesson',
        start: secondStart,
        end: secondStart.add(const Duration(hours: 1)),
      ),
    );

    await tester.pumpWidget(_app(database, OverviewScreen(clock: () => clock)));
    await tester.pumpAndSettle();
    expect(find.text('Next class'), findsOneWidget);
    expect(find.text('First lesson'), findsOneWidget);

    clock = firstStart;
    await tester.pump(const Duration(minutes: 5));
    expect(find.text('Current class'), findsOneWidget);
    expect(find.text('Room B301'), findsOneWidget);
    await tester.tap(find.byTooltip('Following class'));
    await tester.pumpAndSettle();
    expect(find.text('Second lesson'), findsOneWidget);
    expect(find.text('Next class'), findsOneWidget);

    clock = firstEnd;
    await tester.pump(const Duration(minutes: 110));
    expect(find.text('Second lesson'), findsOneWidget);
    expect(find.text('Next class'), findsOneWidget);
    expect(find.text('Current class'), findsNothing);

    clock = secondStart;
    await tester.pump(const Duration(minutes: 10));
    expect(find.text('Second lesson'), findsOneWidget);
    expect(find.text('Current class'), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets('overview hides class four or more days away', (tester) async {
    _usePhoneViewport(tester);
    final start = DateTime.now().add(const Duration(days: 4, minutes: 1));
    await _saveTimetableSlot(
      database,
      TimetableSlot(
        externalId: 'later-class',
        subjectCode: 'SO',
        subjectName: 'Later Operating Systems',
        start: start,
        end: start.add(const Duration(hours: 2)),
      ),
    );

    await tester.pumpWidget(_app(database, const OverviewScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Next class'), findsNothing);
    expect(find.text('Later Operating Systems'), findsNothing);
    await _disposeApp(tester);
  });

  testWidgets('overview greets the configured account name', (tester) async {
    _usePhoneViewport(tester);

    await tester.pumpWidget(
      _app(
        database,
        const OverviewScreen(),
        settings: AppSettings.defaults.copyWith(displayName: 'Hugo'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Hugo'), findsOneWidget);
    expect(find.textContaining('ClassSync'), findsNothing);
    await _disposeApp(tester);
  });

  testWidgets('phone academic hub keeps all sections reachable', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    await tester.pumpWidget(
      _app(database, const AcademicScreen(), subjects: [_subject]),
    );
    await tester.pumpAndSettle();

    expect(find.text('Timetable'), findsWidgets);
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.text('Evaluations'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Search & ask'), findsNothing);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Absences'), findsOneWidget);
    expect(find.text('School calendar'), findsOneWidget);
    expect(find.text('Grades & progress'), findsOneWidget);
    expect(find.text('Finance'), findsOneWidget);
    expect(find.text('Updates'), findsNothing);
    expect(find.text('Course context'), findsNothing);
    final timetableChip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Timetable'),
    );
    expect(timetableChip.showCheckmark, isFalse);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('disabled ISEP sources keep local academic tools visible', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(),
        settings: AppSettings.defaults.copyWith(
          academicIntegrationsEnabled: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Timetable'), findsNothing);
    expect(find.text('More'), findsNothing);
    expect(find.text('Connections'), findsNothing);
    expect(find.text('Tasks'), findsWidgets);
    expect(find.text('Evaluations'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Evaluations'));
    await tester.pumpAndSettle();
    expect(find.text('Manual evaluation'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('a Portal-only account stays compact; Moodle is explicit', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(),
        settings: AppSettings.defaults.copyWith(automaticSync: false),
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connections'));
    await tester.pumpAndSettle();
    expect(find.text('Manage sources'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Manage sources'));
    await tester.pumpAndSettle();
    expect(find.text('Connect Portal'), findsOneWidget);
    expect(find.text('Different Moodle account'), findsNothing);
    final optional = find.text('Also connect Moodle');
    await tester.ensureVisible(optional);
    await tester.tap(optional);
    await tester.pumpAndSettle();
    expect(find.text('Connect Portal and Moodle'), findsOneWidget);
    expect(find.text('Different Moodle account'), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets(
    'pending ISEP sign-in cannot pop normally and forced disposal is safe',
    (tester) async {
      _usePhoneViewport(tester);
      final actions = _PendingAcademicActions();
      await tester.pumpWidget(
        _app(
          database,
          const AcademicScreen(),
          academicActions: actions,
          credentialStore: _PortalCredentialStore(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connections'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage sources'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect Portal'));
      await tester.pump();
      expect(actions.portalCalls, 1);
      expect(find.text('Connecting…'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('ISEP connection'), findsOneWidget);
      // App teardown/navigation can remove the overlay irrespective of PopScope.
      await _disposeApp(tester);
      actions.portal.complete();
      await tester.pump();
      expect(actions.moodleCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone timetable defaults to table and can switch to agenda', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    await _saveTimetable(database);

    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(),
        subjects: [_subject],
        // This is a layout fixture; do not contact an actual Portal.
        settings: AppSettings.defaults.copyWith(automaticSync: false),
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TIME'), findsOneWidget);
    expect(find.textContaining('Room B301'), findsNWidgets(2));
    expect(find.textContaining('Teacher Jane Teacher'), findsNWidgets(2));
    await tester.tap(find.text('Agenda'));
    await tester.pumpAndSettle();
    expect(find.text('TIME'), findsNothing);
    expect(find.textContaining('Room B301'), findsOneWidget);
    expect(find.textContaining('Teacher Jane Teacher'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('desktop timetable is a horizontally scrollable time-day grid', (
    tester,
  ) async {
    _useDesktopViewport(tester);
    await _saveTimetable(database);

    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(),
        subjects: [_subject],
        // This is a layout fixture; do not contact an actual Portal.
        settings: AppSettings.defaults.copyWith(automaticSync: false),
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Table), findsOneWidget);
    expect(find.text('TIME'), findsOneWidget);
    expect(find.text('MON'), findsOneWidget);
    expect(find.text('09:10–10:00'), findsOneWidget);
    expect(find.text('10:10–11:00'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byType(Table),
        matching: find.byType(SingleChildScrollView),
      ),
      findsWidgets,
    );
    expect(find.byTooltip('Reload Timetable only'), findsNothing);
    expect(find.byTooltip('Sources and freshness'), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Refresh section'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Next week'));
    await tester.pumpAndSettle();
    expect(find.text('Operating Systems'), findsNWidgets(2));
    expect(find.text('09:10–10:00'), findsOneWidget);
    expect(find.text('10:10–11:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('official tasks lead and AI suggestions stay behind disclosure', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final now = DateTime.now();
    final deadline = now.add(const Duration(days: 2));
    final assignment = EvaluationEvent(
      externalId: 'official-deadline',
      title: 'Official exercise',
      type: 'Assignment',
      start: deadline,
      registrationState: ExamRegistrationState.unknown,
      provenance: const [
        AcademicProvenance(
          source: AcademicSource.moodle,
          externalId: 'official-deadline',
        ),
      ],
    );
    await database.upsertAcademicRecord(
      AcademicRecord(
        key: 'moodle:evaluation:official-deadline',
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
        externalId: 'official-deadline',
        title: 'Official exercise',
        startsAt: deadline,
        payload: assignment.toJson(),
        syncedAt: now,
      ),
    );
    final suggestion = LectureTask(
      id: 'ai-generated',
      title: 'Maybe revise diagrams',
      description: 'Unconfirmed',
      sourceLectureId: 'mock-recording',
      sourceLectureTitle: 'Lecture',
      dueAt: deadline,
      confidence: LectureActionConfidence.ambiguous,
      supportingSegment: 'We could discuss diagrams next time.',
      status: LectureTaskStatus.pending,
    );
    await database.upsertAcademicRecord(
      AcademicRecord(
        key: 'manual:lectureTask:ai-generated',
        source: AcademicSource.manual,
        kind: AcademicRecordKind.lectureTask,
        externalId: suggestion.id,
        title: suggestion.title,
        startsAt: deadline,
        payload: suggestion.toJson(),
        syncedAt: now,
      ),
    );
    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(initialSection: 1),
        settings: AppSettings.defaults.copyWith(automaticSync: false),
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Official exercise'), findsOneWidget);
    expect(find.text('Maybe revise diagrams'), findsNothing);
    final drafts = find.text('Lecture suggestions (1)');
    await tester.ensureVisible(drafts);
    await tester.tap(drafts);
    await tester.pumpAndSettle();
    expect(find.text('Maybe revise diagrams'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets(
    'failed replacement offers explicit restore without showing the prior summary as current',
    (tester) async {
      _useDesktopViewport(tester);
      await database.discoverJob(
        id: 'replacement',
        firefliesId: 'synthetic',
        title: 'Lecture',
        meetingDate: DateTime.utc(2026),
      );
      await database.saveNotionPage(
        'replacement',
        'old-page',
        'https://notion.so/old-page',
      );
      await database.saveSummary(
        'replacement',
        const LectureSummary(
          title: 'Previous summary',
          context: 'Old lesson',
          sections: [],
        ),
      );
      await database.beginSummaryReplacement(
        (await database.readJob('replacement'))!,
        'summaries',
      );
      await database.markFailure(
        id: 'replacement',
        errorType: 'Gemini.capacity_unavailable',
        message: 'Fixture busy',
        retryable: false,
      );
      await tester.pumpWidget(
        _app(
          database,
          const JobDetailScreen(jobId: 'replacement', showBack: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Restore previous summary'), findsOneWidget);
      expect(find.text('Open in Notion'), findsNothing);
      expect(find.text('Old lesson'), findsNothing);
      expect(tester.takeException(), isNull);
      await _disposeApp(tester);
    },
  );

  testWidgets(
    'grades keep six subjects when only two have marks and enrolment is missing',
    (tester) async {
      _useDesktopViewport(tester);
      final now = DateTime.now();
      for (var i = 0; i < 6; i++) {
        final name = 'Subject $i';
        await database.upsertAcademicRecord(
          AcademicRecord(
            key: 'portal:absence:$i',
            source: AcademicSource.portal,
            kind: AcademicRecordKind.absence,
            externalId: '$i',
            title: name,
            payload: AbsenceSummary(
              id: '$i',
              subjectName: name,
              absences: 1,
              sourceUrl: 'https://portal.isep.ipp.pt/intranet/',
            ).toJson(),
            syncedAt: now,
          ),
        );
        if (i < 2) {
          await _saveGrade(
            database,
            GradeComponent(
              externalId: 'grade-$i',
              subjectId: 'mapped-$i',
              subjectName: name,
              name: 'Official project',
              source: GradeValueSource.officialPortal,
              value: 10,
            ),
            AcademicRecordKind.grade,
          );
        }
      }
      await _saveGrade(
        database,
        const GradeComponent(
          externalId: 'prior',
          subjectName: 'Historical subject',
          name: 'Previous year',
          isHistorical: true,
          source: GradeValueSource.officialPortal,
          value: 15,
        ),
        AcademicRecordKind.academicHistory,
      );
      await tester.pumpWidget(
        _app(
          database,
          const AcademicScreen(initialSection: 4),
          credentialStore: _PortalCredentialStore(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('6 current subjects'), findsOneWidget);
      expect(find.textContaining('2 official'), findsOneWidget);
      expect(find.text('Historical subject'), findsNothing);
      for (var i = 0; i < 6; i++) {
        expect(find.text('Subject $i'), findsOneWidget);
      }
      expect(
        find.text('No marks or assessment weights in this copy'),
        findsNWidgets(4),
      );
      expect(tester.takeException(), isNull);
      await _disposeApp(tester);
    },
  );

  testWidgets(
    'grades include enrolled subjects without mixing in next semester',
    (tester) async {
      _useDesktopViewport(tester);
      final now = DateTime.now();
      final academicYear = now.month >= 9 ? now.year : now.year - 1;
      for (final (name, semester) in [
        ('Current enrolment', '1º Semestre'),
        ('Next enrolment', '2º Semestre'),
      ]) {
        await database.upsertAcademicRecord(
          AcademicRecord(
            key: 'portal:enrollment:$name',
            source: AcademicSource.portal,
            kind: AcademicRecordKind.enrollment,
            externalId: name,
            title: name,
            syncedAt: now,
            payload: EnrollmentSubject(
              externalId: name,
              code: '',
              name: name,
              academicYear: '$academicYear/${academicYear + 1}',
              semester: semester,
            ).toJson(),
          ),
        );
      }
      await tester.pumpWidget(
        _app(
          database,
          const AcademicScreen(initialSection: 4),
          subjects: [
            _copySubject(id: 'a', name: 'Local subject', status: 'In progress'),
          ],
          credentialStore: _PortalCredentialStore(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Current enrolment'), findsOneWidget);
      expect(find.text('Local subject'), findsOneWidget);
      expect(find.text('Next enrolment'), findsNothing);
      expect(find.textContaining('2 current subjects'), findsOneWidget);
      await _disposeApp(tester);
    },
  );

  testWidgets(
    'annual Portal roster with two graded courses renders six current courses without Notion',
    (tester) async {
      _useDesktopViewport(tester);
      final now = DateTime.now();
      final year = now.month >= 9 ? now.year : now.year - 1;
      final annual = '$year/${year + 1}';
      await database.transaction(() async {
        for (var i = 0; i < 10; i++) {
          final name = 'Course $i';
          final id = i < 6 ? 'mapped-$i' : null;
          await database.upsertAcademicRecord(
            AcademicRecord(
              key: 'portal:enrollment:$i',
              source: AcademicSource.portal,
              kind: AcademicRecordKind.enrollment,
              externalId: '$i',
              title: name,
              subjectId: id,
              syncedAt: now,
              payload: EnrollmentSubject(
                externalId: '$i',
                name: name,
                code: '',
                semester: i < 6 ? '1\u00ba Semestre' : '2\u00ba Semestre',
                academicYear: annual,
                subjectId: id,
              ).toJson(),
            ),
          );
          if (i < 6) {
            await _saveTimetableSlot(
              database,
              TimetableSlot(
                externalId: 'class-$i',
                subjectCode: 'C$i',
                subjectName: 'C$i',

                start: now,
                end: now.add(const Duration(hours: 2)),
                lessonType: 'TP',
              ),
            );
            await database.upsertAcademicRecord(
              AcademicRecord(
                key: 'portal:absence:$i',
                source: AcademicSource.portal,
                kind: AcademicRecordKind.absence,
                externalId: '$i',
                title: name,
                subjectId: id,
                syncedAt: now,
                payload: AbsenceSummary(
                  id: '$i',
                  subjectName: name,
                  subjectId: id,
                  absences: 1,
                  academicYear: annual,
                  teachingPeriod: '1\u00ba Semestre',
                  sourceUrl: 'https://portal.isep.ipp.pt/intranet/',
                ).toJson(),
              ),
            );
          }
          if (i < 2) {
            for (var j = 0; j <= i; j++) {
              await _saveGrade(
                database,
                GradeComponent(
                  externalId: 'mark-$i-$j',
                  name: 'Assessment $j',
                  subjectName: name,
                  subjectId: id,
                  value: 10,
                  academicYear: annual,
                  source: GradeValueSource.officialPortal,
                ),
                AcademicRecordKind.grade,
              );
            }
          }
        }
        await database.upsertAcademicRecord(
          AcademicRecord(
            key: 'fuc:gradeFormula:future',
            source: AcademicSource.fuc,
            kind: AcademicRecordKind.gradeFormula,
            externalId: 'future',
            title: 'Course 8',
            syncedAt: now,
            payload: const AssessmentFormula(
              id: 'future',
              label: 'Official',
              subjectName: 'Course 8',
              components: [],
              confirmed: true,
              source: GradeValueSource.fuc,
            ).toJson(),
          ),
        );
      });
      await tester.pumpWidget(
        _app(
          database,
          const AcademicScreen(initialSection: 4),
          credentialStore: _PortalCredentialStore(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('6 current subjects'), findsOneWidget);
      expect(find.textContaining('3 official'), findsOneWidget);
      for (var i = 0; i < 10; i++) {
        expect(find.text('Course $i'), i < 6 ? findsOneWidget : findsNothing);
      }
      expect(tester.takeException(), isNull);
      await _disposeApp(tester);
    },
  );

  testWidgets('grades and progress show current and previous Portal results', (
    tester,
  ) async {
    _useDesktopViewport(tester);
    await _saveGrade(
      database,
      const GradeComponent(
        externalId: 'current-grade',
        subjectName: 'Operating Systems',
        subjectId: 'subject-1',
        name: 'Current project',
        value: 16,
        source: GradeValueSource.officialPortal,
      ),
      AcademicRecordKind.grade,
    );
    await _saveGrade(
      database,
      const GradeComponent(
        externalId: 'previous-grade',
        subjectName: 'Operating Systems',
        subjectId: 'subject-1',
        name: 'Final result',
        value: 14,
        academicYear: '2025/2026',
        isFinal: true,
        isHistorical: true,
        ects: 6,
        source: GradeValueSource.officialPortal,
      ),
      AcademicRecordKind.academicHistory,
    );

    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(initialSection: 4),
        subjects: [_subject],
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('6.0 ECTS in saved history'), findsOneWidget);
    expect(find.text('Current project'), findsNothing);
    await tester.tap(find.text('Operating Systems'));
    await tester.pumpAndSettle();
    expect(find.text('Current project'), findsOneWidget);
    await tester.tap(find.byTooltip('Grade options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Official history'));
    await tester.pumpAndSettle();
    final year = find.text('2025/2026 · 1 result');
    expect(year, findsOneWidget);
    await tester.tap(year);
    await tester.pumpAndSettle();
    expect(find.textContaining('Final result'), findsOneWidget);
    expect(find.text('14.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('phone calendar shows a short agenda and keeps old dates folded', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final now = DateTime.now();
    for (var index = -4; index <= 8; index++) {
      final day = now.add(Duration(days: index * 2));
      await database.upsertAcademicRecord(
        AcademicRecord(
          key: 'portal:schoolCalendar:fixture-$index',
          source: AcademicSource.portal,
          kind: AcademicRecordKind.schoolCalendar,
          externalId: 'fixture-$index',
          title: 'Calendar $index',
          payload: SchoolCalendarEntry(
            id: 'fixture-$index',
            title: 'Calendar $index',
            start: day,
            end: day,
            sourceUrl:
                'https://portal.isep.ipp.pt/intranet/educacao/ver_calendario_escolar.aspx',
          ).toJson(),
          syncedAt: now,
        ),
      );
    }
    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(initialSection: 6),
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Calendar 0'), findsOneWidget);
    expect(find.text('Calendar 8'), findsNothing);
    expect(find.text('Calendar -1'), findsNothing);
    final past = find.text('Past dates · 4');
    expect(past, findsOneWidget);
    await tester.dragUntilVisible(
      past.hitTestable(),
      find.byType(CustomScrollView).first,
      const Offset(0, -180),
      maxIteration: 12,
    );
    await tester.pumpAndSettle();
    await tester.tap(past.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Calendar -1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets(
    'grade overview folds assessment and history details separately',
    (tester) async {
      _usePhoneViewport(tester);
      for (final (id, name, historical) in [
        ('a', 'Historical outcome', true),
        ('b', 'Current report', false),
      ]) {
        final kind = historical
            ? AcademicRecordKind.academicHistory
            : AcademicRecordKind.grade;
        await database.upsertAcademicRecord(
          AcademicRecord(
            key: AcademicRecord.keyFor(AcademicSource.portal, kind, id),
            source: AcademicSource.portal,
            kind: kind,
            externalId: id,
            title: name,
            payload: GradeComponent(
              externalId: id,
              subjectCode: 'TEST',
              subjectName: 'Synthetic class',
              name: name,
              value: 15,
              source: GradeValueSource.officialPortal,
              academicYear: '2026/2027',
              isHistorical: historical,
              confirmed: true,
            ).toJson(),
            syncedAt: DateTime.now(),
          ),
        );
      }
      await tester.pumpWidget(
        _app(
          database,
          const AcademicScreen(initialSection: 4),
          credentialStore: _PortalCredentialStore(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Current report'), findsNothing);
      expect(find.text('Historical outcome'), findsNothing);
      await tester.tap(find.text('Synthetic class'));
      await tester.pumpAndSettle();
      expect(find.text('Current report'), findsOneWidget);
      await tester.tap(find.byTooltip('Grade options'));
      await tester.pumpAndSettle();
      expect(find.text('Official history'), findsOneWidget);
      await tester.tap(find.text('Official history'));
      await tester.pumpAndSettle();
      expect(find.text('2026/2027 · 1 result'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _disposeApp(tester);
    },
  );

  testWidgets('absences display independent PL/TP term limits', (tester) async {
    _useDesktopViewport(tester);
    const absence = AbsenceSummary(
      id: 'so:2026',
      subjectName: 'Operating Systems',
      subjectId: 'subject-1',
      absences: 3,
      totalPlannedClasses: 40,
      byType: [
        AttendanceByType(
          type: AttendanceLessonType.laboratory,
          missedClasses: 3,
          plannedClasses: 14,
          fromTimetable: true,
        ),
        AttendanceByType(
          type: AttendanceLessonType.theoreticalPractical,
          missedClasses: 4,
          plannedClasses: 12,
        ),
        AttendanceByType(
          type: AttendanceLessonType.field,
          plannedClasses: 9,
          fromTimetable: true,
        ),
      ],
      sourceUrl:
          'https://portal.isep.ipp.pt/intranet/areapessoal/estudante.aspx',
    );
    await database.upsertAcademicRecord(
      AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.portal,
          AcademicRecordKind.absence,
          absence.id,
        ),
        source: AcademicSource.portal,
        kind: AcademicRecordKind.absence,
        externalId: absence.id,
        title: absence.subjectName,
        payload: absence.toJson(),
        syncedAt: DateTime.now().toUtc(),
      ),
    );

    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(initialSection: 3),
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Absence limits'), findsOneWidget);
    for (final value in [
      '3 / 4',
      '1 left',
      '4 / 4',
      'At the limit',
      '— / 3',
      'Missed count unknown',
    ]) {
      expect(find.text(value), findsOneWidget);
    }
    await tester.tap(find.text('Lesson totals'));
    await tester.pumpAndSettle();
    expect(find.text('PL · 14 planned lessons'), findsOneWidget);
    expect(find.text('TP · 12 planned lessons'), findsOneWidget);
    expect(find.text('Field · 9 planned lessons'), findsOneWidget);
    expect(find.textContaining('TP + PL'), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('task deadlines do not appear as evaluations', (tester) async {
    _useDesktopViewport(tester);
    final task = LectureTask(
      id: 'task-1',
      title: 'Choose an organisation for the project',
      description: 'Prepare the next project step.',
      sourceLectureId: 'lecture-1',
      sourceLectureTitle: 'Lecture 1',
      subjectId: _subject.notionId,
      subjectName: _subject.name,
      dueAt: DateTime.now().add(const Duration(days: 3)),
      confidence: LectureActionConfidence.certain,
      supportingSegment: 'Choose an organisation.',
      status: LectureTaskStatus.pending,
    );
    await database.upsertAcademicRecord(
      AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.manual,
          AcademicRecordKind.lectureTask,
          task.id,
        ),
        source: AcademicSource.manual,
        kind: AcademicRecordKind.lectureTask,
        externalId: task.id,
        title: task.title,
        subjectId: task.subjectId,
        startsAt: task.dueAt,
        payload: task.toJson(),
        syncedAt: DateTime.now().toUtc(),
      ),
    );

    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(initialSection: 2),
        subjects: [_subject],
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(task.title), findsNothing);
    expect(find.text('No upcoming evaluations'), findsOneWidget);
    expect(
      find.textContaining('Task deadlines stay under Tasks'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('active tasks appear before completed and dismissed history', (
    tester,
  ) async {
    _useDesktopViewport(tester);
    final dueAt = DateTime.utc(2026, 9, 30);
    for (final entry in const [
      ('dismissed-task', 'Dismissed task', LectureTaskStatus.dismissed),
      ('completed-task', 'Completed task', LectureTaskStatus.completed),
      ('pending-task', 'Pending task', LectureTaskStatus.pending),
    ]) {
      final task = LectureTask(
        id: entry.$1,
        title: entry.$2,
        description: 'Ordering test.',
        sourceLectureId: 'lecture-ordering',
        sourceLectureTitle: 'Ordering lecture',
        subjectId: _subject.notionId,
        subjectName: _subject.name,
        dueAt: dueAt,
        confidence: LectureActionConfidence.certain,
        supportingSegment: 'Ordering evidence.',
        status: entry.$3,
      );
      await database.upsertAcademicRecord(
        AcademicRecord(
          key: AcademicRecord.keyFor(
            AcademicSource.manual,
            AcademicRecordKind.lectureTask,
            task.id,
          ),
          source: AcademicSource.manual,
          kind: AcademicRecordKind.lectureTask,
          externalId: task.id,
          title: task.title,
          subjectId: task.subjectId,
          startsAt: task.dueAt,
          payload: {
            ...task.toJson(),
            'userEdited': task.status == LectureTaskStatus.pending,
          },
          syncedAt: DateTime.utc(2026, 9, 21),
        ),
      );
    }

    await tester.pumpWidget(
      _app(
        database,
        const AcademicScreen(initialSection: 1),
        subjects: [_subject],
        credentialStore: _PortalCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pending task'), findsOneWidget);
    expect(find.text('Completed task'), findsNothing);
    expect(find.text('Dismissed task'), findsNothing);
    await tester.tap(find.text('Completed and dismissed (2)'));
    await tester.pumpAndSettle();
    final pendingY = tester.getTopLeft(find.text('Pending task')).dy;
    final completedY = tester.getTopLeft(find.text('Completed task')).dy;
    final dismissedY = tester.getTopLeft(find.text('Dismissed task')).dy;
    expect(pendingY, lessThan(completedY));
    expect(completedY, lessThan(dismissedY));
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('phone sync header gives title and actions their own rows', (
    tester,
  ) async {
    _usePhoneViewport(tester);

    await tester.pumpWidget(_app(database, const SyncScreen()));
    await tester.pumpAndSettle();

    final title = tester.getRect(find.text('Lecture queue'));
    final importButton = tester.getRect(find.text('Import transcript'));
    expect(title.width, greaterThan(100));
    expect(importButton.top, greaterThan(title.bottom));
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('Gemini choices use two named model dropdowns', (tester) async {
    _usePhoneViewport(tester);

    await tester.pumpWidget(_app(database, const SettingsScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('AI & summaries'));
    await tester.pumpAndSettle();
    expect(find.text('AI'), findsOneWidget);
    expect(find.text('Identify classes with AI automatically'), findsOneWidget);
    expect(
      find.byKey(
        ValueKey(
          'classification-model:${AppSettings.defaults.classificationModel}',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey('summary-model:${AppSettings.defaults.summaryModel}'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('phone transcript opens in a full-screen dialog', (tester) async {
    _usePhoneViewport(tester);
    await database.discoverJob(
      id: 'transcript-job',
      firefliesId: 'meeting-transcript',
      title: 'Full lecture',
      meetingDate: DateTime.utc(2026, 9, 14),
    );
    await database.saveTranscript(
      'transcript-job',
      LectureTranscript(
        firefliesId: 'meeting-transcript',
        title: 'Full lecture',
        date: DateTime.utc(2026, 9, 14),
        sentences: const [
          TranscriptSentence(text: 'The complete transcript is visible here.'),
        ],
      ),
    );

    await tester.pumpWidget(
      _app(database, const JobDetailScreen(jobId: 'transcript-job')),
    );
    await tester.pumpAndSettle();
    final maximize = find.byTooltip('Open full transcript');
    await tester.ensureVisible(maximize);
    await tester.tap(maximize);
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(
      find.textContaining('complete transcript is visible'),
      findsOneWidget,
    );
    expect(find.byTooltip('Close transcript'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('credential tiles stay neutral until secure storage responds', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final credentials = _ControlledCredentialStore();

    await tester.pumpWidget(
      _app(database, const SettingsScreen(), credentialStore: credentials),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Connections'));
    await tester.pumpAndSettle();
    expect(find.text('Checking secure storage…'), findsNWidgets(4));
    credentials.complete(CredentialKey.firefliesApiKey, false);
    credentials.complete(CredentialKey.geminiApiKey, true);
    credentials.complete(CredentialKey.notionToken, true);
    credentials.complete(CredentialKey.portalUsername, true);
    credentials.complete(CredentialKey.portalPassword, true);
    credentials.complete(CredentialKey.moodleToken, true);
    await tester.pumpAndSettle();

    expect(find.text('Connected'), findsNWidgets(2));
    expect(find.text('Not configured'), findsOneWidget);
    expect(find.text('ClassSync Relay'), findsNothing);
    expect(find.textContaining('Device API token'), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('Fireflies settings identify every named source', (tester) async {
    _usePhoneViewport(tester);

    await tester.pumpWidget(
      _app(
        database,
        const SettingsScreen(),
        credentialStore: _NamedCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connections'));
    await tester.pumpAndSettle();

    expect(find.text('2 sources'), findsOneWidget);
    expect(find.text('Hugo · Ana'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('adding Fireflies source never asks for Device API token', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    await tester.pumpWidget(
      _app(
        database,
        const SettingsScreen(),
        credentialStore: _NamedCredentialStore(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connections'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Manage Fireflies sources'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Add Fireflies source'));
    await tester.pumpAndSettle();

    expect(find.text('Fireflies API key'), findsOneWidget);
    expect(find.text('Polling · Enabled'), findsOneWidget);
    expect(find.textContaining('Device API token'), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('Android automation page hides Windows-only startup setting', (
    tester,
  ) async {
    _usePhoneViewport(tester);

    await tester.pumpWidget(
      _app(database, const SettingsScreen(), platform: TargetPlatform.android),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Automation'));
    await tester.pumpAndSettle();

    expect(find.text('Background mobile sync'), findsOneWidget);
    expect(find.text('Launch with Windows'), findsNothing);
    expect(find.text('Start minimized'), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('Windows automation page hides Android-only background setting', (
    tester,
  ) async {
    _usePhoneViewport(tester);

    await tester.pumpWidget(
      _app(database, const SettingsScreen(), platform: TargetPlatform.windows),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Automation'));
    await tester.pumpAndSettle();

    expect(find.text('Launch with Windows'), findsOneWidget);
    expect(find.text('Start minimized'), findsOneWidget);
    final minimized = find.ancestor(
      of: find.text('Start minimized'),
      matching: find.byType(SwitchListTile),
    );
    await tester.ensureVisible(minimized);
    await tester.tap(minimized);
    await tester.pumpAndSettle();
    expect((await database.readSettings()).startMinimized, isFalse);
    expect((await database.readSettings()).launchWithWindows, isTrue);
    expect(find.text('Background mobile sync'), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('class detail renders an informative empty state on phone', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    await database.replaceSubjects([_subject]);

    await tester.pumpWidget(
      _app(
        database,
        const ClassDetailScreen(subjectId: 'subject-1'),
        subjects: [_subject],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Operating Systems'), findsOneWidget);
    expect(find.text('3º Ano · 1º Semestre · In progress'), findsOneWidget);
    expect(find.text('No summaries for this class'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('done class loads newest Notion summaries without local jobs', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final done = _copySubject(
      id: 'done-subject',
      name: 'Completed systems',
      status: 'Done',
    );
    final notionSummaries = [
      NotionSummaryRecord(
        id: 'older',
        title: 'Older lecture',
        date: DateTime(2026, 8, 20),
        subjectIds: const ['done-subject'],
        url: 'https://www.notion.so/older',
      ),
      NotionSummaryRecord(
        id: 'newer',
        title: 'Newest lecture',
        date: DateTime(2026, 9, 7),
        subjectIds: const ['done-subject'],
        url: 'https://www.notion.so/newer',
      ),
    ];

    await tester.pumpWidget(
      _app(
        database,
        const ClassDetailScreen(subjectId: 'done-subject'),
        subjects: [done],
        subjectSummaries: notionSummaries,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Newest lecture'), findsOneWidget);
    expect(find.text('Older lecture'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Newest lecture')).dy,
      lessThan(tester.getTopLeft(find.text('Older lecture')).dy),
    );
    expect(find.textContaining('Notion'), findsWidgets);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('classes keep future and previous subjects in compact drawers', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final future = _copySubject(
      id: 'future',
      name: 'Future systems',
      status: 'Not Done',
    );
    final previous = _copySubject(
      id: 'previous',
      name: 'Past systems',
      status: 'Done',
    );
    await tester.pumpWidget(
      _app(
        database,
        const ClassesScreen(),
        subjects: [_subject, future, previous],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Future classes'), findsOneWidget);
    expect(find.text('Previous classes'), findsOneWidget);
    expect(find.text('Future systems'), findsNothing);
    await tester.tap(find.text('Future classes'));
    await tester.pumpAndSettle();
    expect(find.text('Future systems'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('Notion library groups summaries without duplicating Ano', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final library = NotionLibraryData(
      subjects: {_subject.notionId: _subject},
      summaries: [
        NotionSummaryRecord(
          id: 'summary-1',
          title: 'Process scheduling',
          date: DateTime(2026, 9, 6),
          subjectIds: const ['subject-1'],
        ),
      ],
    );
    await tester.pumpWidget(
      _app(database, const LibraryScreen(), library: library),
    );
    await tester.pumpAndSettle();

    expect(find.text('3º Ano · 1º Semestre'), findsOneWidget);
    expect(find.text('Process scheduling'), findsOneWidget);
    await tester.tap(find.text('Operating Systems'));
    await tester.pumpAndSettle();
    expect(find.text('Process scheduling'), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });

  testWidgets('library detail exposes previous and next lecture navigation', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final library = NotionLibraryData(
      subjects: {_subject.notionId: _subject},
      summaries: [
        NotionSummaryRecord(
          id: 'older',
          title: 'Older lecture',
          date: DateTime(2026, 9, 1),
          subjectIds: const ['subject-1'],
        ),
        NotionSummaryRecord(
          id: 'newer',
          title: 'Newer lecture',
          date: DateTime(2026, 9, 2),
          subjectIds: const ['subject-1'],
        ),
      ],
    );
    await tester.pumpWidget(
      _app(
        database,
        const LibraryDetailScreen(pageId: 'older', title: 'Older lecture'),
        library: library,
        notionBlocks: const [],
      ),
    );
    await tester.pumpAndSettle();

    final previous = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Previous'),
    );
    final next = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Next'),
    );
    expect(previous.onPressed, isNull);
    expect(next.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
    await _disposeApp(tester);
  });
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

void _useDesktopViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 900);
  addTearDown(tester.view.reset);
}

Future<void> _saveTimetable(ClassSyncDatabase database) async {
  final monday = DateTime.now().subtract(
    Duration(days: DateTime.now().weekday - DateTime.monday),
  );
  final start = DateTime(monday.year, monday.month, monday.day, 9, 10);
  final slots = [
    for (final weekOffset in [0, 7])
      TimetableSlot(
        externalId: 'slot-live-format-$weekOffset',
        subjectCode: 'SO',
        subjectName: 'Operating Systems',
        subjectId: _subject.notionId,
        start: start.add(Duration(days: weekOffset)),
        end: start.add(Duration(days: weekOffset, hours: 1, minutes: 50)),
        className: '3DA',
        lessonType: 'TP',
        room: 'B301',
        lecturer: 'Jane Teacher',
      ),
  ];
  for (final slot in slots) {
    await _saveTimetableSlot(database, slot);
  }
}

Future<void> _saveTimetableSlot(
  ClassSyncDatabase database,
  TimetableSlot slot,
) => database.upsertAcademicRecord(
  AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.portal,
      AcademicRecordKind.timetable,
      slot.externalId,
    ),
    source: AcademicSource.portal,
    kind: AcademicRecordKind.timetable,
    externalId: slot.externalId,
    title: slot.subjectName,
    subjectId: slot.subjectId,
    startsAt: slot.start,
    endsAt: slot.end,
    payload: slot.toJson(),
    syncedAt: DateTime.now().toUtc(),
  ),
);

Future<void> _saveGrade(
  ClassSyncDatabase database,
  GradeComponent grade,
  AcademicRecordKind kind,
) => database.upsertAcademicRecord(
  AcademicRecord(
    key: AcademicRecord.keyFor(AcademicSource.portal, kind, grade.externalId),
    source: AcademicSource.portal,
    kind: kind,
    externalId: grade.externalId,
    title: '${grade.subjectName} · ${grade.name}',
    subjectId: grade.subjectId,
    payload: grade.toJson(),
    syncedAt: DateTime.now().toUtc(),
  ),
);

Widget _app(
  ClassSyncDatabase database,
  Widget screen, {
  List<AcademicSubject> subjects = const [],
  SecureCredentialStore? credentialStore,
  AcademicHubActions? academicActions,
  TargetPlatform? platform,
  NotionLibraryData? library,
  List<NotionContentBlock>? notionBlocks,
  List<NotionSummaryRecord>? subjectSummaries,
  AppSettings settings = AppSettings.defaults,
}) => ProviderScope(
  overrides: [
    if (academicActions != null)
      academicHubActionsProvider.overrideWithValue(academicActions),
    databaseProvider.overrideWithValue(database),
    credentialStoreProvider.overrideWithValue(
      credentialStore ?? _ImmediateCredentialStore(),
    ),
    activeSubjectsProvider.overrideWith(
      (ref) => Stream<List<AcademicSubject>>.value(subjects),
    ),
    subjectsProvider.overrideWith(
      (ref) => Stream<List<AcademicSubject>>.value(subjects),
    ),
    syncJobsProvider.overrideWith(
      (ref) => Stream<List<SyncJob>>.value(const <SyncJob>[]),
    ),
    // This suite exercises layout/state with synthetic SQLite records. Recovery,
    // retry and reconnect are covered against controlled adapters separately.
    settingsProvider.overrideWith(
      (ref) => Stream<AppSettings>.value(
        screen is AcademicScreen
            ? settings.copyWith(automaticSync: false)
            : settings,
      ),
    ),
    if (library != null)
      notionLibraryProvider.overrideWith((ref) async => library),
    if (notionBlocks != null)
      notionPageContentProvider.overrideWith(
        (ref, pageId) async => notionBlocks,
      ),
    notionSubjectSummariesProvider.overrideWith(
      (ref, subjectId) async => subjectSummaries ?? const [],
    ),
  ],
  child: MaterialApp(
    theme: ClassSyncTheme.light().copyWith(platform: platform),
    home: Scaffold(body: screen),
  ),
);

Future<void> _disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}

final _subject = AcademicSubject(
  notionId: 'subject-1',
  name: 'Operating Systems',
  year: '3º',
  semester: '1º Semestre',
  status: 'In progress',
  lastSyncedAt: DateTime.utc(2026, 9, 5),
);

AcademicSubject _copySubject({
  required String id,
  required String name,
  required String status,
}) => AcademicSubject(
  notionId: id,
  name: name,
  year: '3º',
  semester: '1º Semestre',
  status: status,
  lastSyncedAt: DateTime.utc(2026, 9, 5),
);

class _ImmediateCredentialStore extends SecureCredentialStore {
  @override
  Future<List<FirefliesConnection>> readFirefliesConnections() async =>
      const [];

  @override
  Future<bool> isConfigured(CredentialKey key) async => false;
}

class _PendingAcademicActions extends Fake implements AcademicHubActions {
  final portal = Completer<void>();
  int portalCalls = 0, moodleCalls = 0;
  @override
  Future<String> readPortalUsername() async => 'fixture';
  @override
  Future<void> connectPortal({required String username, String? password}) {
    portalCalls++;
    return portal.future;
  }

  @override
  Future<void> connectMoodle({
    required String username,
    required String password,
  }) async {
    moodleCalls++;
  }
}

class _PortalCredentialStore extends _ImmediateCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async =>
      key == CredentialKey.portalUsername ? 'fixture' : null;

  @override
  Future<bool> isConfigured(CredentialKey key) async =>
      key == CredentialKey.portalUsername ||
      key == CredentialKey.portalPassword;
}

class _ControlledCredentialStore extends SecureCredentialStore {
  final _completers = {
    for (final key in CredentialKey.values) key: Completer<bool>(),
  };

  @override
  Future<bool> isConfigured(CredentialKey key) => _completers[key]!.future;

  @override
  Future<List<FirefliesConnection>> readFirefliesConnections() async =>
      await _completers[CredentialKey.firefliesApiKey]!.future
      ? const [
          FirefliesConnection(id: 'primary', name: 'Primary', apiKey: 'key'),
        ]
      : const [];

  void complete(CredentialKey key, bool value) {
    _completers[key]!.complete(value);
  }
}

class _NamedCredentialStore extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;

  @override
  Future<List<FirefliesConnection>> readFirefliesConnections() async => const [
    FirefliesConnection(id: 'mine', name: 'Hugo', apiKey: 'mine-key'),
    FirefliesConnection(id: 'ana', name: 'Ana', apiKey: 'ana-key'),
  ];

  @override
  Future<bool> isConfigured(CredentialKey key) async => false;
}
