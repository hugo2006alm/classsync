import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/features/academic/manual_academic_workspace_panel.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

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
  testWidgets(
    'local workspace hides account preview even under test override',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize(previewEnabled: true);
      await f.database.saveSettings(localAcademicSettings);
      try {
        _seedStaleAccount(f);
        final before = Map.of(f.credentials.values);
        await f.pump(t);
        expect(find.byType(ManualAcademicWorkspacePanel), findsNothing);
        await t.tap(find.text('Evaluations').first);
        await t.pumpAndSettle();
        expect(find.text('Manual evaluation'), findsOneWidget);
        expect(f.credentials.reads.where(_accountKeys.contains), isEmpty);
        expect(f.credentials.writes, isEmpty);
        expect(f.credentials.values, before);
        expect(f.requests, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
