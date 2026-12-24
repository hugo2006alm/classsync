import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);
  testWidgets(
    'PT-PT large desktop setup rail and English fallback preserve selection',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await mountOnboarding(t, f, size: const Size(1280, 800));
        expect(find.text('Etapas da configuração'), findsOneWidget);
        expect(find.text('Progresso da configuração'), findsOneWidget);
        expect(find.text('Apenas área académica'), findsOneWidget);
        final ptPolicy = find.text(
          'O registo depende do relay escolhido. Pode ser aberto ou exigir um convite ou token de registo. Sem acesso ao registo, não é possível criar uma conta.',
        );
        expect(ptPolicy, findsOneWidget);
        await tapOnboarding(
          t,
          find.widgetWithText(FilledButton, 'Iniciar configuração'),
        );
        expect(find.text('Choose your relay.'), findsOneWidget);
        expect(ptPolicy, findsOneWidget);
        expect(
          find.text(
            'A política de registo é verificada antes de criar a conta.',
          ),
          findsOneWidget,
        );
        expect(
          find.text('Account registration is open · no code required'),
          findsNothing,
        );
        expect(
          find.textContaining('allows account creation directly'),
          findsNothing,
        );
        expectNoOnboardingEffects(f);
        expect((await f.database.readSettings()).setupComplete, isFalse);
        await tapOnboarding(t, find.text('Voltar'));
        expect(find.text('Apenas área académica'), findsOneWidget);
        final dispatcher = t.binding.platformDispatcher;
        dispatcher.localesTestValue = [const Locale('fr', 'FR')];
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Academic workspace only'), findsOneWidget);
        expect(find.text('Setup progress'), findsOneWidget);
        final enPolicy = find.text(
          'Registration depends on the selected relay. It may allow open registration or require an invite or setup token. If unavailable, account creation cannot continue.',
        );
        expect(enPolicy, findsOneWidget);
        await tapOnboarding(
          t,
          find.widgetWithText(FilledButton, 'Start setup'),
        );
        expect(find.text('Choose your relay.'), findsOneWidget);
        expect(enPolicy, findsOneWidget);
        expect(
          find.text('Registration policy is checked before account creation.'),
          findsOneWidget,
        );
        expect(
          find.text('Account registration is open · no code required'),
          findsNothing,
        );
        expect(
          find.textContaining('allows account creation directly'),
          findsNothing,
        );
        expectNoOnboardingEffects(f);
        expect((await f.database.readSettings()).setupComplete, isFalse);
        await tapOnboarding(t, find.text('Back'));
        await tapOnboarding(t, find.text('Academic workspace only'));
        expect(find.text('Connect your academic sources.'), findsOneWidget);
        expect((await f.database.readSettings()).setupComplete, isFalse);
        expectNoOnboardingEffects(f);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
