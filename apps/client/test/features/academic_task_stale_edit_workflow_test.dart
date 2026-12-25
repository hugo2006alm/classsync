import 'package:classsync/core/academic/academic_account_guard.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';

Future<void> _section(WidgetTester t, String label, {bool more = false}) async {
  if (more) {
    final menu = find.byTooltip('More academic sections');
    await t.ensureVisible(menu);
    await t.pumpAndSettle();
    await t.tap(menu);
    await t.pumpAndSettle();
    await t.tap(find.text(label).last);
  } else {
    final chip = find.widgetWithText(ChoiceChip, label);
    await t.ensureVisible(chip);
    await t.pumpAndSettle();
    await t.tap(chip);
  }
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t, String label) async {
  final panel = find.text(label).first;
  await t.ensureVisible(panel);
  await t.pumpAndSettle();
  await t.tap(panel);
  await t.pumpAndSettle();
}

void main() {
  // AcademicAccountGuard is isolate-wide. Exercise multiple real editor actions
  // in one widget/fake-clock session rather than carrying its Future tail
  // between the artificial clock zones of separate testWidgets invocations.
  testWidgets(
    'same app session merges disjoint and refuses overlapping stale edits',
    (t) async {
      final dispatcher = t.binding.platformDispatcher;
      dispatcher.localesTestValue = [const Locale('en')];
      addTearDown(dispatcher.clearLocalesTestValue);
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.database.saveSettings(
          localAcademicSettings.copyWith(automaticSync: false),
        );
        await f.container
            .read(academicHubActionsProvider)
            .addLocalTask(
              title: 'Synthetic task',
              description: 'Original details',
            );
        await f.pump(t);
        await _section(t, 'Tasks');
        await _open(t, 'Synthetic task');
        for (final conflict in [false, true]) {
          if (conflict) {
            dispatcher.localesTestValue = [const Locale('pt', 'PT')];
            await t.pumpAndSettle();
            if (find.text('Editar').evaluate().isEmpty) {
              await _open(t, 'My edited title');
            }
          }
          await _open(t, conflict ? 'Editar' : 'Edit');
          expect(find.byType(AlertDialog), findsOneWidget);
          // Revision A remains open while revision B (same freshness timestamp)
          // is actually persisted, including an opaque extension.
          final original = (await f.database.readAcademicRecords()).single;
          final newer = AcademicRecord(
            key: original.key,
            source: original.source,
            kind: original.kind,
            externalId: original.externalId,
            title: conflict ? 'Newer title' : original.title,
            subjectId: original.subjectId,
            startsAt: original.startsAt,
            endsAt: original.endsAt,
            payload: {
              ...original.payload,
              if (conflict) 'title': 'Newer title',
              if (!conflict) 'description': 'Newer details',
              'syntheticExtension': {'preserve': true},
            },
            syncedAt: original.syncedAt,
          );
          await f.database.upsertAcademicRecord(newer);
          await t.pumpAndSettle();
          await t.enterText(
            find.widgetWithText(TextField, conflict ? 'Tarefa' : 'Task'),
            conflict ? 'My overlapping edit' : 'My edited title',
          );
          final save = find.widgetWithText(
            FilledButton,
            conflict ? 'Guardar' : 'Save',
          );
          await t.ensureVisible(save);
          await t.pumpAndSettle();
          await t.tap(save);
          await t.pump();
          // The real guarded SQLite operation must finish before reading the UI.
          await AcademicAccountGuard.exclusive(() async {});
          final saved = (await f.database.readAcademicRecords()).single;
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          if (conflict) {
            final warning = find.text(
              'Esta tarefa foi alterada. Fecha e volta a abri-la antes de editar.',
            );
            expect(find.byType(AlertDialog), findsOneWidget);
            expect(warning, findsOneWidget);
            expect(
              t
                  .getRect(find.byType(AlertDialog))
                  .contains(t.getCenter(warning)),
              isTrue,
            );
            expect(t.widget<FilledButton>(save).onPressed, isNull);
            expect(saved.fingerprint, newer.fingerprint);
            expect(saved.title, 'Newer title');
            expect(find.text('My overlapping edit'), findsOneWidget);
            await _open(t, 'Cancelar');
            expect(find.byType(AlertDialog), findsNothing);
            if (find.text('Editar').evaluate().isEmpty) {
              await _open(t, 'Newer title');
            }
            await _open(t, 'Editar');
            expect(find.text('Newer title'), findsWidgets);
            await t.enterText(
              find.widgetWithText(TextField, 'Tarefa'),
              'Reopened edit',
            );
            await t.ensureVisible(save);
            await t.pumpAndSettle();
            await t.tap(save);
            await t.pump();
            await AcademicAccountGuard.exclusive(() async {});
            expect(
              (await f.database.readAcademicRecords()).single.title,
              'Reopened edit',
            );
            await t.pumpAndSettle();
            expect(find.byType(AlertDialog), findsNothing);
          } else {
            expect(find.byType(AlertDialog), findsNothing);
            expect(saved.title, 'My edited title');
            expect(saved.payload['description'], 'Newer details');
            expect(saved.payload['syntheticExtension'], {'preserve': true});
          }
        }
        expect(f.requests, isEmpty);
        expect(f.credentials.writes, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
