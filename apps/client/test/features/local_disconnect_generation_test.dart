import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'generation change alone invalidates the displayed confirmation',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t);
        await f.tap(t, 'Disconnect this device');
        expect(find.byType(AlertDialog), findsOneWidget);
        f.store.values[CredentialKey.syncPairingGeneration] =
            'synthetic-generation-new';
        final before = {
          for (final key in pairingFields) key: f.store.values[key],
        };
        f.store.clearOperations();
        await f.tap(t, 'Disconnect');
        for (final entry in before.entries) {
          expect(f.store.values[entry.key], entry.value);
        }
        expect(f.store.deletes.where(pairingFields.contains), isEmpty);
        expect(f.store.writes.where(pairingFields.contains), isEmpty);
        await f.preserved();
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
