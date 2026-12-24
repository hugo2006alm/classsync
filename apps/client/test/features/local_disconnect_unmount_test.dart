import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'confirmed disconnect refreshes account even after Settings unmounts',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t);
        f.store.pauseDelete = CredentialKey.syncAccountId;
        await f.tap(t, 'Disconnect this device');
        await f.tap(t, 'Disconnect');
        expect(f.store.deleteEntered.isCompleted, isTrue);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        f.store.resumeDelete.complete();
        await t.pumpAndSettle();
        expect(await f.container.read(syncAccountProvider.future), isNull);
        expect(f.store.values[CredentialKey.syncAccountId], isNull);
        await f.preserved();
        expect(t.takeException(), isNull);
      } finally {
        if (!f.store.resumeDelete.isCompleted) f.store.resumeDelete.complete();
        await f.dispose(t);
      }
    },
  );
}
