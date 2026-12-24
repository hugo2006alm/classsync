import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../domain/academic/academic_snapshot.dart';
import '../../domain/academic/manual_academic_snapshot_codec.dart';
import '../database/classsync_database.dart';
import '../integrations/relay/account_sync_client.dart';
import '../notifications/classsync_notification_service.dart';
import 'manual_academic_snapshot_repository.dart';

class ManualAcademicReminderResult {
  const ManualAcademicReminderResult({
    required this.scheduled,
    required this.cancelled,
    required this.unchanged,
    required this.deferred,
    required this.collisions,
    required this.failed,
    required this.verified,
  });

  final int scheduled, cancelled, unchanged, deferred, collisions, failed;

  /// These are pending OS requests, not proof of actual notification delivery.
  final bool verified;
  bool get complete =>
      verified && deferred == 0 && collisions == 0 && failed == 0;
}

/// Device-local reconciliation derived from the durable causal checkpoint.
/// No OS permission prompt, relay traffic, or production caller. After
/// activation this must run after commits and on foreground/startup, settings
/// changes and account lifecycle transitions, not only after a sync receipt.
class ManualAcademicReminderReconciler {
  ManualAcademicReminderReconciler({
    required ClassSyncDatabase database,
    required ManualAcademicSnapshotRepository repository,
    required ClassSyncNotificationService notifications,
    DateTime Function()? now,
    int? maxPendingRequests,
  }) : _database = database,
       _repository = repository,
       _notifications = notifications,
       _now = now ?? DateTime.now,
       _capacity =
           maxPendingRequests ??
           (defaultTargetPlatform == TargetPlatform.iOS ? 64 : null) {
    if (_capacity != null && _capacity < 0) {
      throw ArgumentError.value(_capacity, 'maxPendingRequests');
    }
  }

  final ClassSyncDatabase _database;
  final ManualAcademicSnapshotRepository _repository;
  final ClassSyncNotificationService _notifications;
  final DateTime Function() _now;
  final int? _capacity;

  Future<ManualAcademicReminderResult> reconcile(
    SyncAccount account, {
    String? expectedWriterId,
    int? expectedGeneration,
  }) => _repository.withCurrentLocalEffects(
    account: account,
    expectedWriterId: expectedWriterId,
    expectedGeneration: expectedGeneration,
    run: (view, verifyCurrent) async {
      final enabled = (await _database.readSettings()).notificationsEnabled;
      Future<void> verify() async {
        await verifyCurrent();
        if ((await _database.readSettings()).notificationsEnabled != enabled) {
          throw const FormatException(
            'The local notification preference changed.',
          );
        }
      }

      final now = _now().toUtc();
      final intents = {
        for (final record in view.checkpoint.snapshot.records)
          if (record.kind == AcademicSnapshotKind.manualEvaluation)
            ManualAcademicSnapshotCodec.keyFor(record): _Intent.fromRecord(
              record,
              enabled: enabled,
              now: now,
            ),
      };
      return _apply(intents, verify);
    },
  );

  Future<ManualAcademicReminderResult> _apply(
    Map<String, _Intent> intents,
    Future<void> Function() verify,
  ) async {
    await verify();
    final pending = await _notifications.pendingAcademicRequests();
    await verify();
    final byNative = <int, List<PendingNotificationRequest>>{};
    for (final item in pending) {
      (byNative[item.id] ??= []).add(item);
    }
    final keysByNative = <int, List<String>>{};
    for (final key in intents.keys) {
      (keysByNative[ClassSyncNotificationService.academicReminderNativeId(
                key,
              )] ??=
              [])
          .add(key);
    }
    final blocked = <String>{};
    final existing = <String, PendingNotificationRequest>{};
    for (final (nativeId, keys) in keysByNative.entries.map(
      (e) => (e.key, e.value),
    )) {
      // Tombstones retain their identities forever. A collision with an
      // *inactive* record must not block a live record forever: ownership
      // is established by the actual payload, not the numeric ID alone.
      final matches = byNative[nativeId] ?? const [];
      final active = keys.where((key) => intents[key]!.due != null).toList();
      if (matches.length > 1) {
        blocked.addAll(keys);
        continue;
      }
      if (matches.isNotEmpty) {
        final owners = keys
            .where((key) => intents[key]!.owns(matches.single.payload))
            .toList();
        if (owners.length != 1) {
          blocked.addAll(active.isEmpty ? keys : active);
          continue;
        }
        existing[owners.single] = matches.single;
      }
      if (active.length > 1) {
        // Do not guess which independent live reminder to overwrite. The
        // exact owned stale request may be cancelled; others remain deferred.
        blocked.addAll(active);
      }
    }
    final candidates =
        intents.values
            .where(
              (intent) => intent.due != null && !blocked.contains(intent.key),
            )
            .toList()
          ..sort((a, b) {
            final due = a.due!.compareTo(b.due!);
            return due == 0 ? a.key.compareTo(b.key) : due;
          });
    // iOS keeps a limited number of scheduled requests. Reserve slots for
    // everything outside this manual snapshot, including ambiguous IDs.
    final capacity = _capacity;
    final reserved = pending.length - existing.length;
    final available = capacity == null
        ? candidates.length
        : math.max(0, capacity - reserved);
    final selected = {
      for (final intent in candidates.take(available)) intent.key: intent,
    };
    var deferred = candidates.length - selected.length;
    var cancelled = 0, scheduled = 0, unchanged = 0, failed = 0;
    final unchangedKeys = <String>{};
    for (final entry in existing.entries) {
      final desired = selected[entry.key];
      if (desired != null && entry.value.payload == desired.payload) {
        unchangedKeys.add(entry.key);
        unchanged++;
        continue;
      }
      await verify();
      final latest = (await _notifications.pendingAcademicRequests())
          .where((item) => item.id == entry.value.id)
          .toList();
      await verify();
      if (latest.isEmpty) continue;
      if (latest.length != 1 || latest.single.payload != entry.value.payload) {
        failed++;
        continue;
      }
      try {
        await _notifications.cancelAcademicReminder(entry.key);
        cancelled++;
      } catch (_) {
        failed++;
      }
      await verify();
    }
    // A failed cancellation makes the capacity estimate unsafe. Retry on the
    // next reconciliation with a fresh inventory; never evict another reminder.
    if (failed == 0) {
      for (final desired in selected.values) {
        if (unchangedKeys.contains(desired.key) ||
            !desired.due!.isAfter(_now())) {
          continue;
        }
        await verify();
        final latest = await _notifications.pendingAcademicRequests();
        await verify();
        final native = ClassSyncNotificationService.academicReminderNativeId(
          desired.key,
        );
        final current = latest.where((item) => item.id == native).toList();
        if (current.length == 1 && current.single.payload == desired.payload) {
          unchanged++;
          continue;
        }
        if (current.isNotEmpty) {
          failed++;
          break;
        }
        if (capacity != null && latest.length >= capacity) {
          // A separate imported reminder may have occupied a slot during
          // this reconciliation. Never evict it to finish this plan.
          deferred++;
          continue;
        }
        try {
          await _notifications.scheduleReconciledManualReminder(
            id: desired.key,
            title: desired.title!,
            scheduledAt: desired.due!,
            fingerprint: desired.fingerprint!,
          );
          scheduled++;
        } catch (_) {
          failed++;
          break;
        }
        await verify();
      }
    }
    await verify();
    final observed = await _notifications.pendingAcademicRequests();
    await verify();
    final checkedAt = _now().toUtc();
    var verified = true;
    for (final intent in intents.values.where(
      (intent) => !blocked.contains(intent.key),
    )) {
      final nativeId = ClassSyncNotificationService.academicReminderNativeId(
        intent.key,
      );
      final requests = observed.where((item) => item.id == nativeId).toList();
      final desired = selected[intent.key];
      if (desired != null && desired.due!.isAfter(checkedAt)) {
        if (requests.length != 1 ||
            requests.single.payload != desired.payload) {
          verified = false;
        }
      } else if (requests.any((item) => intent.owns(item.payload))) {
        verified = false;
      }
    }
    return ManualAcademicReminderResult(
      scheduled: scheduled,
      cancelled: cancelled,
      unchanged: unchanged,
      deferred: deferred,
      collisions: blocked.length,
      failed: failed,
      verified: verified,
    );
  }
}

class _Intent {
  const _Intent(this.key, {this.title, this.due, this.fingerprint});
  factory _Intent.fromRecord(
    AcademicSnapshotRecord record, {
    required bool enabled,
    required DateTime now,
  }) {
    final key = ManualAcademicSnapshotCodec.keyFor(record);
    final groups = record.resolvedGroups;
    if (!enabled || groups == null) return _Intent(key);
    final minutes = groups['reminder']!['minutes'] as int?;
    if (minutes == null) return _Intent(key);
    final due = DateTime.parse(
      groups['schedule']!['start'] as String,
    ).subtract(Duration(minutes: minutes)).toUtc();
    if (!due.isAfter(now)) return _Intent(key);
    final title = groups['label']!['title'] as String;
    final fingerprint = sha256
        .convert(utf8.encode(jsonEncode([key, title, due.toIso8601String()])))
        .toString();
    return _Intent(key, title: title, due: due, fingerprint: fingerprint);
  }
  final String key;
  final String? title, fingerprint;
  final DateTime? due;
  String get _legacy => 'academic:2:$key';
  String? get payload =>
      fingerprint == null ? null : '$_legacy:v1:$fingerprint';
  bool owns(String? payload) {
    if (payload == _legacy) return true;
    if (payload == null || !payload.startsWith('$_legacy:v1:')) return false;
    return RegExp(
      r'^[0-9a-f]{64}$',
    ).hasMatch(payload.substring(_legacy.length + 4));
  }
}
