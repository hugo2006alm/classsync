import 'dart:io';

import 'package:classsync/app/router/app_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/lecture_design_preview.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(size: Size(1440, 960)),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
  final container = sampleLectureContainer(offline: null);
  container.read(routerProvider).go('/sync');
  runApp(sampleLectureApp(container, mode: ThemeMode.system));
}
