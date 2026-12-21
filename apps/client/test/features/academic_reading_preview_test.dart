import 'dart:io';
import 'dart:ui' as ui;
import 'package:classsync/app/shell/adaptive_app_shell.dart';
import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/features/academic/academic_screen.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _LocalOnly extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

Future<void> seed(ClassSyncDatabase db) async {
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day + 6, 14, 30);
  const design = 'Design de Interação',
      net = 'Redes de Computadores',
      data = 'Modelação de Dados';
  Future<void> put(
    AcademicSource src,
    AcademicRecordKind kind,
    String id,
    String title,
    Map<String, dynamic> payload, {
    DateTime? at,
  }) => db.upsertAcademicRecord(
    AcademicRecord(
      key: AcademicRecord.keyFor(src, kind, id),
      source: src,
      kind: kind,
      externalId: id,
      title: title,
      startsAt: at,
      syncedAt: now,
      payload: payload,
    ),
  );
  for (final course in [(design, 5, 1), (net, 3, 4), (data, 1, 1)]) {
    final s = AbsenceSummary(
      id: course.$1,
      subjectName: course.$1,
      absences: (course.$2 + course.$3).toDouble(),
      sourceUrl: '',
      byType: [
        AttendanceByType(
          type: AttendanceLessonType.theoreticalPractical,
          missedClasses: course.$2,
          plannedClasses: 11,
          fromTimetable: true,
        ),
        AttendanceByType(
          type: AttendanceLessonType.laboratory,
          missedClasses: course.$3,
          plannedClasses: 14,
          fromTimetable: true,
        ),
      ],
    );
    await put(
      AcademicSource.portal,
      AcademicRecordKind.absence,
      s.id,
      s.subjectName,
      s.toJson(),
    );
  }
  for (final (id, name) in [('501', design), ('502', net), ('503', data)]) {
    await put(
      AcademicSource.moodle,
      AcademicRecordKind.moodleCourse,
      id,
      name,
      {'id': id, 'name': name},
    );
  }
  for (final (id, course, name, n) in [
    ('a', '501', 'Interactive prototype', 0),
    ('b', '502', 'Network lab report', 1),
    ('c', '503', 'Final delivery', 4),
    ('d', '501', 'Peer assessment', 5),
  ]) {
    final at = day.add(Duration(days: n, hours: 2));
    final e = EvaluationEvent(
      externalId: id,
      title: name,
      type: 'assignment',
      start: at,
      provenance: [
        AcademicProvenance(source: AcademicSource.moodle, externalId: id),
      ],
    );
    await put(AcademicSource.moodle, AcademicRecordKind.evaluation, id, name, {
      ...e.toJson(),
      'courseId': int.parse(course),
      if (id == 'd') 'moodleMark': {'value': 15.5, 'maximum': 20},
    }, at: at);
  }
  for (final (id, title, code, n) in [
    ('501', design, 'DINT', 0),
    ('502', net, 'RCOM', 3),
    ('503', data, 'MDAD', 7),
  ]) {
    for (final edition in [true, false]) {
      final k = edition ? 'edition-exam:$id:normal:$n' : 'slot-$id';
      final event = EvaluationEvent(
        externalId: k,
        title: edition
            ? 'Época Normal · $title'
            : 'Exame · Época Normal · $code',
        type: edition ? 'Época Normal' : 'Exame · Época Normal',
        portalEditionId: id,
        subjectCode: edition ? null : code,
        subjectName: edition ? title : code,
        start: day.add(Duration(days: n)),
        location: edition ? 'B201, B203, B204' : 'B201 · B203 · B204',
        provenance: [
          AcademicProvenance(source: AcademicSource.portal, externalId: k),
        ],
      );
      await put(
        AcademicSource.portal,
        AcademicRecordKind.evaluation,
        k,
        event.title,
        event.toJson(),
        at: event.start,
      );
    }
  }
  const academicYear = '2026/2027';
  GradeComponent grade(
    String subject,
    String name,
    double score, {
    bool historical = false,
  }) => GradeComponent(
    externalId: '$subject-$name',
    subjectName: subject,
    name: name,
    value: score,
    source: GradeValueSource.officialPortal,
    academicYear: academicYear,
    isHistorical: historical,
    ects: historical ? 6 : null,
  );
  for (final g in [
    grade(design, 'Prototype review', 16.5),
    grade(net, 'Lab report', 14),
    grade('Fundamentos de Programação', 'Final mark', 13, historical: true),
  ]) {
    await put(
      AcademicSource.portal,
      g.isHistorical
          ? AcademicRecordKind.academicHistory
          : AcademicRecordKind.grade,
      g.externalId,
      g.name,
      g.toJson(),
    );
  }
  for (final subject in [design, net]) {
    final f = AssessmentFormula(
      id: 'edition:$subject',
      subjectName: subject,
      label: 'Official FUC weights',
      source: GradeValueSource.fuc,
      components: [
        for (final (name, w, m) in [
          (subject == design ? 'M1 - NR' : 'Lab report', 0.4, null),
          ('Exame Global / Global Exam', 0.6, 8.0),
        ])
          GradeComponent(
            externalId: name,
            subjectName: subject,
            name: name,
            source: GradeValueSource.fuc,
            weight: w,
            minimum: m,
            academicYear: academicYear,
          ),
      ],
    );
    await put(
      AcademicSource.fuc,
      AcademicRecordKind.gradeFormula,
      f.id,
      f.label,
      f.toJson(),
    );
  }
  for (final (id, subject, at) in [
    ('recent', net, day),
    ('old', 'Computação Gráfica', now.subtract(const Duration(days: 45))),
  ]) {
    await put(
      AcademicSource.portal,
      AcademicRecordKind.examRegistration,
      id,
      subject,
      {
        'subjectName': subject,
        'examType': 'Época Normal',
        'examAt': at.toIso8601String(),
        'state': 'unknown',
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (name, path) in [
      ('Manrope', 'assets/fonts/Manrope-Variable.ttf'),
      ('Fraunces', 'assets/fonts/Fraunces-Variable.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(name)..addFont(rootBundle.load(path))).load();
    }
  });
  for (final (device, size) in [
    ('phone', const Size(393, 852)),
    ('desktop', const Size(1280, 850)),
  ]) {
    testWidgets(
      'Production Academic UI: attendance, grades, tasks and calendar on $device',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final db = ClassSyncDatabase(NativeDatabase.memory());
        await db.initialize();
        await seed(db);
        Future<void> show(int n, {double scale = 1}) async {
          await t.pumpWidget(
            ProviderScope(
              overrides: [
                databaseProvider.overrideWithValue(db),
                settingsProvider.overrideWith(
                  (ref) => Stream.value(
                    AppSettings.defaults.copyWith(automaticSync: false),
                  ),
                ),
                credentialStoreProvider.overrideWithValue(_LocalOnly()),
                academicConnectionStateProvider.overrideWith(
                  (ref) async => const AcademicConnectionState(
                    portalConfigured: true,
                    moodleConfigured: true,
                  ),
                ),
              ],
              child: RepaintBoundary(
                key: const ValueKey('capture'),
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                  theme: ClassSyncTheme.dark(),
                  home: AdaptiveAppShell(
                    location: '/academic',
                    child: AcademicScreen(key: ValueKey(n), initialSection: n),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
        }

        Future<void> frame(String name) async {
          expect(t.takeException(), isNull);
          final dir = Platform.environment['CLASSSYNC_PREVIEW_DIR'];
          if (dir == null) return;
          final render = t.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('capture')),
          );
          await t.runAsync(() async {
            final image = await render.toImage(
              pixelRatio: device == 'phone' ? 2 : 1.25,
            );
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(dir).create(recursive: true);
            await File(
              '$dir/$name-$device.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        // Drive the same tab, not a bespoke widget or a painted mock-up.
        await show(0);
        Future<void> open(String name, {bool more = false}) async {
          final direct = find.text(name).first;
          if (more) {
            final m = find.byTooltip('More academic sections');
            await t.ensureVisible(m);
            await t.tap(m);
            await t.pumpAndSettle();
            await t.tap(find.text(name).last);
          } else {
            await t.ensureVisible(direct);
            await t.tap(direct);
          }
          await t.pumpAndSettle();
        }

        await open('Absences', more: true);
        expect(find.text('5 / 3'), findsOneWidget);
        expect(find.text('2 over limit'), findsOneWidget);
        expect(find.text('At the limit'), findsWidgets);
        await frame('01-absences');
        await t.tap(find.text('Lesson totals').first);
        await t.pumpAndSettle();
        expect(find.text('TP · 11 planned lessons'), findsOneWidget);
        Navigator.of(t.element(find.text('TP · 11 planned lessons'))).pop();
        await t.pumpAndSettle();
        await open('Grades & progress', more: true);
        expect(find.text('Computação Gráfica'), findsNothing);
        final sub = find.text('Design de Interação').first;
        await t.ensureVisible(sub);
        await t.tap(sub);
        await t.pumpAndSettle();
        expect(find.text('16.50'), findsOneWidget);
        final fuc = find.text('FUC weights and rules').first;
        if (find.text('Assessment 1').evaluate().isEmpty) {
          await t.ensureVisible(fuc);
          await t.tap(fuc);
          await t.pumpAndSettle();
        }
        final warning = find.textContaining('No final-grade estimate');
        expect(warning, findsOneWidget);
        await t.ensureVisible(warning);
        await t.pumpAndSettle();
        await frame('02-grades');
        // Opening the archive is optional; the old sitting remains out of view.
        final archive = find.text('Exam registration').first;
        await t.ensureVisible(archive);
        await t.tap(archive);
        await t.pumpAndSettle();
        expect(find.text('Past exams (1)'), findsOneWidget);
        expect(find.text('Computação Gráfica'), findsNothing);
        final second = find.text('Redes de Computadores').first;
        await t.ensureVisible(second);
        await t.tap(second);
        await t.pumpAndSettle();
        final secondFuc = find.text('FUC weights and rules').last;
        await t.ensureVisible(secondFuc);
        await t.tap(secondFuc);
        await t.pumpAndSettle();
        expect(find.textContaining('Published mark: 14/20'), findsOneWidget);
        expect(
          find.text('Average needed on ungraded components'),
          findsOneWidget,
        );
        await show(1);
        expect(find.text('Interactive prototype'), findsOneWidget);
        expect(find.text('Modelação de Dados'), findsOneWidget);
        expect(find.text('Peer assessment'), findsNothing);
        await frame('03-tasks');
        final completed = find.text('Submitted & graded (1)');
        await t.ensureVisible(completed);
        await t.tap(completed);
        await t.pumpAndSettle();
        final row = find.widgetWithText(ListTile, 'Peer assessment');
        expect(row, findsOneWidget);
        expect(
          find.descendant(
            of: row,
            matching: find.text('Moodle grade: 15.5 / 20'),
          ),
          findsOneWidget,
        );

        await open('Evaluations');
        expect(find.byTooltip('Reminder'), findsNWidgets(3));
        expect(
          find.textContaining('Exame · Época Normal · DINT'),
          findsNothing,
        );
        await frame('04-exams');
        await t.ensureVisible(find.text('Design de Interação'));
        await t.tap(find.text('Design de Interação'));
        await t.pumpAndSettle();
        expect(find.text('Rooms: B201, B203, B204'), findsOneWidget);
        final help = find.text(
          'A calendar date does not confirm registration.',
        );
        expect(help, findsOneWidget);
        Navigator.of(t.element(help)).pop();
        await t.pumpAndSettle();
        if (device == 'phone') {
          await show(3, scale: 2);
          expect(find.text('2 over limit'), findsOneWidget);
          expect(t.takeException(), isNull);
        }
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await db.close();
      },
    );
  }
}
