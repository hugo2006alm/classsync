import 'package:classsync/core/providers.dart';
import 'package:classsync/features/settings/device_sync_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';
import '../support/recovery_scope_fixture.dart';
import '../support/local_disconnect_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);
  // One FakeAsync zone for both locales: the real account guard's static
  // Future tail spans operations within an app isolate, but cannot be reused
  // across independently simulated widget-test clocks. No product reset.
  testWidgets('EN and PT-PT paired scope and disconnect cancellation', (
    t,
  ) async {
    for (final (locale, isPt) in [
      (const Locale('en'), false),
      (const Locale('pt', 'PT'), true),
    ]) {
      String copy(String en, String pt) => isPt ? pt : en;

      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await mountRecoveryScope(
          t,
          f.container,
          locale,
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: DeviceSyncSettings(settings: fullAcademicSettings),
          ),
        );
        expect(
          f.container.read(syncAccountProvider).valueOrNull?.deviceId,
          syntheticInitial.deviceId,
        );
        f.store.clearOperations();
        final before = Map.of(f.store.values);
        await showRecoveryScope(
          t,
          find.textContaining(
            copy(
              'up to 500 job metadata entries and 500 lecture-derived tasks',
              'até 500 registos de metadados de aulas e 500 tarefas geradas a partir de aulas',
            ),
          ),
        );
        await showRecoveryScope(
          t,
          find.textContaining(
            copy(
              'Manual evaluations and grades, standalone tasks',
              'As avaliações e notas manuais, as tarefas locais',
            ),
          ),
        );
        await showRecoveryScope(
          t,
          find.textContaining(
            copy(
              'cannot revoke a lost device',
              'Não permite revogar o acesso de um dispositivo perdido',
            ),
          ),
        );
        await tapRecoveryScope(
          t,
          find.text(
            copy('Disconnect this device', 'Desligar este dispositivo'),
          ),
        );
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        expect(
          find.descendant(
            of: dialog,
            matching: find.textContaining(
              copy(
                'not account deletion or remote revocation',
                'não é uma eliminação da conta nem uma revogação remota',
              ),
            ),
          ),
          findsOneWidget,
        );
        await tapRecoveryScope(
          t,
          find.descendant(
            of: dialog,
            matching: find.text(copy('Cancel', 'Cancelar')),
          ),
        );
        expect(find.byType(AlertDialog), findsNothing);
        expect(f.store.values, before);
        await f.preserved();
        expect(f.store.writes, isEmpty);
        expect(f.store.deletes, isEmpty);
      } finally {
        await f.dispose(t);
      }
    }
  });
}
