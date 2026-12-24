import 'package:classsync/app/classsync_app.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/fireflies/fireflies_client.dart';
import 'package:classsync/core/integrations/gemini/gemini_client.dart';
import 'package:classsync/core/integrations/notion/notion_client.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/integrations/relay/relay_client.dart';
import 'package:classsync/core/notifications/classsync_notification_service.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/features/sync/lecture_connectivity.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class AcademicOnlyCredentialFixture extends SecureCredentialStore {
  final values = <CredentialKey, String>{};
  final reads = <CredentialKey>[];
  final writes = <CredentialKey>[];

  @override
  Future<String?> read(CredentialKey key) async {
    reads.add(key);
    return values[key];
  }

  @override
  Future<void> write(CredentialKey key, String value) async {
    writes.add(key);
    values[key] = value;
  }

  @override
  Future<void> delete(CredentialKey key) async {
    writes.add(key);
    values.remove(key);
  }
}

class AcademicOnlyNotificationFixture extends ClassSyncNotificationService {
  var requests = 0;
  @override
  Future<void> requestPermissions() async => requests++;
}

class AcademicOnlyFixture {
  final credentials = AcademicOnlyCredentialFixture();
  final notifications = AcademicOnlyNotificationFixture();
  final requests = <String>[];
  late final ClassSyncDatabase database;
  late final ProviderContainer container;

  Dio _blockedDio() => Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options.path);
          handler.reject(
            DioException(
              requestOptions: options,
              error: StateError('Unexpected synthetic network call'),
            ),
          );
        },
      ),
    );

  Future<void> initialize({
    NativeDatabase? executor,
    bool previewEnabled = false,
  }) async {
    database = ClassSyncDatabase(executor ?? NativeDatabase.memory());
    await database.initialize();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        databaseProvider.overrideWithValue(database),
        manualAcademicSyncPreviewProvider.overrideWithValue(previewEnabled),
        credentialStoreProvider.overrideWithValue(credentials),
        notificationServiceProvider.overrideWithValue(notifications),
        firefliesClientProvider.overrideWithValue(
          FirefliesClient(dio: _blockedDio()),
        ),
        geminiClientProvider.overrideWithValue(
          GeminiClient(dio: _blockedDio()),
        ),
        notionClientProvider.overrideWithValue(
          NotionClient(dio: _blockedDio()),
        ),
        relayClientProvider.overrideWithValue(RelayClient(dio: _blockedDio())),
        accountSyncClientProvider.overrideWithValue(
          AccountSyncClient(dio: _blockedDio()),
        ),
        lectureOfflineProvider.overrideWith((ref) => Stream.value(false)),
      ],
    );
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClassSyncApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pumpAndSettle();
    await database.close();
  }
}

final localAcademicSettings = AppSettings.defaults.copyWith(
  setupComplete: true,
  academicIntegrationsEnabled: true,
  relayBaseUrl: null,
  notionSubjectsDataSourceId: null,
  notionSummariesDataSourceId: null,
  backgroundMobileSync: false,
  notificationsEnabled: false,
);

final fullAcademicSettings = AppSettings.defaults.copyWith(
  setupComplete: true,
  notionSubjectsDataSourceId: 'synthetic-subjects',
  notionSummariesDataSourceId: 'synthetic-summaries',
);
