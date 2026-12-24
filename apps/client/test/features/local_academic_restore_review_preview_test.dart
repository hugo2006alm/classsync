import 'dart:io';
import 'dart:ui' as ui;

import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:classsync/domain/academic/local_academic_restore_comparison.dart';
import 'package:classsync/domain/academic/local_academic_restore_decisions.dart';
import 'package:classsync/features/academic/local_academic_restore_review_preview.dart';
import 'package:classsync/l10n/classsync_localization.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _pt = Locale('pt', 'PT');
const _en = Locale('en');
const _evaluationKind = LocalAcademicRestoreKind.evaluation;
const _gradeKind = LocalAcademicRestoreKind.grade;
const _taskKind = LocalAcademicRestoreKind.task;
const _retain = LocalAcademicRestoreChoiceKind.retainTarget;
const _use = LocalAcademicRestoreChoiceKind.useIncoming;
const _add = LocalAcademicRestoreChoiceKind.addIncoming;
const _skip = LocalAcademicRestoreChoiceKind.skipIncoming;

final _day = DateTime.utc(2027, 1, 3, 10).toIso8601String();
final _nextDay = DateTime.utc(2027, 1, 4, 10).toIso8601String();
String _taskId(int number) =>
    'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

Map<String, Object?> _evaluation(String id) => {
  'id': id,
  'subjectName': 'Cadeira de exemplo',
  'subjectIdHint': 'synthetic-hint',
  'title': 'Avaliação de exemplo',
  'type': 'Evaluation',
  'startUtc': _day,
  'endUtc': null,
  'location': 'Sala A',
  'reminderMinutes': 0,
};

Map<String, Object?> _grade(String id) => {
  'id': id,
  'subjectName': 'Cadeira de exemplo',
  'subjectIdHint': null,
  'name': 'Teste de exemplo',
  'assessmentLabel': 'M1',
  'academicYear': '2026/27',
  'value': 12.5,
  'weight': 0.125,
  'minimum': 8.5,
};

Map<String, Object?> _task(int number) => {
  'id': _taskId(number),
  'title': 'Tarefa de exemplo $number',
  'subjectName': 'Cadeira de exemplo',
  'description': 'Descrição sintética, sem dados reais.',
  'dueAtUtc': _day,
  'status': 'pending',
};

LocalAcademicBackupPayload _payload({
  List<Object?> evaluations = const [],
  List<Object?> grades = const [],
  List<Object?> tasks = const [],
}) => LocalAcademicBackupPayload.fromJson({
  'format': LocalAcademicBackupPayload.format,
  'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
  'manualEvaluations': evaluations,
  'manualGrades': grades,
  'localTasks': tasks,
});

LocalAcademicRestoreBoundary _boundary({
  LocalAcademicRestoreScopeMarker? scope,
  bool eligible = true,
  Set<String> subjects = const {},
  Set<LocalAcademicRestoreIdentity> blocked = const {},
  int slots = 2,
}) => LocalAcademicRestoreBoundary(
  scope: scope ?? LocalAcademicRestoreScopeMarker(),
  eligibleLocalWorkspace: eligible,
  verifiedSubjectIds: subjects,
  blockedIdentities: blocked,
  availableAdditionSlots: slots,
);

class _Fixture {
  _Fixture()
    : target = _payload(
        evaluations: [_evaluation('e')],
        grades: [_grade('existing-grade')],
        tasks: [_task(1)],
      ),
      incoming = _payload(
        evaluations: [
          {
            ..._evaluation('e'),
            'startUtc': _nextDay,
            'location': 'Sala B',
            'subjectIdHint': 'synthetic-other-hint',
          },
        ],
        grades: [_grade('new-grade')],
        tasks: [_task(1), _task(2)],
      ),
      boundary = _boundary(
        subjects: {'synthetic-other-hint', 'verified-other'},
      );

  final LocalAcademicBackupPayload target;
  final LocalAcademicBackupPayload incoming;
  final LocalAcademicRestoreBoundary boundary;
  final labels = const {
    'synthetic-other-hint': 'Cadeira local A',
    'verified-other': 'Cadeira local B',
  };
}

Widget _app({
  required LocalAcademicBackupPayload target,
  required LocalAcademicBackupPayload incoming,
  required LocalAcademicRestoreBoundary boundary,
  Map<String, String> labels = const {},
  Locale locale = _pt,
  bool dark = false,
  double scale = 1,
  Key? previewKey,
}) => RepaintBoundary(
  key: const ValueKey('restore-preview-capture'),
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: classSyncSupportedLocales,
    localizationsDelegates: classSyncLocalizationDelegates,
    theme: dark ? ClassSyncTheme.dark() : ClassSyncTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: LocalAcademicRestoreReviewPreview(
      key: previewKey,
      target: target,
      incoming: incoming,
      boundary: boundary,
      verifiedSubjectLabels: labels,
    ),
  ),
);

void _size(WidgetTester t, Size size) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Finder _row(LocalAcademicRestoreKind kind, String id) =>
    find.byKey(ValueKey((kind, id)));
Finder _choice(
  LocalAcademicRestoreKind kind,
  String id,
  LocalAcademicRestoreChoiceKind choice,
) => find.byKey(ValueKey((kind, id, choice)));
Finder _subject(LocalAcademicRestoreKind kind, String id, String? target) =>
    find.byKey(ValueKey((kind, id, (target != null, target))));

Future<void> _tap(WidgetTester t, Finder target) async {
  if (target.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      target,
      220,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 60,
    );
  }
  expect(target, findsOneWidget);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

bool _focusWithin(WidgetTester t, Finder target) {
  if (target.evaluate().isEmpty) return false;
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) return false;
  final expected = t.element(target);
  var found = identical(focusContext, expected);
  if (!found) {
    focusContext.visitAncestorElements((element) {
      found = identical(element, expected);
      return !found;
    });
  }
  return found;
}

Future<void> _tabTo(WidgetTester t, Finder target) async {
  for (var index = 0; index < 30 && !_focusWithin(t, target); index++) {
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
  }
  expect(_focusWithin(t, target), isTrue);
}

Future<void> _capture(WidgetTester t, String name) async {
  expect(t.takeException(), isNull);
  final dir = Platform.environment['CLASSSYNC_RESTORE_PREVIEW_DIR'];
  if (dir == null) return;
  final render = t.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('restore-preview-capture')),
  );
  await t.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (name, path) in [
      ('Manrope', 'assets/fonts/Manrope-Variable.ttf'),
      ('Fraunces', 'assets/fonts/Fraunces-Variable.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(name)..addFont(rootBundle.load(path))).load();
    }
  });

  testWidgets(
    'PT-PT 320×568 200% explicit choices, error, actual fields and summary',
    (t) async {
      _size(t, const Size(320, 568));
      final f = _Fixture();
      final beforeTarget = f.target.toJson();
      final beforeIncoming = f.incoming.toJson();
      await t.pumpWidget(
        _app(
          target: f.target,
          incoming: f.incoming,
          boundary: f.boundary,
          labels: f.labels,
          scale: 2,
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Revisão da cópia'), findsOneWidget);
      expect(find.text('0 de 3 escolhas'), findsOneWidget);
      expect(find.text('1 registo existente preservado'), findsOneWidget);
      await _capture(t, 'pt-phone-200-initial');

      await _tap(t, find.text('Rever escolhas'));
      final error = find.text('Faltam 3 escolhas.');
      expect(error, findsOneWidget);
      final viewport = t.getRect(find.byType(CustomScrollView));
      final errorRect = t.getRect(error);
      expect(errorRect.top, greaterThanOrEqualTo(viewport.top - 1));
      expect(errorRect.bottom, lessThanOrEqualTo(viewport.bottom + 1));
      expect(
        find.ancestor(
          of: error,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      await _capture(t, 'pt-phone-200-unresolved');
      await _tap(t, find.text('Todos'));

      final conflict = _row(_evaluationKind, 'e');
      await _tap(
        t,
        find.descendant(
          of: conflict,
          matching: find.text('Ver todos os campos'),
        ),
      );
      expect(
        find.descendant(of: conflict, matching: find.text('Sala A')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: conflict, matching: find.text('Sala B')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: conflict,
          matching: find.text('synthetic-other-hint'),
        ),
        findsOneWidget,
      );
      await _tap(
        t,
        find.descendant(
          of: conflict,
          matching: find.text('Ver todos os campos'),
        ),
      );
      await _tap(t, _choice(_evaluationKind, 'e', _use));
      final subjectGroup = find.descendant(
        of: conflict,
        matching: find.byType(RadioGroup<(bool, String?)>),
      );
      expect(
        t.widget<RadioGroup<(bool, String?)>>(subjectGroup).groupValue,
        isNull,
      );
      // Exact equality with the incoming hint is never preselected.
      await _tap(t, _subject(_evaluationKind, 'e', 'synthetic-other-hint'));
      expect(t.widget<RadioGroup<(bool, String?)>>(subjectGroup).groupValue, (
        true,
        'synthetic-other-hint',
      ));
      await _tap(t, _choice(_evaluationKind, 'e', _retain));
      expect(subjectGroup, findsNothing);
      await _tap(t, _choice(_evaluationKind, 'e', _use));
      expect(
        t.widget<RadioGroup<(bool, String?)>>(subjectGroup).groupValue,
        isNull,
      );
      await _tap(t, _subject(_evaluationKind, 'e', null));
      await _tap(t, _choice(_gradeKind, 'new-grade', _add));
      await _tap(t, _subject(_gradeKind, 'new-grade', 'verified-other'));
      await _tap(t, _choice(_taskKind, _taskId(2), _skip));
      await _tap(t, find.text('Rever escolhas'));
      expect(find.text('Escolhas revistas'), findsOneWidget);
      expect(find.text('Nenhuma alteração aplicada.'), findsOneWidget);
      expect(find.text('Adicionar: 1'), findsOneWidget);
      expect(find.text('Usar o da cópia: 1'), findsOneWidget);
      expect(find.text('Ignorar: 1'), findsOneWidget);
      expect(find.text('Restaurar'), findsNothing);
      await _capture(t, 'pt-phone-200-summary');
      await _tap(t, find.text('Voltar às escolhas'));
      expect(find.text('3 de 3 escolhas'), findsOneWidget);
      await _tap(t, find.text('Cancelar'));
      expect(find.text('Revisão fechada'), findsOneWidget);
      expect(f.target.toJson(), beforeTarget);
      expect(f.incoming.toJson(), beforeIncoming);
    },
  );

  testWidgets(
    'normal PT phone review and deliberate subject selection visual',
    (t) async {
      _size(t, const Size(390, 844));
      final f = _Fixture();
      await t.pumpWidget(
        _app(
          target: f.target,
          incoming: f.incoming,
          boundary: f.boundary,
          labels: f.labels,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Revisão da cópia'), findsOneWidget);
      await _capture(t, 'pt-phone-normal-overview');
      await _tap(t, _choice(_evaluationKind, 'e', _use));
      await Scrollable.ensureVisible(
        t.element(find.text('Escolhe a associação da cadeira')),
        alignment: 0.45,
      );
      await t.pumpAndSettle();
      final subjectGroup = find.descendant(
        of: _row(_evaluationKind, 'e'),
        matching: find.byType(RadioGroup<(bool, String?)>),
      );
      expect(
        t.widget<RadioGroup<(bool, String?)>>(subjectGroup).groupValue,
        isNull,
      );
      await _capture(t, 'pt-phone-normal-subject');
      await _tap(t, find.text('Cancelar'));
      expect(find.text('Revisão fechada'), findsOneWidget);
    },
  );

  testWidgets('desktop EN dark actual review, keyboard selection and Escape', (
    t,
  ) async {
    _size(t, const Size(1280, 800));
    final f = _Fixture();
    await t.pumpWidget(
      _app(
        target: f.target,
        incoming: f.incoming,
        boundary: f.boundary,
        labels: f.labels,
        locale: _en,
        dark: true,
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Backup preview'), findsOneWidget);
    await _capture(t, 'en-desktop-dark-overview');
    final conflict = _row(_evaluationKind, 'e');
    await _tap(
      t,
      find.descendant(of: conflict, matching: find.text('View all fields')),
    );
    expect(
      find.descendant(of: conflict, matching: find.text('Sala A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: conflict, matching: find.text('Sala B')),
      findsOneWidget,
    );
    expect(find.textContaining('UTC'), findsWidgets);
    await _capture(t, 'en-desktop-dark-fields');
    await _tap(
      t,
      find.descendant(of: conflict, matching: find.text('View all fields')),
    );
    final retain = _choice(_evaluationKind, 'e', _retain);
    await _tabTo(t, retain);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    final choiceGroup = find.descendant(
      of: conflict,
      matching: find.byType(RadioGroup<LocalAcademicRestoreChoiceKind>),
    );
    expect(
      t
          .widget<RadioGroup<LocalAcademicRestoreChoiceKind>>(choiceGroup)
          .groupValue,
      _retain,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(
      t
          .widget<RadioGroup<LocalAcademicRestoreChoiceKind>>(choiceGroup)
          .groupValue,
      _use,
    );
    expect(find.text('Choose the subject association'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    expect(
      t
          .widget<RadioGroup<LocalAcademicRestoreChoiceKind>>(choiceGroup)
          .groupValue,
      _retain,
    );
    expect(find.text('Choose the subject association'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(
      t
          .widget<RadioGroup<LocalAcademicRestoreChoiceKind>>(choiceGroup)
          .groupValue,
      _use,
    );
    final unlinked = _subject(_evaluationKind, 'e', null);
    await _tabTo(t, unlinked);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    final subjectGroup = find.descendant(
      of: conflict,
      matching: find.byType(RadioGroup<(bool, String?)>),
    );
    expect(t.widget<RadioGroup<(bool, String?)>>(subjectGroup).groupValue, (
      false,
      null,
    ));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Review closed'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('desktop 200% and unsupported locale fallback, no overflow', (
    t,
  ) async {
    _size(t, const Size(1280, 800));
    final f = _Fixture();
    await t.pumpWidget(
      _app(
        target: f.target,
        incoming: f.incoming,
        boundary: f.boundary,
        labels: f.labels,
        scale: 2,
        locale: const Locale('fr'),
        dark: true,
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Backup preview'), findsOneWidget);
    await _tap(t, find.text('Review choices'));
    expect(find.text('3 choices remain.'), findsOneWidget);
    await _capture(t, 'en-desktop-200-dark-unresolved');
    await _tap(t, find.text('Cancel'));
    expect(find.text('Review closed'), findsOneWidget);
  });

  testWidgets(
    'stale same-classification target invalidates summary and restart clears choices',
    (t) async {
      _size(t, const Size(1000, 800));
      final f = _Fixture();
      Widget view(
        LocalAcademicBackupPayload target, {
        Map<String, String>? labels,
        LocalAcademicRestoreBoundary? boundary,
      }) => _app(
        target: target,
        incoming: f.incoming,
        boundary: boundary ?? f.boundary,
        labels: labels ?? f.labels,
        locale: _en,
      );
      await t.pumpWidget(view(f.target));
      await t.pumpAndSettle();
      await _tap(t, _choice(_evaluationKind, 'e', _retain));
      await _tap(t, _choice(_gradeKind, 'new-grade', _skip));
      await _tap(t, _choice(_taskKind, _taskId(2), _skip));
      await _tap(t, find.text('Review choices'));
      expect(find.text('Choices reviewed'), findsOneWidget);
      final newTarget = _payload(
        evaluations: [
          {..._evaluation('e'), 'location': 'Sala C'},
        ],
        grades: [_grade('existing-grade')],
        tasks: [_task(1)],
      );
      await t.pumpWidget(view(newTarget));
      await t.pumpAndSettle();
      expect(find.text('Choices reviewed'), findsNothing);
      expect(
        find.text('The data for this review changed. Compare again.'),
        findsOneWidget,
      );
      expect(find.text('Review choices'), findsNothing);
      await _tap(t, find.text('Compare again'));
      expect(find.text('0 of 3 choices'), findsOneWidget);
      expect(find.text('Choices reviewed'), findsNothing);
      await t.pumpWidget(
        view(
          newTarget,
          labels: {
            'synthetic-other-hint': 'New visible label',
            'verified-other': 'Cadeira local B',
          },
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.text('The data for this review changed. Compare again.'),
        findsOneWidget,
      );
      await t.pumpWidget(
        view(
          newTarget,
          labels: {
            'synthetic-other-hint': 'Ambiguous',
            'verified-other': 'Ambiguous',
          },
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.text(
          'This review is unavailable for the supplied workspace or subject list.',
        ),
        findsOneWidget,
      );
      expect(find.text('Review choices'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'blocked record, capacity and empty verified catalog remain explicit',
    (t) async {
      _size(t, const Size(420, 820));
      final target = _payload();
      final incoming = _payload(
        evaluations: [_evaluation('blocked'), _evaluation('new')],
        tasks: [_task(1)],
      );
      final boundary = _boundary(
        blocked: {(_evaluationKind, 'blocked')},
        slots: 1,
      );
      await t.pumpWidget(
        _app(
          target: target,
          incoming: incoming,
          boundary: boundary,
          locale: _en,
        ),
      );
      await t.pumpAndSettle();
      final blocked = _choice(_evaluationKind, 'blocked', _add);
      if (blocked.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          blocked,
          180,
          scrollable: find.byType(Scrollable).first,
        );
      }
      expect(
        t
            .widget<RadioListTile<LocalAcademicRestoreChoiceKind>>(blocked)
            .enabled,
        isFalse,
      );
      await _tap(t, _choice(_evaluationKind, 'blocked', _skip));
      await _tap(t, _choice(_evaluationKind, 'new', _add));
      expect(
        find.text('There are no verified subjects to link.'),
        findsOneWidget,
      );
      await _tap(t, _subject(_evaluationKind, 'new', null));
      await _tap(t, _choice(_taskKind, _taskId(1), _add));
      await _tap(t, find.text('Review choices'));
      expect(
        find.text(
          'Too many additions for the supplied limit. Change a choice.',
        ),
        findsOneWidget,
      );
      await _tap(t, _choice(_taskKind, _taskId(1), _skip));
      await _tap(t, find.text('Review choices'));
      expect(find.text('Choices reviewed'), findsOneWidget);
      expect(find.text('Add: 1'), findsOneWidget);
    },
  );

  testWidgets('2,000 identities are lazy and empty incoming only preserves', (
    t,
  ) async {
    _size(t, const Size(1000, 800));
    final target = _payload(
      tasks: [for (var i = 1001; i <= 2000; i++) _task(i)],
    );
    final incoming = _payload(
      tasks: [for (var i = 1; i <= 1000; i++) _task(i)],
    );
    final boundary = _boundary(slots: 1000);
    await t.pumpWidget(
      _app(target: target, incoming: incoming, boundary: boundary, locale: _en),
    );
    await t.pumpAndSettle();
    expect(
      t
          .widget<SliverList>(find.byType(SliverList))
          .delegate
          .estimatedChildCount,
      2000,
    );
    expect(
      find
          .byType(RadioListTile<LocalAcademicRestoreChoiceKind>)
          .evaluate()
          .length,
      lessThan(30),
    );
    await _tap(t, find.text('Needs a choice'));
    expect(
      t
          .widget<SliverList>(find.byType(SliverList))
          .delegate
          .estimatedChildCount,
      1000,
    );
    await _tap(t, _choice(_taskKind, _taskId(1), _skip));
    expect(
      t
          .widget<SliverList>(find.byType(SliverList))
          .delegate
          .estimatedChildCount,
      999,
    );
    // The filter is in the scrollable header. Return to it rather than
    // searching further down the lazy list; re-enter the selected row.
    await t.drag(find.byType(CustomScrollView), const Offset(0, 1000));
    await t.pumpAndSettle();
    await _tap(t, find.text('All records'));
    expect(
      t
          .widget<SliverList>(find.byType(SliverList))
          .delegate
          .estimatedChildCount,
      2000,
    );
    final selected = _choice(_taskKind, _taskId(1), _skip);
    if (selected.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        selected,
        220,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await t.ensureVisible(selected);
    await t.pumpAndSettle();
    final selectedGroup = find.descendant(
      of: _row(_taskKind, _taskId(1)),
      matching: find.byType(RadioGroup<LocalAcademicRestoreChoiceKind>),
    );
    expect(
      t
          .widget<RadioGroup<LocalAcademicRestoreChoiceKind>>(selectedGroup)
          .groupValue,
      _skip,
    );
    // New standalone review of empty backup: no decision can remove target rows.
    await t.pumpWidget(
      _app(
        previewKey: const ValueKey('empty'),
        target: _payload(tasks: [_task(1)]),
        incoming: _payload(),
        boundary: _boundary(),
        locale: _en,
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('1 existing record preserved'), findsOneWidget);
    await _tap(t, find.text('Review choices'));
    expect(find.text('Choices reviewed'), findsOneWidget);
    expect(find.text('1 existing record preserved'), findsOneWidget);
    expect(find.text('Add: 0'), findsOneWidget);
  });

  testWidgets('dark 320×568 200% long field and many verified subject choices', (
    t,
  ) async {
    _size(t, const Size(320, 568));
    final target = _payload();
    final incoming = _payload(
      evaluations: [
        {
          ..._evaluation('new'),
          'title': 'Synthetic long heading · ' * 8,
          'location': 'Synthetic room description · ' * 7,
        },
      ],
    );
    final labels = {
      for (var index = 0; index < 7; index++)
        'subject-$index': 'Verified subject $index',
    };
    final boundary = _boundary(subjects: labels.keys.toSet(), slots: 1);
    await t.pumpWidget(
      _app(
        target: target,
        incoming: incoming,
        boundary: boundary,
        labels: labels,
        locale: _en,
        dark: true,
        scale: 2,
      ),
    );
    await t.pumpAndSettle();
    await _tap(t, find.text('Review choices'));
    expect(find.text('1 choice remains.'), findsOneWidget);
    final row = _row(_evaluationKind, 'new');
    await _tap(
      t,
      find.descendant(of: row, matching: find.text('View all fields')),
    );
    expect(find.text('Synthetic room description · ' * 7), findsOneWidget);
    await _tap(
      t,
      find.descendant(of: row, matching: find.text('View all fields')),
    );
    await _tap(t, _choice(_evaluationKind, 'new', _add));
    final dropdown = find.descendant(
      of: row,
      matching: find.byType(DropdownButton<(bool, String?)>),
    );
    expect(t.widget<DropdownButton<(bool, String?)>>(dropdown).value, isNull);
    await _tap(t, dropdown);
    // The menu itself is scrollable and offers exact candidates, no preselection.
    final matching = find.text('Link to “Verified subject 6”');
    if (matching.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        matching,
        120,
        scrollable: find.byType(Scrollable).last,
      );
    }
    final selected = matching.last;
    await t.ensureVisible(selected);
    await t.pumpAndSettle();
    await t.tap(selected);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    // Resolving an item removes it from the needs-choice filter. Re-enter
    // All and verify the actual selected target survived that transition.
    expect(dropdown, findsNothing);
    for (
      var index = 0;
      index < 6 && find.text('All records').hitTestable().evaluate().isEmpty;
      index++
    ) {
      await t.drag(find.byType(CustomScrollView), const Offset(0, 420));
      await t.pumpAndSettle();
    }
    await _tap(t, find.text('All records'));
    if (dropdown.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        dropdown,
        220,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await t.ensureVisible(dropdown);
    await t.pumpAndSettle();
    expect(t.widget<DropdownButton<(bool, String?)>>(dropdown).value, (
      true,
      'subject-6',
    ));
    await _tap(t, find.text('Review choices'));
    expect(find.text('Choices reviewed'), findsOneWidget);
    await _capture(t, 'en-phone-200-dark-summary');
  });

  testWidgets(
    'actual grade and task details preserve exact numbers, nulls and state',
    (t) async {
      _size(t, const Size(1280, 800));
      final target = _payload(
        grades: [
          {
            ..._grade('g'),
            'value': -0.0,
            'minimum': null,
            'subjectIdHint': 'old-hint',
          },
        ],
        tasks: [
          {..._task(1), 'description': '', 'status': 'dismissed'},
        ],
      );
      final incoming = _payload(
        grades: [
          {
            ..._grade('g'),
            'value': 0.0,
            'weight': 0.25,
            'subjectIdHint': 'new-hint',
          },
        ],
        tasks: [
          {..._task(1), 'status': 'completed', 'dueAtUtc': _nextDay},
        ],
      );
      await t.pumpWidget(
        _app(
          target: target,
          incoming: incoming,
          boundary: _boundary(),
          locale: _en,
        ),
      );
      await t.pumpAndSettle();
      final grade = _row(_gradeKind, 'g');
      await _tap(
        t,
        find.descendant(of: grade, matching: find.text('View all fields')),
      );
      for (final value in [
        '-0.0',
        '0.0',
        '0.125',
        '0.25',
        '12.5',
        '25.0',
        'old-hint',
        'new-hint',
        'Not set',
        'Assessment component',
        'M1',
      ]) {
        expect(
          find.descendant(of: grade, matching: find.text(value)),
          findsWidgets,
        );
      }
      await _tap(
        t,
        find.descendant(of: grade, matching: find.text('View all fields')),
      );
      final task = _row(_taskKind, _taskId(1));
      await _tap(
        t,
        find.descendant(of: task, matching: find.text('View all fields')),
      );
      for (final value in [
        'Empty',
        'Dismissed',
        'Completed',
        'Descrição sintética, sem dados reais.',
        _taskId(1),
      ]) {
        expect(
          find.descendant(of: task, matching: find.text(value)),
          findsWidgets,
        );
      }
      expect(t.takeException(), isNull);
    },
  );

  for (final locale in [_en, _pt]) {
    for (final useDropdown in [false, true]) {
      testWidgets(
        'reserved verified label ${locale.languageCode} ${useDropdown ? 'dropdown' : 'radio'} stays unambiguous through locale switch',
        (t) async {
          _size(t, const Size(320, 568));
          final target = _payload();
          final incoming = _payload(evaluations: [_evaluation('e')]);
          String unlinked(Locale language) => language.languageCode == 'pt'
              ? 'Manter sem associação'
              : 'Leave unlinked';
          String linked(Locale language, String label) =>
              language.languageCode == 'pt'
              ? 'Associar a «$label»'
              : 'Link to “$label”';
          final reserved = unlinked(locale);
          final labels = {
            'unique-id': reserved,
            if (useDropdown)
              for (var index = 0; index < 6; index++)
                'other-$index': 'Synthetic option $index',
          };
          final boundary = _boundary(subjects: labels.keys.toSet(), slots: 1);
          Widget view(Locale language) => _app(
            target: target,
            incoming: incoming,
            boundary: boundary,
            labels: labels,
            locale: language,
            scale: 2,
            dark: useDropdown,
          );
          await t.pumpWidget(view(locale));
          await t.pumpAndSettle();
          await _tap(t, _choice(_evaluationKind, 'e', _add));
          final row = _row(_evaluationKind, 'e');
          final radios = find.descendant(
            of: row,
            matching: find.byType(RadioGroup<(bool, String?)>),
          );
          final dropdown = find.descendant(
            of: row,
            matching: find.byType(DropdownButton<(bool, String?)>),
          );

          Future<void> chooseMenu(String label) async {
            await _tap(t, dropdown);
            final matching = find.text(label);
            if (matching.evaluate().isEmpty) {
              await t.scrollUntilVisible(
                matching,
                100,
                scrollable: find.byType(Scrollable).last,
              );
            }
            final item = matching.last;
            await t.ensureVisible(item);
            await t.pumpAndSettle();
            await t.tap(item);
            await t.pumpAndSettle();
            expect(t.takeException(), isNull);
          }

          if (useDropdown) {
            final widget = t.widget<DropdownButton<(bool, String?)>>(dropdown);
            expect(widget.value, isNull);
            final optionLabels = widget.items!
                .map((item) => (item.child as Text).data)
                .toList();
            // The displayed menu must distinguish the two actions, even when
            // the verified target is literally named like the unlinked action.
            expect(
              optionLabels.where((label) => label == reserved),
              hasLength(1),
            );
            expect(
              optionLabels.where((label) => label == linked(locale, reserved)),
              hasLength(1),
            );
            await chooseMenu(linked(locale, reserved));
            expect(t.widget<DropdownButton<(bool, String?)>>(dropdown).value, (
              true,
              'unique-id',
            ));
          } else {
            expect(
              t.widget<RadioGroup<(bool, String?)>>(radios).groupValue,
              isNull,
            );
            expect(
              find.descendant(of: row, matching: find.text(reserved)),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: row,
                matching: find.text(linked(locale, reserved)),
              ),
              findsOneWidget,
            );
            await Scrollable.ensureVisible(
              t.element(
                find.descendant(
                  of: row,
                  matching: find.text(linked(locale, reserved)),
                ),
              ),
              alignment: 0.6,
            );
            await t.pumpAndSettle();
            await _capture(
              t,
              '${locale.languageCode}-phone-200-reserved-subject',
            );
            await _tap(t, _subject(_evaluationKind, 'e', 'unique-id'));
            expect(t.widget<RadioGroup<(bool, String?)>>(radios).groupValue, (
              true,
              'unique-id',
            ));
          }

          final otherLocale = locale == _en ? _pt : _en;
          await t.pumpWidget(view(otherLocale));
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          if (useDropdown) {
            final widget = t.widget<DropdownButton<(bool, String?)>>(dropdown);
            expect(widget.value, (true, 'unique-id'));
            final optionLabels = widget.items!
                .map((item) => (item.child as Text).data)
                .toList();
            expect(
              optionLabels.where((label) => label == unlinked(otherLocale)),
              hasLength(1),
            );
            expect(
              optionLabels.where(
                (label) => label == linked(otherLocale, reserved),
              ),
              hasLength(1),
            );
            await chooseMenu(unlinked(otherLocale));
            expect(t.widget<DropdownButton<(bool, String?)>>(dropdown).value, (
              false,
              null,
            ));
          } else {
            expect(t.widget<RadioGroup<(bool, String?)>>(radios).groupValue, (
              true,
              'unique-id',
            ));
            expect(
              find.descendant(
                of: row,
                matching: find.text(unlinked(otherLocale)),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: row,
                matching: find.text(linked(otherLocale, reserved)),
              ),
              findsOneWidget,
            );
            await _tap(t, _subject(_evaluationKind, 'e', null));
            expect(t.widget<RadioGroup<(bool, String?)>>(radios).groupValue, (
              false,
              null,
            ));
          }
        },
      );
    }
  }

  test(
    'shared pure recheck and original validator reject same stale data/boundary',
    () {
      final f = _Fixture();
      final changed = _payload(
        evaluations: [
          {..._evaluation('e'), 'location': 'Sala C'},
        ],
        grades: [_grade('existing-grade')],
        tasks: [_task(1)],
      );
      final choices = [
        const LocalAcademicRestoreChoice(
          kind: _evaluationKind,
          id: 'e',
          choice: _retain,
        ),
        const LocalAcademicRestoreChoice(
          kind: _gradeKind,
          id: 'new-grade',
          choice: _skip,
        ),
        LocalAcademicRestoreChoice(
          kind: _taskKind,
          id: _taskId(2),
          choice: _skip,
        ),
      ];
      void preflight(
        LocalAcademicBackupPayload current,
        LocalAcademicRestoreBoundary boundary,
      ) => LocalAcademicRestoreReviewedChoices.requireCurrentReview(
        reviewedTarget: f.target,
        reviewedIncoming: f.incoming,
        reviewedBoundary: f.boundary,
        recheckedTarget: current,
        recheckedIncoming: f.incoming,
        recheckedBoundary: boundary,
      );
      LocalAcademicRestoreReviewedChoices validate(
        LocalAcademicBackupPayload current,
        LocalAcademicRestoreBoundary boundary,
      ) => LocalAcademicRestoreReviewedChoices.validate(
        reviewedTarget: f.target,
        reviewedIncoming: f.incoming,
        reviewedBoundary: f.boundary,
        recheckedTarget: current,
        recheckedIncoming: f.incoming,
        recheckedBoundary: boundary,
        proposedChoices: choices,
      );
      expect(() => preflight(f.target, f.boundary), returnsNormally);
      expect(validate(f.target, f.boundary).choices, hasLength(3));
      for (final (current, boundary) in [
        (changed, f.boundary),
        (f.target, _boundary(subjects: f.boundary.verifiedSubjectIds)),
        (f.target, _boundary(scope: f.boundary.scope, subjects: {'different'})),
        (
          f.target,
          _boundary(
            scope: f.boundary.scope,
            subjects: f.boundary.verifiedSubjectIds,
            slots: 0,
          ),
        ),
      ]) {
        expect(() => preflight(current, boundary), throwsFormatException);
        expect(() => validate(current, boundary), throwsFormatException);
      }
    },
  );
}
