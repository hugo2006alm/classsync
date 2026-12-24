import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/app/shell/adaptive_app_shell.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/features/academic/manual_academic_workspace_panel.dart';
import 'package:classsync/features/settings/academic_only_settings.dart';
import 'package:classsync/features/settings/device_sync_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (name, path) in [
      ('Manrope', 'assets/fonts/Manrope-Variable.ttf'),
      ('Fraunces', 'assets/fonts/Fraunces-Variable.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(name)..addFont(rootBundle.load(path))).load();
    }
  });

  testWidgets(
    'local Academic-only PT/EN routes, manual date at 200%, and privacy survive combined changes',
    (t) async {
      final dispatcher = t.binding.platformDispatcher;
      dispatcher.localesTestValue = [const Locale('pt', 'PT')];
      addTearDown(dispatcher.clearLocalesTestValue);
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      final f = AcademicOnlyFixture();
      await f.initialize(previewEnabled: true);
      try {
        await f.database.saveSettings(
          localAcademicSettings.copyWith(automaticSync: false),
        );
        const staleKeys = [
          CredentialKey.syncLocalOwnerId,
          CredentialKey.syncAccountId,
          CredentialKey.syncAccountAuthSecret,
          CredentialKey.syncEncryptionKey,
          CredentialKey.syncDeviceId,
          CredentialKey.syncPairingGeneration,
          CredentialKey.relayDeviceToken,
          CredentialKey.relayDeviceCredential,
          CredentialKey.geminiApiKey,
        ];
        for (final key in staleKeys) {
          f.credentials.values[key] = 'synthetic-stale-${key.name}';
        }
        final before = Map.of(f.credentials.values);
        await f.pump(t);
        final router = f.container.read(routerProvider);
        expect(router.routeInformationProvider.value.uri.path, '/academic');
        final shell = t.element(find.byType(AdaptiveAppShell));
        expect(Localizations.localeOf(shell), const Locale('pt', 'PT'));
        expect(
          MaterialLocalizations.of(shell),
          isA<MaterialLocalizationPtPt>(),
        );
        final nav = find.byType(NavigationBar);
        List<String> mobileLabels() => t
            .widget<NavigationBar>(nav)
            .destinations
            .cast<NavigationDestination>()
            .map((item) => item.label)
            .toList();
        expect(mobileLabels(), ['Académico', 'Definições']);
        expect(find.byKey(const ValueKey('navigation-more')), findsNothing);
        expect(find.byType(ManualAcademicWorkspacePanel), findsNothing);

        await _tap(t, find.widgetWithText(ChoiceChip, 'Avaliações'));
        await _tap(t, find.text('Avaliação manual').first);
        expect(find.byType(AlertDialog), findsOneWidget);
        final title = find.widgetWithText(TextField, 'Título');
        final subject = find.widgetWithText(TextField, 'Cadeira');
        expect(subject, findsOneWidget);
        await t.ensureVisible(title);
        await t.enterText(title, 'Exame sintético');
        await t.ensureVisible(subject);
        await t.enterText(subject, 'Programação de Sistemas');
        await _tap(t, find.widgetWithText(FilledButton, 'Adicionar'));
        expect(find.byType(AlertDialog), findsNothing);
        Future<AcademicRecord> localRecord() async =>
            (await f.database.readAcademicRecords()).singleWhere(
              (record) => record.kind == AcademicRecordKind.evaluation,
            );
        final record = await localRecord();
        final event = EvaluationEvent.fromJson(record.payload);
        expect(record.source, AcademicSource.manual);
        expect(event.title, 'Exame sintético');
        expect(event.subjectName, 'Programação de Sistemas');
        expect(event.subjectId, isNull);

        // Date tiles use the accessible expanded layout, not a squeezed chip.
        t.view.physicalSize = const Size(320, 568);
        dispatcher.textScaleFactorTestValue = 2;
        await t.pumpAndSettle();
        expect(
          MediaQuery.textScalerOf(
            t.element(find.byType(AdaptiveAppShell)),
          ).scale(14),
          closeTo(28, .01),
        );
        expect(
          find.textContaining(DateFormat.yMMMd('pt_PT').format(event.start)),
          findsWidgets,
        );
        expect(find.byTooltip('Reminder'), findsWidgets);
        expect(mobileLabels(), ['Académico', 'Definições']);
        expect(t.takeException(), isNull);
        await _tap(
          t,
          find.descendant(of: nav, matching: find.text('Definições')),
        );
        expect(router.routeInformationProvider.value.uri.path, '/settings');
        final localSettings = find.byType(AcademicOnlySettingsScreen);
        expect(localSettings, findsOneWidget);
        expect(
          find.descendant(of: localSettings, matching: find.text('Definições')),
          findsWidgets,
        );
        expect(find.byType(DeviceSyncSettings), findsNothing);
        expect(t.takeException(), isNull);

        // Locale change must not change the route or enable another module.
        dispatcher.localesTestValue = [const Locale('fr', 'FR')];
        await t.pumpAndSettle();
        expect(
          Localizations.localeOf(
            t.element(find.byType(AdaptiveAppShell)),
          ).languageCode,
          'en',
        );
        expect(router.routeInformationProvider.value.uri.path, '/settings');
        expect(mobileLabels(), ['Academic', 'Settings']);
        expect(
          find.descendant(of: localSettings, matching: find.text('Settings')),
          findsWidgets,
        );
        expect((await localRecord()).key, record.key);
        expect(t.takeException(), isNull);

        // Desktop maintains the same two identities and keyboard bindings.
        dispatcher.localesTestValue = [const Locale('pt', 'PT')];
        dispatcher.textScaleFactorTestValue = 1;
        t.view.physicalSize = const Size(1280, 820);
        await t.pumpAndSettle();
        final rail = find.byType(NavigationRail);
        final destinations = t.widget<NavigationRail>(rail).destinations;
        expect(
          destinations.map((destination) => (destination.label as Text).data),
          ['Académico', 'Definições'],
        );
        final shortcuts = t.widget<CallbackShortcuts>(
          find
              .descendant(
                of: find.byType(AdaptiveAppShell),
                matching: find.byType(CallbackShortcuts),
              )
              .first,
        );
        final keys = shortcuts.bindings.keys
            .whereType<SingleActivator>()
            .toList();
        expect(keys.map((key) => key.trigger), [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
        ]);
        expect(keys.every((key) => key.control), isTrue);
        await _tap(
          t,
          find.descendant(of: rail, matching: find.text('Académico')),
        );
        expect(router.routeInformationProvider.value.uri.path, '/academic');
        router.go('/sync'); // local mode must still reject hidden routes
        await t.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/academic');
        expect(find.byType(ManualAcademicWorkspacePanel), findsNothing);
        expect((await localRecord()).key, record.key);
        expect((await f.database.readSettings()).isLocalAcademicOnly, isTrue);
        expect(await f.container.read(syncAccountProvider.future), isNull);
        expect(f.credentials.reads.where(staleKeys.contains), isEmpty);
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
