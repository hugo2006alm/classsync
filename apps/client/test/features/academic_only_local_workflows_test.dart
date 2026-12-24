import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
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
  test(
    'local account lookup never reads or deletes stale account state',
    () async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.database.saveSettings(localAcademicSettings);
        for (final key in [
          CredentialKey.syncAccountId,
          CredentialKey.syncAccountAuthSecret,
          CredentialKey.syncEncryptionKey,
          CredentialKey.syncDeviceId,
          CredentialKey.relayDeviceToken,
          CredentialKey.relayDeviceCredential,
        ]) {
          f.credentials.values[key] = 'synthetic-stale-${key.name}';
        }
        final before = Map.of(f.credentials.values);
        expect(await f.container.read(syncAccountProvider.future), isNull);
        expect(f.credentials.values, before);
        expect(f.credentials.reads, isEmpty);
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
      } finally {
        f.container.dispose();
        await f.database.close();
      }
    },
  );

  test(
    'local academic research retains matching evidence without using a stale Gemini credential',
    () async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.database.saveSettings(localAcademicSettings);
        f.credentials.values[CredentialKey.geminiApiKey] = 'synthetic-stale';
        final event = EvaluationEvent(
          externalId: 'manual-synthetic',
          title: 'Algebra exam',
          subjectName: 'Algebra',
          type: 'Exam',
          start: DateTime.utc(2027, 1, 2),
          provenance: const [],
        );
        await f.container
            .read(academicHubActionsProvider)
            .addManualEvaluation(event);
        // A stale local lecture row must not become academic-only evidence.
        await f.database.discoverJob(
          id: 'synthetic-lecture',
          firefliesId: 'manual:synthetic-lecture',
          title: 'Algebra lecture',
          meetingDate: DateTime.utc(2027, 1, 2),
          sourceType: 'manual',
        );
        await f.database.saveTranscript(
          'synthetic-lecture',
          LectureTranscript(
            firefliesId: 'manual:synthetic-lecture',
            title: 'Algebra lecture',
            date: DateTime.utc(2027, 1, 2),
            sentences: const [TranscriptSentence(text: 'Algebra evidence')],
          ),
        );
        final research = f.container.read(academicResearchServiceProvider);
        final hits = await research.search('Algebra');
        expect(hits, hasLength(1));
        final result = await research.ask('Algebra');
        expect(result.insufficientEvidence, isTrue);
        expect(result.citationIds, contains(hits.single.id));
        expect(f.credentials.reads, isEmpty);
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
      } finally {
        f.container.dispose();
        await f.database.close();
      }
    },
  );

  testWidgets(
    'fresh local academic mode can save a real manual evaluation with a typed subject and no provider',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.pump(t);
        await _open(t, 'Academic workspace only');
        await _open(t, 'Save or skip');
        await _open(t, 'Finish setup');
        expect((await f.database.readSettings()).isLocalAcademicOnly, isTrue);
        await _section(t, 'Evaluations');
        await _open(t, 'Manual evaluation');
        expect(find.byType(AlertDialog), findsOneWidget);
        final typedSubject = find.widgetWithText(TextField, 'Subject');
        expect(
          typedSubject,
          findsOneWidget,
          reason:
              'No Notion or Portal subject is available in a fresh local workspace',
        );
        t.view.viewInsets = const FakeViewPadding(bottom: 260);
        await t.pumpAndSettle();
        await t.ensureVisible(find.widgetWithText(TextField, 'Title'));
        await t.pumpAndSettle();
        await t.enterText(
          find.widgetWithText(TextField, 'Title'),
          'Algebra exam',
        );
        await t.ensureVisible(typedSubject);
        await t.pumpAndSettle();
        await t.enterText(typedSubject, 'Algebra');
        await t.pumpAndSettle();
        final add = find.widgetWithText(FilledButton, 'Add');
        await t.ensureVisible(add);
        await t.pumpAndSettle();
        await t.tap(add);
        await t.pumpAndSettle();
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        final records = await f.database.readAcademicRecords();
        final saved = records.singleWhere(
          (r) => r.kind == AcademicRecordKind.evaluation,
        );
        final event = EvaluationEvent.fromJson(saved.payload);
        expect(event.title, 'Algebra exam');
        expect(event.subjectName, 'Algebra');
        expect(event.subjectId, isNull);
        expect(saved.source, AcademicSource.manual);
        expect(find.text('Algebra exam'), findsWidgets);
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );

  testWidgets(
    'local grades and progress accessible before connecting Portal; manual weight is provisional',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      await f.database.saveSettings(localAcademicSettings);
      try {
        await f.pump(t);
        await _section(t, 'Grades & progress', more: true);
        final add = find.text('Add assessment weight');
        expect(
          add,
          findsOneWidget,
          reason: 'Local grades must not require Portal or Notion credentials',
        );
        await _open(t, 'Add assessment weight');
        expect(find.byType(AlertDialog), findsOneWidget);
        await t.enterText(find.widgetWithText(TextField, 'Subject'), 'Algebra');
        await t.enterText(
          find.widgetWithText(TextField, 'Assessment'),
          'Test 1',
        );
        await t.enterText(
          find.widgetWithText(TextField, 'Grade (optional, 0–20)'),
          '16',
        );
        await t.enterText(find.widgetWithText(TextField, 'Weight (%)'), '50');
        await t.pumpAndSettle();
        final save = find.widgetWithText(FilledButton, 'Save');
        await t.ensureVisible(save);
        await t.pumpAndSettle();
        await t.tap(save);
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        final records = await f.database.readAcademicRecords();
        final saved = records.singleWhere(
          (r) => r.kind == AcademicRecordKind.grade,
        );
        final grade = GradeComponent.fromJson(saved.payload);
        expect(grade.subjectName, 'Algebra');
        expect(grade.subjectId, isNull);
        expect(grade.value, 16);
        expect(grade.weight, .5);
        expect(grade.source, GradeValueSource.manual);
        expect(saved.source, AcademicSource.manual);
        expect(
          find.textContaining('manual values · not official'),
          findsOneWidget,
        );
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
