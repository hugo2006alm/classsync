import 'dart:async';

import 'package:classsync/core/academic/academic_account_guard.dart';
import 'package:classsync/core/integrations/portal/portal_edition_exam_calendar.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';

class _ReminderNotifications extends AcademicOnlyNotificationFixture {
  final cancelled = <String>[];
  final scheduled = <String, DateTime>{};
  Future<void> Function()? permissionGate;

  @override
  Future<void> requestPermissions() async {
    await super.requestPermissions();
    await permissionGate?.call();
  }

  @override
  Future<void> cancelAcademicReminder(String id) async {
    cancelled.add(id);
    scheduled.remove(id);
  }

  @override
  Future<void> scheduleAcademicReminder({
    required String id,
    required String title,
    required DateTime scheduledAt,
    int section = 2,
    bool repeatDaily = false,
  }) async {
    scheduled[id] = scheduledAt;
  }
}

class _ReminderFixture extends AcademicOnlyFixture {
  final _ReminderNotifications _notifications = _ReminderNotifications();

  @override
  _ReminderNotifications get notifications => _notifications;
}

void main() {
  testWidgets(
    'coalesced Portal exam chooses its physical row and refuses a superseded open menu',
    (t) async {
      final dispatcher = t.binding.platformDispatcher;
      dispatcher.localesTestValue = [const Locale('en')];
      addTearDown(dispatcher.clearLocalesTestValue);
      final f = _ReminderFixture();
      await f.initialize();
      try {
        await f.database.saveSettings(
          localAcademicSettings.copyWith(automaticSync: false),
        );
        final start = DateTime.now().toUtc().add(const Duration(days: 30));
        AcademicRecord exam({required bool edition, String? location}) {
          final id = edition ? 'edition-exam:42:normal' : 'slot-42';
          final event = EvaluationEvent(
            externalId: id,
            portalEditionId: '42',
            title: edition
                ? 'Época Normal · Synthetic subject'
                : 'Exame · Época Normal · SYN',
            type: edition ? 'Época Normal' : 'Exame · Época Normal',
            subjectCode: edition ? null : 'SYN',
            subjectName: edition ? 'Synthetic subject' : 'SYN',
            start: start,
            end: edition ? start.add(const Duration(hours: 2)) : null,
            location: location ?? (edition ? 'Room B' : null),
            reminderMinutes: 60,
            provenance: [
              AcademicProvenance(source: AcademicSource.portal, externalId: id),
            ],
          );
          return AcademicRecord(
            key: AcademicRecord.keyFor(
              AcademicSource.portal,
              AcademicRecordKind.evaluation,
              id,
            ),
            source: AcademicSource.portal,
            kind: AcademicRecordKind.evaluation,
            externalId: id,
            title: event.title,
            startsAt: event.start,
            endsAt: event.end,
            payload: event.toJson(),
            syncedAt: DateTime.utc(2026, 12, 1),
          );
        }

        final slot = exam(edition: false);
        final edition = exam(edition: true);
        await f.database.upsertAcademicRecord(slot);
        await f.database.upsertAcademicRecord(edition);
        final originals = await f.database.readAcademicRecords();
        final displayed = coalescePortalExamCopies(originals, originals).single;
        expect(displayed.key, slot.key);
        expect(displayed.title, slot.title);
        expect(displayed.payload['title'], edition.payload['title']);
        expect(displayed.payload['end'], edition.payload['end']);
        expect(displayed.endsAt, isNull);
        await f.pump(t);
        t.view.physicalSize = const Size(390, 1050);
        await t.pumpAndSettle();
        final section = find.widgetWithText(ChoiceChip, 'Evaluations');
        await t.ensureVisible(section);
        await t.tap(section);
        await t.pumpAndSettle();
        final reminder = find.byTooltip('Reminder');
        expect(reminder, findsOneWidget);
        await t.ensureVisible(reminder);
        await t.pumpAndSettle();
        await t.tap(reminder);
        await t.pumpAndSettle();
        await t.tap(find.text('1 day before'));
        await t.pump();
        await AcademicAccountGuard.exclusive(() async {});
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final primary = (await f.database.readAcademicRecord(slot.key))!;
        final other = (await f.database.readAcademicRecord(edition.key))!;
        expect(primary.payload, {...slot.payload, 'reminderMinutes': 1440});
        expect(other.payload, {...edition.payload, 'reminderMinutes': null});
        expect(f.notifications.scheduled, {
          slot.key: start.subtract(const Duration(days: 1)),
        });
        expect(f.notifications.requests, 1);

        // Simulate another older cache receipt with the same reminder on both
        // known aliases. The initial legitimate choice cleared its secondary;
        // a rejected next primary choice must not clear either alias.
        final aliasAgain = AcademicRecord(
          key: other.key,
          source: other.source,
          kind: other.kind,
          externalId: other.externalId,
          title: other.title,
          startsAt: other.startsAt,
          endsAt: other.endsAt,
          subjectId: other.subjectId,
          payload: {...other.payload, 'reminderMinutes': 1440},
          syncedAt: other.syncedAt,
        );
        await f.database.upsertAcademicRecord(aliasAgain);
        dispatcher.localesTestValue = [const Locale('pt', 'PT')];
        await t.pumpAndSettle();
        await t.ensureVisible(reminder);
        await t.pumpAndSettle();
        await t.tap(reminder);
        await t.pumpAndSettle();
        // A newer appointment representation arrives while the user's popup is
        // still choosing against the previously displayed physical record.
        final newer = AcademicRecord(
          key: primary.key,
          source: primary.source,
          kind: primary.kind,
          externalId: primary.externalId,
          title: primary.title,
          startsAt: primary.startsAt,
          endsAt: primary.endsAt,
          subjectId: primary.subjectId,
          payload: {...primary.payload, 'location': 'Room B'},
          syncedAt: primary.syncedAt,
        );
        await f.database.upsertAcademicRecord(newer);
        await t.pumpAndSettle();
        final cancellations = List.of(f.notifications.cancelled);
        await t.tap(find.text('1 week before'));
        await t.pump();
        await AcademicAccountGuard.exclusive(() async {});
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(
          find.text(
            'Esta avaliação foi alterada. Volta a abri-la antes de definir um lembrete.',
          ),
          findsOneWidget,
        );
        expect(
          (await f.database.readAcademicRecord(slot.key))!.fingerprint,
          newer.fingerprint,
        );
        expect(
          (await f.database.readAcademicRecord(edition.key))!.fingerprint,
          aliasAgain.fingerprint,
        );
        expect(f.notifications.requests, 1);
        expect(f.notifications.cancelled, cancellations);
        expect(f.notifications.scheduled, {
          slot.key: start.subtract(const Duration(days: 1)),
        });
        // The same old primary/secondary presentation can span a prompt and
        // an account-cache replacement. A matching physical key under the
        // successor account is not proof of the old owner's authority.
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
        await t.ensureVisible(reminder);
        await t.pumpAndSettle();
        await t.tap(reminder);
        await t.pumpAndSettle();
        final entered = Completer<void>();
        final release = Completer<void>();
        f.notifications.permissionGate = () async {
          entered.complete();
          await release.future;
        };
        await t.tap(find.text('1 hour before'));
        await t.pump();
        await entered.future;
        final committedA = (await f.database.readAcademicRecord(slot.key))!;
        expect(committedA.payload['reminderMinutes'], 60);
        // Actual account-switch cache operation increments the epoch. Here
        // all rows and native calls are synthetic; no provider credentials.
        try {
          await f.notifications.cancelAcademicReminder(slot.key);
          await f.notifications.cancelAcademicReminder(edition.key);
          await f.database.clearAcademicSourceCache(portal: true);
          await f.database.upsertAcademicRecord(newer);
          await f.database.upsertAcademicRecord(aliasAgain);
          await t.pumpAndSettle();
          f.notifications.permissionGate = null;
          final currentB = (await f.database.readAcademicRecord(edition.key))!;
          await f.container
              .read(academicHubActionsProvider)
              .setEvaluationReminder(currentB, 1440);
          final priorCancels = List.of(f.notifications.cancelled);
          final priorRequests = f.notifications.requests;
          final activeB = Map<String, DateTime>.of(f.notifications.scheduled);
          release.complete();
          await AcademicAccountGuard.exclusive(() async {});
          await t.pumpAndSettle();
          await AcademicAccountGuard.exclusive(() async {});
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          expect(
            (await f.database.readAcademicRecord(slot.key))!.fingerprint,
            newer.fingerprint,
          );
          expect(
            (await f.database.readAcademicRecord(edition.key))!.fingerprint,
            aliasAgain.fingerprint,
          );
          expect(f.notifications.cancelled, priorCancels);
          expect(f.notifications.requests, priorRequests);
          expect(f.notifications.scheduled, activeB);
          expect(activeB, {
            edition.key: start.subtract(const Duration(days: 1)),
          });
          expect(
            find.text(
              'Esta avaliação foi alterada. Volta a abri-la antes de definir um lembrete.',
            ),
            findsOneWidget,
          );
          // Reopening a fresh B presentation remains a supported action.
          await t.pump(const Duration(seconds: 5));
          await t.pumpAndSettle();
          await t.ensureVisible(reminder);
          await t.pumpAndSettle();
          await t.tap(reminder);
          await t.pumpAndSettle();
          await t.tap(find.text('1 hour before'));
          await t.pump();
          await AcademicAccountGuard.exclusive(() async {});
          await t.pumpAndSettle();
          await AcademicAccountGuard.exclusive(() async {});
          await t.pumpAndSettle();
          expect(
            (await f.database.readAcademicRecord(
              slot.key,
            ))!.payload['reminderMinutes'],
            60,
          );
          expect(
            (await f.database.readAcademicRecord(
              edition.key,
            ))!.payload['reminderMinutes'],
            isNull,
          );
          expect(f.notifications.scheduled, {
            slot.key: start.subtract(const Duration(hours: 1)),
          });

          // A popup opened against B stays stale even if C receives byte-
          // identical evaluations in a single replacement transaction.
          final shownB = (await f.database.readAcademicRecord(slot.key))!;
          final aliasB = (await f.database.readAcademicRecord(edition.key))!;
          await t.ensureVisible(reminder);
          await t.pumpAndSettle();
          await t.tap(reminder);
          await t.pumpAndSettle();
          await f.notifications.cancelAcademicReminder(slot.key);
          await f.database.transaction(() async {
            await f.database.clearAcademicSourceCache(portal: true);
            await f.database.upsertAcademicRecord(shownB);
            await f.database.upsertAcademicRecord(aliasB);
          });
          await t.pumpAndSettle();
          final beforeCRequests = f.notifications.requests;
          final beforeCCancels = List.of(f.notifications.cancelled);
          await t.tap(find.text('1 day before'));
          await t.pump();
          await AcademicAccountGuard.exclusive(() async {});
          await t.pumpAndSettle();
          expect(
            (await f.database.readAcademicRecord(slot.key))!.fingerprint,
            shownB.fingerprint,
          );
          expect(
            (await f.database.readAcademicRecord(edition.key))!.fingerprint,
            aliasB.fingerprint,
          );
          expect(f.notifications.requests, beforeCRequests);
          expect(f.notifications.cancelled, beforeCCancels);
          expect(f.notifications.scheduled, isEmpty);
          expect(
            find.text(
              'Esta avaliação foi alterada. Volta a abri-la antes de definir um lembrete.',
            ),
            findsOneWidget,
          );
          await t.pump(const Duration(seconds: 5));
          await t.pumpAndSettle();
          await t.ensureVisible(reminder);
          await t.pumpAndSettle();
          await t.tap(reminder);
          await t.pumpAndSettle();
          await t.tap(find.text('1 day before'));
          await t.pump();
          await AcademicAccountGuard.exclusive(() async {});
          await t.pumpAndSettle();
          await AcademicAccountGuard.exclusive(() async {});
          expect(
            (await f.database.readAcademicRecord(
              slot.key,
            ))!.payload['reminderMinutes'],
            1440,
          );
          expect(f.notifications.scheduled, {
            slot.key: start.subtract(const Duration(days: 1)),
          });
        } finally {
          if (!release.isCompleted) release.complete();
        }
        expect(f.requests, isEmpty);
        expect(f.credentials.writes, isEmpty);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
