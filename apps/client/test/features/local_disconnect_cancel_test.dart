import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'disconnect requires deliberate confirmation; cancel leaves every local key intact',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t);
        final before = Map.of(f.store.values);
        await f.tap(t, 'Disconnect this device');
        expect(
          f.store.values[CredentialKey.syncAccountId],
          syntheticOwner,
          reason: 'A first tap must not remove access',
        );
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.textContaining('recovery code'), findsWidgets);
        expect(find.textContaining('not account deletion'), findsOneWidget);
        expect(
          find.textContaining('other devices are unchanged'),
          findsOneWidget,
        );
        await f.tap(t, 'Cancel');
        expect(find.byType(AlertDialog), findsNothing);
        expect(f.store.values, before);
        expect(f.store.writes, isEmpty);
        expect(f.store.deletes, isEmpty);
        await f.preserved();
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
