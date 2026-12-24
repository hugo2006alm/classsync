import 'package:classsync/core/providers.dart';
import 'package:classsync/domain/academic/academic_hub_actions.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

GradeComponent _grade({
  double? value = 16,
  double? weight = .5,
  double? minimum = 10,
}) => GradeComponent(
  externalId: 'manual-direct',
  subjectName: 'Synthetic subject',
  name: 'Synthetic assessment',
  source: GradeValueSource.manual,
  value: value,
  weight: weight,
  minimum: minimum,
);

void main() {
  const cases = [
    ('negative grade', -1.0, .5, 10.0),
    ('above maximum grade', 21.0, .5, 10.0),
    ('nonfinite grade', double.nan, .5, 10.0),
    ('infinite grade', double.infinity, .5, 10.0),
    ('negative weight', 16.0, -.01, 10.0),
    ('above maximum weight', 16.0, 1.01, 10.0),
    ('nonfinite weight', 16.0, double.nan, 10.0),
    ('negative minimum', 16.0, .5, -1.0),
    ('above maximum minimum', 16.0, .5, 21.0),
    ('nonfinite minimum', 16.0, .5, double.nan),
    ('infinite minimum', 16.0, .5, double.infinity),
  ];
  for (final (label, value, weight, minimum) in cases) {
    test(
      'direct manual grade rejects $label without rewriting same ID',
      () async {
        final f = AcademicOnlyFixture();
        await f.initialize();
        try {
          await f.database.saveSettings(localAcademicSettings);
          final actions = f.container.read(academicHubActionsProvider);
          await actions.addManualGrade(_grade());
          final before = (await f.database.readAcademicRecords()).single;
          final key = before.key;
          Object? error;
          try {
            await actions.addManualGrade(
              _grade(value: value, weight: weight, minimum: minimum),
            );
          } catch (e) {
            error = e;
          }
          final after = (await f.database.readAcademicRecords()).single;
          expect(after.key, key);
          expect(after.payload, before.payload);
          expect(after.fingerprint, before.fingerprint);
          expect(after.syncedAt, before.syncedAt);
          expect(error, isA<AcademicActionFailure>());
          expect(f.credentials.writes, isEmpty);
          expect(f.requests, isEmpty);
        } finally {
          f.container.dispose();
          await f.database.close();
        }
      },
    );
  }

  for (final (label, value, weight, minimum) in [
    ('nullable fields', null, null, null),
    ('valid lower boundaries', 0.0, 0.0, 0.0),
    ('valid upper boundaries', 20.0, 1.0, 20.0),
  ]) {
    test('direct manual grade preserves $label', () async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.database.saveSettings(localAcademicSettings);
        await f.container
            .read(academicHubActionsProvider)
            .addManualGrade(
              _grade(value: value, weight: weight, minimum: minimum),
            );
        final record = (await f.database.readAcademicRecords()).single;
        final saved = GradeComponent.fromJson(record.payload);
        expect(saved.value, value);
        expect(saved.weight, weight);
        expect(saved.minimum, minimum);
        expect(saved.source, GradeValueSource.manual);
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
      } finally {
        f.container.dispose();
        await f.database.close();
      }
    });
  }
}
