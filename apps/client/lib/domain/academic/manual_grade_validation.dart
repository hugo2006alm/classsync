/// Validated numeric input for the legacy manual assessment form.
///
/// A provisional grade or minimum may be absent, but a malformed nonempty
/// input is never equivalent to that absence. Stored weights are fractions.
final class ManualGradeNumbers {
  const ManualGradeNumbers._({
    required this.value,
    required this.weight,
    required this.minimum,
  });

  final double? value;
  final double weight;
  final double? minimum;

  /// The stored manual-grade contract also permits an absent or zero
  /// weight, unlike the assessment-weight form that requires a positive one.
  static bool validStored({
    required double? value,
    required double? weight,
    required double? minimum,
  }) =>
      _optionalInRange(value, 20) &&
      _optionalInRange(weight, 1) &&
      _optionalInRange(minimum, 20);

  static bool _optionalInRange(double? value, double maximum) =>
      value == null || value.isFinite && value >= 0 && value <= maximum;

  static ManualGradeNumbers? tryFromForm({
    required String value,
    required String weight,
    required String minimum,
  }) {
    final valueText = value.trim();
    final minimumText = minimum.trim();
    final parsedValue = _parse(valueText);
    final parsedWeight = _parse(weight.trim());
    final parsedMinimum = _parse(minimumText);
    if ((valueText.isNotEmpty && parsedValue == null) ||
        (minimumText.isNotEmpty && parsedMinimum == null) ||
        parsedWeight == null ||
        !parsedWeight.isFinite ||
        parsedWeight <= 0 ||
        parsedWeight > 100) {
      return null;
    }
    final fraction = parsedWeight / 100;
    if (fraction <= 0 ||
        !validStored(
          value: parsedValue,
          weight: fraction,
          minimum: parsedMinimum,
        )) {
      return null;
    }
    return ManualGradeNumbers._(
      value: parsedValue,
      weight: fraction,
      minimum: parsedMinimum,
    );
  }

  static double? _parse(String text) =>
      double.tryParse(text.replaceAll(',', '.'));
}
