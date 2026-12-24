import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'partial local disconnect refreshes stale account and allows explicit remaining-key cleanup',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t, size: const Size(320, 568), scale: 2);
        f.store.ignoreDelete = CredentialKey.syncDeviceId;
        await f.tap(t, 'Disconnect this device');
        if (find.byType(AlertDialog).evaluate().isNotEmpty) {
          await f.tap(t, 'Disconnect');
        }
        expect(f.store.values[CredentialKey.syncAccountId], isNull);
        expect(
          f.store.values[CredentialKey.syncDeviceId],
          syntheticInitial.deviceId,
        );
        expect(
          find.text('No ClassSync account'),
          findsOneWidget,
          reason: 'Provider must re-read after partial failure',
        );
        expect(await f.container.read(syncAccountProvider.future), isNull);
        expect(find.text('Retry local disconnect'), findsOneWidget);
        f.store.ignoreDelete = null;
        await f.tap(t, 'Retry local disconnect');
        expect(find.byType(AlertDialog), findsOneWidget);
        await f.tap(t, 'Disconnect');
        expect(f.store.values[CredentialKey.syncDeviceId], isNull);
        expect(f.store.values[CredentialKey.syncLocalOwnerId], syntheticOwner);
        expect(find.text('Retry local disconnect'), findsNothing);
        await f.preserved();
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
