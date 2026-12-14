import 'dart:io';

import 'package:classsync/app/router/app_router.dart';
import 'package:material_ui/material_ui.dart';
// Compatibility bridge for window_manager 0.6+: migrate to nativeapi separately.
import 'package:window_manager/legacy.dart';

import '../test/support/lecture_design_preview.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    // ignore: deprecated_member_use
    await windowManager.ensureInitialized();
    // ignore: deprecated_member_use
    await windowManager.waitUntilReadyToShow(
      // ignore: deprecated_member_use
      const WindowOptions(size: Size(1440, 960)),
      () async {
        // ignore: deprecated_member_use
        await windowManager.show();
        // ignore: deprecated_member_use
        await windowManager.focus();
      },
    );
  }
  final container = sampleLectureContainer(offline: null);
  container.read(routerProvider).go('/sync');
  runApp(sampleLectureApp(container, mode: ThemeMode.system));
}
