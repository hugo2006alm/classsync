import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);
  testWidgets(
    'PT-PT blocked owner admission at 200% keeps recovery available and credentials unchanged',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        f.credentials.values[CredentialKey.syncAccountId] =
            'synthetic-existing-owner';
        final before = Map.of(f.credentials.values);
        await mountOnboarding(t, f);
        await tapOnboarding(t, find.text('Apenas área académica'));
        expect(
          find.text(
            'Esta área já tem configuração de aulas ou conta. Continua a configuração existente ou usa a recuperação.',
          ),
          findsOneWidget,
        );
        expect(find.text('Liga as tuas fontes académicas.'), findsNothing);
        expect((await f.database.readSettings()).setupComplete, isFalse);
        expect(f.credentials.values, before);
        expectNoOnboardingEffects(f);
        await tapOnboarding(t, find.text('Usar código de recuperação'));
        expect(find.text('Recupera a tua área de estudo.'), findsOneWidget);
        expectNoOnboardingEffects(f);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
