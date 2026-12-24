import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/classes/classes_screen.dart';
import '../../features/classes/class_detail_screen.dart';
import '../../features/overview/overview_screen.dart';
import '../../features/library/library_screen.dart';
import '../../features/academic/academic_screen.dart';
import '../../features/settings/academic_only_settings.dart';
import '../../core/providers.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/sync/job_detail_screen.dart';
import '../../features/sync/sync_screen.dart';
import '../shell/adaptive_app_shell.dart';

final _shellNavigatorKey = GlobalKey<NavigatorState>();
final rootNavigatorKey = GlobalKey<NavigatorState>();

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/overview',
    redirect: (context, state) {
      final uri = state.uri;
      if (uri.scheme == 'classsync') {
        if (uri.host == 'timetable' &&
            uri.userInfo.isEmpty &&
            !uri.hasPort &&
            uri.path == '/academic') {
          return '/academic?section=0';
        }
        return '/overview';
      }
      final localAcademicOnly =
          ref.read(settingsProvider).valueOrNull?.isLocalAcademicOnly ?? false;
      if (localAcademicOnly &&
          uri.path != '/academic' &&
          uri.path != '/settings') {
        return '/academic';
      }
      return null;
    },
    routes: [
      ShellRoute(
        navigatorKey: _shellNavigatorKey,
        builder: (context, state, child) => Consumer(
          builder: (context, ref, _) => AdaptiveAppShell(
            location: state.uri.path,
            localAcademicOnly: ref.watch(
              settingsProvider.select(
                (value) => value.valueOrNull?.isLocalAcademicOnly ?? false,
              ),
            ),
            onNavigate: (path) {
              _shellNavigatorKey.currentState?.popUntil(
                (route) => route.isFirst,
              );
              context.go(path);
            },
            child: child,
          ),
        ),
        routes: [
          GoRoute(
            path: '/overview',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: OverviewScreen()),
          ),
          GoRoute(
            path: '/classes',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: ClassesScreen()),
            routes: [
              GoRoute(
                path: ':subjectId',
                pageBuilder: (context, state) => NoTransitionPage(
                  key: state.pageKey,
                  child: ClassDetailScreen(
                    subjectId: state.pathParameters['subjectId']!,
                  ),
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/academic',
            pageBuilder: (context, state) => NoTransitionPage(
              child: AcademicScreen(
                initialSection:
                    int.tryParse(state.uri.queryParameters['section'] ?? '') ??
                    0,
              ),
            ),
          ),
          ShellRoute(
            builder: (context, state, child) => SyncWorkspace(
              jobId: state.pathParameters['jobId'],
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/sync',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: SyncLanding()),
                routes: [
                  GoRoute(
                    path: ':jobId',
                    pageBuilder: (context, state) {
                      final jobId = state.pathParameters['jobId']!;
                      return NoTransitionPage(
                        key: state.pageKey,
                        child: JobDetailScreen(
                          key: ValueKey(jobId),
                          jobId: jobId,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/library',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: LibraryScreen()),
            routes: [
              GoRoute(
                path: ':pageId',
                builder: (context, state) => LibraryDetailScreen(
                  pageId: state.pathParameters['pageId']!,
                  title: state.uri.queryParameters['title'] ?? 'Lecture notes',
                  notionUrl: state.uri.queryParameters['url'],
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => NoTransitionPage(
              child: Consumer(
                builder: (context, ref, _) {
                  final localAcademicOnly = ref.watch(
                    settingsProvider.select(
                      (value) =>
                          value.valueOrNull?.isLocalAcademicOnly ?? false,
                    ),
                  );
                  return localAcademicOnly
                      ? const AcademicOnlySettingsScreen()
                      : const SettingsScreen();
                },
              ),
            ),
          ),
        ],
      ),
    ],
  );
  ref.listen(
    settingsProvider.select((value) => value.valueOrNull?.isLocalAcademicOnly),
    (_, _) => router.refresh(),
  );
  ref.onDispose(router.dispose);
  return router;
});
