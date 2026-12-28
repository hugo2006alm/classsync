import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/school_calendar_projection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 28, 23, 58);
  final today = DateTime(2026, 12, 28);

  SchoolCalendarEntry entry(
    String id,
    DateTime start, {
    DateTime? end,
    String sourceUrl = '',
  }) => SchoolCalendarEntry(
    id: id,
    title: 'Calendar $id',
    start: start,
    end: end ?? start,
    sourceUrl: sourceUrl,
  );

  DateTime day(int offset) =>
      DateTime(today.year, today.month, today.day + offset);

  SchoolCalendarProjection project(Iterable<SchoolCalendarEntry> entries) =>
      SchoolCalendarProjection.fromEntries(entries, now: now);

  test('empty calendar has no agenda or source', () {
    final projection = project(const []);

    expect(projection.isEmpty, isTrue);
    expect(projection.today, today);
    expect(projection.today.isUtc, isFalse);
    expect(projection.upcomingCount, 0);
    expect(projection.visible, isEmpty);
    expect(projection.later, isEmpty);
    expect(projection.past, isEmpty);
    expect(projection.sourceUrl, isEmpty);
  });

  test(
    'first six sorted upcoming dates are visible and overflow is folded',
    () {
      final entries = [
        for (var index = 0; index < 7; index++) entry('$index', day(index)),
      ];
      final exactlySix = project(entries.take(6).toList().reversed);
      expect(exactlySix.visible, entries.take(6).toList());
      expect(exactlySix.later, isEmpty);
      expect(exactlySix.upcomingCount, 6);

      final shuffled = [
        entries[5],
        entries[2],
        entries[6],
        entries[0],
        entries[3],
        entries[1],
        entries[4],
      ];
      final projection = project(shuffled);
      expect(projection.isEmpty, isFalse);
      expect(projection.visible, entries.take(6).toList());
      expect(projection.later, [entries[6]]);
      expect(projection.upcomingCount, 7);
      expect(projection.past, isEmpty);
    },
  );

  test('end at local midnight and end during today are still upcoming', () {
    final yesterdayEnd = entry(
      'yesterday-end',
      day(-4),
      end: DateTime(2026, 12, 27, 23, 59, 59),
    );
    final midnightEnd = entry('midnight-end', day(-3), end: today);
    final noonEnd = entry('noon-end', day(-2), end: DateTime(2026, 12, 28, 12));
    final future = entry('future', day(1));
    final recentPast = entry('recent-past', day(-1));

    final projection = project([
      future,
      recentPast,
      noonEnd,
      yesterdayEnd,
      midnightEnd,
    ]);
    expect(projection.visible, [midnightEnd, noonEnd, future]);
    expect(projection.later, isEmpty);
    expect(projection.upcomingCount, 3);
    expect(projection.past, [recentPast, yesterdayEnd]);
  });

  test(
    'past-only calendar is nonempty and links the earliest sorted entry',
    () {
      final early = entry(
        'early',
        day(-6),
        end: day(-1),
        sourceUrl: 'https://example.test/early',
      );
      final recent = entry(
        'recent',
        day(-3),
        end: day(-2),
        sourceUrl: 'https://example.test/recent',
      );
      final projection = project([recent, early]);
      expect(projection.isEmpty, isFalse);
      expect(projection.upcomingCount, 0);
      expect(projection.visible, isEmpty);
      expect(projection.later, isEmpty);
      expect(projection.past, [recent, early]);
      expect(projection.sourceUrl, early.sourceUrl);
    },
  );

  test(
    'mixed calendar links earliest entry even when past or link is empty',
    () {
      final early = entry(
        'early',
        day(-5),
        sourceUrl: 'https://example.test/early',
      );
      final noLink = entry('no-link', day(-6));
      final future = entry(
        'future',
        day(2),
        sourceUrl: 'https://example.test/future',
      );
      expect(project([future, early]).sourceUrl, early.sourceUrl);
      expect(project([future, noLink, early]).sourceUrl, isEmpty);
    },
  );

  test(
    'copies caller order and retains the existing sort comparator for ties',
    () {
      final entries = [
        for (var index = 0; index < 40; index++)
          entry(
            'entry-$index',
            day(index.isEven ? -2 : 1),
            sourceUrl: 'https://example.test/$index',
          ),
      ];
      final before = List<SchoolCalendarEntry>.of(entries);
      // Legacy calendar uses List.sort by start, with no secondary key.
      // Compare its tie order here rather than requiring an unsupported stable sort.
      final sorted = before.toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      final expectedPast =
          sorted.where((item) => item.end.isBefore(today)).toList()
            ..sort((a, b) => b.start.compareTo(a.start));
      final expectedUpcoming = sorted
          .where((item) => !item.end.isBefore(today))
          .toList();

      final projection = project(entries);
      expect(entries, before);
      expect(projection.visible, expectedUpcoming.take(6).toList());
      expect(projection.later, expectedUpcoming.skip(6).toList());
      expect(projection.past, expectedPast);
      expect(projection.sourceUrl, sorted.first.sourceUrl);
      expect(
        project(List<SchoolCalendarEntry>.unmodifiable(entries)).visible,
        projection.visible,
      );
    },
  );
}
