import 'dart:io';

import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/features/settings/academic_only_settings.dart';
import 'package:classsync/features/settings/device_sync_settings.dart';
import 'package:classsync/l10n/generated/app_localizations.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> _enter(WidgetTester t, String label, String value) async {
  final field = find.widgetWithText(TextField, label);
  expect(field, findsOneWidget);
  await t.ensureVisible(field);
  await t.pumpAndSettle();
  await t.enterText(field, value);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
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

  test('manual grade count uses singular and plural in PT-PT and EN', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'PT'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(pt.manualGradeNotOfficial(1), '1 valor manual · não oficial');
    expect(pt.manualGradeNotOfficial(2), '2 valores manuais · não oficiais');
    expect(en.manualGradeNotOfficial(1), '1 manual value · not official');
    expect(en.manualGradeNotOfficial(2), '2 manual values · not official');
  });

  testWidgets(
    'PT-PT local Settings and forms at 200% preserve canonical data, cancel and privacy',
    (t) async {
      final dispatcher = t.binding.platformDispatcher;
      dispatcher.localesTestValue = [const Locale('pt', 'PT')];
      addTearDown(dispatcher.clearLocalesTestValue);
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      final dir = Directory.systemTemp.createTempSync('classsync-locale-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/synthetic.sqlite');
      const stale = [
        CredentialKey.syncAccountId,
        CredentialKey.syncLocalOwnerId,
        CredentialKey.syncAccountAuthSecret,
        CredentialKey.syncEncryptionKey,
        CredentialKey.syncDeviceId,
        CredentialKey.syncPairingGeneration,
        CredentialKey.relayDeviceCredential,
        CredentialKey.relayDeviceToken,
        CredentialKey.geminiApiKey,
      ];
      final f = AcademicOnlyFixture();
      await f.initialize(executor: NativeDatabase(file), previewEnabled: true);
      try {
        await f.database.saveSettings(
          localAcademicSettings.copyWith(automaticSync: false),
        );
        for (final key in stale) {
          f.credentials.values[key] = 'synthetic-stale-${key.name}';
        }
        final secretsBefore = Map.of(f.credentials.values);
        await f.pump(t);
        t.view.physicalSize = const Size(320, 568);
        dispatcher.textScaleFactorTestValue = 2;
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final router = f.container.read(routerProvider);
        expect(router.routeInformationProvider.value.uri.path, '/academic');

        // Cancel a local task with the keyboard visible, then save an actual
        // new local task without converting its subject or source identity.
        await _tap(t, find.widgetWithText(ChoiceChip, 'Tarefas'));
        await _tap(t, find.text('Adicionar tarefa local'));
        t.view.viewInsets = const FakeViewPadding(bottom: 240);
        await t.pumpAndSettle();
        await _enter(t, 'Tarefa', 'Não guardar');
        await _tap(t, find.widgetWithText(TextButton, 'Cancelar'));
        expect(await f.database.readAcademicRecords(), isEmpty);
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        await _tap(t, find.text('Adicionar tarefa local'));
        t.view.viewInsets = const FakeViewPadding(bottom: 240);
        await t.pumpAndSettle();
        await _enter(t, 'Tarefa', 'Estudar programação');
        await _enter(t, 'Cadeira (opcional)', 'Programação de Sistemas');
        await _enter(t, 'Detalhes (opcional)', 'Rever tópicos');
        await _tap(t, find.widgetWithText(FilledButton, 'Adicionar'));
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(t.takeException(), isNull);
        final taskRecord = (await f.database.readAcademicRecords()).single;
        final task = LectureTask.fromJson(taskRecord.payload);
        expect(taskRecord.source, AcademicSource.manual);
        expect(task.title, 'Estudar programação');
        expect(task.subjectName, 'Programação de Sistemas');
        expect(task.id, startsWith('local-task-'));
        expect(task.sourceLectureId, isEmpty);

        // Choose a translated assessment type, persist its canonical value.
        await _tap(t, find.widgetWithText(ChoiceChip, 'Avaliações'));
        await _tap(t, find.text('Avaliação manual'));
        t.view.viewInsets = const FakeViewPadding(bottom: 240);
        await t.pumpAndSettle();
        await _enter(t, 'Título', 'Exame sintético');
        await _enter(t, 'Cadeira', 'Programação de Sistemas');
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        await _tap(t, find.byType(DropdownButtonFormField<String>));
        await _tap(t, find.text('Exame').last);
        await _tap(t, find.widgetWithText(FilledButton, 'Adicionar'));
        expect(find.byType(AlertDialog), findsNothing);
        final evalRecord = (await f.database.readAcademicRecords()).singleWhere(
          (r) => r.kind == AcademicRecordKind.evaluation,
        );
        final event = EvaluationEvent.fromJson(evalRecord.payload);
        expect(event.type, 'Exam');
        expect(event.title, 'Exame sintético');
        expect(event.subjectName, 'Programação de Sistemas');
        expect(event.subjectId, isNull);
        expect(evalRecord.source, AcademicSource.manual);

        await _tap(t, find.byTooltip('Mais secções académicas'));
        await _tap(t, find.text('Notas e progresso').last);
        await _tap(t, find.text('Adicionar ponderação'));
        t.view.viewInsets = const FakeViewPadding(bottom: 240);
        await t.pumpAndSettle();
        await _enter(t, 'Cadeira', 'Cancelar cadeira');
        await _enter(t, 'Avaliação', 'Cancelar avaliação');
        await _tap(t, find.widgetWithText(TextButton, 'Cancelar'));
        expect(find.byType(AlertDialog), findsNothing);
        expect((await f.database.readAcademicRecords()).length, 2);
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        await _tap(t, find.text('Adicionar ponderação'));
        t.view.viewInsets = const FakeViewPadding(bottom: 240);
        await t.pumpAndSettle();
        await _enter(t, 'Cadeira', 'Programação de Sistemas');
        await _enter(t, 'Avaliação', 'Teste sintético');
        await _enter(t, 'Nota (opcional, 0–20)', 'abc');
        await _enter(t, 'Ponderação (%)', '0,5');
        await _enter(t, 'Nota mínima (opcional)', '9,5');
        await _tap(t, find.widgetWithText(FilledButton, 'Guardar'));
        expect(find.byType(AlertDialog), findsOneWidget);
        expect((await f.database.readAcademicRecords()).length, 2);
        final error = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Nota: 0–20 ou em branco.'),
        );
        expect(error, findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(
          find.ancestor(
            of: error,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.liveRegion == true,
            ),
          ),
          findsWidgets,
        );
        final errorScroll = find
            .ancestor(of: error, matching: find.byType(SingleChildScrollView))
            .first;
        final errorRect = t.getRect(error);
        final scrollRect = t.getRect(errorScroll);
        expect(errorRect.top, greaterThanOrEqualTo(scrollRect.top - 1));
        expect(errorRect.bottom, lessThanOrEqualTo(scrollRect.bottom + 1));
        expect(errorRect.bottom, lessThanOrEqualTo(568 - 240));
        expect(t.view.viewInsets.bottom, 240);
        await _enter(t, 'Nota (opcional, 0–20)', '16,25');
        await _tap(t, find.widgetWithText(FilledButton, 'Guardar'));
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        final gradeRecord = (await f.database.readAcademicRecords())
            .singleWhere((r) => r.kind == AcademicRecordKind.grade);
        final grade = GradeComponent.fromJson(gradeRecord.payload);
        expect(grade.subjectName, 'Programação de Sistemas');
        expect(grade.name, 'Teste sintético');
        expect(grade.value, 16.25);
        expect(grade.weight, .005);
        expect(grade.minimum, 9.5);
        expect(grade.source, GradeValueSource.manual);
        expect(gradeRecord.source, AcademicSource.manual);
        expect(find.text('1 valor manual · não oficial'), findsOneWidget);

        await _tap(
          t,
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('Definições'),
          ),
        );
        expect(router.routeInformationProvider.value.uri.path, '/settings');
        final settings = find.byType(AcademicOnlySettingsScreen);
        expect(settings, findsOneWidget);
        expect(find.byType(DeviceSyncSettings), findsNothing);
        expect(find.text('Área académica local'), findsOneWidget);
        expect(find.text('Portal do ISEP e Moodle'), findsOneWidget);
        expect(find.text('Lembretes académicos'), findsOneWidget);
        expect(find.text('Procurar atualizações'), findsOneWidget);

        // Locale fallback changes only labels, not route, data or capabilities.
        dispatcher.localesTestValue = [const Locale('fr', 'FR')];
        await t.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/settings');
        expect(find.text('Local academic workspace'), findsOneWidget);
        expect(find.text('ISEP Portal and Moodle'), findsOneWidget);
        expect(find.text('Academic reminders'), findsOneWidget);
        expect(find.text('Check for updates'), findsOneWidget);
        expect(find.byType(DeviceSyncSettings), findsNothing);
        expect((await f.database.readAcademicRecords()).length, 3);
        expect(await f.container.read(syncAccountProvider.future), isNull);
        expect(f.credentials.reads.where(stale.contains), isEmpty);
        expect(f.credentials.writes, isEmpty);
        expect(f.credentials.values, secretsBefore);
        expect(f.requests, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        t.view.resetViewInsets();
        await f.dispose(t);
      }

      // Reopen the real SQLite file to verify language never persisted labels
      // in place of type identity, or changed the local-only task contract.
      final reopened = AcademicOnlyFixture();
      await reopened.initialize(executor: NativeDatabase(file));
      try {
        final records = await reopened.database.readAcademicRecords();
        expect(records, hasLength(3));
        final event = EvaluationEvent.fromJson(
          records
              .singleWhere((r) => r.kind == AcademicRecordKind.evaluation)
              .payload,
        );
        expect(event.type, 'Exam');
        expect(event.subjectName, 'Programação de Sistemas');
        final task = LectureTask.fromJson(
          records
              .singleWhere((r) => r.kind == AcademicRecordKind.lectureTask)
              .payload,
        );
        expect(task.sourceLectureId, isEmpty);
        expect(task.title, 'Estudar programação');
        final grade = GradeComponent.fromJson(
          records
              .singleWhere((r) => r.kind == AcademicRecordKind.grade)
              .payload,
        );
        expect(grade.value, 16.25);
        expect(grade.weight, .005);
        expect(grade.minimum, 9.5);
        expect(grade.source, GradeValueSource.manual);
        expect(
          (await reopened.database.readSettings()).isLocalAcademicOnly,
          isTrue,
        );
      } finally {
        reopened.container.dispose();
        await reopened.database.close();
      }
    },
  );
}
