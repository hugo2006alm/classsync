import 'dart:convert';
import 'dart:io';

import 'package:classsync/app/shell/adaptive_app_shell.dart';
import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/portal/portal_edition_exam_calendar.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/features/academic/academic_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _OfflineOnly extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

void main() {
  testWidgets('Replay an explicitly supplied redacted Academic cache', (
    tester,
  ) async {
    final path = Platform.environment['CLASSSYNC_QA_PROJECTION'];
    final projection = jsonDecode(File(path!).readAsStringSync()) as Map;
    expect(projection['version'], 1);
    DateTime? timestamp(Object? value) => switch (value) {
      final int seconds => DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      ),
      final String iso => DateTime.parse(iso),
      _ => null,
    };
    final records = <AcademicRecord>[
      for (final row in (projection['records'] as List).cast<Map>())
        AcademicRecord(
          key: row['key'] as String,
          source: AcademicSource.values.byName(row['source'] as String),
          kind: AcademicRecordKind.values.byName(row['kind'] as String),
          externalId: row['externalId'] as String,
          title: row['title'] as String,
          payload: row['payload'] as Map<String, dynamic>,
          subjectId: row['subjectId'] as String?,
          startsAt: timestamp(row['startsAt']),
          endsAt: timestamp(row['endsAt']),
          syncedAt: timestamp(row['syncedAt'])!,
        ),
    ];
    expect(records.map((r) => r.key).toSet().length, records.length);
    final db = ClassSyncDatabase(NativeDatabase.memory());
    await db.initialize();
    for (final r in records) {
      await db.upsertAcademicRecord(r);
    }
    final cached = await db.readAcademicRecords();
    List<AcademicRecord> select(AcademicSource src, AcademicRecordKind kind) =>
        cached.where((r) => r.source == src && r.kind == kind).toList();
    final exams = select(AcademicSource.portal, AcademicRecordKind.evaluation);
    final canonical = coalescePortalExamCopies(exams, cached);
    final before = exams
        .map((r) => EvaluationEvent.fromJson(r.payload))
        .toList();
    final after = canonical
        .map((r) => EvaluationEvent.fromJson(r.payload))
        .toList();
    final seen = <String>{};
    String season(String value) => SubjectMapper.normalize(value)
        .replaceFirst(RegExp(r'^exames?\s+'), '')
        .replaceFirst(RegExp(r'^epoca\s+(de\s+)?'), '');
    for (final event in after) {
      for (final p in event.provenance) {
        expect(
          seen.add(p.externalId),
          isTrue,
          reason: 'Each source row is represented only once',
        );
        final previous = before.singleWhere(
          (b) => b.provenance.any((s) => s.externalId == p.externalId),
        );
        expect(event.start.isAtSameMomentAs(previous.start), isTrue);
        expect(season(event.type), season(previous.type));
        if (previous.end != null) {
          expect(event.end?.isAtSameMomentAs(previous.end!), isTrue);
        }
        if (previous.reminderMinutes != null) {
          expect(event.reminderMinutes, previous.reminderMinutes);
        }
      }
    }
    expect(
      seen.length,
      before
          .expand((row) => row.provenance)
          .map((src) => src.externalId)
          .toSet()
          .length,
    );
    final nPairs = exams.length - canonical.length;
    final termCounts = {
      for (final label in after.map((e) => season(e.type)))
        label: after.where((e) => season(e.type) == label).length,
    };
    final courses = {
      for (final r in select(
        AcademicSource.moodle,
        AcademicRecordKind.moodleCourse,
      ))
        r.externalId: r.title,
    };
    final assignments = select(
      AcademicSource.moodle,
      AcademicRecordKind.evaluation,
    );
    final matched = assignments
        .where((a) => courses.containsKey(a.payload['courseId'].toString()))
        .length;
    final marks = select(
      AcademicSource.portal,
      AcademicRecordKind.grade,
    ).where((r) => r.payload['value'] != null).length;
    final moodleMarks = assignments
        .where((a) => a.payload['moodleMark'] != null)
        .length;
    final now = DateTime.now(), cutoff = now.subtract(const Duration(days: 1));
    final upcoming = assignments
        .where(
          (a) =>
              a.startsAt!.isAfter(cutoff) &&
              a.payload['moodleMark'] == null &&
              !const {
                'submitted',
                'graded',
              }.contains(a.payload['submissionState']),
        )
        .toList();
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> start(int section) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            settingsProvider.overrideWith(
              (ref) => Stream.value(
                AppSettings.defaults.copyWith(automaticSync: false),
              ),
            ),
            credentialStoreProvider.overrideWithValue(_OfflineOnly()),
            academicConnectionStateProvider.overrideWith(
              (ref) async => const AcademicConnectionState(
                portalConfigured: true,
                moodleConfigured: true,
              ),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ClassSyncTheme.dark(),
            home: AdaptiveAppShell(
              location: '/academic',
              child: AcademicScreen(
                key: ValueKey(section),
                initialSection: section,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await start(2);
    final rendered = after.where((e) => e.start.isAfter(cutoff)).length;
    expect(find.byTooltip('Reminder'), findsNWidgets(rendered));
    await start(1);
    for (final entry in upcoming) {
      final tile = find.widgetWithText(ListTile, entry.title);
      expect(tile, findsOneWidget);
      final course =
          courses[entry.payload['courseId'].toString()] ??
          'Course not identified';
      expect(
        find.descendant(of: tile, matching: find.text(course)),
        findsOneWidget,
      );
    }
    tester.view.physicalSize = const Size(1280, 1100);
    await start(4);
    final candidates = find.text('FUC weights and rules');
    expect(
      candidates,
      findsNothing,
      reason: 'FUC rules are folded below the visible course headings',
    );
    var fucPanels = 0, unmatchedPanels = 0, linkedMarks = 0;
    final gradeTitles = select(
      AcademicSource.portal,
      AcademicRecordKind.grade,
    ).map((r) => r.payload['subjectName']).whereType<String>().toSet();
    for (final title in gradeTitles) {
      final header = find.byWidgetPredicate(
        (w) =>
            w is ExpansionTile &&
            w.title is Text &&
            (w.title as Text).data == title,
      );
      expect(header, findsOneWidget);
      final heading = find
          .descendant(of: header, matching: find.text(title))
          .first;
      await tester.ensureVisible(heading);
      await tester.pumpAndSettle();
      expect(heading.hitTestable(), findsOneWidget);
      await tester.tap(heading);
      await tester.pumpAndSettle();
      final rules = find.descendant(
        of: header,
        matching: find.text('FUC weights and rules'),
      );
      if (rules.evaluate().isNotEmpty) {
        await tester.ensureVisible(rules);
        await tester.pumpAndSettle();
        expect(rules.hitTestable(), findsOneWidget);
        await tester.tap(rules);
        await tester.pumpAndSettle();
        fucPanels++;
        unmatchedPanels += find
            .descendant(
              of: header,
              matching: find.textContaining('No final-grade estimate'),
            )
            .evaluate()
            .length;
        linkedMarks += find
            .descendant(
              of: header,
              matching: find.textContaining('Published mark:'),
            )
            .evaluate()
            .length;
      }
      await tester.ensureVisible(heading);
      await tester.pumpAndSettle();
      expect(heading.hitTestable(), findsOneWidget);
      await tester.tap(heading);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    // Aggregates only. Do not write task titles, marks, personal IDs or dates.
    // ignore: avoid_print
    print(
      jsonEncode({
        'cacheRows': records.length,
        'examRows': exams.length,
        'uniqueExams': canonical.length,
        'coalescedPairs': nPairs,
        'examSeasons': termCounts,
        'examsRendered': rendered,
        'moodleCourses': courses.length,
        'moodleAssignments': assignments.length,
        'moodleCourseMatches': matched,
        'upcomingItemsRendered': upcoming.length,
        'moodleMarksInInput': moodleMarks,
        'portalMarksInInput': marks,
        'fucPanelsWithPortalMarks': fucPanels,
        'fucPanelsWithUnmatchedMarks': unmatchedPanels,
        'fucLinkedMarks': linkedMarks,
      }),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await db.close();
  }, skip: Platform.environment['CLASSSYNC_QA_PROJECTION'] == null);
}
