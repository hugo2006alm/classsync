import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'confirmed legacy disconnect binds displayed owner before deleting access',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        f.store.values.remove(CredentialKey.syncLocalOwnerId);
        await f.pump(t);
        await f.tap(t, 'Disconnect this device');
        // Confirmation is read-only even for a legacy profile.
        expect(f.store.values[CredentialKey.syncLocalOwnerId], isNull);
        expect(f.store.writes, isEmpty);
        await f.tap(t, 'Disconnect');
        expect(f.store.values[CredentialKey.syncAccountId], isNull);
        expect(f.store.values[CredentialKey.syncLocalOwnerId], syntheticOwner);
        final client = f.container.read(accountSyncClientProvider);
        const another = SyncAccount(
          id: 'synthetic-different-owner-000000000',
          authSecret: 'synthetic-different-auth-000000000',
          encryptionKey: 'synthetic-different-key-000000000',
          deviceId: 'synthetic-different-device-00000000',
        );
        await expectLater(
          client.joinAccount(
            baseUrl: 'https://relay.test',
            recoveryCode: another.recoveryCode,
            store: f.store,
          ),
          throwsFormatException,
        );
        expect(f.store.values[CredentialKey.syncLocalOwnerId], syntheticOwner);
        await f.preserved();
      } finally {
        await f.dispose(t);
      }
    },
  );
}
