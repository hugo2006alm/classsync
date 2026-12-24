import 'dart:async';

import 'package:classsync/app/classsync_app.dart';
import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/app/shell/adaptive_app_shell.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:drift/native.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:classsync/features/sync/lecture_connectivity.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/lecture_design_preview.dart';

class _LocalOnly extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

void _locale(WidgetTester t, Locale locale) {
  t.binding.platformDispatcher.localesTestValue = [locale];
}

Future<ProviderContainer> _show(
  WidgetTester t,
  Locale locale,
  Size size,
) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  addTearDown(t.binding.platformDispatcher.clearLocalesTestValue);
  _locale(t, locale);
  final db = ClassSyncDatabase(NativeDatabase.memory());
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      databaseProvider.overrideWithValue(db),
      credentialStoreProvider.overrideWithValue(_LocalOnly()),
      lectureOfflineProvider.overrideWith((ref) => Stream.value(true)),
      syncAccountProvider.overrideWith((ref) async => null),
      syncJobsProvider.overrideWith((ref) => Stream.value(sampleJobs)),
      firefliesConnectionsProvider.overrideWith((ref) async => []),
      notionLibraryProvider.overrideWith(
        (ref) async => throw StateError('Offline fixture'),
      ),
    ],
  );
  await db.initialize();
  await db.saveSettings(
    AppSettings.defaults.copyWith(
      setupComplete: true,
      automaticSync: false,
      notionSubjectsDataSourceId: 'fixture-subjects',
      notionSummariesDataSourceId: 'fixture-summaries',
    ),
  );
  await db.replaceSubjects([sampleSubject]);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const ClassSyncApp(),
    ),
  );
  await t.pumpAndSettle();
  return container;
}

void main() {
  testWidgets(
    'actual PT-PT locale, localized phone routes and unchanged source identity',
    (t) async {
      final c = await _show(t, const Locale('pt', 'PT'), const Size(390, 844));
      try {
        final shell = t.element(find.byType(AdaptiveAppShell));
        expect(Localizations.localeOf(shell), const Locale('pt', 'PT'));
        expect(
          MaterialLocalizations.of(shell),
          isA<MaterialLocalizationPtPt>(),
        );
        expect(find.text('Início'), findsWidgets);
        expect(find.text('Cadeiras'), findsWidgets);
        expect(find.text('Biblioteca'), findsWidgets);
        expect(find.text('Académico'), findsWidgets);
        expect(find.text('Mais'), findsWidgets);
        await t.tap(find.text('Cadeiras').first);
        await t.pumpAndSettle();
        expect(
          c.read(routerProvider).routeInformationProvider.value.uri.path,
          '/classes',
        );
        expect(
          find.text(sampleSubject.name),
          findsWidgets,
          reason: 'Official names are not translated',
        );
        await t.tap(find.byKey(const ValueKey('navigation-more')));
        await t.pumpAndSettle();
        expect(find.text('Ferramentas'), findsOneWidget);
        final settings = find.widgetWithText(ListTile, 'Definições');
        await t.ensureVisible(settings);
        await t.pumpAndSettle();
        await t.tap(settings);
        await t.pumpAndSettle();
        expect(
          c.read(routerProvider).routeInformationProvider.value.uri.path,
          '/settings',
        );
        expect(find.text('Definições'), findsWidgets);
        // Live locale change must not reset route, settings or sources.
        _locale(t, const Locale('fr', 'FR'));
        await t.pumpAndSettle();
        expect(
          Localizations.localeOf(
            t.element(find.byType(AdaptiveAppShell)),
          ).languageCode,
          'en',
        );
        expect(
          c.read(routerProvider).routeInformationProvider.value.uri.path,
          '/settings',
        );
        expect(find.text('Settings'), findsWidgets);
        expect(
          (await c.read(databaseProvider).readSettings()).setupComplete,
          isTrue,
        );
        expect(t.takeException(), isNull);
      } finally {
        final db = c.read(databaseProvider);
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
        await t.pumpAndSettle();
        await db.close();
      }
    },
  );

  testWidgets(
    'unsupported system locale falls back to original English routes',
    (t) async {
      final c = await _show(t, const Locale('ja', 'JP'), const Size(1280, 820));
      try {
        expect(
          Localizations.localeOf(
            t.element(find.byType(AdaptiveAppShell)),
          ).languageCode,
          'en',
        );
        expect(find.text('Overview'), findsWidgets);
        expect(find.text('Classes'), findsWidgets);
        expect(find.text('Library'), findsWidgets);
        expect(find.text('Academic'), findsWidgets);
        expect(find.text('Sync'), findsWidgets);
        expect(find.text('Settings'), findsWidgets);
        expect(find.text('Study desk'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        final db = c.read(databaseProvider);
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
        await t.pumpAndSettle();
        await db.close();
      }
    },
  );

  testWidgets(
    'Portuguese system locale uses the exact European Portuguese variant on desktop',
    (t) async {
      final c = await _show(t, const Locale('pt', 'BR'), const Size(1280, 820));
      try {
        final shell = t.element(find.byType(AdaptiveAppShell));
        expect(Localizations.localeOf(shell), const Locale('pt', 'PT'));
        expect(
          MaterialLocalizations.of(shell),
          isA<MaterialLocalizationPtPt>(),
        );
        expect(find.text('Definições'), findsWidgets);
        expect(find.text('Configurações'), findsNothing);
        await t.tap(find.text('Biblioteca').first);
        await t.pumpAndSettle();
        expect(
          c.read(routerProvider).routeInformationProvider.value.uri.path,
          '/library',
        );
        expect(find.text('Biblioteca'), findsWidgets);
        expect(t.takeException(), isNull);
      } finally {
        final db = c.read(databaseProvider);
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
        await t.pumpAndSettle();
        await db.close();
      }
    },
  );

  testWidgets('bootstrap local database error respects Portuguese locale', (
    t,
  ) async {
    _locale(t, const Locale('pt', 'PT'));
    addTearDown(t.binding.platformDispatcher.clearLocalesTestValue);
    final c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        settingsProvider.overrideWith(
          (ref) => Stream<AppSettings>.error(StateError('synthetic bootstrap')),
        ),
        lectureOfflineProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    try {
      await t.pumpWidget(
        UncontrolledProviderScope(container: c, child: const ClassSyncApp()),
      );
      await t.pumpAndSettle();
      expect(
        find.text('O ClassSync não conseguiu abrir a base de dados local.'),
        findsOneWidget,
      );
      expect(find.textContaining('synthetic bootstrap'), findsOneWidget);
      expect(t.takeException(), isNull);
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      c.dispose();
    }
  });

  testWidgets(
    'European Portuguese compact navigation at 200 percent retains all destinations',
    (t) async {
      t.binding.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(t.binding.platformDispatcher.clearTextScaleFactorTestValue);
      final c = await _show(t, const Locale('pt', 'PT'), const Size(320, 568));
      try {
        final shell = t.element(find.byType(AdaptiveAppShell));
        expect(MediaQuery.textScalerOf(shell).scale(14), closeTo(28, .01));
        expect(find.text('Mais'), findsWidgets);
        await t.tap(find.byKey(const ValueKey('navigation-more')));
        await t.pumpAndSettle();
        expect(find.text('Ferramentas'), findsOneWidget);
        final scroll = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        );
        final settings = find.widgetWithText(ListTile, 'Definições');
        await t.scrollUntilVisible(settings, 100, scrollable: scroll);
        await t.pumpAndSettle();
        await t.tap(settings);
        await t.pumpAndSettle();
        expect(
          c.read(routerProvider).routeInformationProvider.value.uri.path,
          '/settings',
        );
        await t.tap(find.text('Académico').first);
        await t.pumpAndSettle();
        expect(
          c.read(routerProvider).routeInformationProvider.value.uri.path,
          '/academic',
        );
        final more = find.byTooltip('Mais secções académicas');
        await t.ensureVisible(more);
        await t.pumpAndSettle();
        await t.tap(more);
        await t.pumpAndSettle();
        await t.tap(find.text('Notas e progresso').last);
        await t.pumpAndSettle();
        expect(find.text('Mais · Notas e progresso'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        final db = c.read(databaseProvider);
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
        await t.pumpAndSettle();
        await db.close();
      }
    },
  );

  testWidgets(
    'model retry prompt Portuguese actions retain exact model id and cancel without syncing',
    (t) async {
      final c = await _show(t, const Locale('pt', 'PT'), const Size(1280, 820));
      try {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
        expect(t.binding.lifecycleState, AppLifecycleState.resumed);
        final before =
            (await c.read(databaseProvider).readSettings()).classificationModel;
        c.read(modelRetryPromptProvider.notifier).state = ModelRetryPrompt(
          jobId: 'synthetic-job',
          operation: GeminiOperation.classification,
          currentModel: before,
          attemptCount: 2,
          message: 'Synthetic provider detail',
          retryScheduled: false,
        );
        await t.pumpAndSettle();
        expect(find.text('Experimentar outro modelo Gemini?'), findsOneWidget);
        expect(
          find.textContaining('A identificação da cadeira falhou 2 vezes.'),
          findsOneWidget,
        );
        expect(find.text('Synthetic provider detail'), findsOneWidget);
        expect(find.text('Trocar e tentar novamente'), findsOneWidget);
        await t.tap(find.text('Manter modelo atual'));
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(c.read(modelRetryPromptProvider), isNull);
        expect(
          (await c.read(databaseProvider).readSettings()).classificationModel,
          before,
        );
        expect(t.takeException(), isNull);
      } finally {
        final db = c.read(databaseProvider);
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
        await t.pumpAndSettle();
        await db.close();
      }
    },
  );

  testWidgets('loading screen has the localized starting semantic label', (
    t,
  ) async {
    _locale(t, const Locale('pt', 'PT'));
    addTearDown(t.binding.platformDispatcher.clearLocalesTestValue);
    final values = StreamController<AppSettings>();
    final c = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith((ref) => values.stream),
        lectureOfflineProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    try {
      await t.pumpWidget(
        UncontrolledProviderScope(container: c, child: const ClassSyncApp()),
      );
      await t.pump();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == 'O ClassSync está a iniciar',
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      unawaited(values.close());
      await t.pumpAndSettle();
    }
  });
}
