import 'package:classsync/core/academic/manual_academic_workspace_controller.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/sync/manual_academic_device_sync_service.dart';

const _accountKeys = [
  CredentialKey.syncAccountId,
  CredentialKey.syncLocalOwnerId,
  CredentialKey.syncAccountAuthSecret,
  CredentialKey.syncEncryptionKey,
  CredentialKey.syncDeviceId,
  CredentialKey.relayDeviceToken,
  CredentialKey.relayDeviceCredential,
];

void _seedStaleAccount(AcademicOnlyFixture f) {
  for (final key in _accountKeys) {
    f.credentials.values[key] = 'synthetic-stale';
  }
}

void main() {
  test('local preview controller does not consult retained pairing', () async {
    final f = AcademicOnlyFixture();
    await f.initialize(previewEnabled: true);
    try {
      await f.database.saveSettings(localAcademicSettings);
      _seedStaleAccount(f);
      final before = Map.of(f.credentials.values);
      final controller = f.container.read(
        manualAcademicWorkspaceControllerProvider,
      );
      final state = await controller.load();
      expect(state.status, ManualAcademicWorkspaceStatus.unpaired);
      final account = const SyncAccount(
        id: 'synthetic-stale',
        authSecret: 'synthetic-stale',
        encryptionKey: 'synthetic-stale',
        deviceId: 'synthetic-stale',
      );
      final repository = ManualAcademicSnapshotRepository(
        database: f.database,
        credentials: f.credentials,
      );
      final sync = ManualAcademicDeviceSyncService(
        repository: repository,
        client: f.container.read(accountSyncClientProvider),
      );
      await expectLater(
        sync.synchronize(baseUrl: 'https://isolated.example', account: account),
        throwsFormatException,
      );
      expect(await f.database.readAcademicCheckpoint(account.id), isNull);
      expect(f.credentials.reads, isEmpty);
      expect(f.credentials.writes, isEmpty);
      expect(f.credentials.values, before);
      expect(f.requests, isEmpty);
    } finally {
      f.container.dispose();
      await f.database.close();
    }
  });
}
