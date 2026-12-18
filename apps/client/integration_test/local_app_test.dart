import 'package:classsync/app/classsync_app.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import '../test/support/academic_qa.dart';

class _EmptyCredentials extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'native offline navigation, empty states and import cancellation',
    (tester) async {
      final database = ClassSyncDatabase(NativeDatabase.memory());
      await database.initialize();
      await seedAcademicQa(database);
      await database.saveSettings(
        AppSettings.defaults.copyWith(
          setupComplete: true,
          automaticSync: false,
          notificationsEnabled: false,
          notionSubjectsDataSourceId: 'offline-subjects',
          notionSummariesDataSourceId: 'offline-summaries',
        ),
      );
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(database),
          credentialStoreProvider.overrideWithValue(_EmptyCredentials()),
          academicConnectionStateProvider.overrideWith(
            (ref) async => const AcademicConnectionState(
              portalConfigured: true,
              moodleConfigured: false,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ClassSyncApp(),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> goTo(String label) async {
        final more = find.byKey(const ValueKey('navigation-more'));
        if ((label == 'Sync' || label == 'Settings') &&
            more.evaluate().isNotEmpty) {
          await tester.tap(more);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, label));
        } else {
          await tester.tap(find.text(label).first);
        }
        await tester.pumpAndSettle();
      }

      for (final label in [
        'Classes',
        'Library',
        'Academic',
        'Sync',
        'Settings',
        'Overview',
      ]) {
        await goTo(label);
        expect(tester.takeException(), isNull, reason: label);
      }
      await tester.tap(find.text('Academic').first);
      await tester.pumpAndSettle();
      await verifyAcademicTabs(tester);
      await goTo('Sync');
      expect(find.text('No transcripts discovered yet'), findsOneWidget);
      await tester.tap(find.text('Import transcript'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await database.readJobs(), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await database.close();
    },
  );
}
