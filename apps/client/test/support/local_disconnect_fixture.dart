import 'dart:async';

import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/features/settings/device_sync_settings.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const syntheticOwner = 'synthetic-owner-0000000000000000';
const syntheticInitial = SyncAccount(
  id: syntheticOwner,
  authSecret: 'synthetic-only-auth-secret-0000',
  encryptionKey: 'synthetic-only-encryption-key-0000',
  deviceId: 'synthetic-device-original-0000',
);
const syntheticReplacement = SyncAccount(
  id: syntheticOwner,
  authSecret: 'synthetic-replacement-auth-0000',
  encryptionKey: 'synthetic-replacement-key-0000',
  deviceId: 'synthetic-device-replacement-0000',
);
const pairingFields = {
  CredentialKey.syncAccountId,
  CredentialKey.syncLocalOwnerId,
  CredentialKey.syncAccountAuthSecret,
  CredentialKey.syncEncryptionKey,
  CredentialKey.syncDeviceId,
  CredentialKey.syncPairingGeneration,
  CredentialKey.syncConfigRevision,
  CredentialKey.syncJobsRevision,
};
const sourceFields = {
  CredentialKey.firefliesApiKey,
  CredentialKey.geminiApiKey,
  CredentialKey.notionToken,
  CredentialKey.moodleToken,
  CredentialKey.portalUsername,
  CredentialKey.portalPassword,
};

class DisconnectStore extends SecureCredentialStore {
  final values = <CredentialKey, String>{};
  final writes = <CredentialKey>[];
  final deletes = <CredentialKey>[];
  CredentialKey? ignoreDelete;
  CredentialKey? ignoreWrite;
  CredentialKey? pauseDelete;
  final deleteEntered = Completer<void>();
  final resumeDelete = Completer<void>();

  @override
  Future<String?> read(CredentialKey key) async => values[key];
  @override
  Future<void> write(CredentialKey key, String value) async {
    writes.add(key);
    if (key != ignoreWrite) values[key] = value;
  }

  @override
  Future<void> delete(CredentialKey key) async {
    deletes.add(key);
    if (key == pauseDelete) {
      deleteEntered.complete();
      await resumeDelete.future;
    }
    if (key != ignoreDelete) values.remove(key);
  }

  // Model an intervening local pairing commit without any real account or HTTP.
  void placePairing(SyncAccount account, String generation) {
    values.addAll({
      CredentialKey.syncLocalOwnerId: account.id,
      CredentialKey.syncAccountId: account.id,
      CredentialKey.syncAccountAuthSecret: account.authSecret,
      CredentialKey.syncEncryptionKey: account.encryptionKey,
      CredentialKey.syncDeviceId: account.deviceId,
      CredentialKey.syncPairingGeneration: generation,
      CredentialKey.syncConfigRevision: '1',
      CredentialKey.syncJobsRevision: '2',
    });
  }

  void clearOperations() {
    writes.clear();
    deletes.clear();
  }
}

class LocalDisconnectFixture {
  final store = DisconnectStore();
  final requests = <String>[];
  late final ClassSyncDatabase db;
  late final ProviderContainer container;
  late final Map<CredentialKey, String> sourceBefore;
  static const localRecordId = 'synthetic-manual-evaluation';

  Future<void> initialize() async {
    db = ClassSyncDatabase(NativeDatabase.memory());
    await db.initialize();
    final event = EvaluationEvent(
      externalId: localRecordId,
      title: 'Synthetic local exam',
      type: 'Exam',
      start: DateTime.utc(2027, 1, 2),
      provenance: const [],
    );
    await db.upsertAcademicRecord(
      AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.manual,
          AcademicRecordKind.evaluation,
          localRecordId,
        ),
        source: AcademicSource.manual,
        kind: AcademicRecordKind.evaluation,
        externalId: localRecordId,
        title: event.title,
        startsAt: event.start,
        payload: event.toJson(),
        syncedAt: DateTime.utc(2026, 12, 24),
      ),
    );
    store.placePairing(syntheticInitial, 'synthetic-generation-original');
    sourceBefore = {
      for (final key in sourceFields) key: 'synthetic-source-${key.name}',
    };
    store.values.addAll(sourceBefore);
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options.path);
            handler.reject(
              DioException(
                requestOptions: options,
                error: 'Unexpected synthetic HTTP',
              ),
            );
          },
        ),
      );
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        databaseProvider.overrideWithValue(db),
        credentialStoreProvider.overrideWithValue(store),
        accountSyncClientProvider.overrideWithValue(
          AccountSyncClient(dio: dio),
        ),
      ],
    );
  }

  Future<void> pump(
    WidgetTester t, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ClassSyncTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: DeviceSyncSettings(
                settings: AppSettings.defaults.copyWith(
                  displayName: 'Synthetic profile',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(
      container.read(syncAccountProvider).valueOrNull?.deviceId,
      syntheticInitial.deviceId,
    );
    // Existing readAccount clears obsolete relay bootstrap fields. The user
    // action itself must not write/delete any fields on cancel.
    store.clearOperations();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label).first;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> preserved() async {
    for (final entry in sourceBefore.entries) {
      expect(store.values[entry.key], entry.value);
    }
    expect(store.deletes.where(sourceFields.contains), isEmpty);
    expect(store.writes.where(sourceFields.contains), isEmpty);
    expect(requests, isEmpty);
    final record = await db.readAcademicRecord(
      AcademicRecord.keyFor(
        AcademicSource.manual,
        AcademicRecordKind.evaluation,
        localRecordId,
      ),
    );
    expect(record?.title, 'Synthetic local exam');
  }

  Future<void> dispose(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await t.pumpAndSettle();
    await db.close();
  }
}
