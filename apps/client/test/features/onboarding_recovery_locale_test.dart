import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);
  testWidgets(
    'PT-PT recovery affordance at 200% is private and can return without joining',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await mountOnboarding(t, f);
        await tapOnboarding(t, find.text('Usar código de recuperação'));
        expect(find.text('Recupera a tua área de estudo.'), findsOneWidget);
        final field = find.widgetWithText(
          TextField,
          'Código de recuperação do primeiro dispositivo',
        );
        expect(field, findsOneWidget);
        expect(t.widget<TextField>(field).obscureText, isTrue);
        await tapOnboarding(t, find.text('Relay personalizado (opcional)'));
        expect(
          find.widgetWithText(TextField, 'Endereço do relay'),
          findsOneWidget,
        );
        await tapOnboarding(t, find.text('Voltar'));
        expect(find.text('Apenas área académica'), findsOneWidget);
        expect((await f.database.readSettings()).setupComplete, isFalse);
        expectNoOnboardingEffects(f);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
