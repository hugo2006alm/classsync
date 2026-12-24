import 'package:classsync/core/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'stale confirmation cannot disconnect new pairing on the same local owner',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t);
        await f.tap(t, 'Disconnect this device');
        expect(find.byType(AlertDialog), findsOneWidget);
        f.store.placePairing(syntheticReplacement, 'synthetic-generation-new');
        final expected = {
          for (final key in pairingFields) key: f.store.values[key],
        };
        f.store.clearOperations();
        await f.tap(t, 'Disconnect');
        for (final entry in expected.entries) {
          expect(f.store.values[entry.key], entry.value);
        }
        expect(f.store.writes.where(pairingFields.contains), isEmpty);
        expect(f.store.deletes.where(pairingFields.contains), isEmpty);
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
