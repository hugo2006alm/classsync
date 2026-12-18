import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/notion/notion_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/features/sync/lecture_connectivity.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/lecture_design_preview.dart';

class _StubCredentials extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

ProviderContainer _redesignContainer({bool offline = false}) {
  final database = ClassSyncDatabase(NativeDatabase.memory());
  final subject = AcademicSubject(
    notionId: 'sub-alg',
    name: 'Algorithms & Graph Theory',
    year: '2',
    semester: '1',
    status: 'In progress',
    lastSyncedAt: sampleDate,
  );
  return ProviderContainer(
    overrides: [
      lectureOfflineProvider.overrideWith((ref) => Stream.value(offline)),
      databaseProvider.overrideWith((ref) {
        ref.onDispose(database.close);
        return database;
      }),
      credentialStoreProvider.overrideWithValue(_StubCredentials()),
      settingsProvider.overrideWith(
        (ref) => Stream.value(
          AppSettings.defaults.copyWith(
            setupComplete: true,
            displayName: 'Alex',
          ),
        ),
      ),
      subjectsProvider.overrideWith((ref) => Stream.value([subject])),
      activeSubjectsProvider.overrideWith((ref) => Stream.value([subject])),
      syncJobsProvider.overrideWith((ref) => Stream.value(sampleJobs)),
      notionLibraryProvider.overrideWith(
        (ref) async => NotionLibraryData(
          subjects: {'sub-alg': subject},
          summaries: [
            NotionSummaryRecord(
              id: 'page-1',
              title: 'Breadth-first search',
              subjectIds: const ['sub-alg'],
              date: sampleDate,
              url: 'https://www.notion.so/fictional-bfs',
            ),
          ],
        ),
      ),
      notionPageContentProvider('page-1').overrideWith(
        (ref) async => const [
          NotionContentBlock(
            type: 'paragraph',
            text: 'BFS visits nodes level by level.',
            depth: 0,
          ),
        ],
      ),
      academicRecordsProvider.overrideWith((ref) => Stream.value(const [])),
      firefliesConnectionsProvider.overrideWith((ref) async => const []),
      syncAccountProvider.overrideWith((ref) async => null),
    ],
  );
}

void main() {
  testWidgets('phone tools reach settings and class search opens a match', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final container = _redesignContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider)..go('/classes');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ClassSyncTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'no matching subject');
    await tester.pumpAndSettle();
    expect(find.text('No matching classes'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear class search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'gRaPh');
    await tester.pumpAndSettle();
    expect(find.text('1 found'), findsOneWidget);
    await tester.tap(find.text('Algorithms & Graph Theory'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/classes/sub-alg');
    await tester.tap(find.byKey(const ValueKey('navigation-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Settings'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/settings');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('overview shows offline banner and review queue action', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.reset);
    final container = _redesignContainer(offline: true);
    addTearDown(container.dispose);
    final router = container.read(routerProvider)..go('/overview');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ClassSyncTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Study desk'), findsOneWidget);
    expect(find.textContaining('Offline'), findsOneWidget);
    expect(find.text('Review queue'), findsOneWidget);
    expect(find.text('Saved locally'), findsOneWidget);
    await tester.tap(find.text('1 active class'));
    await tester.pumpAndSettle();
    expect(find.text('Active classes'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('library search clear and reader Escape return cleanly', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.reset);
    final container = _redesignContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider)..go('/library');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ClassSyncTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'no-such-lecture');
    await tester.pumpAndSettle();
    expect(find.text('Clear filters'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Breadth-first search'), findsOneWidget);

    await tester.tap(find.text('Breadth-first search'));
    await tester.pumpAndSettle();
    expect(find.text('BFS visits nodes level by level.'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('BFS visits nodes level by level.'), findsNothing);
    expect(find.text('Breadth-first search'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('desktop settings uses master-detail without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.reset);
    final container = _redesignContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider)..go('/settings');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ClassSyncTheme.dark(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Academic sources'), findsOneWidget);
    await tester.tap(find.text('Storage & privacy'));
    await tester.pumpAndSettle();
    expect(find.text('Academic sources'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('redesigned screens stay overflow-free at 200% text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 892);
    addTearDown(tester.view.reset);

    for (final route in ['/overview', '/classes', '/library', '/settings']) {
      final container = _redesignContainer();
      final router = container.read(routerProvider)..go(route);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: ClassSyncTheme.light(),
            darkTheme: ClassSyncTheme.dark(),
            themeMode: ThemeMode.dark,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow on $route');
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });
}
