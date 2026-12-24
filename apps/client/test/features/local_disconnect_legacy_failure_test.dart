import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets('failed legacy owner pin leaves pairing and access intact', (
    t,
  ) async {
    final f = LocalDisconnectFixture();
    await f.initialize();
    try {
      f.store.values.remove(CredentialKey.syncLocalOwnerId);
      f.store.ignoreWrite = CredentialKey.syncLocalOwnerId;
      await f.pump(t);
      final before = {
        for (final key in pairingFields) key: f.store.values[key],
      };
      await f.tap(t, 'Disconnect this device');
      await f.tap(t, 'Disconnect');
      for (final entry in before.entries) {
        expect(f.store.values[entry.key], entry.value);
      }
      expect(f.store.deletes.where(pairingFields.contains), isEmpty);
      expect(f.store.writes, [CredentialKey.syncLocalOwnerId]);
      expect(
        (await f.container.read(syncAccountProvider.future))?.deviceId,
        syntheticInitial.deviceId,
      );
      expect(find.text('Disconnect this device'), findsOneWidget);
      await f.preserved();
    } finally {
      await f.dispose(t);
    }
  });
}
