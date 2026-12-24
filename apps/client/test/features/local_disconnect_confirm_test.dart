import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'explicit local disconnect preserves owner, local data and source credentials',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t);
        await f.tap(t, 'Disconnect this device');
        expect(find.byType(AlertDialog), findsOneWidget);
        await f.tap(t, 'Disconnect');
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('No ClassSync account'), findsOneWidget);
        expect(await f.container.read(syncAccountProvider.future), isNull);
        for (final key in [
          CredentialKey.syncAccountId,
          CredentialKey.syncAccountAuthSecret,
          CredentialKey.syncEncryptionKey,
          CredentialKey.syncDeviceId,
          CredentialKey.syncConfigRevision,
          CredentialKey.syncJobsRevision,
        ]) {
          expect(f.store.values[key], isNull);
        }
        expect(f.store.values[CredentialKey.syncLocalOwnerId], syntheticOwner);
        expect(
          f.store.values[CredentialKey.syncPairingGeneration],
          isNot('synthetic-generation-original'),
        );
        expect(
          find.textContaining('cloud account and other devices are unchanged'),
          findsOneWidget,
        );
        await f.preserved();
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
