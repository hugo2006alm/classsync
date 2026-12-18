import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/features/sync/lecture_connectivity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/lecture_design_preview.dart';

void main() {
  testWidgets(
    'wide queue keeps its selection and opens the reader by keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = sampleLectureContainer();
      addTearDown(container.dispose);
      container.read(routerProvider).go('/sync');
      await tester.pumpWidget(sampleLectureApp(container));
      await tester.pumpAndSettle();

      expect(find.text('Lecture queue'), findsOneWidget);
      expect(find.text('Confirm the class'), findsOneWidget);
      await tester.tap(find.text('Ready to study (2)'));
      await tester.pumpAndSettle();
      final ready = find.text('Breadth-first search');
      expect(ready, findsOneWidget);
      final readyContext = tester.element(ready);
      for (
        var index = 0;
        index < 30 && !Focus.of(readyContext).hasPrimaryFocus;
        index++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(Focus.of(readyContext).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('Lecture queue'), findsOneWidget);
      expect(find.text('Summary on this device'), findsOneWidget);
      expect(find.text('Transcript on this device'), findsOneWidget);
      await tester.tap(find.text('Read transcript'));
      await tester.pumpAndSettle();
      final close = find.byTooltip('Close transcript');
      expect(close, findsOneWidget);
      expect(
        find.textContaining(sampleLines.first, findRichText: true),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(close, findsNothing);
      expect(find.text('Summary on this device'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('compact dark layout keeps actions visible at large text sizes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = sampleLectureContainer(offline: true);
    addTearDown(container.dispose);
    final router = container.read(routerProvider)..go('/sync');
    await tester.pumpWidget(
      sampleLectureApp(container, mode: ThemeMode.dark, textScale: 2),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Offline.'), findsOneWidget);
    expect(tester.takeException(), isNull);

    router.go('/sync/review');
    await tester.pumpAndSettle();
    expect(find.text('Lecture queue'), findsNothing);
    expect(find.text('Confirm the class'), findsOneWidget);
    final choose = find.text('Choose another class');
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.text('Active class'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    router.go('/sync/remote');
    await tester.pumpAndSettle();
    expect(find.text('Status synced from another device'), findsOneWidget);
    expect(find.text('Transcript not stored on this device'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Read from Fireflies'),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('Read transcript'), findsNothing);
    final library = find.text('Read in Library');
    await tester.ensureVisible(library);
    await tester.tap(library);
    await tester.pumpAndSettle();
    expect(find.text('This Notion page has no content yet.'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Status synced from another device'), findsOneWidget);

    router.go('/sync/failed');
    await tester.pumpAndSettle();
    expect(find.text('Processing failed'), findsOneWidget);
    expect(find.text('Retry lecture'), findsOneWidget);
    router.go('/sync/working');
    await tester.pumpAndSettle();
    expect(find.text('Writing the summary'), findsOneWidget);
    expect(find.text('Retry lecture'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('empty queue offers an import without requiring a network', (
    tester,
  ) async {
    final container = sampleLectureContainer(jobs: [], offline: true);
    addTearDown(container.dispose);
    container.read(routerProvider).go('/sync');
    await tester.pumpWidget(sampleLectureApp(container));
    await tester.pumpAndSettle();
    expect(find.text('No transcripts discovered yet'), findsOneWidget);
    await tester.tap(find.text('Import transcript'));
    await tester.pumpAndSettle();
    expect(find.text('Queue import'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('No transcripts discovered yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('connection indicator is independent of queued lecture state', (
    tester,
  ) async {
    final container = sampleLectureContainer();
    addTearDown(container.dispose);
    container.read(routerProvider).go('/sync');
    await tester.pumpWidget(sampleLectureApp(container));
    await tester.pumpAndSettle();
    expect(container.read(lectureOfflineProvider).value, isFalse);
    expect(find.textContaining('Offline.'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
