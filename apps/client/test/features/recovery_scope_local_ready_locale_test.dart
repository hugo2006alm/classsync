import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';
import '../support/recovery_scope_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);

  testWidgets(
    'EN and PT-PT local setup explains missing restore before finishing',
    (t) async {
      // One test clock for both explicit local admission operations.
      for (final (locale, isPt) in [
        (const Locale('en'), false),
        (const Locale('pt', 'PT'), true),
      ]) {
        String copy(String en, String pt) => isPt ? pt : en;
        final f = AcademicOnlyFixture();
        await f.initialize();
        try {
          await mountOnboarding(t, f, locale: locale);
          await tapOnboarding(
            t,
            find.text(copy('Academic workspace only', 'Apenas área académica')),
          );
          await tapOnboarding(
            t,
            find.text(copy('Save or skip', 'Guardar ou ignorar')),
          );
          await showRecoveryScope(
            t,
            find.textContaining(
              copy(
                'an account recovery code cannot recover these records',
                'um código de recuperação de conta não recupera estes registos',
              ),
            ),
          );
          expect(
            find.text(copy('Finish setup', 'Concluir configuração')),
            findsOneWidget,
          );
          expect((await f.database.readSettings()).setupComplete, isFalse);
          expectNoOnboardingEffects(f);
        } finally {
          await f.dispose(t);
        }
      }
    },
  );
}
