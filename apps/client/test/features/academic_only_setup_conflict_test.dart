import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

void main() {
  testWidgets(
    'fresh local choice refuses partial existing or newly conflicting state',
    (tester) async {
      final fixture = AcademicOnlyFixture();
      await fixture.initialize();
      try {
        await fixture.pump(tester);
        for (final key in [
          CredentialKey.syncLocalOwnerId,
          CredentialKey.firefliesApiKey,
          CredentialKey.geminiApiKey,
          CredentialKey.notionToken,
        ]) {
          fixture.credentials.values[key] = 'synthetic-existing';
          await tester.ensureVisible(find.text('Academic workspace only'));
          await tester.tap(find.text('Academic workspace only'));
          await tester.pumpAndSettle();
          expect(
            find.text(
              'This workspace already has lecture or account setup. Continue the existing setup or use recovery instead.',
            ),
            findsOneWidget,
            reason: key.name,
          );
          expect(find.text('Connect your academic sources.'), findsNothing);
          expect(
            (await fixture.database.readSettings()).setupComplete,
            isFalse,
          );
          expect(fixture.credentials.values[key], 'synthetic-existing');
          fixture.credentials.values.remove(key);
        }
        // A late competing account must not be overwritten even after selection.
        await tester.ensureVisible(find.text('Academic workspace only'));
        await tester.tap(find.text('Academic workspace only'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save or skip'));
        await tester.pumpAndSettle();
        fixture.credentials.values[CredentialKey.syncAccountId] =
            'synthetic-late-owner';
        await tester.tap(find.text('Finish setup'));
        await tester.pumpAndSettle();
        expect((await fixture.database.readSettings()).setupComplete, isFalse);
        expect(
          fixture.credentials.values[CredentialKey.syncAccountId],
          'synthetic-late-owner',
        );
        expect(
          find.text(
            'This workspace already has lecture or account setup. Continue the existing setup or use recovery instead.',
          ),
          findsOneWidget,
        );
        expect(fixture.requests, isEmpty);
        expect(fixture.credentials.writes, isEmpty);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
}
