import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/notion/notion_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/features/sync/lecture_connectivity.dart';
import 'package:classsync/l10n/classsync_localization.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'academic_reading_preview_test.dart' show seed;
import '../support/lecture_design_preview.dart';

class _LocalOnly extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

Future<ProviderContainer> _fixture() async {
  final db = ClassSyncDatabase(NativeDatabase.memory());
  await db.initialize();
  await seed(db);
  await db.saveSettings(
    AppSettings.defaults.copyWith(
      setupComplete: true,
      automaticSync: false,
      notionSubjectsDataSourceId: 'fixture-subjects',
      notionSummariesDataSourceId: 'fixture-summaries',
    ),
  );
  final now = DateTime.now();
  final start = DateTime(now.year, now.month, now.day, 9);
  final slot = TimetableSlot(
    externalId: 'fixture-lecture',
    subjectCode: 'ALG',
    subjectName: 'Algorithms and data structures',
    subjectId: sampleSubject.notionId,
    start: start,
    end: start.add(const Duration(hours: 2)),
    lessonType: 'TP',
    room: 'B201',
  );
  await db.upsertAcademicRecord(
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
      payload: slot.toJson(),
      syncedAt: now,
    ),
  );
  final provider = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      databaseProvider.overrideWithValue(db),
      credentialStoreProvider.overrideWithValue(_LocalOnly()),
      lectureOfflineProvider.overrideWith((ref) => Stream.value(true)),
      academicConnectionStateProvider.overrideWith(
        (ref) async => const AcademicConnectionState(
          portalConfigured: true,
          moodleConfigured: true,
        ),
      ),
      syncAccountProvider.overrideWith((ref) async => null),
      subjectsProvider.overrideWith((ref) => Stream.value([sampleSubject])),
      activeSubjectsProvider.overrideWith(
        (ref) => Stream.value([sampleSubject]),
      ),
      syncJobsProvider.overrideWith((ref) => Stream.value(sampleJobs)),
      firefliesConnectionsProvider.overrideWith((ref) async => []),
      notionLibraryProvider.overrideWith(
        (ref) async => NotionLibraryData(
          subjects: {sampleSubject.notionId: sampleSubject},
          summaries: [
            NotionSummaryRecord(
              id: 'fake-page',
              title: 'Synthetic long lecture',
              subjectIds: [sampleSubject.notionId],
              date: sampleDate,
              url: 'https://example.invalid',
            ),
          ],
        ),
      ),
    ],
  );
  // All fixture data is synthetic, all external provider calls remain absent.
  addTearDown(() async {
    provider.dispose();
    await db.close();
  });
  return provider;
}

Future<ProviderContainer> _show(
  WidgetTester t,
  String route,
  Size size,
  ThemeMode theme,
  double scale,
) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final container = await _fixture();
  container.read(routerProvider).go(route);
  await t.pumpWidget(
    sampleLectureApp(
      container,
      mode: theme,
      textScale: scale,
      captureFonts: true,
    ),
  );
  await t.pumpAndSettle();
  return container;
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
  for (final (label, size, mode, scale) in [
    ('compact phone dark 200%', const Size(320, 568), ThemeMode.dark, 2.0),
    ('compact desktop light 200%', const Size(760, 600), ThemeMode.light, 2.0),
  ]) {
    for (final route in [
      '/overview',
      '/classes',
      '/library',
      '/sync',
      '/settings',
      '/academic?section=0',
      '/academic?section=2',
      '/academic?section=4',
    ]) {
      testWidgets('$label: $route displays without overflow', (t) async {
        await _show(t, route, size, mode, scale);
        expect(t.takeException(), isNull);
        if (route == '/academic?section=2') {
          final now = DateTime.now();
          final day = DateTime(now.year, now.month, now.day + 6, 14, 30);
          // The expanded date is readable as text (not an ellipsis or scaled
          // date chip) and all actual reminder controls survive.
          expect(
            find.textContaining(DateFormat.yMMMd().format(day)),
            findsWidgets,
          );
          expect(find.byTooltip('Reminder'), findsNWidgets(3));
        }
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      });
    }
  }

  testWidgets(
    'ordinary evaluation tile retains month/day and labels the full date for accessibility',
    (t) async {
      await _show(
        t,
        '/academic?section=2',
        const Size(390, 844),
        ThemeMode.light,
        1.0,
      );
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day + 6, 14, 30);
      expect(
        find.text(DateFormat.MMM().format(day).toUpperCase()),
        findsWidgets,
      );
      final semantics = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.label == DateFormat.yMMMd().format(day),
      );
      expect(semantics, findsWidgets);
      expect(find.byTooltip('Reminder'), findsNWidgets(3));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'standalone preview without app delegates preserves Intl default dates',
    (t) async {
      final previous = Intl.defaultLocale;
      await initializeDateFormatting('pt_PT');
      Intl.defaultLocale = 'pt_PT';
      addTearDown(() => Intl.defaultLocale = previous);
      await _show(
        t,
        '/academic?section=2',
        const Size(320, 568),
        ThemeMode.light,
        2.0,
      );
      final context = t.element(find.byType(NavigationBar));
      expect(AppLocalizations.of(context), isNull);
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day + 6, 14, 30);
      final expected = DateFormat.yMMMd('pt_PT').format(day);
      expect(DateFormat.yMMMd().format(day), expected);
      expect(expected, isNot(DateFormat.yMMMd('en').format(day)));
      expect(find.textContaining(expected), findsWidgets);
      expect(find.byTooltip('Reminder'), findsNWidgets(3));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('compact 200% More routes remain reachable with named actions', (
    t,
  ) async {
    final container = await _show(
      t,
      '/overview',
      const Size(320, 568),
      ThemeMode.light,
      2.0,
    );
    final semantics = t.ensureSemantics();
    try {
      final more = find.byKey(const ValueKey('navigation-more'));
      expect(
        t.widget<NavigationDestination>(more).tooltip,
        'More destinations',
      );
      await t.tap(more);
      await t.pumpAndSettle();
      expect(find.text('Workspace tools'), findsOneWidget);
      final settings = find.widgetWithText(ListTile, 'Settings');
      final scroll = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      );
      expect(scroll, findsOneWidget);
      await t.scrollUntilVisible(settings, 100, scrollable: scroll);
      await t.pumpAndSettle();
      await t.tap(settings);
      await t.pumpAndSettle();
      expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/settings',
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    } finally {
      semantics.dispose();
    }
  });
}
