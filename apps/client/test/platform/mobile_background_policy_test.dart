import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/platform/mobile/mobile_background_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'local workspace refuses lecture background requests even with stale opt-in',
    () {
      final full = AppSettings.defaults.copyWith(
        setupComplete: true,
        notionSubjectsDataSourceId: 'synthetic-subjects',
        notionSummariesDataSourceId: 'synthetic-summaries',
      );
      final local = full.copyWith(
        relayBaseUrl: null,
        notionSubjectsDataSourceId: null,
        notionSummariesDataSourceId: null,
        academicIntegrationsEnabled: true,
      );
      expect(allowsMobileLectureWork(full), isTrue);
      expect(allowsMobileLectureWork(local), isFalse);
      expect(
        allowsMobileLectureWork(full.copyWith(automaticSync: false)),
        isFalse,
      );
      expect(
        allowsMobileLectureWork(full.copyWith(backgroundMobileSync: false)),
        isFalse,
      );
      expect(allowsMobileLectureWork(AppSettings.defaults), isFalse);
    },
  );
  test('keeps push token for background automation without visible alerts', () {
    expect(
      needsMobilePushToken(
        automaticSync: true,
        backgroundMobileSync: true,
        notificationsEnabled: false,
      ),
      isTrue,
    );
    expect(
      needsMobilePushToken(
        automaticSync: false,
        backgroundMobileSync: true,
        notificationsEnabled: false,
      ),
      isFalse,
    );
  });

  test('deduplicates one push event without dropping different events', () {
    final first = mobilePushUniqueWorkName(eventId: 'event-one');
    expect(mobilePushUniqueWorkName(eventId: 'event-one'), first);
    expect(mobilePushUniqueWorkName(eventId: 'event-two'), isNot(first));
    expect(first, startsWith('$mobilePushTaskName.'));
  });

  test('uses message id and then a deterministic fallback', () {
    expect(
      mobilePushUniqueWorkName(messageId: 'message-one'),
      mobilePushUniqueWorkName(messageId: 'message-one'),
    );
    expect(
      mobilePushUniqueWorkName(fallbackMicros: 42),
      mobilePushUniqueWorkName(fallbackMicros: 42),
    );
  });
}
