import 'dart:io';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:drift/native.dart';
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
  testWidgets(
    'local user creates, completes and reopens an actual manual task without source account',
    (t) async {
      final directory = Directory.systemTemp.createTempSync(
        'classsync-local-task-test-',
      );
      final dbFile = File('${directory.path}/local.sqlite');
      addTearDown(() => directory.deleteSync(recursive: true));
      final f = AcademicOnlyFixture();
      await f.initialize(executor: NativeDatabase(dbFile));
      try {
        await f.pump(t);
        await _open(t, 'Academic workspace only');
        await _open(t, 'Save or skip');
        await _open(t, 'Finish setup');
        expect((await f.database.readSettings()).isLocalAcademicOnly, isTrue);
        expect(f.credentials.writes, isEmpty);
        f.credentials.reads.clear();
        for (final key in [
          CredentialKey.syncAccountId,
          CredentialKey.syncAccountAuthSecret,
          CredentialKey.syncDeviceId,
          CredentialKey.syncEncryptionKey,
          CredentialKey.relayDeviceToken,
        ]) {
          f.credentials.values[key] = 'synthetic-stale';
        }
        await _section(t, 'Tasks');
        expect(find.text('Add local task'), findsOneWidget);
        await _open(t, 'Add local task');
        expect(find.byType(AlertDialog), findsOneWidget);
        await t.enterText(
          find.widgetWithText(TextField, 'Task'),
          'Study Algebra',
        );
        await t.enterText(
          find.widgetWithText(TextField, 'Subject (optional)'),
          'Algebra',
        );
        await t.enterText(
          find.widgetWithText(TextField, 'Details (optional)'),
          'Review definitions',
        );
        final add = find.widgetWithText(FilledButton, 'Add');
        await t.ensureVisible(add);
        await t.pumpAndSettle();
        await t.tap(add);
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        Future<AcademicRecord> localRecord() async =>
            (await f.database.readAcademicRecords()).singleWhere(
              (r) => r.kind == AcademicRecordKind.lectureTask,
            );
        final saved = await localRecord();
        final task = LectureTask.fromJson(saved.payload);
        expect(saved.source, AcademicSource.manual);
        expect(task.title, 'Study Algebra');
        expect(task.subjectName, 'Algebra');
        expect(task.subjectId, isNull);
        expect(task.sourceLectureId, isEmpty);
        expect(task.supportingSegment, isEmpty);
        expect(task.status, LectureTaskStatus.pending);
        await _open(t, 'Study Algebra');
        expect(find.textContaining('Evidence:'), findsNothing);
        await _open(t, 'Complete');
        expect(
          LectureTask.fromJson((await localRecord()).payload).status,
          LectureTaskStatus.completed,
        );
        await _open(t, 'Completed and dismissed (1)');
        if (find.text('Reopen').evaluate().isEmpty) {
          await _open(t, 'Study Algebra');
        }
        await _open(t, 'Reopen');
        expect(
          LectureTask.fromJson((await localRecord()).payload).status,
          LectureTaskStatus.pending,
        );
        expect(
          f.credentials.reads.where((k) => f.credentials.values.containsKey(k)),
          isEmpty,
        );
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
      // A new connection and new provider container reload the persisted task
      // and the selected local mode, not the previous widget's memory.
      final reopened = AcademicOnlyFixture();
      await reopened.initialize(executor: NativeDatabase(dbFile));
      try {
        await reopened.pump(t);
        expect(
          (await reopened.database.readSettings()).isLocalAcademicOnly,
          isTrue,
        );
        await _section(t, 'Tasks');
        expect(find.text('Study Algebra'), findsOneWidget);
        final records = await reopened.database.readAcademicRecords();
        final pending = LectureTask.fromJson(
          records
              .singleWhere((r) => r.kind == AcademicRecordKind.lectureTask)
              .payload,
        );
        expect(pending.status, LectureTaskStatus.pending);
        expect(pending.subjectName, 'Algebra');
        expect(reopened.requests, isEmpty);
        expect(reopened.credentials.writes, isEmpty);
      } finally {
        await reopened.dispose(t);
      }
    },
  );
}
