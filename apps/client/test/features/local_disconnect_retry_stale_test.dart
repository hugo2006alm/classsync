import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'retry of remaining local keys cannot remove a newly paired account',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t);
        f.store.ignoreDelete = CredentialKey.syncDeviceId;
        await f.tap(t, 'Disconnect this device');
        if (find.byType(AlertDialog).evaluate().isNotEmpty) {
          await f.tap(t, 'Disconnect');
        }
        expect(find.text('Retry local disconnect'), findsOneWidget);
        f.store.ignoreDelete = null;
        await f.tap(t, 'Retry local disconnect');
        expect(find.byType(AlertDialog), findsOneWidget);
        f.store.placePairing(
          syntheticReplacement,
          'synthetic-generation-retry-replaced',
        );
        final expected = {
          for (final key in pairingFields) key: f.store.values[key],
        };
        f.store.clearOperations();
        await f.tap(t, 'Disconnect');
        for (final entry in expected.entries) {
          expect(f.store.values[entry.key], entry.value);
        }
        expect(f.store.deletes.where(pairingFields.contains), isEmpty);
        expect(f.store.writes.where(pairingFields.contains), isEmpty);
        expect(
          (await f.container.read(syncAccountProvider.future))?.deviceId,
          syntheticReplacement.deviceId,
        );
        await f.preserved();
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
