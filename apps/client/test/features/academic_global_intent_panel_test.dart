import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/academic/manual_academic_workspace_controller.dart';
import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/academic/academic_user_intent.dart';
import 'package:classsync/features/academic/academic_global_intent_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const owner = 'synthetic-account';
const kind = AcademicUserIntentType.academicUpdates;
final off = AcademicUserIntent.set(kind, 'portal', false);
final inherited = AcademicUserIntent.inherit(kind, 'portal');
ManualAcademicWorkspaceState state(
  AcademicSnapshot snapshot, {
  List<LegacyAcademicPreferenceCandidate> legacy = const [],
}) => ManualAcademicWorkspaceState(
  status: ManualAcademicWorkspaceStatus.ready,
  accountId: owner,
  legacyPreferences: legacy,
  view: ManualAcademicSyncView(
    checkpoint: AcademicSyncCheckpoint(
      writerId: 'a',
      snapshot: snapshot,
      confirmedRevision: 0,
      generation: 0,
    ),
    conflicts: const [],
    changedEvaluationKeys: const [],
  ),
);

class _Calls {
  AcademicUserIntent? saved, resolved;
  bool createOnly = false;
  LegacyAcademicPreferenceCandidate? imported;
}

Future<_Calls> _mount(
  WidgetTester tester,
  ManualAcademicWorkspaceState current, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final calls = _Calls();
  await tester.pumpWidget(
    MaterialApp(
      theme: ClassSyncTheme.dark(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: AcademicGlobalIntentPanel(
            state: current,
            busy: false,
            onSave: (intent, createOnly) {
              calls.saved = intent;
              calls.createOnly = createOnly;
            },
            onResolve: (intent) => calls.resolved = intent,
            onImport: (candidate) => calls.imported = candidate,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  testWidgets(
    'global source choice and reminder zero are explicit at mobile width',
    (tester) async {
      final calls = await _mount(tester, state(AcademicSnapshot.empty(owner)));
      await tester.tap(find.text('Account choices'));
      await tester.pumpAndSettle();
      expect(calls.saved, isNull);
      await tester.tap(find.byTooltip('Change Portal notice alerts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(calls.saved!.toJson(), off.toJson());
      await tester.tap(find.text('Reminder default'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Éxame');
      await tester.enterText(find.byType(TextField).last, '0');
      await tester.tap(find.text('Save choice'));
      await tester.pumpAndSettle();
      expect(calls.saved!.type, AcademicUserIntentType.evaluationTypeReminder);
      expect(calls.saved!.target, 'exame');
      expect(calls.saved!.value, 0);
      expect(calls.createOnly, true);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('conflicting preferences require deliberate selection', (
    tester,
  ) async {
    final base = AcademicSnapshot.empty(owner);
    final snapshot = base
        .editUserIntent(off, 'a')
        .merge(base.editUserIntent(inherited, 'b'));
    final calls = await _mount(
      tester,
      state(snapshot),
      size: const Size(320, 700),
    );
    expect(find.text('Account choices · 1 to review'), findsOneWidget);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'Keep selected choice');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Off'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(calls.resolved!.toJson(), off.toJson());
    expect(tester.takeException(), isNull);
  });
  testWidgets('import confirms local choice and scoped targets stay opaque', (
    tester,
  ) async {
    final scoped = AcademicUserIntent.set(
      AcademicUserIntentType.moodleCourseSubject,
      'a' * 64,
      'subject-a',
    );
    final snapshot = AcademicSnapshot.empty(owner).editUserIntent(scoped, 'a');
    final candidate = LegacyAcademicPreferenceCandidate(
      recordKey: 'manual:reminderPreference:updates:portalNotification',
      label: 'Local portal notice choice',
      intent: off,
    );
    final calls = await _mount(tester, state(snapshot, legacy: [candidate]));
    await tester.tap(find.text('Account choices'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('1 source-specific choices preserved'),
      findsOneWidget,
    );
    expect(find.textContaining('a' * 64), findsNothing);
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(calls.imported, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls.imported, isNull);
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import choice'));
    await tester.pumpAndSettle();
    expect(calls.imported, candidate);
    expect(tester.takeException(), isNull);
  });
}
