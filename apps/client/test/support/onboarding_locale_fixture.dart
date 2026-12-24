import 'package:classsync/features/setup/setup_wizard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'academic_only_fixture.dart';

Future<void> mountOnboarding(
  WidgetTester t,
  AcademicOnlyFixture f, {
  Locale locale = const Locale('pt', 'PT'),
  Size size = const Size(320, 568),
}) async {
  final dispatcher = t.binding.platformDispatcher;
  dispatcher.localesTestValue = [locale];
  dispatcher.textScaleFactorTestValue = 2;
  addTearDown(dispatcher.clearLocalesTestValue);
  addTearDown(dispatcher.clearTextScaleFactorTestValue);
  await f.pump(t);
  t.view.physicalSize = size;
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
  expect(find.byType(SetupWizard), findsOneWidget);
}

Future<void> tapOnboarding(WidgetTester t, Finder target) async {
  expect(target, findsOneWidget);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> enterOnboarding(WidgetTester t, String label, String value) async {
  final field = find.widgetWithText(TextField, label);
  expect(field, findsOneWidget);
  await t.ensureVisible(field);
  await t.pumpAndSettle();
  await t.enterText(field, value);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

void expectNoOnboardingEffects(AcademicOnlyFixture f) {
  expect(f.requests, isEmpty);
  expect(f.credentials.writes, isEmpty);
  expect(f.notifications.requests, 0);
}

Future<void> loadOnboardingFonts() async {
  for (final (name, path) in [
    ('Manrope', 'assets/fonts/Manrope-Variable.ttf'),
    ('Fraunces', 'assets/fonts/Fraunces-Variable.ttf'),
    ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
  ]) {
    await (FontLoader(name)..addFont(rootBundle.load(path))).load();
  }
}
