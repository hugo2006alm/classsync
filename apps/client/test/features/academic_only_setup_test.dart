import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/features/academic/academic_screen.dart';
import 'package:classsync/features/settings/academic_only_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

void main() {
  test('only the exact new completed local shape is Academic-only', () {
    expect(AppSettings.defaults.isLocalAcademicOnly, isFalse);
    expect(fullAcademicSettings.isLocalAcademicOnly, isFalse);
    expect(
      fullAcademicSettings.copyWith(relayBaseUrl: null).isLocalAcademicOnly,
      isFalse,
    );
    expect(localAcademicSettings.isLocalAcademicOnly, isTrue);
    localAcademicSettings.validate();
    fullAcademicSettings.validate();
    for (final incomplete in [
      localAcademicSettings.copyWith(
        notionSubjectsDataSourceId: 'synthetic-subjects',
      ),
      localAcademicSettings.copyWith(
        notionSummariesDataSourceId: 'synthetic-summaries',
      ),
      localAcademicSettings.copyWith(
        relayBaseUrl: AppSettings.productionRelayBaseUrl,
      ),
      localAcademicSettings.copyWith(relayBaseUrl: ''),
      localAcademicSettings.copyWith(academicIntegrationsEnabled: false),
    ]) {
      expect(incomplete.isLocalAcademicOnly, isFalse);
      expect(incomplete.validate, throwsFormatException);
    }
    expect(
      localAcademicSettings.copyWith(setupComplete: false).isLocalAcademicOnly,
      isFalse,
    );
  });

  test('ordinary settings save cannot select or exit local mode', () async {
    final fixture = AcademicOnlyFixture();
    await fixture.initialize();
    try {
      final settings = fixture.container.read(settingsControllerProvider);
      await fixture.database.saveSettings(fullAcademicSettings);
      await expectLater(
        settings.save(localAcademicSettings),
        throwsFormatException,
      );
      expect(
        (await fixture.database.readSettings()).isLocalAcademicOnly,
        isFalse,
      );
      await fixture.database.saveSettings(localAcademicSettings);
      await expectLater(
        settings.save(fullAcademicSettings),
        throwsFormatException,
      );
      expect(
        (await fixture.database.readSettings()).isLocalAcademicOnly,
        isTrue,
      );
      await settings.save(localAcademicSettings.copyWith(automaticSync: false));
      expect((await fixture.database.readSettings()).automaticSync, isFalse);
      expect(fixture.requests, isEmpty);
      expect(fixture.credentials.reads, isEmpty);
      expect(fixture.credentials.writes, isEmpty);
    } finally {
      fixture.container.dispose();
      await fixture.database.close();
    }
  });

  test(
    'local academic-only setup settings can be persisted without Notion',
    () async {
      final database = ClassSyncDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.initialize();
      await database.saveSettings(
        AppSettings.defaults.copyWith(
          setupComplete: true,
          academicIntegrationsEnabled: true,
          relayBaseUrl: null,
          notionSubjectsDataSourceId: null,
          notionSummariesDataSourceId: null,
          backgroundMobileSync: false,
        ),
      );
      final settings = await database.readSettings();
      expect(settings.setupComplete, isTrue);
      expect(settings.academicIntegrationsEnabled, isTrue);
      expect(settings.relayBaseUrl, isNull);
      expect(settings.notionSubjectsDataSourceId, isNull);
      expect(settings.notionSummariesDataSourceId, isNull);
    },
  );

  testWidgets(
    'academic-only setup reaches academic workspace without a provider account',
    (tester) async {
      final fixture = AcademicOnlyFixture();
      await fixture.initialize();
      try {
        await fixture.pump(tester);
        await tester.ensureVisible(find.text('Academic workspace only'));
        await tester.tap(find.text('Academic workspace only'));
        await tester.pumpAndSettle();
        expect(find.text('Connect your academic sources.'), findsOneWidget);
        expect(find.text('Fireflies API key'), findsNothing);
        await tester.tap(find.text('Save or skip'));
        await tester.pumpAndSettle();
        expect(find.text('Your academic workspace is ready.'), findsOneWidget);
        await tester.tap(find.text('Finish setup'));
        await tester.pumpAndSettle();
        final settings = await fixture.database.readSettings();
        expect(settings.setupComplete, isTrue);
        expect(settings.academicIntegrationsEnabled, isTrue);
        expect(settings.relayBaseUrl, isNull);
        expect(settings.backgroundMobileSync, isFalse);
        expect(settings.isLocalAcademicOnly, isTrue);
        expect(find.text('Timetable'), findsWidgets);
        expect(find.text('Library'), findsNothing);
        expect(find.text('Sync'), findsNothing);
        final router = fixture.container.read(routerProvider);
        for (final path in [
          '/library',
          '/library/synthetic',
          '/sync',
          '/sync/synthetic',
          '/classes',
          '/overview',
        ]) {
          router.go(path);
          await tester.pumpAndSettle();
          expect(find.byType(AcademicScreen), findsOneWidget, reason: path);
          expect(find.text('Library'), findsNothing);
        }
        final activeProviders = fixture.container
            .allProviders()
            .map((entry) => entry.provider)
            .toSet();
        expect(activeProviders, isNot(contains(notionLibraryProvider)));
        expect(
          activeProviders,
          isNot(contains(notionPageContentProvider('synthetic'))),
        );
        router.go('/settings');
        await tester.pumpAndSettle();
        expect(find.byType(AcademicOnlySettingsScreen), findsOneWidget);
        expect(find.text('ISEP Portal and Moodle'), findsOneWidget);
        expect(find.text('Fireflies'), findsNothing);
        expect(find.text('Notion'), findsNothing);
        expect(find.text('Gemini'), findsNothing);
        await tester.tap(find.text('Refresh academic sources automatically'));
        await tester.pumpAndSettle();
        expect((await fixture.database.readSettings()).automaticSync, isFalse);
        expect(fixture.requests, isEmpty);
        expect(fixture.credentials.writes, isEmpty);
        expect(fixture.notifications.requests, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
}
