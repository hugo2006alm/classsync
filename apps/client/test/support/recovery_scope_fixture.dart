import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/l10n/classsync_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> mountRecoveryScope(
  WidgetTester t,
  ProviderContainer container,
  Locale locale,
  Widget child,
) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(320, 568);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ClassSyncTheme.light(),
        locale: locale,
        supportedLocales: classSyncSupportedLocales,
        localizationsDelegates: classSyncLocalizationDelegates,
        builder: (context, body) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: body!,
        ),
        home: Scaffold(body: child),
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> showRecoveryScope(WidgetTester t, Finder finder) async {
  expect(finder, findsOneWidget);
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  // Text may extend beyond the viewport at large text size, but there must
  // be a readable portion after scrolling, and the route must not overflow.
  expect(
    t.getRect(finder).intersect(Offset.zero & const Size(320, 568)).height,
    greaterThan(0),
  );
  expect(t.takeException(), isNull);
}

Future<void> tapRecoveryScope(WidgetTester t, Finder finder) async {
  await showRecoveryScope(t, finder);
  await t.tap(finder);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}
