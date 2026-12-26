import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/features/settings/device_sync_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';
import '../support/recovery_scope_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);

  testWidgets(
    'joining settings can cancel typed code and reopen and submit blank without effects',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.database.saveSettings(
          fullAcademicSettings.copyWith(automaticSync: false),
        );
        await mountRecoveryScope(
          t,
          f.container,
          const Locale('en'),
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: DeviceSyncSettings(settings: fullAcademicSettings),
          ),
        );
        await tapRecoveryScope(t, find.text('Join with a code'));
        final dialog = find.byType(AlertDialog);
        final field = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        expect(t.widget<TextField>(field).obscureText, isTrue);
        await t.ensureVisible(field);
        await t.enterText(field, 'disposable-fixture-code');
        await tapRecoveryScope(
          t,
          find.descendant(of: dialog, matching: find.text('Cancel')),
        );
        expect(dialog, findsNothing);
        expectNoOnboardingEffects(f);
        await tapRecoveryScope(t, find.text('Join with a code'));
        expect(t.widget<TextField>(field).controller!.text, isEmpty);
        await tapRecoveryScope(
          t,
          find.descendant(of: dialog, matching: find.text('Join')),
        );
        expect(dialog, findsNothing);
        expectNoOnboardingEffects(f);
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );

  testWidgets(
    'explicit nonblank Join still forwards the original code exactly once',
    (t) async {
      final db = ClassSyncDatabase(NativeDatabase.memory());
      await db.initialize();
      await db.saveSettings(
        fullAcademicSettings.copyWith(automaticSync: false),
      );
      final store = AcademicOnlyCredentialFixture();
      final client = _RefusingJoinClient();
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          databaseProvider.overrideWithValue(db),
          credentialStoreProvider.overrideWithValue(store),
          accountSyncClientProvider.overrideWithValue(client),
        ],
      );
      try {
        await mountRecoveryScope(
          t,
          container,
          const Locale('en'),
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: DeviceSyncSettings(settings: fullAcademicSettings),
          ),
        );
        await tapRecoveryScope(t, find.text('Join with a code'));
        final dialog = find.byType(AlertDialog);
        final field = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        await t.ensureVisible(field);
        const code = '  disposable-confirmed-code  ';
        await t.enterText(field, code);
        expect(client.codes, isEmpty);
        await tapRecoveryScope(
          t,
          find.descendant(of: dialog, matching: find.text('Join')),
        );
        expect(dialog, findsNothing);
        expect(client.codes, [code]);
        expect(store.writes, isEmpty);
        expect(store.values, isEmpty);
        expect(find.textContaining('Synthetic refusal'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await t.pumpAndSettle();
        await db.close();
      }
    },
  );
}

/// No actual HTTP or credential mutation. Stop before any account state or
/// subsequent sync; verify the existing explicit Join callback unchanged.
final class _RefusingJoinClient extends AccountSyncClient {
  final codes = <String>[];

  @override
  Future<SyncAccount?> readAccount(SecureCredentialStore store) async => null;

  @override
  Future<SyncAccount> joinAccount({
    required String baseUrl,
    required String recoveryCode,
    required SecureCredentialStore store,
  }) async {
    codes.add(recoveryCode);
    throw const FormatException('Synthetic refusal');
  }
}
