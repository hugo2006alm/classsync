import 'academic_hub_models.dart';
import 'academic_models.dart';

/// The Portal enrolment panel is annual. Derive a semester only from
/// bound, dated evidence; a course with no published marks is still enrolled.
class GradeRosterTerm {
  GradeRosterTerm._(this.academicYear, this.semester, this._terms);
  final int academicYear;
  final int? semester;
  final Map<String, Set<int>> _terms;
  static int? semesterOf(String? label) {
    final match = RegExp(
      r'^\s*([12])(?:[º°ªo.]?\s*(?:semestre|semester))?\s*$',
      caseSensitive: false,
    ).firstMatch(label ?? '');
    return match == null ? null : int.parse(match.group(1)!);
  }

  static final _yearPattern = RegExp(r'\b(20\d{2})\s*[/\-]\s*(?:20)?\d{2}\b');
  static bool _currentYear(Map<String, dynamic> p, int year) {
    final match = _yearPattern.firstMatch(p['academicYear']?.toString() ?? '');
    return match == null || int.parse(match.group(1)!) == year;
  }

  bool currentYear(Map<String, dynamic> p) => _currentYear(p, academicYear);
  static Iterable<String> _identities(
    String? id,
    String? code,
    String? name,
  ) sync* {
    if (id?.isNotEmpty == true) yield 'id:$id';
    for (final label in [code, name]) {
      final normalized = SubjectMapper.normalize(label ?? '');
      if (normalized.isNotEmpty) yield 'label:$normalized';
    }
  }

  static Set<int> _matches(
    Map<String, Set<int>> terms,
    String? id,
    String? code,
    String? name,
  ) => {for (final key in _identities(id, code, name)) ...?terms[key]};
  bool otherTerm(String? id, String? code, String? name) {
    final terms = _matches(_terms, id, code, name);
    return semester != null && terms.isNotEmpty && !terms.contains(semester);
  }

  factory GradeRosterTerm.fromEvidence(
    Iterable<AcademicRecord> records,
    Iterable<AcademicSubject> active, {
    required DateTime now,
  }) {
    final academicYear = now.month >= 9 ? now.year : now.year - 1;
    bool currentYear(Map<String, dynamic> p) => _currentYear(p, academicYear);
    final enrolledTerms = <String, Set<int>>{};
    for (final record in records.where(
      (r) =>
          r.source == AcademicSource.portal &&
          r.kind == AcademicRecordKind.enrollment &&
          currentYear(r.payload),
    )) {
      final p = record.payload;
      final term = semesterOf(p['semester'] as String?);
      if (term == null) continue;
      for (final key in _identities(
        record.subjectId ?? p['subjectId'] as String?,
        p['code'] as String?,
        p['name'] as String?,
      )) {
        (enrolledTerms[key] ??= {}).add(term);
      }
    }
    Set<int> matchingTerms(String? id, String? code, String? name) =>
        _matches(enrolledTerms, id, code, name);
    final timetableTerms = <int>{};
    for (final record in records.where(
      (r) =>
          r.source == AcademicSource.portal &&
          r.kind == AcademicRecordKind.timetable,
    )) {
      final p = record.payload;
      final start =
          record.startsAt ?? DateTime.tryParse(p['start'] as String? ?? '');
      if (start == null ||
          start.difference(now).inDays.abs() > 21 ||
          p['exceptional'] == true ||
          p['cancelled'] == true) {
        continue;
      }
      final matches = matchingTerms(
        record.subjectId ?? p['subjectId'] as String?,
        p['subjectCode'] as String?,
        p['subjectName'] as String?,
      );
      if (matches.length == 1) timetableTerms.add(matches.single);
    }
    // Personal timetable subjects may be acronyms only (no mapped ID).
    // An official same-year attendance summary also identifies the term,
    // but do not infer it from all historical/annual attendance combined.
    final attendanceTerms = <int>{};
    for (final record in records.where(
      (r) =>
          r.source == AcademicSource.portal &&
          r.kind == AcademicRecordKind.absence,
    )) {
      final p = record.payload;
      if (p['academicYear'] == null ||
          !currentYear(p) ||
          now.difference(record.syncedAt).inDays.abs() > 21) {
        continue;
      }
      final period = semesterOf(p['teachingPeriod'] as String?);
      if (period != null &&
          matchingTerms(
            record.subjectId ?? p['subjectId'] as String?,
            p['subjectCode'] as String?,
            p['subjectName'] as String?,
          ).contains(period)) {
        attendanceTerms.add(period);
      }
    }
    final localTerms = active
        .map((s) => semesterOf(s.semester))
        .whereType<int>()
        .toSet();
    final term = timetableTerms.length == 1
        ? timetableTerms.single
        : localTerms.length == 1
        ? localTerms.single
        : attendanceTerms.length == 1
        ? attendanceTerms.single
        : null;
    return GradeRosterTerm._(academicYear, term, enrolledTerms);
  }
}
