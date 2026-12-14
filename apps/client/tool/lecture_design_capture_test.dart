import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:classsync/app/router/app_router.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/lecture_design_preview.dart';

void main() {
  final output = Platform.environment['CLASSSYNC_DESIGN_CAPTURES'];
  if (output == null) return;

  for (final (name, size, mode, platform) in [
    ('desktop', const Size(1440, 960), ThemeMode.light, TargetPlatform.windows),
    ('phone', const Size(412, 892), ThemeMode.dark, TargetPlatform.android),
  ]) {
    testWidgets('$name fictional lecture captures', (tester) async {
      await tester.runAsync(() async {
        final fonts =
            jsonDecode(await rootBundle.loadString('FontManifest.json'))
                as List<dynamic>;
        for (final font in fonts) {
          final loader = FontLoader(font['family'] as String);
          for (final asset in font['fonts'] as List<dynamic>) {
            loader.addFont(rootBundle.load(asset['asset'] as String));
          }
          await loader.load();
        }
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final frame = GlobalKey();
      final container = sampleLectureContainer();
      addTearDown(container.dispose);
      final router = container.read(routerProvider)..go('/sync');
      await tester.pumpWidget(
        RepaintBoundary(
          key: frame,
          child: sampleLectureApp(container, mode: mode, captureFonts: true),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> capture(String screen) async {
        expect(tester.takeException(), isNull);
        final boundary =
            frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File('$output/$name-$screen.png');
          await file.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        });
      }

      await capture('queue');
      router.go('/sync/ready');
      await tester.pumpAndSettle();
      await capture('detail');
      await tester.tap(find.byTooltip('Open full transcript'));
      await tester.pumpAndSettle();
      await capture('reader');
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant({platform}));
  }
}
