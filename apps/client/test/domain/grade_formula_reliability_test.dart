import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:flutter_test/flutter_test.dart';

GradeComponent component(
  String id,
  double? weight, {
  String? name,
  double? grade,
  double? minimum,
  String year = '2026/2027',
  String? subjectId,
  String? context,
}) => GradeComponent(
  externalId: id,
  subjectCode: 'SYN',
  subjectId: subjectId,
  courseContext: context,
  subjectName: 'Synthetic module',
  name: name ?? id,
  academicYear: year,
  value: grade,
  weight: weight,
  minimum: minimum,
  source: GradeValueSource.fuc,
);

AssessmentFormula formula(
  List<GradeComponent> components, {
  bool confirmed = true,
  double minimum = 9.5,
  String? subjectId,
}) => AssessmentFormula(
  id: 'synthetic',
  subjectId: subjectId,
  label: 'Synthetic FUC',
  components: components,
  minimumFinalGrade: minimum,
  confirmed: confirmed,
);

void main() {
  test(
    'known course-plan and mapped subject conflicts cannot yield an estimate',
    () {
      final invalid = [
        formula([
          component('Exam', .5, context: 'Plan A'),
          component('Lab', .5, context: 'Plan B'),
        ]),
        formula([
          component('Exam', .5, subjectId: 'subject-a'),
          component('Lab', .5, subjectId: 'subject-b'),
        ]),
        formula([
          component('Exam', 1, subjectId: 'subject-b'),
        ], subjectId: 'subject-a'),
      ];
      for (final f in invalid) {
        final result = GradeCalculator.calculate(f, target: 10);
        expect(result.calculable, isFalse);
        expect(result.possible, isFalse);
        expect(result.requiredAverage, isNull);
      }

      // Unknowns and normalized labels are not conflicts.
      expect(
        GradeCalculator.calculate(
          formula([
            component('Exam', .4, context: 'Plan A', subjectId: 'subject-a'),
            component('Lab', .3, context: 'plan A'),
            component('Project', .3),
          ], subjectId: 'subject-a'),
          target: 10,
        ).calculable,
        isTrue,
      );
    },
  );

  test('decimal weights distinguish zero from an absent NR mark', () {
    final actual = GradeCalculator.calculate(
      formula([
        component('Coursework A - NR', .333, grade: 0),
        component('Coursework B - NR', .333),
        component('Exam', .334),
      ]),
      target: 10,
    );
    expect(actual.currentAverage, 0);
    expect(actual.completedWeight, closeTo(.333, 1e-10));
    expect(actual.remainingWeight, closeTo(.667, 1e-10));
    expect(actual.requiredAverage, closeTo(10 / .667, 1e-10));
    expect(actual.possible, isTrue);
  });

  test('remaining minimum is weighted, not the highest individual mark', () {
    final actual = GradeCalculator.calculate(
      formula([
        component('Nonrepeatable coursework - NR', .6, grade: 20),
        component('Exam A', .1, minimum: 16),
        component('Exam B', .3, minimum: 4),
      ]),
      target: 10,
    );
    expect(actual.requiredAverage, closeTo(7, 1e-10));
    expect(actual.possible, isTrue);
  });

  test('minimum blocks even a completed high-average formula', () {
    final actual = GradeCalculator.calculate(
      formula([
        component('Nonrepeatable coursework - NR', .5, grade: 7, minimum: 8),
        component('Exam', .5, grade: 20),
      ]),
      target: 10,
    );
    expect(actual.currentAverage, 13.5);
    expect(actual.possible, isFalse);
    expect(actual.blockers, isNotEmpty);
  });

  test('unverifiable formulas do not yield a grade estimate', () {
    final invalid = [
      formula([component('Exam', .4)]),
      formula([component('Exam', .6), component('Lab', .6)]),
      formula([component('Exam', 1), component('Lab', null)]),
      formula([component('Exam', 1), component('Lab', 0)]),
      formula([component('Exam', double.nan)]),
      formula([component('Exam', 1, grade: double.infinity)]),
      formula([component('Exam', 1, minimum: -1)]),
      formula([component('Exam', 1, grade: 21)]),
      formula([component('Exam', 1)], minimum: 21),
      formula([component('Exam', 1)], confirmed: false),
      formula([component('same', .5), component('same', .5, name: 'Lab')]),
      formula([component('a', .5, name: 'M1'), component('b', .5, name: 'm1')]),
      formula([component('a', .5), component('b', .5, year: '2025/2026')]),
      formula(const []),
    ];
    for (final f in invalid) {
      final result = GradeCalculator.calculate(f, target: 10);
      expect(
        result.possible,
        isFalse,
        reason: '${f.components.map((e) => e.toJson())}',
      );
      expect(result.calculable, isFalse);
      expect(result.currentAverage, isNull);
      expect(result.requiredAverage, isNull);
      expect(result.blockers, isNotEmpty);
    }
  });
}
