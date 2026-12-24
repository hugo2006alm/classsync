import 'dart:io';
import 'dart:async';
import 'core/academic/academic_account_guard.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
// Compatibility bridge for window_manager 0.6+: migrate to nativeapi separately.
import 'package:window_manager/legacy.dart';

import 'app/classsync_app.dart';
import 'app/router/app_router.dart';
import 'core/database/classsync_database.dart';
import 'core/integrations/portal/isep_portal_client.dart';
import 'core/notifications/classsync_notification_service.dart';
import 'core/providers.dart';
import 'domain/sync/sync_models.dart';
import 'platform/desktop/desktop_automation_service.dart';
import 'platform/desktop/desktop_launch.dart';
import 'platform/desktop/single_instance_service.dart';
import 'platform/mobile/background_sync.dart';
import 'platform/mobile/firebase_push_service.dart';
import 'platform/mobile/next_class_widget.dart';
import 'firebase_options.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!SingleInstanceService.acquire(
    activateExisting: !isDesktopStartup(arguments),
  )) {
    return;
  }
  final database = ClassSyncDatabase();
  await database.initialize();
  final settings = await database.readSettings();
  // A known local academic profile does not need lecture push registration.
  // Keep the existing bootstrap for unfinished/full setup; provider admission
  // is independently gated by the persisted setup and workspace mode.
  if (Platform.isAndroid && !settings.isLocalAcademicOnly) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.android);
    FirebaseMessaging.onBackgroundMessage(classSyncFirebaseBackgroundHandler);
  }
  if (Platform.isAndroid || Platform.isIOS) {
    NextClassWidget.observe(database);
  }
  final container = ProviderContainer(
    overrides: [databaseProvider.overrideWithValue(database)],
  );

  if (portalQaEnabled &&
      Platform.isWindows &&
      arguments.contains('--qa-portal-refresh')) {
    portalQaTraceActive = true;
    final trace = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}classsync-portal-qa.jsonl',
    );
    await trace.writeAsString('');
    unawaited(
      Future<void>(() async {
        try {
          final service = container.read(academicSyncServiceProvider);
          service.focusedSection = 3;
          await service.synchronize(
            onlyStages: {
              'enrollment',
              'exams',
              'absences',
              'formulas',
              'context',
              'grades',
            },
          );
          portalQaTrace('refresh_finished', const {});
        } catch (_) {
          portalQaTrace('refresh_aborted', const {});
        }
      }),
    );
  }

  if (Platform.isWindows || Platform.isMacOS) {
    // ignore: deprecated_member_use
    await windowManager.ensureInitialized();
    // ignore: deprecated_member_use
    const options = WindowOptions(
      size: Size(1280, 820),
      minimumSize: Size(720, 600),
      center: true,
      title: 'ClassSync',
    );
    // ignore: deprecated_member_use
    await windowManager.waitUntilReadyToShow(options, () async {
      if (shouldStartHidden(arguments, settings)) {
        // ignore: deprecated_member_use
        await windowManager.hide();
        // ignore: deprecated_member_use
        await windowManager.setSkipTaskbar(true);
      } else {
        // ignore: deprecated_member_use
        await windowManager.show();
        // ignore: deprecated_member_use
        await windowManager.focus();
      }
    });
    final desktop = DesktopAutomationService(
      container: container,
      database: database,
    );
    await desktop.initialize();
  }

  final notifications = container.read(notificationServiceProvider);
  final router = container.read(routerProvider);
  await notifications.initialize(
    onOpenJob: (payload) {
      if (payload.startsWith('academic:')) {
        final parts = payload.split(':');
        final section = parts.length >= 3 ? parts[1] : '0';
        final record = parts.length >= 3
            ? parts.skip(2).join(':')
            : parts.skip(1).join(':');
        router.go(
          '/academic?section=${Uri.encodeQueryComponent(section)}&record=${Uri.encodeQueryComponent(ClassSyncNotificationService.academicNavigationRecord(record))}',
        );
      } else {
        router.go('/sync/${Uri.encodeComponent(payload)}');
      }
    },
  );
  // The academic stream already rejects invalid records. Local maintenance
  // must not delay the first cached frame or block offline startup.
  await configureMobileBackgroundSync(settings);
  if (Platform.isAndroid && !settings.isLocalAcademicOnly) {
    await FirebasePushService(
      database: database,
      credentials: container.read(credentialStoreProvider),
      relay: container.read(relayClientProvider),
      onEvent: () => container
          .read(syncControllerProvider.notifier)
          .run(SyncReason.firefliesWebhook),
    ).initialize();
  }

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const ClassSyncApp(),
    ),
  );

  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(
      AcademicAccountGuard.exclusive(
        container.read(academicSyncServiceProvider).repairPortalCache,
      ).catchError((Object _) {
        /* The next refresh retries local maintenance. */
      }),
    );
  });

  if (settings.setupComplete &&
      settings.automaticSync &&
      settings.syncOnLaunch) {
    Future<void>.delayed(const Duration(seconds: 2), () {
      container
          .read(syncControllerProvider.notifier)
          .run(
            Platform.isWindows
                ? SyncReason.desktopStartup
                : SyncReason.appResume,
          );
    });
  }
}
