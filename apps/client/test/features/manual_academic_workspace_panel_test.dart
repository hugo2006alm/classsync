import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/academic/manual_academic_workspace_controller.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/academic/academic_user_intent.dart';
import 'package:classsync/features/academic/manual_academic_workspace_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const kind = AcademicSnapshotKind.manualGrade;
const id = 'manual-synthetic';
const owner = 'synthetic-owner';
const groups = <String, Map<String, Object?>>{
  'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
  'label': {'name': 'Project', 'assessmentLabel': null, 'academicYear': null},
  'mark': {'value': 10.0, 'weight': 0.4, 'minimum': null},
};
AcademicSnapshot base() => AcademicSnapshot.empty(
  owner,
).edit(kind: kind, id: id, writer: 'a', changes: groups);
AcademicSnapshot conflict({bool deleted = false}) {
  final b = base();
  final left = deleted
      ? b.remove(kind: kind, id: id, writer: 'a')
      : b.edit(
          kind: kind,
          id: id,
          writer: 'a',
          changes: {
            'mark': {...groups['mark']!, 'value': 12.0},
          },
        );
  return left.merge(
    b.edit(
      kind: kind,
      id: id,
      writer: 'b',
      changes: {
        'mark': {...groups['mark']!, 'value': 16.0},
      },
    ),
  );
}

ManualAcademicWorkspaceState ready(
  AcademicSnapshot snapshot, {
  bool canSync = false,
  ManualAcademicPreviewReminderStatus reminderStatus =
      ManualAcademicPreviewReminderStatus.unavailable,
}) => ManualAcademicWorkspaceState(
  status: ManualAcademicWorkspaceStatus.ready,
  accountId: owner,
  pending: true,
  canSync: canSync,
  reminderStatus: reminderStatus,
  view: ManualAcademicSyncView(
    checkpoint: AcademicSyncCheckpoint(
      writerId: 'a',
      snapshot: snapshot,
      confirmedRevision: 1,
      generation: 1,
    ),
    conflicts: snapshot.records.where((r) => r.conflictingGroups.isNotEmpty),
    changedEvaluationKeys: const [],
  ),
);

class _Controller implements ManualAcademicWorkspaceController {
  _Controller(this.state);
  ManualAcademicWorkspaceState state;
  int loads = 0,
      prepares = 0,
      syncs = 0,
      saves = 0,
      resolves = 0,
      restores = 0,
      deletes = 0,
      reminderChecks = 0,
      writerRecoveries = 0;
  Map<String, Map<String, Object?>>? lastGroups;
  bool fail = false, failSync = false;
  @override
  Future<ManualAcademicWorkspaceState> load() async {
    loads++;
    return state;
  }

  @override
  Future<ManualAcademicWorkspaceState> completeWriterRecovery(
    ManualAcademicWorkspaceState expected,
  ) async {
    writerRecoveries++;
    return state = ready(expected.view!.checkpoint.snapshot);
  }

  @override
  Future<ManualAcademicWorkspaceState> reconcileLocalReminders(
    ManualAcademicWorkspaceState expected,
  ) async {
    reminderChecks++;
    return state;
  }

  @override
  Future<ManualAcademicWorkspaceState> prepare(
    ManualAcademicWorkspaceState expected,
  ) async {
    prepares++;
    return state;
  }

  @override
  Future<ManualAcademicWorkspaceState> syncNow(
    ManualAcademicWorkspaceState expected,
  ) async {
    syncs++;
    if (failSync) throw StateError('synthetic transient sync failure');
    return state;
  }

  @override
  Future<ManualAcademicWorkspaceState> save({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    String? id,
    required Map<String, Map<String, Object?>> groups,
  }) async {
    saves++;
    lastGroups = groups;
    if (fail) throw const FormatException('sensitive account detail');
    return state;
  }

  @override
  Future<ManualAcademicWorkspaceState> resolve({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
    required Map<String, Map<String, Object?>> selections,
  }) async {
    resolves++;
    lastGroups = selections;
    final snapshot = state.view!.checkpoint.snapshot.edit(
      kind: kind,
      id: id,
      writer: 'a',
      changes: selections,
      resolveConflict: true,
    );
    return state = ready(snapshot);
  }

  @override
  Future<ManualAcademicWorkspaceState> restoreDeleted({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
    required Map<String, Map<String, Object?>> groups,
  }) async {
    restores++;
    lastGroups = groups;
    return state;
  }

  @override
  Future<ManualAcademicWorkspaceState> keepDeleted({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
  }) async {
    deletes++;
    return state;
  }

  @override
  Future<ManualAcademicWorkspaceState> saveGlobalIntent({
    required ManualAcademicWorkspaceState expected,
    required AcademicUserIntent intent,
    bool createOnly = false,
  }) async => state;
  @override
  Future<ManualAcademicWorkspaceState> resolveGlobalIntent({
    required ManualAcademicWorkspaceState expected,
    required AcademicUserIntent selected,
  }) async => state;
  @override
  Future<ManualAcademicWorkspaceState> importLegacyPreference({
    required ManualAcademicWorkspaceState expected,
    required LegacyAcademicPreferenceCandidate candidate,
  }) async => state;
  @override
  Future<ManualAcademicWorkspaceState> remove({
    required ManualAcademicWorkspaceState expected,
    required AcademicSnapshotKind kind,
    required String id,
  }) async {
    deletes++;
    return state;
  }
}

Future<void> _mount(
  WidgetTester tester,
  _Controller controller,
  Size size, {
  bool? notificationsEnabled,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ClassSyncTheme.dark(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ManualAcademicWorkspacePanel(
            controller: controller,
            notificationsEnabled: notificationsEnabled,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('explicit conflict choice at width ${size.width}', (
      tester,
    ) async {
      final controller = _Controller(ready(conflict()));
      await _mount(tester, controller, size);
      expect(controller.loads, 1);
      expect(controller.syncs, 0);
      expect(find.text('1 record needs review'), findsOneWidget);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      final keep = find.widgetWithText(FilledButton, 'Keep selected changes');
      expect(tester.widget<FilledButton>(keep).onPressed, isNull);
      final choice = find.widgetWithText(
        ChoiceChip,
        'Version 2\nMark: 16.0/20\nWeight: 40.0%\nMinimum: Not set',
      );
      expect(choice, findsOneWidget);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(keep).onPressed, isNotNull);
      await tester.tap(keep);
      await tester.pumpAndSettle();
      expect(controller.resolves, 1);
      expect(controller.lastGroups!['mark']!['value'], 16);
      expect(find.text('1 record needs review'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'synthetic reminder review follows mount resume preferences and retry',
    (tester) async {
      final controller = _Controller(
        ready(
          base(),
          reminderStatus: ManualAcademicPreviewReminderStatus.needsCheck,
        ),
      );
      await _mount(
        tester,
        controller,
        const Size(390, 844),
        notificationsEnabled: true,
      );
      expect(controller.reminderChecks, 1);
      expect(
        find.text('Records saved · Reminder check pending'),
        findsOneWidget,
      );
      expect(controller.syncs, 0);
      await tester.tap(find.text('Check reminders'));
      await tester.pumpAndSettle();
      expect(controller.reminderChecks, 2);
      controller.state = ready(
        base(),
        reminderStatus: ManualAcademicPreviewReminderStatus.checked,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(controller.reminderChecks, 3);
      expect(find.text('Local reminder requests checked'), findsOneWidget);
      await _mount(
        tester,
        controller,
        const Size(390, 844),
        notificationsEnabled: false,
      );
      expect(controller.reminderChecks, 4);
      expect(controller.syncs, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('restored profile requires explicit adoption before commands', (
    tester,
  ) async {
    final original = ready(base());
    final controller = _Controller(
      ManualAcademicWorkspaceState(
        status: ManualAcademicWorkspaceStatus.needsWriterRecovery,
        accountId: owner,
        view: original.view,
      ),
    );
    await _mount(tester, controller, const Size(390, 844));
    expect(find.text('Review restored copy'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    expect(find.text('Grade'), findsNothing);
    expect(controller.writerRecoveries, 0);
    expect(controller.reminderChecks, 0);
    await tester.tap(find.text('Adopt restored copy'));
    await tester.pumpAndSettle();
    expect(controller.writerRecoveries, 1);
    expect(find.text('Grade'), findsOneWidget);
    expect(controller.syncs, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'resume reopens local reminder eligibility after a sync failure without retrying HTTP',
    (tester) async {
      final controller = _Controller(
        ready(
          base(),
          canSync: true,
          reminderStatus: ManualAcademicPreviewReminderStatus.needsCheck,
        ),
      );
      await _mount(tester, controller, const Size(390, 844));
      expect(controller.reminderChecks, 1);
      controller.failSync = true;
      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();
      expect(find.text('Reopen workspace'), findsOneWidget);
      expect(controller.syncs, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(controller.reminderChecks, 2);
      expect(controller.syncs, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'resume after error rechecks the current fixture rather than stale eligibility',
    (tester) async {
      final controller = _Controller(
        ready(
          base(),
          canSync: true,
          reminderStatus: ManualAcademicPreviewReminderStatus.needsCheck,
        ),
      );
      await _mount(tester, controller, const Size(390, 844));
      controller.failSync = true;
      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();
      controller.state = ManualAcademicWorkspaceState(
        status: ManualAcademicWorkspaceStatus.unpaired,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(controller.reminderChecks, 1);
      expect(controller.syncs, 1);
      expect(find.text('Check pairing'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('ready local review shows no sync action', (tester) async {
    final controller = _Controller(ready(base()));
    await _mount(tester, controller, const Size(390, 844));
    expect(find.text('Local preview · Sync unavailable'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    expect(controller.syncs, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('synthetic approved review only syncs on an explicit tap', (
    tester,
  ) async {
    final controller = _Controller(ready(base(), canSync: true));
    await _mount(tester, controller, const Size(390, 844));
    expect(find.text('Local preview · Sync unavailable'), findsNothing);
    expect(find.text('Sync now'), findsOneWidget);
    expect(controller.syncs, 0);
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(controller.syncs, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets('prepare/migration review require explicit tap, no network', (
    tester,
  ) async {
    final controller = _Controller(
      ManualAcademicWorkspaceState(
        status: ManualAcademicWorkspaceStatus.needsPreparation,
        accountId: owner,
      ),
    );
    await _mount(tester, controller, const Size(390, 844));
    expect(controller.prepares, 0);
    expect(find.text('Sync now'), findsNothing);
    controller.state = ManualAcademicWorkspaceState(
      status: ManualAcademicWorkspaceStatus.needsMigrationReview,
      accountId: owner,
      migrationIssues: const [
        ManualAcademicMigrationIssue(
          label: 'Synthetic legacy exercise',
          kindLabel: 'Manual evaluation',
        ),
      ],
    );
    await tester.tap(find.text('Prepare local records'));
    await tester.pumpAndSettle();
    expect(controller.prepares, 1);
    expect(find.text('Synthetic legacy exercise'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    expect(controller.syncs, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'deletion recovery demands deliberate choice and full missing fields',
    (tester) async {
      final controller = _Controller(ready(conflict(deleted: true)));
      await _mount(tester, controller, const Size(390, 844));
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      final restore = find.widgetWithText(FilledButton, 'Restore as new');
      expect(tester.widget<FilledButton>(restore).onPressed, isNull);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Keep deleted'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byType(ChoiceChip));
      await tester.pumpAndSettle();
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(find.text('Restore as a new record'), findsOneWidget);
      expect(controller.restores, 0);
      await tester.tap(find.text('Save manual record'));
      await tester.pumpAndSettle();
      expect(find.text('Required'), findsNWidgets(2));
      expect(controller.restores, 0);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'Synthetic subject',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Restored project',
      );
      await tester.tap(find.text('Save manual record'));
      await tester.pumpAndSettle();
      expect(controller.restores, 1);
      expect(controller.lastGroups!['mark']!['value'], 16);
      expect(controller.lastGroups!['label']!['name'], 'Restored project');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'grade validation distinguishes empty and zero; failed edit hides stale values',
    (tester) async {
      final controller = _Controller(ready(AcademicSnapshot.empty(owner)));
      await _mount(tester, controller, const Size(390, 844));
      await tester.tap(find.text('Grade'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Synthetic calculus');
      await tester.enterText(fields.at(1), 'Exercise');
      await tester.enterText(fields.at(2), '21');
      await tester.tap(find.text('Save manual record'));
      await tester.pumpAndSettle();
      expect(controller.saves, 0);
      await tester.enterText(fields.at(2), '0');
      controller.fail = true;
      await tester.tap(find.text('Save manual record'));
      await tester.pumpAndSettle();
      expect(controller.saves, 1);
      expect(controller.lastGroups!['mark'], {
        'value': 0.0,
        'weight': null,
        'minimum': null,
      });
      expect(find.text('Reopen workspace'), findsOneWidget);
      expect(find.textContaining('sensitive account detail'), findsNothing);
      expect(find.text('Sync now'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('long conflict values stay readable on a narrow phone', (
    tester,
  ) async {
    final b = base();
    final a = b.edit(
      kind: kind,
      id: id,
      writer: 'a',
      changes: {
        'label': {
          'name': 'A' * 290,
          'assessmentLabel': 'B' * 290,
          'academicYear': null,
        },
      },
    );
    final c = b.edit(
      kind: kind,
      id: id,
      writer: 'b',
      changes: {
        'label': {
          'name': 'Different assessment',
          'assessmentLabel': null,
          'academicYear': null,
        },
      },
    );
    final controller = _Controller(ready(a.merge(c)));
    await _mount(tester, controller, const Size(320, 700));
    await tester.ensureVisible(find.text('Review'));
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(find.text('Choose saved changes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
