import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t, AcademicOnlyFixture f) async {
  await f.database.saveSettings(
    localAcademicSettings.copyWith(automaticSync: false),
  );
  await f.pump(t);
  await _tap(t, find.byTooltip('More academic sections'));
  await _tap(t, find.text('Grades & progress').last);
  await _tap(t, find.text('Add assessment weight'));
  expect(find.byType(AlertDialog), findsOneWidget);
}

Future<void> _fill(
  WidgetTester t, {
  required String grade,
  required String weight,
  required String minimum,
}) async {
  for (final (label, text) in [
    ('Subject', 'Synthetic subject'),
    ('Assessment', 'Synthetic assessment'),
    ('Grade (optional, 0–20)', grade),
    ('Weight (%)', weight),
    ('Minimum grade (optional)', minimum),
  ]) {
    final field = find.widgetWithText(TextField, label);
    expect(field, findsOneWidget);
    await t.ensureVisible(field);
    await t.pumpAndSettle();
    await t.enterText(field, text);
  }
  await t.pumpAndSettle();
}

void main() {
  const cases = [
    ('nonempty malformed grade', 'abc', '50', ''),
    ('nonfinite grade', 'NaN', '50', ''),
    ('negative grade', '-1', '50', ''),
    ('above maximum grade', '21', '50', ''),
    ('nonfinite weight', '', 'NaN', ''),
    ('too large weight', '', 'Infinity', ''),
    ('zero weight', '', '0', ''),
    ('nonempty malformed minimum', '', '50', 'abc'),
    ('nonfinite minimum', '', '50', 'NaN'),
    ('negative minimum', '', '50', '-1'),
    ('above maximum minimum', '', '50', '21'),
    ('infinite minimum', '', '50', 'Infinity'),
  ];

  for (final (name, grade, weight, minimum) in cases) {
    testWidgets('manual grade rejects $name without persisting', (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await _open(t, f);
        await _fill(t, grade: grade, weight: weight, minimum: minimum);
        await _tap(t, find.widgetWithText(FilledButton, 'Save'));
        expect(t.takeException(), isNull);
        final records = await f.database.readAcademicRecords();
        expect(
          records.map((r) => r.payload).toList(),
          isEmpty,
          reason: 'Rejected form must not create even a provisional grade',
        );
        expect(find.byType(AlertDialog), findsOneWidget);
        final message = name.contains('minimum')
            ? 'Minimum grade: 0–20 or blank.'
            : name.contains('weight')
            ? 'Weight: above 0%, up to 100%.'
            : 'Grade: 0–20 or blank.';
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(message),
          ),
          findsOneWidget,
        );
        expect(find.byType(SnackBar), findsNothing);
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
      } finally {
        await f.dispose(t);
      }
    });
  }

  for (final (name, grade, weight, minimum, value, ratio, min) in [
    ('decimal comma', '16,25', '0,5', '9,5', 16.25, .005, 9.5),
    ('blank optional grade and minimum', '', '50', '', null, .5, null),
    ('valid boundaries', '0', '100', '20', 0.0, 1.0, 20.0),
  ]) {
    testWidgets('manual grade keeps $name canonical', (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await _open(t, f);
        await _fill(t, grade: grade, weight: weight, minimum: minimum);
        await _tap(t, find.widgetWithText(FilledButton, 'Save'));
        expect(t.takeException(), isNull);
        expect(find.byType(AlertDialog), findsNothing);
        final record = (await f.database.readAcademicRecords()).single;
        final saved = GradeComponent.fromJson(record.payload);
        expect(record.source, AcademicSource.manual);
        expect(saved.source, GradeValueSource.manual);
        expect(saved.subjectName, 'Synthetic subject');
        expect(saved.name, 'Synthetic assessment');
        expect(saved.value, value);
        expect(saved.weight, closeTo(ratio, 0.0000001));
        expect(saved.minimum, min);
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
      } finally {
        await f.dispose(t);
      }
    });
  }
}
