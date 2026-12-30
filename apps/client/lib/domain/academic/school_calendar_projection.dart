import 'academic_hub_models.dart';

/// The calendar agenda, based on the same local day used to label its rows.
class SchoolCalendarProjection {
  const SchoolCalendarProjection._({
    required this.today,
    required this.visible,
    required this.later,
    required this.past,
    required this.sourceUrl,
  });

  factory SchoolCalendarProjection.fromEntries(
    Iterable<SchoolCalendarEntry> entries, {
    required DateTime now,
  }) {
    final sorted = entries.toList()..sort((a, b) => a.start.compareTo(b.start));
    final today = DateTime(now.year, now.month, now.day);
    final upcoming = sorted.where((item) => !item.end.isBefore(today)).toList();
    final visible = upcoming.take(6).toList();
    final later = upcoming.skip(visible.length).toList();
    final past = sorted.where((item) => item.end.isBefore(today)).toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    return SchoolCalendarProjection._(
      today: today,
      visible: visible,
      later: later,
      past: past,
      sourceUrl: sorted.isEmpty ? '' : sorted.first.sourceUrl,
    );
  }

  final DateTime today;
  final List<SchoolCalendarEntry> visible;
  final List<SchoolCalendarEntry> later;
  final List<SchoolCalendarEntry> past;
  final String sourceUrl;

  int get upcomingCount => visible.length + later.length;
  bool get isEmpty => upcomingCount == 0 && past.isEmpty;
}
