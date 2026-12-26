import 'package:classsync/features/settings/device_sync_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';
import '../support/recovery_scope_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);
  // One FakeAsync zone for both locales: the real account guard's static
  // Future tail spans operations within an app isolate, but cannot be reused
  // across independently simulated widget-test clocks. No product reset.
  testWidgets('EN and PT-PT settings join warning and cancel', (t) async {
    for (final (locale, isPt) in [
      (const Locale('en'), false),
      (const Locale('pt', 'PT'), true),
    ]) {
      String copy(String en, String pt) => isPt ? pt : en;

      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.database.saveSettings(
          fullAcademicSettings.copyWith(automaticSync: false),
        );
        await mountRecoveryScope(
          t,
          f.container,
          locale,
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: DeviceSyncSettings(settings: fullAcademicSettings),
          ),
        );
        await tapRecoveryScope(
          t,
          find.text(copy('Join with a code', 'Aderir com um código')),
        );
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        await showRecoveryScope(
          t,
          find.descendant(
            of: dialog,
            matching: find.textContaining(
              copy(
                'not a full backup',
                'não é uma cópia de segurança completa',
              ),
            ),
          ),
        );
        final field = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        expect(t.widget<TextField>(field).obscureText, isTrue);
        await tapRecoveryScope(
          t,
          find.descendant(
            of: dialog,
            matching: find.text(copy('Cancel', 'Cancelar')),
          ),
        );
        expect(find.byType(AlertDialog), findsNothing);
        expectNoOnboardingEffects(f);
      } finally {
        await f.dispose(t);
      }
    }
  });
}
