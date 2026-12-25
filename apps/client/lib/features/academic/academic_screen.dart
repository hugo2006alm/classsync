import 'dart:convert';

import '../../core/integrations/moodle/moodle_client.dart'
    show MoodleAssignmentMark;

import 'dart:async';

import '../../l10n/classsync_localization.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:collection/collection.dart';
import 'package:uuid/uuid.dart';

import '../../core/providers.dart';
import '../../domain/academic/academic_hub_actions.dart';
import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/manual_grade_validation.dart';
import '../../domain/academic/academic_models.dart';
import '../../domain/academic/portal_record_validation.dart';
import '../../domain/academic/grade_roster_term.dart';
import '../../core/academic/academic_sync_service.dart';
import '../../core/integrations/portal/portal_edition_exam_calendar.dart';
import '../shared/page_frame.dart';
import 'academic_connections_dialog.dart';

import 'manual_academic_workspace_panel.dart';

part 'academic_reading.dart';

class AcademicScreen extends ConsumerStatefulWidget {
  const AcademicScreen({super.key, this.initialSection = 0});

  final int initialSection;

  @override
  ConsumerState<AcademicScreen> createState() => _AcademicScreenState();
}

class _AcademicScreenState extends ConsumerState<AcademicScreen> {
  late int _section =
      const {0, 1, 2, 3, 4, 5, 6}.contains(widget.initialSection)
      ? widget.initialSection
      : 0;
  late DateTime _weekStart = _startOfWeek(DateTime.now());
  _TimetableView? _timetableView;
  String? _lastVisit;

  @override
  void initState() {
    super.initState();
    ref.read(academicSyncServiceProvider).focusedSection = _section;
  }

  Future<void> _reloadCurrentSection() async {
    if (_section == 0) {
      await _reloadTimetableWindow(_weekStart);
      return;
    }
    final stages = academicStagesForSection(_section);
    if (stages.isEmpty) {
      ref.invalidate(academicRecordsProvider);
      return;
    }
    await ref.read(academicSyncServiceProvider).synchronize(onlyStages: stages);
  }

  Future<void> _reloadAll() async {
    final service = ref.read(academicSyncServiceProvider);
    await service.synchronize(timetableFrom: _weekStart);
  }

  Future<void> _reloadTimetableWindow(DateTime weekStart) async {
    final service = ref.read(academicSyncServiceProvider);
    await service.synchronize(
      onlyStages: const {'timetable'},
      timetableFrom: weekStart,
    );
  }

  void _requestVisibleSection(AcademicConnectionState? connections) {
    if (connections == null) return;
    final stages = academicStagesForSection(_section)
        .where(
          (stage) => stage == 'moodle'
              ? connections.moodleConfigured
              : connections.portalConfigured,
        )
        .toSet();
    if (stages.isEmpty) return;
    final week = _section == 0 ? _weekStart : null;
    final visit =
        '${stages.join(',')}:${week == null ? '' : academicWeekKey(week)}';
    ref.read(academicSyncServiceProvider).focusedWeek = week;
    if (_lastVisit == visit) return;
    _lastVisit = visit;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref
              .read(academicSyncServiceProvider)
              .synchronize(
                force: false,
                onlyStages: stages,
                timetableFrom: week,
              )
              .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final manualPreview = ref.watch(manualAcademicWorkspaceEnabledProvider);
    final settingsValue = ref.watch(settingsProvider);
    final integrationsEnabled =
        settingsValue.valueOrNull?.academicIntegrationsEnabled ?? false;
    if (settingsValue.hasValue &&
        !integrationsEnabled &&
        _section != 1 &&
        _section != 2) {
      _section = 1;
      ref.read(academicSyncServiceProvider).focusedSection = 1;
    }
    final recordsValue = ref.watch(academicRecordsProvider);
    final refresh =
        ref.watch(academicRefreshProvider).valueOrNull ??
        const AcademicRefreshState();
    final freshnessStage = switch (_section) {
      0 => 'timetable',
      1 => 'moodle',
      2 => 'examSchedule',
      3 => 'absences',
      4 => 'grades',
      5 => 'finance',
      6 => 'schoolCalendar',
      _ => null,
    };
    final statusKey = freshnessStage == 'timetable'
        ? academicWeekKey(_weekStart)
        : freshnessStage;
    final health = statusKey == null
        ? null
        : ref.watch(academicSectionHealthProvider(statusKey)).valueOrNull;
    final connections = ref.watch(academicConnectionStateProvider).valueOrNull;
    if (integrationsEnabled &&
        settingsValue.valueOrNull?.automaticSync == true) {
      _requestVisibleSection(connections);
    }
    return PageFrame(
      folio: AtlasFolio.academic,
      title: context.l10n.navAcademic,
      compactHeading: true,
      actions: [
        if (integrationsEnabled)
          OutlinedButton.icon(
            onPressed: () => showAcademicConnectionsDialog(context, ref),
            icon: const Icon(Icons.link_rounded),
            label: Text(context.l10n.academicConnections),
          ),
        if (integrationsEnabled)
          FilledButton.tonalIcon(
            onPressed: refresh.running ? null : _reloadCurrentSection,
            icon: refresh.running
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            label: Text(context.l10n.refreshSection),
          ),
      ],
      child: recordsValue.when(
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => EmptyState(
          icon: Icons.storage_rounded,
          title: context.l10n.academicCacheError,
          message: context.l10n.academicCacheHelp,
        ),
        data: (records) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (integrationsEnabled &&
                connections != null &&
                !connections.anyConfigured) ...[
              _Banner(
                icon: Icons.link_off_rounded,
                text:
                    'Connect ISEP to see your timetable and grades. Local tasks still work offline.',
              ),
              const SizedBox(height: 12),
            ],
            if (manualPreview) ...[
              ManualAcademicWorkspacePanel(
                controller: ref.watch(
                  manualAcademicWorkspaceControllerProvider,
                ),
                subjects:
                    ref.watch(activeSubjectsProvider).valueOrNull ?? const [],
                notificationsEnabled:
                    settingsValue.valueOrNull?.notificationsEnabled,
              ),
              const SizedBox(height: 8),
            ],
            _AcademicSectionNavigation(
              selected: _section,
              integrationsEnabled: integrationsEnabled,
              onSelected: (value) {
                ref.read(academicSyncServiceProvider).focusedSection = value;
                setState(() => _section = value);
              },
            ),
            const SizedBox(height: 8),
            if (integrationsEnabled &&
                (_section != 1 || connections?.moodleConfigured == true))
              Row(
                children: [
                  Expanded(
                    child: Text(
                      refresh.running &&
                              freshnessStage != null &&
                              (refresh.stage == null ||
                                  refresh.stage == 'Connecting to Portal' ||
                                  academicStagesForSection(
                                    _section,
                                  ).contains(refresh.stage))
                          ? 'Checking source…'
                          : health == null
                          ? 'Opening saved copy…'
                          : _healthLabel(health),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  _SourceDetails(
                    section: _section,
                    week: _weekStart,
                    running: refresh,
                    onReloadAll: _reloadAll,
                  ),
                ],
              ),
            const SizedBox(height: 8),
            switch (_section) {
              0 =>
                connections?.portalConfigured == false
                    ? _SourceSetupState(
                        source: 'ISEP Portal',
                        detail:
                            'Connect Portal to load your official schedule.',
                        onConnect: () =>
                            showAcademicConnectionsDialog(context, ref),
                      )
                    : _TimetableSection(
                        records: records,
                        weekStart: _weekStart,
                        view: _timetableView,
                        onWeekChanged: (value) =>
                            setState(() => _weekStart = value),
                        onViewChanged: (value) =>
                            setState(() => _timetableView = value),
                      ),
              1 => _TasksSection(records: records),
              2 => _EvaluationSection(
                records: records,
                subjects:
                    ref.watch(activeSubjectsProvider).valueOrNull ?? const [],
              ),
              3 =>
                connections?.portalConfigured == false
                    ? _SourceSetupState(
                        source: 'ISEP Portal',
                        detail: 'Connect Portal to load recorded absences.',
                        onConnect: () =>
                            showAcademicConnectionsDialog(context, ref),
                      )
                    : _AbsencesSection(records: records),
              4 =>
                connections?.portalConfigured == false &&
                        settingsValue.valueOrNull?.isLocalAcademicOnly != true
                    ? _SourceSetupState(
                        source: 'ISEP Portal',
                        detail:
                            'Connect Portal to load grades, history, and ECTS progress.',
                        onConnect: () =>
                            showAcademicConnectionsDialog(context, ref),
                      )
                    : _ProgressSection(
                        records: records,
                        subjects:
                            ref.watch(activeSubjectsProvider).valueOrNull ??
                            const [],
                      ),
              5 =>
                connections?.portalConfigured == false
                    ? _SourceSetupState(
                        source: 'ISEP Portal',
                        detail:
                            'Connect Portal to load tuition, fees, and payment deadlines.',
                        onConnect: () =>
                            showAcademicConnectionsDialog(context, ref),
                      )
                    : _FinanceSection(records: records),
              6 =>
                connections?.portalConfigured == false
                    ? _SourceSetupState(
                        source: 'ISEP Portal',
                        detail: 'Connect Portal to load the school calendar.',
                        onConnect: () =>
                            showAcademicConnectionsDialog(context, ref),
                      )
                    : _SchoolCalendarSection(records: records),
              _ => const SizedBox.shrink(),
            },
          ],
        ),
      ),
    );
  }
}

String _healthLabel(AcademicSectionHealth value) {
  final date = value.evidenceDate;
  return '${value.at(DateTime.now())}${date == null ? '' : ' · ${DateFormat.MMMd().add_Hm().format(date.toLocal())}'}';
}

class _SourceDetails extends ConsumerWidget {
  const _SourceDetails({
    required this.section,
    required this.week,
    required this.running,
    required this.onReloadAll,
  });
  final int section;
  final DateTime week;
  final AcademicRefreshState running;
  final VoidCallback onReloadAll;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const labels = {
      'timetable': 'Portal timetable',
      'examSchedule': 'Portal exam schedule',
      'examRegistrations': 'Portal registration list',
      'moodle': 'Moodle assignments',
      'absences': 'Portal attendance',
      'grades': 'Portal assessment grades',
      'history': 'Portal academic history',
      'enrollment': 'Portal enrolment',
      'formulas': 'Course assessment formulas',
      'context': 'Official course fiches',
      'finance': 'Portal tuition and fees',
      'schoolCalendar': 'Portal school calendar',
      'notices': 'Official electronic notices',
      'summaries': 'Official lesson summaries',
    };
    final stages = academicStagesForSection(section);
    final keys = [
      for (final stage in stages) stage == 'exams' ? 'examSchedule' : stage,
      if (stages.contains('exams')) 'examRegistrations',
      if (!stages.contains('notices')) 'notices',
      if (!stages.contains('summaries')) 'summaries',
    ];
    return IconButton(
      tooltip: 'Sources and freshness',
      icon: Badge(
        isLabelVisible: !running.running && running.errors.isNotEmpty,
        child: const Icon(Icons.info_outline_rounded),
      ),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .75,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                SectionHeader('Sources and freshness'),
                for (final key in keys)
                  Consumer(
                    builder: (context, ref, _) {
                      final connections = ref
                          .watch(academicConnectionStateProvider)
                          .valueOrNull;
                      final disconnected = key == 'moodle'
                          ? connections?.moodleConfigured == false
                          : connections?.portalConfigured == false;
                      final status = ref
                          .watch(
                            academicSectionHealthProvider(
                              key == 'timetable' ? academicWeekKey(week) : key,
                            ),
                          )
                          .valueOrNull;
                      return ListTile(
                        dense: true,
                        title: Text(labels[key] ?? key),
                        subtitle: Text(
                          disconnected
                              ? 'Not connected'
                              : status == null
                              ? 'Reading saved copy'
                              : _healthLabel(status),
                        ),
                      );
                    },
                  ),
                if (!running.running && running.errors.isNotEmpty)
                  ExpansionTile(
                    title: const Text('Refresh details'),
                    children: [
                      for (final error in running.errors)
                        ListTile(dense: true, title: Text(error)),
                    ],
                  ),
                TextButton.icon(
                  onPressed: running.running
                      ? null
                      : () {
                          Navigator.pop(context);
                          onReloadAll();
                        },
                  icon: const Icon(Icons.sync),
                  label: const Text('Refresh all sources'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AcademicSectionNavigation extends StatelessWidget {
  const _AcademicSectionNavigation({
    required this.selected,
    required this.onSelected,
    required this.integrationsEnabled,
  });
  final int selected;
  final ValueChanged<int> onSelected;
  final bool integrationsEnabled;
  static const primaryDestinations = [
    (0, Icons.view_week_rounded),
    (1, Icons.task_alt_rounded),
    (2, Icons.event_rounded),
  ];
  static const moreDestinations = [
    (3, Icons.fact_check_outlined),
    (6, Icons.date_range_rounded),
    (4, Icons.calculate_rounded),
    (5, Icons.account_balance_wallet_outlined),
  ];
  String _label(AppLocalizations strings, int section) => switch (section) {
    0 => strings.academicTimetable,
    1 => strings.academicTasks,
    2 => strings.academicEvaluations,
    3 => strings.academicAbsences,
    4 => strings.academicGradesProgress,
    5 => strings.academicFinance,
    6 => strings.academicSchoolCalendar,
    _ => throw StateError('Unknown academic destination: $section'),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selectedMore = moreDestinations
        .where((item) => item.$1 == selected)
        .firstOrNull;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final item in primaryDestinations)
          if (integrationsEnabled || item.$1 != 0)
            ChoiceChip(
              showCheckmark: false,
              avatar: Icon(item.$2, size: 18),
              label: Text(_label(context.l10n, item.$1)),
              selected: selected == item.$1,
              onSelected: (_) => onSelected(item.$1),
            ),
        if (integrationsEnabled)
          PopupMenuButton<int>(
            tooltip: context.l10n.moreAcademicSections,
            onSelected: onSelected,
            itemBuilder: (context) => [
              for (final item in moreDestinations)
                PopupMenuItem(
                  value: item.$1,
                  child: Row(
                    children: [
                      Icon(item.$2, size: 19),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_label(context.l10n, item.$1))),
                      if (selected == item.$1)
                        const Icon(Icons.check_rounded, size: 18),
                    ],
                  ),
                ),
            ],
            child: Chip(
              avatar: Icon(
                selectedMore?.$2 ?? Icons.more_horiz_rounded,
                size: 18,
              ),
              label: Text(
                selectedMore == null
                    ? context.l10n.more
                    : context.l10n.moreSectionLabel(
                        _label(context.l10n, selectedMore.$1),
                      ),
              ),
              backgroundColor: selectedMore == null
                  ? null
                  : scheme.secondaryContainer,
              side: BorderSide(
                color: selectedMore == null
                    ? scheme.outlineVariant
                    : scheme.secondary,
              ),
            ),
          ),
      ],
    );
  }
}

class _SourceSetupState extends StatelessWidget {
  const _SourceSetupState({
    required this.source,
    required this.detail,
    required this.onConnect,
  });
  final String source;
  final String detail;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.link_off_rounded,
    title: '$source is not configured',
    message: detail,
    action: FilledButton.icon(
      onPressed: onConnect,
      icon: const Icon(Icons.link_rounded),
      label: const Text('Open connections'),
    ),
  );
}

class _TasksSection extends ConsumerWidget {
  const _TasksSection({required this.records});
  final List<AcademicRecord> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localOnly = ref.watch(
      settingsProvider.select(
        (value) => value.valueOrNull?.isLocalAcademicOnly == true,
      ),
    );
    final now = DateTime.now();
    final recent = records
        .where(
          (r) =>
              r.kind == AcademicRecordKind.evaluation &&
              r.source == AcademicSource.moodle &&
              r.startsAt != null,
        )
        .toList();
    bool completed(AcademicRecord r) =>
        const {'submitted', 'graded'}.contains(r.payload['submissionState']) ||
        MoodleAssignmentMark.fromJson(r.payload['moodleMark']) != null;
    final upcoming =
        recent
            .where(
              (r) =>
                  !completed(r) &&
                  r.startsAt!.isAfter(now.subtract(const Duration(days: 1))),
            )
            .toList()
          ..sort((a, b) => a.startsAt!.compareTo(b.startsAt!));
    final finished = recent.where(completed).toList()
      ..sort((a, b) => b.startsAt!.compareTo(a.startsAt!));
    final courseNames = {
      for (final item in records)
        if (item.kind == AcademicRecordKind.moodleCourse &&
            item.source == AcademicSource.moodle &&
            item.title.trim().isNotEmpty)
          item.externalId: item.title.trim(),
    };
    final subjectNames = {
      for (final item
          in ref.watch(activeSubjectsProvider).valueOrNull ??
              <AcademicSubject>[])
        item.notionId: item.name,
    };
    final taskRecords = records
        .where((record) => record.kind == AcademicRecordKind.lectureTask)
        .toList();
    final kept = <AcademicRecord>[];
    final suggestions = <AcademicRecord>[];
    final archived = <AcademicRecord>[];
    for (final record in taskRecords) {
      final task = LectureTask.fromJson(record.payload);
      if (task.status != LectureTaskStatus.pending) {
        archived.add(record);
      } else if (task.sourceLectureId.isEmpty ||
          record.payload['userEdited'] == true ||
          record.payload['confirmedByUser'] == true) {
        kept.add(record);
      } else {
        suggestions.add(record);
      }
    }
    int byDate(AcademicRecord a, AcademicRecord b) =>
        (a.startsAt ?? DateTime(9999)).compareTo(b.startsAt ?? DateTime(9999));
    kept.sort(byDate);
    suggestions.sort(byDate);
    archived.sort((a, b) {
      final statusOrder =
          (a.payload['status'] == LectureTaskStatus.completed.name ? 0 : 1)
              .compareTo(
                b.payload['status'] == LectureTaskStatus.completed.name ? 0 : 1,
              );
      return statusOrder == 0 ? byDate(a, b) : statusOrder;
    });
    Widget task(AcademicRecord record) {
      final mark = MoodleAssignmentMark.fromJson(record.payload['moodleMark']);
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        title: Text(
          record.title,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              Text(
                courseNames[record.payload['courseId']?.toString()] ??
                    subjectNames[record.subjectId] ??
                    'Course not identified',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              Text(
                DateFormat.MMMEd().add_Hm().format(record.startsAt!.toLocal()),
              ),
              if (mark != null)
                Text(
                  'Moodle grade: ${_compactNumber(mark.value)} / ${_compactNumber(mark.maximum)}',
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
            ],
          ),
        ),
        onTap: () {
          final source = EvaluationEvent.fromJson(record.payload).provenance
              .where((entry) => entry.source == AcademicSource.moodle)
              .firstOrNull
              ?.url;
          if (source != null) {
            unawaited(ref.read(academicHubActionsProvider).openSource(source));
          }
        },
      );
    }

    final config = ref.watch(academicConnectionStateProvider).valueOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(context.l10n.upcomingTasks),
        if (localOnly)
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: () => _addLocalTask(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: Text(context.l10n.addLocalTask),
            ),
          ),
        if (upcoming.isEmpty && kept.isEmpty)
          Text(
            localOnly
                ? config?.moodleConfigured == true
                      ? context.l10n.localTasksMoodleEmpty
                      : context.l10n.localTasksConnectMoodle
                : config?.moodleConfigured == true
                ? 'No upcoming assignments in the saved Moodle copy.'
                : 'Connect Moodle to see official deadlines. Lecture suggestions stay separate.',
          ),
        for (final record in upcoming) task(record),
        if (finished.isNotEmpty)
          ExpansionTile(
            key: const PageStorageKey('moodle-finished-tasks'),
            title: Text('Submitted & graded (${finished.length})'),
            children: [for (final record in finished) task(record)],
          ),
        for (final record in kept) _TaskTile(record: record),
        if (suggestions.isNotEmpty)
          ExpansionTile(
            key: const ValueKey('lecture-suggestions'),
            title: Text('Lecture suggestions (${suggestions.length})'),
            subtitle: const Text('AI drafts; not Moodle deadlines'),
            children: [
              for (final record in suggestions)
                _TaskTile(record: record, suggestion: true),
            ],
          ),
        if (archived.isNotEmpty)
          ExpansionTile(
            title: Text('Completed and dismissed (${archived.length})'),
            children: [
              for (final record in archived) _TaskTile(record: record),
            ],
          ),
      ],
    );
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.record, this.suggestion = false});
  final bool suggestion;
  final AcademicRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = LectureTask.fromJson(record.payload);
    final manual =
        record.source == AcademicSource.manual && task.sourceLectureId.isEmpty;
    final completed = task.status == LectureTaskStatus.completed;
    final dismissed = task.status == LectureTaskStatus.dismissed;
    return ExpansionTile(
      leading: Icon(
        completed
            ? Icons.check_circle_rounded
            : dismissed
            ? Icons.cancel_outlined
            : !manual && task.needsReview
            ? Icons.help_outline_rounded
            : Icons.radio_button_unchecked_rounded,
      ),
      title: Text(
        task.title,
        style: TextStyle(
          decoration: completed || dismissed
              ? TextDecoration.lineThrough
              : null,
        ),
      ),
      subtitle: Text(
        [
          if (task.dueAt != null)
            DateFormat.yMMMd(
              _academicDateLocale(context),
            ).add_Hm().format(task.dueAt!),
          if (task.dueAt == null)
            manual ? context.l10n.noDeadline : context.l10n.noConfirmedDeadline,
          if (manual && task.subjectName?.isNotEmpty == true) task.subjectName!,
          if (suggestion && task.needsReview) 'Needs review',
        ].join(' · '),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      children: [
        if (!manual || task.description.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              task.description.isEmpty
                  ? task.supportingSegment
                  : task.description,
            ),
          ),
        if (!manual) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Evidence: “${task.supportingSegment}”${task.timestampSeconds == null ? '' : ' · ${task.timestampSeconds!.round()}s'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            if (suggestion)
              TextButton.icon(
                onPressed: () => _runTaskTileAction(
                  context,
                  () => ref
                      .read(academicHubActionsProvider)
                      .updateLectureTask(record, confirm: true),
                ),
                icon: const Icon(Icons.playlist_add_check_rounded),
                label: const Text('Keep task'),
              ),
            TextButton.icon(
              onPressed: () => _editTask(context, ref, record, task),
              icon: const Icon(Icons.edit_outlined),
              label: Text(context.l10n.editAction),
            ),
            TextButton.icon(
              onPressed: () => _runTaskTileAction(
                context,
                () => ref
                    .read(academicHubActionsProvider)
                    .updateLectureTask(
                      record,
                      status: completed
                          ? LectureTaskStatus.pending
                          : LectureTaskStatus.completed,
                    ),
              ),
              icon: Icon(completed ? Icons.undo_rounded : Icons.check_rounded),
              label: Text(
                completed
                    ? context.l10n.reopenAction
                    : context.l10n.completeAction,
              ),
            ),
            TextButton.icon(
              onPressed: () => _runTaskTileAction(
                context,
                () => ref
                    .read(academicHubActionsProvider)
                    .updateLectureTask(
                      record,
                      status: dismissed
                          ? LectureTaskStatus.pending
                          : LectureTaskStatus.dismissed,
                    ),
              ),
              icon: const Icon(Icons.close_rounded),
              label: Text(
                dismissed
                    ? context.l10n.restoreAction
                    : context.l10n.dismissAction,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Future<void> _runTaskTileAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (!context.mounted) return;
    final message = error is AcademicActionFailure
        ? context.l10n.taskChangedReopen
        : context.l10n.taskSaveFailed;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

Future<void> _addLocalTask(BuildContext context, WidgetRef ref) async {
  final title = TextEditingController();
  final subject = TextEditingController();
  final details = TextEditingController();
  DateTime? dueAt;
  var saving = false;
  await _showManualAcademicInputDialog(
    context,
    (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(context.l10n.addLocalTask),
        scrollable: true,
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                decoration: InputDecoration(labelText: context.l10n.taskLabel),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: subject,
                decoration: InputDecoration(
                  labelText: context.l10n.optionalSubject,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: details,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: context.l10n.optionalDetails,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  dueAt == null
                      ? context.l10n.noDeadline
                      : DateFormat.yMMMd(
                          _academicDateLocale(context),
                        ).add_Hm().format(dueAt!),
                ),
                leading: const Icon(Icons.event_outlined),
                trailing: dueAt == null
                    ? null
                    : IconButton(
                        tooltip: context.l10n.clearDeadline,
                        onPressed: () => setDialogState(() => dueAt = null),
                        icon: const Icon(Icons.clear_rounded),
                      ),
                onTap: () async {
                  final now = DateTime.now();
                  final day = await showDatePicker(
                    context: context,
                    firstDate: DateTime(now.year - 1),
                    lastDate: DateTime(now.year + 5),
                    initialDate: dueAt ?? now,
                  );
                  if (day == null || !context.mounted) return;
                  final time = await showTimePicker(
                    context: context,
                    initialTime: dueAt == null
                        ? TimeOfDay.fromDateTime(now)
                        : TimeOfDay.fromDateTime(dueAt!),
                  );
                  if (time == null || !context.mounted) return;
                  setDialogState(
                    () => dueAt = DateTime(
                      day.year,
                      day.month,
                      day.day,
                      time.hour,
                      time.minute,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(dialogContext),
            child: Text(context.l10n.cancelAction),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    final name = title.text.trim();
                    if (name.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(context.l10n.enterTaskTitle)),
                      );
                      return;
                    }
                    setDialogState(() => saving = true);
                    try {
                      await ref
                          .read(academicHubActionsProvider)
                          .addLocalTask(
                            title: name,
                            subjectName: subject.text,
                            description: details.text,
                            dueAt: dueAt,
                          );
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                    } catch (_) {
                      if (context.mounted) {
                        setDialogState(() => saving = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(context.l10n.taskSaveFailed)),
                        );
                      }
                    }
                  },
            child: Text(context.l10n.addAction),
          ),
        ],
      ),
    ),
  );
  title.dispose();
  subject.dispose();
  details.dispose();
}

Future<void> _editTask(
  BuildContext context,
  WidgetRef ref,
  AcademicRecord record,
  LectureTask task,
) async {
  final title = TextEditingController(text: task.title);
  final description = TextEditingController(text: task.description);
  var dueAt = task.dueAt;
  var saving = false;
  var stale = false;
  String? saveError;
  await _showManualAcademicInputDialog(
    context,
    (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(
          record.source == AcademicSource.manual && task.sourceLectureId.isEmpty
              ? context.l10n.editLocalTask
              : context.l10n.reviewLectureTask,
        ),
        scrollable: true,
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (saveError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      saveError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              TextField(
                controller: title,
                readOnly: saving || stale,
                decoration: InputDecoration(labelText: context.l10n.taskLabel),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: description,
                readOnly: saving || stale,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: context.l10n.detailsLabel,
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  dueAt == null
                      ? context.l10n.noConfirmedDeadline
                      : DateFormat.yMMMd(
                          _academicDateLocale(context),
                        ).add_Hm().format(dueAt!),
                ),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: saving || stale
                    ? null
                    : () async {
                        final date = await showDatePicker(
                          context: context,
                          firstDate: DateTime.now().subtract(
                            const Duration(days: 365),
                          ),
                          lastDate: DateTime.now().add(
                            const Duration(days: 3650),
                          ),
                          initialDate: dueAt ?? DateTime.now(),
                        );
                        if (date != null && dialogContext.mounted) {
                          setDialogState(() => dueAt = date);
                        }
                      },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(dialogContext),
            child: Text(context.l10n.cancelAction),
          ),
          FilledButton(
            onPressed: saving || stale
                ? null
                : () async {
                    // The open form is a specific reviewed revision. An unchanged
                    // input is not permission to overwrite a newer value elsewhere.
                    final requestedDue = dueAt;
                    final deadlineChanged =
                        requestedDue?.microsecondsSinceEpoch !=
                        task.dueAt?.microsecondsSinceEpoch;
                    final acceptSuggestion =
                        task.sourceLectureId.isNotEmpty &&
                        record.payload['userEdited'] != true &&
                        record.payload['confirmedByUser'] != true;
                    FocusScope.of(dialogContext).unfocus();
                    setDialogState(() {
                      saving = true;
                      saveError = null;
                    });
                    try {
                      await ref
                          .read(academicHubActionsProvider)
                          .updateLectureTask(
                            record,
                            title: title.text == task.title
                                ? null
                                : title.text.trim(),
                            description: description.text == task.description
                                ? null
                                : description.text.trim(),
                            dueAt: deadlineChanged ? requestedDue : null,
                            clearDueAt: deadlineChanged && requestedDue == null,
                            confirm: acceptSuggestion,
                          );
                      if (dialogContext.mounted &&
                          ModalRoute.of(dialogContext)?.isCurrent == true) {
                        Navigator.pop(dialogContext);
                      }
                    } catch (error) {
                      if (dialogContext.mounted &&
                          ModalRoute.of(dialogContext)?.isCurrent == true) {
                        setDialogState(() {
                          saving = false;
                          stale = error is AcademicActionFailure;
                          saveError = stale
                              ? dialogContext.l10n.taskChangedReopen
                              : dialogContext.l10n.taskSaveFailed;
                        });
                      }
                    }
                  },
            child: Text(context.l10n.saveAction),
          ),
        ],
      ),
    ),
  );
  title.dispose();
  description.dispose();
}

class _ProgressSection extends StatelessWidget {
  const _ProgressSection({required this.records, required this.subjects});
  final List<AcademicRecord> records;
  final List<AcademicSubject> subjects;

  @override
  Widget build(BuildContext context) {
    final history = records
        .where((item) => item.kind == AcademicRecordKind.academicHistory)
        .map((item) => GradeComponent.fromJson(item.payload))
        .toList();
    final registrations = records
        .where((item) => item.kind == AcademicRecordKind.examRegistration)
        .where((item) => isValidPortalRegistration(item.payload))
        .toList();
    final enrolled = records
        .where((item) => item.kind == AcademicRecordKind.enrollment)
        .toList();
    final earned = confirmedEarnedEcts(history);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                const Icon(Icons.workspace_premium_outlined, size: 36),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        history.isEmpty
                            ? 'No progress data cached'
                            : '${earned.toStringAsFixed(1)} ECTS in saved history',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        '${enrolled.isEmpty ? 'No enrolment list saved' : '${enrolled.length} saved enrolments'} · ${history.length} saved ${history.length == 1 ? 'result' : 'results'}',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _GradesSection(records: records, subjects: subjects),
        if (registrations.isNotEmpty) ...[
          const SizedBox(height: 16),
          _RegistrationArchive(records: registrations),
        ],
      ],
    );
  }
}

class _AbsencesSection extends ConsumerWidget {
  const _AbsencesSection({required this.records});
  final List<AcademicRecord> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final values =
        records
            .where((item) => item.kind == AcademicRecordKind.absence)
            .map((item) => AbsenceSummary.fromJson(item.payload))
            .toList()
          ..sort((a, b) {
            final byPercentage = (b.percentage ?? -1).compareTo(
              a.percentage ?? -1,
            );
            return byPercentage != 0
                ? byPercentage
                : a.subjectName.compareTo(b.subjectName);
          });
    if (values.isEmpty) {
      return const EmptyState(
        icon: Icons.fact_check_outlined,
        title: 'No absence records cached',
        message:
            'Refresh to check Portal. An empty cache does not mean you have zero absences.',
      );
    }
    return _AttendanceLedger(values: values);
  }
}

class _SchoolCalendarSection extends ConsumerWidget {
  const _SchoolCalendarSection({required this.records});
  final List<AcademicRecord> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries =
        records
            .where((item) => item.kind == AcademicRecordKind.schoolCalendar)
            .map((item) => SchoolCalendarEntry.fromJson(item.payload))
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.date_range_outlined,
        title: 'No school calendar cached',
        message:
            'Reload to import teaching periods, breaks and exam seasons from Portal.',
      );
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final upcoming = entries
        .where((item) => !item.end.isBefore(today))
        .toList();
    final visible = upcoming.take(6).toList();
    final later = upcoming.skip(visible.length).toList();
    final past = entries.where((item) => item.end.isBefore(today)).toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    final url = entries.first.sourceUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                upcoming.isEmpty
                    ? 'No dates ahead'
                    : 'Coming up · ${upcoming.length}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (url.isNotEmpty)
              IconButton(
                tooltip: 'Open school calendar in Portal',
                onPressed: () => unawaited(
                  ref.read(academicHubActionsProvider).openSource(url),
                ),
                icon: const Icon(Icons.open_in_new_rounded),
              ),
          ],
        ),
        if (visible.isNotEmpty)
          Card(
            child: Column(
              children: [
                for (final (index, item) in visible.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  _SchoolCalendarRow(item: item, today: today),
                ],
              ],
            ),
          ),
        if (later.isNotEmpty)
          ExpansionTile(
            key: const PageStorageKey('school-calendar-later'),
            title: Text('Later dates · ${later.length}'),
            children: [
              for (final item in later)
                _SchoolCalendarRow(item: item, today: today),
            ],
          ),
        if (past.isNotEmpty)
          ExpansionTile(
            key: const PageStorageKey('school-calendar-past'),
            title: Text('Past dates · ${past.length}'),
            children: [
              for (final item in past)
                _SchoolCalendarRow(item: item, today: today),
            ],
          ),
      ],
    );
  }
}

class _SchoolCalendarRow extends StatelessWidget {
  const _SchoolCalendarRow({required this.item, required this.today});
  final SchoolCalendarEntry item;
  final DateTime today;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    visualDensity: VisualDensity.compact,
    title: Text(item.title),
    subtitle: Text(
      [
        _schoolCalendarDateLabel(item),
        if (item.category?.isNotEmpty == true) item.category!,
      ].join(' · '),
    ),
    trailing: !item.start.isAfter(today) && !item.end.isBefore(today)
        ? const Tooltip(
            message: 'In progress',
            child: Icon(Icons.today_rounded, size: 18),
          )
        : null,
  );
}

String _schoolCalendarDateLabel(SchoolCalendarEntry entry) {
  final sameYear = entry.start.year == entry.end.year;
  return _sameDay(entry.start, entry.end)
      ? DateFormat.yMMMd().format(entry.start)
      : '${sameYear ? DateFormat.MMMd().format(entry.start) : DateFormat.yMMMd().format(entry.start)} – ${DateFormat.yMMMd().format(entry.end)}';
}

String _compactNumber(double value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toStringAsFixed(1);

class _FinanceSection extends ConsumerWidget {
  const _FinanceSection({required this.records});
  final List<AcademicRecord> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final charges =
        records
            .where((item) => item.kind == AcademicRecordKind.tuitionCharge)
            .toList()
          ..sort((a, b) {
            final aCharge = TuitionCharge.fromJson(a.payload);
            final bCharge = TuitionCharge.fromJson(b.payload);
            final overdue = bCharge.isOverdueAt(now) == aCharge.isOverdueAt(now)
                ? 0
                : bCharge.isOverdueAt(now)
                ? 1
                : -1;
            if (overdue != 0) return overdue;
            return (aCharge.dueAt ?? DateTime(9999)).compareTo(
              bCharge.dueAt ?? DateTime(9999),
            );
          });
    final open = charges
        .map((record) => TuitionCharge.fromJson(record.payload))
        .where((charge) => charge.isOpenAt(now))
        .toList();
    final outstanding = open.fold<double>(
      0,
      (sum, charge) => sum + (charge.outstandingAmount ?? charge.amount ?? 0),
    );
    final unknownCount = charges
        .where(
          (record) =>
              TuitionCharge.fromJson(record.payload).state ==
              TuitionPaymentState.unknown,
        )
        .length;
    final overdueCount = open.where((charge) => charge.isOverdueAt(now)).length;
    final upcomingCount = open
        .where((charge) => charge.dueAt?.isAfter(now) == true)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Icon(
                  overdueCount > 0
                      ? Icons.warning_amber_rounded
                      : Icons.account_balance_wallet_outlined,
                  size: 36,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        charges.isEmpty
                            ? 'No finance data cached'
                            : unknownCount > 0 && open.isEmpty
                            ? 'Payment state unconfirmed'
                            : '${_euro(outstanding)} across ${open.length} confirmed open payment${open.length == 1 ? '' : 's'}',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        overdueCount > 0
                            ? '$overdueCount overdue item${overdueCount == 1 ? '' : 's'} · verify in Portal'
                            : '$upcomingCount upcoming · read-only Portal payment plan',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (unknownCount > 0)
          _Banner(
            icon: Icons.info_outline,
            text:
                '$unknownCount payment state(s) unconfirmed · verify in Portal.',
          ),
        const SizedBox(height: 14),
        const _Banner(
          icon: Icons.lock_outline_rounded,
          text:
              'ClassSync only tracks official Portal charges. It never makes, guarantees, or stores payment details.',
        ),
        const SizedBox(height: 14),
        if (charges.isEmpty)
          const EmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'No tuition or fee items cached',
            message:
                'Refresh after Portal exposes your financial page. No payment is made through ClassSync.',
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var index = 0; index < charges.length; index++) ...[
                  _TuitionChargeTile(record: charges[index]),
                  if (index < charges.length - 1) const Divider(height: 1),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _TuitionChargeTile extends ConsumerWidget {
  const _TuitionChargeTile({required this.record});
  final AcademicRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final charge = TuitionCharge.fromJson(record.payload);
    final now = DateTime.now();
    final overdue = charge.isOverdueAt(now);
    final paid = charge.state == TuitionPaymentState.paid;
    final upcoming = charge.isOpenAt(now) && charge.dueAt?.isAfter(now) == true;
    final amount = charge.outstandingAmount ?? charge.amount;
    final state = overdue
        ? 'Overdue'
        : paid
        ? 'Paid'
        : upcoming
        ? 'Upcoming'
        : charge.state.name;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: overdue
            ? Theme.of(context).colorScheme.errorContainer
            : null,
        child: Icon(
          paid
              ? Icons.check_rounded
              : overdue
              ? Icons.priority_high_rounded
              : Icons.receipt_long_outlined,
        ),
      ),
      title: Row(
        children: [
          Expanded(child: Text(record.title)),
          if (record.changedFields.isNotEmpty)
            const Tooltip(
              message: 'Official amount, date, or payment state changed',
              child: Icon(Icons.change_circle_rounded),
            ),
        ],
      ),
      subtitle: Text(
        [
          state,
          if (amount != null) _euro(amount),
          if (charge.dueAt != null)
            'due ${DateFormat.yMMMd().format(charge.dueAt!)}',
          if (charge.academicYear != null) charge.academicYear!,
          if (charge.hasLateInterest) 'late interest reported',
          if (charge.paymentReferenceHint != null)
            'ref ${charge.paymentReferenceHint}',
        ].join(' · '),
      ),
      onTap: charge.sourceUrl.isEmpty
          ? null
          : () => unawaited(
              ref.read(academicHubActionsProvider).openSource(charge.sourceUrl),
            ),
      trailing: PopupMenuButton<String>(
        tooltip: 'Payment reminder',
        icon: Icon(
          charge.reminderMinutes == null && !charge.overdueReminder
              ? Icons.notifications_none_rounded
              : Icons.notifications_active_rounded,
        ),
        onSelected: (value) async {
          try {
            await ref.read(academicHubActionsProvider).setTuitionReminder(
              record,
              switch (value) {
                'day' => 1440,
                'week' => 10080,
                'overdue' => charge.reminderMinutes,
                _ => null,
              },
              overdueReminder: value == 'overdue'
                  ? !charge.overdueReminder
                  : charge.overdueReminder,
            );
          } on AcademicActionFailure catch (error) {
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(error.message)));
            }
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Could not update the payment reminder. Try again.',
                  ),
                ),
              );
            }
          }
        },
        itemBuilder: (context) => [
          const PopupMenuItem(value: 'day', child: Text('1 day before')),
          const PopupMenuItem(value: 'week', child: Text('1 week before')),
          PopupMenuItem(
            value: 'overdue',
            child: Text(
              charge.overdueReminder
                  ? 'Turn daily due alert off'
                  : 'Daily from due date',
            ),
          ),
          const PopupMenuItem(
            value: 'off',
            child: Text('Turn due reminder off'),
          ),
        ],
      ),
    );
  }
}

String _euro(double amount) => NumberFormat.currency(
  locale: 'pt_PT',
  symbol: '€',
  decimalDigits: 2,
).format(amount);

// Kept as a renderer for cached legacy records; no longer a navigation target.
// ignore: unused_element
class _UpdatesSection extends ConsumerWidget {
  const _UpdatesSection({required this.records, required this.subjects});
  final List<AcademicRecord> records;
  final List<AcademicSubject> subjects;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(manualAcademicWorkspaceEnabledProvider);
    final notices =
        records
            .where((item) => item.kind == AcademicRecordKind.portalNotification)
            .toList()
          ..sort(
            (a, b) => (b.startsAt ?? DateTime(0)).compareTo(
              a.startsAt ?? DateTime(0),
            ),
          );
    bool updateEnabled(String source) =>
        records
                .where(
                  (item) =>
                      item.kind == AcademicRecordKind.reminderPreference &&
                      item.externalId == 'updates:$source',
                )
                .firstOrNull
                ?.payload['enabled']
            as bool? ??
        true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                value: updateEnabled('portalNotification'),
                onChanged: preview
                    ? null
                    : (value) => ref
                          .read(academicHubActionsProvider)
                          .setAcademicUpdateNotifications(
                            'portalNotification',
                            value,
                          ),
                title: const Text('Portal notice alerts'),
                subtitle: const Text('New official electronic notices'),
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                value: updateEnabled('moodleAnnouncement'),
                onChanged: preview
                    ? null
                    : (value) => ref
                          .read(academicHubActionsProvider)
                          .setAcademicUpdateNotifications(
                            'moodleAnnouncement',
                            value,
                          ),
                title: const Text('Moodle announcement alerts'),
                subtitle: const Text('Stored independently from Portal alerts'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (notices.isNotEmpty) ...[
          const SectionHeader('Official Portal notices'),
          Card(
            child: Column(
              children: [
                for (final notice in notices)
                  ListTile(
                    leading: Icon(
                      notice.payload['read'] == true
                          ? Icons.drafts_outlined
                          : Icons.mark_email_unread_outlined,
                    ),
                    title: Text(notice.title),
                    subtitle: Text(
                      [
                        if ((notice.payload['sender'] as String? ?? '')
                            .isNotEmpty)
                          notice.payload['sender'] as String,
                        if (notice.startsAt != null)
                          DateFormat.yMMMd().format(notice.startsAt!),
                        notice.payload['message'] as String? ?? '',
                      ].join(' · '),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => ref
                        .read(academicHubActionsProvider)
                        .markPortalNotificationRead(notice),
                    trailing: const Tooltip(
                      message: 'Official Portal source',
                      child: Icon(Icons.verified_outlined),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        _MoodleSection(records: records, subjects: subjects),
      ],
    );
  }
}

// Kept as a renderer for cached legacy records; no longer a navigation target.
// ignore: unused_element
class _CourseContextSection extends StatelessWidget {
  const _CourseContextSection({required this.records});
  final List<AcademicRecord> records;

  @override
  Widget build(BuildContext context) {
    final profiles = records
        .where((item) => item.kind == AcademicRecordKind.fucProfile)
        .toList();
    final lessons = records
        .where((item) => item.kind == AcademicRecordKind.lessonSummary)
        .toList();
    if (profiles.isEmpty && lessons.isEmpty) {
      return const EmptyState(
        icon: Icons.menu_book_outlined,
        title: 'No course context cached yet',
        message:
            'Refresh Portal to import FUC details and official lesson summaries.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (profiles.isNotEmpty) ...[
          const SectionHeader('FUC · approved course information'),
          for (final profile in profiles)
            Card(
              child: ExpansionTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: Text(profile.title),
                subtitle: Text(
                  '${profile.payload['subjectCode'] ?? ''} · ${profile.payload['academicYear'] ?? ''}',
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  for (final entry in const {
                    'objectives': 'Objectives & outcomes',
                    'syllabus': 'Syllabus',
                    'methodologies': 'Methodologies',
                    'evaluationRules': 'Evaluation rules',
                    'bibliography': 'Bibliography',
                  }.entries)
                    if ((profile.payload[entry.key] as List<dynamic>? ??
                            const [])
                        .isNotEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(entry.value),
                        subtitle: Text(
                          (profile.payload[entry.key] as List<dynamic>).join(
                            '\n',
                          ),
                        ),
                      ),
                ],
              ),
            ),
        ],
        if (lessons.isNotEmpty) ...[
          const SizedBox(height: 18),
          const SectionHeader('Official lesson summaries'),
          Card(
            child: Column(
              children: [
                for (final lesson in lessons)
                  ListTile(
                    leading: Icon(
                      lesson.payload['coverageNeedsReview'] == true
                          ? Icons.rule_folder_outlined
                          : Icons.fact_check_outlined,
                    ),
                    title: Text(lesson.title),
                    subtitle: Text(
                      [
                        if (lesson.startsAt != null)
                          DateFormat.yMMMd().format(lesson.startsAt!),
                        lesson.payload['text'] as String? ?? '',
                        if (lesson.payload['coverageNeedsReview'] == true)
                          'Generated notes may not cover the official summary; review both.',
                      ].join(' · '),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: lesson.payload['matchedLectureId'] == null
                        ? const Tooltip(
                            message: 'No lecture match',
                            child: Icon(Icons.link_off_rounded),
                          )
                        : const Tooltip(
                            message: 'Matched by subject and time',
                            child: Icon(Icons.compare_arrows_rounded),
                          ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _AcademicSearchSection extends ConsumerStatefulWidget {
  const _AcademicSearchSection({required this.subjects});
  final List<AcademicSubject> subjects;

  @override
  ConsumerState<_AcademicSearchSection> createState() =>
      _AcademicSearchSectionState();
}

class _AcademicSearchSectionState
    extends ConsumerState<_AcademicSearchSection> {
  final _query = TextEditingController();
  List<AcademicSearchHit> _hits = const [];
  AcademicGroundedAnswer? _answer;
  String? _subjectId;
  String? _semester;
  AcademicRecordKind? _kind;
  int? _recentDays;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _run({required bool ask}) async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _busy = true;
      _answer = null;
      _error = null;
    });
    try {
      final service = ref.read(academicResearchServiceProvider);
      final semesterIds = _semester == null
          ? null
          : widget.subjects
                .where((subject) => subject.semesterLabel == _semester)
                .map((subject) => subject.notionId)
                .toSet();
      final from = _recentDays == null
          ? null
          : DateTime.now().subtract(Duration(days: _recentDays!));
      final kinds = _kind == null ? null : {_kind!};
      final hits = await service.search(
        query,
        subjectId: _subjectId,
        subjectIds: semesterIds,
        kinds: kinds,
        from: from,
      );
      final answer = ask
          ? await service.ask(
              query,
              subjectId: _subjectId,
              subjectIds: semesterIds,
              kinds: kinds,
              from: from,
            )
          : null;
      if (mounted) {
        setState(() {
          _hits = hits;
          _answer = answer;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextField(
        controller: _query,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _run(ask: false),
        decoration: const InputDecoration(
          labelText: 'Search your study content',
          hintText: 'A concept, deadline, formula, or teacher remark',
          prefixIcon: Icon(Icons.search_rounded),
        ),
      ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth >= 760
              ? (constraints.maxWidth - 24) / 4
              : constraints.maxWidth;
          final semesters =
              widget.subjects
                  .map((subject) => subject.semesterLabel)
                  .toSet()
                  .toList()
                ..sort();
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SizedBox(
                width: width,
                child: DropdownButtonFormField<String?>(
                  initialValue: _subjectId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Subject'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All subjects'),
                    ),
                    ...widget.subjects.map(
                      (subject) => DropdownMenuItem<String?>(
                        value: subject.notionId,
                        child: Text(
                          subject.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(() => _subjectId = value),
                ),
              ),
              SizedBox(
                width: width,
                child: DropdownButtonFormField<String?>(
                  initialValue: _semester,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Semester'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All semesters'),
                    ),
                    ...semesters.map(
                      (semester) => DropdownMenuItem<String?>(
                        value: semester,
                        child: Text(
                          semester,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(() => _semester = value),
                ),
              ),
              SizedBox(
                width: width,
                child: DropdownButtonFormField<AcademicRecordKind?>(
                  initialValue: _kind,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Content type'),
                  items: const [
                    DropdownMenuItem<AcademicRecordKind?>(
                      value: null,
                      child: Text('All content'),
                    ),
                    DropdownMenuItem(
                      value: AcademicRecordKind.lessonSummary,
                      child: Text('Lecture summaries'),
                    ),
                    DropdownMenuItem(
                      value: AcademicRecordKind.fucProfile,
                      child: Text('FUC / syllabus'),
                    ),
                    DropdownMenuItem(
                      value: AcademicRecordKind.lectureTask,
                      child: Text('Tasks'),
                    ),
                    DropdownMenuItem(
                      value: AcademicRecordKind.announcement,
                      child: Text('Announcements'),
                    ),
                    DropdownMenuItem(
                      value: AcademicRecordKind.portalNotification,
                      child: Text('Portal notices'),
                    ),
                  ],
                  onChanged: (value) => setState(() => _kind = value),
                ),
              ),
              SizedBox(
                width: width,
                child: DropdownButtonFormField<int?>(
                  initialValue: _recentDays,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Date'),
                  items: const [
                    DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Any date'),
                    ),
                    DropdownMenuItem(value: 30, child: Text('Last 30 days')),
                    DropdownMenuItem(value: 180, child: Text('Last 6 months')),
                    DropdownMenuItem(value: 365, child: Text('Last year')),
                  ],
                  onChanged: (value) => setState(() => _recentDays = value),
                ),
              ),
            ],
          );
        },
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _run(ask: false),
            icon: const Icon(Icons.search_rounded),
            label: const Text('Search locally'),
          ),
          FilledButton.icon(
            onPressed: _busy ? null : () => _run(ask: true),
            icon: const Icon(Icons.auto_awesome_rounded),
            label: const Text('Ask from evidence'),
          ),
        ],
      ),
      if (_busy)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: LinearProgressIndicator(),
        ),
      if (_error case final error?) ...[
        const SizedBox(height: 12),
        _Banner(icon: Icons.error_outline_rounded, text: error),
      ],
      if (_answer case final answer?) ...[
        const SizedBox(height: 14),
        Card(
          color: answer.insufficientEvidence
              ? Theme.of(context).colorScheme.surfaceContainerHigh
              : Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  answer.insufficientEvidence
                      ? 'Evidence is incomplete'
                      : 'Grounded answer',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                SelectableText(answer.answer),
                if (answer.citationIds.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Sources: ${answer.citationIds.join(', ')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 14),
      if (_hits.isEmpty && !_busy)
        const EmptyState(
          icon: Icons.manage_search_rounded,
          title: 'Search stays local by default',
          message:
              'Keyword search does not call Gemini. “Ask from evidence” sends only the matching excerpts and returns source ids.',
        ),
      for (final hit in _hits)
        Card(
          child: ListTile(
            leading: Icon(
              hit.source == AcademicSource.portal
                  ? Icons.verified_outlined
                  : Icons.notes_rounded,
            ),
            title: Text(
              hit.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              hit.excerpt,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text('${hit.score}'),
          ),
        ),
    ],
  );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 19, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimetableSection extends StatelessWidget {
  const _TimetableSection({
    required this.records,
    required this.weekStart,
    required this.view,
    required this.onWeekChanged,
    required this.onViewChanged,
  });
  final List<AcademicRecord> records;
  final DateTime weekStart;
  final _TimetableView? view;
  final ValueChanged<DateTime> onWeekChanged;
  final ValueChanged<_TimetableView> onViewChanged;

  @override
  Widget build(BuildContext context) {
    final end = DateTime(weekStart.year, weekStart.month, weekStart.day + 7);
    final slots =
        records
            .where((item) => item.kind == AcademicRecordKind.timetable)
            .map((item) => TimetableSlot.fromJson(item.payload))
            .where(
              (item) =>
                  !item.start.isBefore(weekStart) && item.start.isBefore(end),
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveView = view ?? _TimetableView.table;
        final thisWeek = _startOfWeek(DateTime.now());
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous week',
                  onPressed: () => onWeekChanged(
                    DateTime(
                      weekStart.year,
                      weekStart.month,
                      weekStart.day - 7,
                    ),
                  ),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Text(
                    '${DateFormat.MMMd().format(weekStart)} – ${DateFormat.yMMMd().format(DateTime(end.year, end.month, end.day - 1))}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Next week',
                  onPressed: () => onWeekChanged(end),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            if (!DateUtils.isSameDay(weekStart, thisWeek))
              TextButton.icon(
                onPressed: () => onWeekChanged(thisWeek),
                icon: const Icon(Icons.today_outlined),
                label: const Text('Back to this week'),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'Each week is loaded from Portal with its official classes and exceptions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: SegmentedButton<_TimetableView>(
                segments: const [
                  ButtonSegment(
                    value: _TimetableView.table,
                    icon: Icon(Icons.table_rows_outlined),
                    label: Text('Table'),
                  ),
                  ButtonSegment(
                    value: _TimetableView.agenda,
                    icon: Icon(Icons.view_agenda_outlined),
                    label: Text('Agenda'),
                  ),
                ],
                selected: {effectiveView},
                onSelectionChanged: (selection) =>
                    onViewChanged(selection.single),
              ),
            ),
            const SizedBox(height: 12),
            if (slots.isEmpty)
              const EmptyState(
                icon: Icons.view_week_outlined,
                title: 'No timetable slots cached for this week',
                message: 'Reload Portal data or move to another week.',
              )
            else if (effectiveView == _TimetableView.table)
              _TimetableTable(slots: slots)
            else
              _TimetableAgenda(slots: slots, weekStart: weekStart),
          ],
        );
      },
    );
  }
}

enum _TimetableView { table, agenda }

class _TimetableTable extends StatelessWidget {
  const _TimetableTable({required this.slots});

  final List<TimetableSlot> slots;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lastWeekday = slots
        .map((slot) => slot.start.weekday)
        .fold<int>(
          DateTime.friday,
          (current, weekday) => weekday > current ? weekday : current,
        );
    final days = List.generate(lastWeekday, (index) => index + 1);
    final periodStarts = <int>{};
    for (final slot in slots) {
      final start = slot.start.hour * 60 + slot.start.minute;
      final end = slot.end.hour * 60 + slot.end.minute;
      for (var period = start; period < end; period += 60) {
        periodStarts.add(period);
      }
    }
    final timeRanges = periodStarts.map((start) => (start, start + 50)).toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    const timeWidth = 104.0;
    const dayWidth = 190.0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const FixedColumnWidth(dayWidth),
          columnWidths: const {0: FixedColumnWidth(timeWidth)},
          border: TableBorder(
            horizontalInside: BorderSide(color: scheme.outlineVariant),
            verticalInside: BorderSide(color: scheme.outlineVariant),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh),
              children: [
                const _TimetableGridHeader(label: 'TIME'),
                for (final weekday in days)
                  _TimetableGridHeader(
                    label: DateFormat.E()
                        .format(DateTime(2024, 1, weekday))
                        .toUpperCase(),
                  ),
              ],
            ),
            for (final range in timeRanges)
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '${_minutesLabel(range.$1)}–${_minutesLabel(range.$2)}',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  for (final weekday in days)
                    _TimetableGridCell(
                      slots: slots
                          .where(
                            (slot) =>
                                slot.start.weekday == weekday &&
                                slot.start.hour * 60 + slot.start.minute <
                                    range.$2 &&
                                slot.end.hour * 60 + slot.end.minute > range.$1,
                          )
                          .toList(),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _TimetableGridHeader extends StatelessWidget {
  const _TimetableGridHeader({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    child: Text(label, style: Theme.of(context).textTheme.labelLarge),
  );
}

class _TimetableGridCell extends StatelessWidget {
  const _TimetableGridCell({required this.slots});
  final List<TimetableSlot> slots;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 92),
      child: Padding(
        padding: const EdgeInsets.all(7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final slot in slots)
              Container(
                margin: const EdgeInsets.only(bottom: 5),
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  border: Border(
                    left: BorderSide(color: scheme.primary, width: 4),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      slot.subjectName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (slot.lessonType != null) slot.lessonType!,
                        if (slot.className != null) slot.className!,
                        if (slot.room != null) 'Room ${slot.room!}',
                        if (slot.lecturer != null) 'Teacher ${slot.lecturer!}',
                      ].join(' · '),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TimetableAgenda extends StatelessWidget {
  const _TimetableAgenda({required this.slots, required this.weekStart});

  final List<TimetableSlot> slots;
  final DateTime weekStart;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final day in List.generate(
        7,
        (index) =>
            DateTime(weekStart.year, weekStart.month, weekStart.day + index),
      ))
        if (slots.any((slot) => _sameDay(slot.start, day))) ...[
          SectionHeader(DateFormat.EEEE().format(day)),
          Card(
            child: Column(
              children: [
                for (final slot in slots.where(
                  (item) => _sameDay(item.start, day),
                ))
                  ListTile(
                    leading: Text(
                      DateFormat.Hm().format(slot.start),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    title: Text(slot.subjectName),
                    subtitle: Text(
                      [
                        if (slot.lessonType != null) slot.lessonType!,
                        if (slot.className != null) slot.className!,
                        if (slot.room != null) 'Room ${slot.room!}',
                        if (slot.lecturer != null) 'Teacher ${slot.lecturer!}',
                      ].join(' · '),
                    ),
                    trailing: Text(DateFormat.Hm().format(slot.end)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
    ],
  );
}

/// The form owns its input controllers until the dialog has left the tree,
/// including its reverse animation after a successful local save.
Future<void> _showManualAcademicInputDialog(
  BuildContext context,
  WidgetBuilder builder,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    builder: builder,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierColor: DialogTheme.of(context).barrierColor ?? Colors.black54,
  );
  await navigator.push(route);
  await route.completed;
}

class _EvaluationSection extends ConsumerWidget {
  const _EvaluationSection({required this.records, required this.subjects});
  final List<AcademicRecord> records;
  final List<AcademicSubject> subjects;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manualPreview = ref.watch(manualAcademicWorkspaceEnabledProvider);
    final eventRecords = coalescePortalExamCopies(records, records)
        .where(
          (item) =>
              item.kind == AcademicRecordKind.evaluation &&
              item.source != AcademicSource.moodle,
        )
        .toList();
    final events =
        EvaluationMerger.merge([
              ...eventRecords.map(
                (record) => EvaluationEvent.fromJson(
                  record.payload,
                  changedFields: record.changedFields,
                ),
              ),
            ])
            .where(
              (item) => item.start.isAfter(
                DateTime.now().subtract(const Duration(days: 1)),
              ),
            )
            .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!manualPreview)
                OutlinedButton.icon(
                  onPressed: events.isEmpty
                      ? null
                      : () => _setTypeReminder(context, ref, events),
                  icon: const Icon(Icons.notifications_active_outlined),
                  label: const Text('Reminder defaults'),
                ),
              if (!manualPreview)
                OutlinedButton.icon(
                  onPressed: () => _addEvaluation(context, ref),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(context.l10n.manualEvaluation),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (events.isEmpty)
          EmptyState(
            icon: Icons.event_available_outlined,
            title: context.l10n.noUpcomingEvaluations,
            message: context.l10n.noUpcomingEvaluationsHelp,
          )
        else ...[
          Card(
            child: ExpansionTile(
              leading: const Icon(Icons.calendar_month_rounded),
              title: const Text('Calendar view'),
              subtitle: const Text('Select a date to inspect its evaluations'),
              children: [_EvaluationCalendar(events: events)],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                for (var index = 0; index < events.length; index++) ...[
                  _EvaluationTile(
                    event: events[index],
                    onOpen: (url) => unawaited(
                      ref.read(academicHubActionsProvider).openSource(url),
                    ),
                    onReminder:
                        events[index].provenance.isEmpty ||
                            (manualPreview &&
                                events[index].provenance.any(
                                  (p) => p.source == AcademicSource.manual,
                                ))
                        ? null
                        : (minutes) {
                            final source = events[index].provenance.first;
                            final displayRecord =
                                eventRecords
                                    .where(
                                      (item) =>
                                          item.externalId ==
                                              events[index].externalId &&
                                          item.source == source.source,
                                    )
                                    .firstOrNull ??
                                eventRecords
                                    .where(
                                      (item) =>
                                          item.source == source.source &&
                                          item.externalId == source.externalId,
                                    )
                                    .firstOrNull;
                            // Coalescing builds a display-only evaluation. The
                            // mutation carries the physically persisted row
                            // from this same displayed snapshot, not invented
                            // payload/title/end values from another alias.
                            final record = records
                                .where(
                                  (item) =>
                                      item.key == displayRecord?.key &&
                                      item.kind ==
                                          AcademicRecordKind.evaluation &&
                                      item.source == displayRecord?.source &&
                                      item.externalId ==
                                          displayRecord?.externalId,
                                )
                                .firstOrNull;
                            if (record != null && context.mounted) {
                              final actions = ref.read(
                                academicHubActionsProvider,
                              );
                              final ids = events[index].provenance
                                  .where(
                                    (p) => p.source == AcademicSource.portal,
                                  )
                                  .map((p) => p.externalId)
                                  .toSet();
                              // A pre-upgrade cache may still hold both physical rows. Keep
                              // only the canonical reminder active, including when switching it off.
                              unawaited(
                                _runEvaluationReminderAction(context, () async {
                                  // A stale primary must refuse before any
                                  // secondary reminder is cleared.
                                  await actions.setEvaluationReminder(
                                    record,
                                    minutes,
                                  );
                                  if (record.source == AcademicSource.portal &&
                                      ids.length > 1) {
                                    for (final old in records.where(
                                      (item) =>
                                          item.source ==
                                              AcademicSource.portal &&
                                          item.kind ==
                                              AcademicRecordKind.evaluation &&
                                          item.key != record.key &&
                                          ids.contains(item.externalId) &&
                                          item.payload['reminderMinutes'] !=
                                              null,
                                    )) {
                                      await actions.setEvaluationReminder(
                                        old,
                                        null,
                                      );
                                    }
                                  }
                                }),
                              );
                            }
                          },
                  ),
                  if (index < events.length - 1) const Divider(),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _setTypeReminder(
    BuildContext context,
    WidgetRef ref,
    List<EvaluationEvent> events,
  ) async {
    final types = events.map((item) => item.type).toSet().toList()..sort();
    var type = types.first;
    int? minutes = 1440;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Reminder default by type'),
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(
                    labelText: 'Evaluation type',
                  ),
                  items: [
                    for (final value in types)
                      DropdownMenuItem(value: value, child: Text(value)),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => type = value);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: minutes,
                  decoration: const InputDecoration(
                    labelText: 'Default reminder',
                  ),
                  items: const [
                    DropdownMenuItem(value: 60, child: Text('1 hour before')),
                    DropdownMenuItem(value: 1440, child: Text('1 day before')),
                    DropdownMenuItem(
                      value: 10080,
                      child: Text('1 week before'),
                    ),
                    DropdownMenuItem(value: null, child: Text('Off')),
                  ],
                  onChanged: (value) => setState(() => minutes = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await ref
                      .read(academicHubActionsProvider)
                      .setEvaluationTypeReminder(type, minutes);
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                } catch (_) {
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.l10n.evaluationReminderDefaultsPartial,
                        ),
                      ),
                    );
                  }
                }
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addEvaluation(BuildContext context, WidgetRef ref) async {
    final title = TextEditingController();
    final localOnly =
        ref.read(settingsProvider).valueOrNull?.isLocalAcademicOnly == true;
    final subjectText = TextEditingController();
    var selectedSubject = subjects.firstOrNull;
    var type = 'Test';
    var date = DateTime.now().add(const Duration(days: 7));
    var time = const TimeOfDay(hour: 9, minute: 0);
    await _showManualAcademicInputDialog(
      context,
      (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(context.l10n.manualEvaluation),
          scrollable: true,
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  decoration: InputDecoration(
                    labelText: context.l10n.titleLabel,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  itemHeight: null,
                  initialValue: type,
                  decoration: InputDecoration(
                    labelText: context.l10n.assessmentType,
                    helperText: context.l10n.assessmentTypeHelp,
                    helperMaxLines: 3,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'Test',
                      child: Text(context.l10n.assessmentTest),
                    ),
                    DropdownMenuItem(
                      value: 'Exam',
                      child: Text(context.l10n.assessmentExam),
                    ),
                    DropdownMenuItem(
                      value: 'Presentation',
                      child: Text(context.l10n.assessmentPresentation),
                    ),
                    DropdownMenuItem(
                      value: 'Oral assessment',
                      child: Text(context.l10n.assessmentOral),
                    ),
                    DropdownMenuItem(
                      value: 'Project defence',
                      child: Text(context.l10n.assessmentDefence),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => type = value);
                  },
                ),
                const SizedBox(height: 12),
                if (localOnly)
                  TextField(
                    controller: subjectText,
                    decoration: InputDecoration(
                      labelText: context.l10n.subjectLabel,
                      helperText: context.l10n.ownLocalSubject,
                      helperMaxLines: 2,
                    ),
                  )
                else
                  DropdownButtonFormField<AcademicSubject>(
                    isExpanded: true,
                    itemHeight: null,
                    initialValue: selectedSubject,
                    decoration: InputDecoration(
                      labelText: context.l10n.subjectLabel,
                    ),
                    items: subjects
                        .map(
                          (item) => DropdownMenuItem(
                            value: item,
                            child: Text(item.name),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => selectedSubject = value,
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          final value = await showDatePicker(
                            context: context,
                            firstDate: DateTime.now().subtract(
                              const Duration(days: 365),
                            ),
                            lastDate: DateTime.now().add(
                              const Duration(days: 1460),
                            ),
                            initialDate: date,
                          );
                          if (value != null) setState(() => date = value);
                        },
                        child: Text(
                          DateFormat.yMMMd(
                            _academicDateLocale(context),
                          ).format(date),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          final value = await showTimePicker(
                            context: context,
                            initialTime: time,
                          );
                          if (value != null) setState(() => time = value);
                        },
                        child: Text(time.format(context)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.l10n.cancelAction),
            ),
            FilledButton(
              onPressed: () async {
                final subjectName = localOnly
                    ? subjectText.text.trim()
                    : selectedSubject?.name ?? '';
                if (title.text.trim().isEmpty || subjectName.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.enterTitleAndSubject)),
                  );
                  return;
                }
                final start = DateTime(
                  date.year,
                  date.month,
                  date.day,
                  time.hour,
                  time.minute,
                );
                final id = 'manual-${const Uuid().v4()}';
                await ref
                    .read(academicHubActionsProvider)
                    .addManualEvaluation(
                      EvaluationEvent(
                        externalId: id,
                        title: title.text.trim(),
                        type: type,
                        subjectId: localOnly ? null : selectedSubject?.notionId,
                        subjectName: subjectName,
                        start: start,
                        provenance: [
                          AcademicProvenance(
                            source: AcademicSource.manual,
                            externalId: id,
                          ),
                        ],
                      ),
                    );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: Text(context.l10n.addAction),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    subjectText.dispose();
  }
}

class _EvaluationCalendar extends StatefulWidget {
  const _EvaluationCalendar({required this.events});

  final List<EvaluationEvent> events;

  @override
  State<_EvaluationCalendar> createState() => _EvaluationCalendarState();
}

class _EvaluationCalendarState extends State<_EvaluationCalendar> {
  late DateTime _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.events.first.start;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final earliest = widget.events
        .map((item) => item.start)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final latest = widget.events
        .map((item) => item.start)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final firstDate = earliest.isBefore(now.subtract(const Duration(days: 365)))
        ? earliest
        : now.subtract(const Duration(days: 365));
    final lastDate = latest.isAfter(now.add(const Duration(days: 1460)))
        ? latest
        : now.add(const Duration(days: 1460));
    final selectedEvents = widget.events
        .where((item) => _sameDay(item.start, _selected))
        .toList();
    return Column(
      children: [
        CalendarDatePicker(
          initialDate: _selected,
          firstDate: firstDate,
          lastDate: lastDate,
          onDateChanged: (value) => setState(() => _selected = value),
        ),
        if (selectedEvents.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No evaluations on this date.'),
          )
        else
          for (final event in selectedEvents)
            ListTile(
              leading: const Icon(Icons.event_rounded),
              title: Text(event.title),
              subtitle: Text(
                '${DateFormat.Hm().format(event.start)} · ${_displayEvaluationType(context, event)}',
              ),
            ),
      ],
    );
  }
}

String _displayEvaluationType(BuildContext context, EvaluationEvent event) {
  if (event.provenance.isEmpty ||
      !event.provenance.every(
        (value) => value.source == AcademicSource.manual,
      )) {
    return event.type;
  }
  return switch (event.type) {
    'Test' => context.l10n.assessmentTest,
    'Exam' => context.l10n.assessmentExam,
    'Presentation' => context.l10n.assessmentPresentation,
    'Oral assessment' => context.l10n.assessmentOral,
    'Project defence' => context.l10n.assessmentDefence,
    _ => event.type,
  };
}

Future<void> _runEvaluationReminderAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error is AcademicActionFailure
              ? context.l10n.evaluationReminderChangedReopen
              : context.l10n.evaluationReminderSaveFailed,
        ),
      ),
    );
  }
}

/// PopupMenuButton's onSelected can otherwise come from a newer widget build
/// after the menu opened. Preserve the actual reviewed action for that menu.
class _EvaluationReminderMenu extends StatefulWidget {
  const _EvaluationReminderMenu({
    required this.active,
    required this.onReminder,
  });
  final bool active;
  final ValueChanged<int?> onReminder;

  @override
  State<_EvaluationReminderMenu> createState() =>
      _EvaluationReminderMenuState();
}

class _EvaluationReminderMenuState extends State<_EvaluationReminderMenu> {
  ValueChanged<int?>? _openedAction;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    tooltip: 'Reminder',
    icon: Icon(
      widget.active
          ? Icons.notifications_active_outlined
          : Icons.notifications_none_rounded,
    ),
    onOpened: () => _openedAction = widget.onReminder,
    onCanceled: () => _openedAction = null,
    onSelected: (value) {
      final action = _openedAction;
      _openedAction = null;
      action?.call(value < 0 ? null : value);
    },
    itemBuilder: (context) => const [
      PopupMenuItem(value: 60, child: Text('1 hour before')),
      PopupMenuItem(value: 1440, child: Text('1 day before')),
      PopupMenuItem(value: 10080, child: Text('1 week before')),
      PopupMenuItem(value: -1, child: Text('Off')),
    ],
  );
}

class _EvaluationTile extends StatelessWidget {
  const _EvaluationTile({
    required this.event,
    required this.onReminder,
    required this.onOpen,
  });
  final EvaluationEvent event;
  final ValueChanged<int?>? onReminder;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final portal = event.provenance.any(
      (p) => p.source == AcademicSource.portal,
    );
    final exam =
        portal && SubjectMapper.normalize(event.type).contains('epoca');
    final season = event.type.replaceFirst(
      RegExp(r'^exame\s*[·:–-]\s*', caseSensitive: false),
      '',
    );
    final rooms = (event.location ?? '')
        .split(RegExp(r'[,·;]'))
        .map((r) => r.trim())
        .where((r) => r.isNotEmpty)
        .toSet();
    final sources = event.provenance
        .map((p) => p.source.name)
        .toSet()
        .join(' + ');
    final textTheme = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final monthSize = textTheme.bodyMedium?.fontSize ?? 14;
    final daySize = textTheme.titleLarge?.fontSize ?? 22;
    final fullDate = DateFormat.yMMMd(
      _academicDateLocale(context),
    ).format(event.start);
    // Material ListTile constrains leading to 56 px. At enlarged type
    // (including nonlinear OS scaling), a month+day column no longer fits.
    // Keep the entire date in the flexible subtitle instead of scaling down,
    // truncating or hiding important academic information.
    final dateInSubtitle =
        scaler.scale(monthSize) >= monthSize * 1.2 ||
        scaler.scale(daySize) >= daySize * 1.2;
    return ListTile(
      leading: dateInSubtitle
          ? null
          : Semantics(
              label: fullDate,
              excludeSemantics: true,
              child: SizedBox(
                width: 54,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      DateFormat.MMM(
                        _academicDateLocale(context),
                      ).format(event.start).toUpperCase(),
                    ),
                    Text('${event.start.day}', style: textTheme.titleLarge),
                  ],
                ),
              ),
            ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              exam
                  ? (event.subjectName ?? event.subjectCode ?? event.title)
                  : event.title,
            ),
          ),
          if (event.changedFields.isNotEmpty)
            const Tooltip(
              message: 'Official date/details changed since last sync',
              child: Icon(Icons.change_circle_rounded),
            ),
        ],
      ),
      subtitle: Text(
        [
          if (dateInSubtitle) fullDate,
          DateFormat.Hm().format(event.start),
          if (exam) season,
          if (rooms.isNotEmpty)
            rooms.length > 2 ? '${rooms.length} rooms' : rooms.join(', '),
          if (!exam) sources,
          if (event.registrationState != ExamRegistrationState.unknown)
            'registration: ${event.registrationState.name}',
        ].join(' · '),
      ),
      onTap: () {
        final url = event.provenance
            .map((item) => item.url)
            .whereType<String>()
            .firstOrNull;
        if (exam) {
          showModalBottomSheet<void>(
            context: context,
            showDragHandle: true,
            useSafeArea: true,
            builder: (ctx) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    event.subjectName ?? event.title,
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$season · ${DateFormat.yMMMd().add_Hm().format(event.start)}',
                  ),
                  if (rooms.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text('Rooms: ${rooms.join(', ')}'),
                    ),
                  if (event.registrationState == ExamRegistrationState.unknown)
                    const Text(
                      'A calendar date does not confirm registration.',
                    ),
                  if (url != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: const Text('Open Portal'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          onOpen(url);
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        } else if (url != null) {
          onOpen(url);
        }
      },
      trailing: onReminder == null
          ? null
          : _EvaluationReminderMenu(
              active: event.reminderMinutes != null,
              onReminder: onReminder!,
            ),
    );
  }
}

class _GradesSection extends ConsumerWidget {
  const _GradesSection({required this.records, required this.subjects});
  final List<AcademicRecord> records;
  final List<AcademicSubject> subjects;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manualPreview = ref.watch(manualAcademicWorkspaceEnabledProvider);
    final localOnly = ref.watch(
      settingsProvider.select(
        (value) => value.valueOrNull?.isLocalAcademicOnly == true,
      ),
    );
    final rawGrades = records
        .where(
          (item) =>
              item.kind == AcademicRecordKind.grade ||
              item.kind == AcademicRecordKind.academicHistory,
        )
        .map((item) => GradeComponent.fromJson(item.payload))
        .toList();
    final historyKeys = <String>{};
    final grades = rawGrades.where((item) {
      if (!item.isHistorical) return true;
      return historyKeys.add(
        [
          SubjectMapper.normalize(item.subjectName),
          item.academicYear ?? '',
          SubjectMapper.normalize(item.name),
          item.value?.toStringAsFixed(4) ?? '',
          item.ects?.toStringAsFixed(4) ?? '',
        ].join('|'),
      );
    }).toList();
    // A published mark is evidence about one assessment, not an enrolment
    // list. Keep courses with no marks, even when the enrolment feed failed.
    final titles = <String, String>{};
    final active = subjects.where((s) => s.isActive).toList();
    final knownIds = <String, Set<String>>{};
    void bind(String name, String id) {
      final label = SubjectMapper.normalize(name);
      if (label.isNotEmpty) (knownIds[label] ??= {}).add(id);
    }

    for (final subject in active) {
      for (final name in [subject.name, ...subject.aliases]) {
        bind(name, subject.notionId);
      }
    }
    for (final r in records.where(
      (r) => const {
        AcademicRecordKind.grade,
        AcademicRecordKind.gradeFormula,
        AcademicRecordKind.absence,
        AcademicRecordKind.enrollment,
      }.contains(r.kind),
    )) {
      final id = r.subjectId ?? r.payload['subjectId'] as String?;
      final name =
          r.payload[r.kind == AcademicRecordKind.enrollment
                  ? 'name'
                  : 'subjectName']
              as String?;
      if (id != null && name != null) bind(name, id);
    }
    String identify(String? id, String? code, String name) {
      final normalized = SubjectMapper.normalize(name);
      final match = SubjectMapper.match(code ?? '', name, active).subject;
      final ids = knownIds[normalized];
      final key =
          id ??
          match?.notionId ??
          (ids?.length == 1
              ? ids!.single
              : 'name:${normalized.isEmpty ? name.trim() : normalized}');
      titles.putIfAbsent(key, () => match?.name ?? name);
      return key;
    }

    final scope = GradeRosterTerm.fromEvidence(
      records,
      active,
      now: DateTime.now(),
    );
    final term = scope.semester;
    for (final subject in active) {
      if (!scope.otherTerm(subject.notionId, null, subject.name)) {
        identify(subject.notionId, null, subject.name);
      }
    }
    for (final record in records) {
      if (record.source != AcademicSource.portal ||
          (record.kind != AcademicRecordKind.enrollment &&
              record.kind != AcademicRecordKind.absence)) {
        continue;
      }
      final p = record.payload;
      if (!scope.currentYear(p)) continue;
      final enrolment = record.kind == AcademicRecordKind.enrollment;
      if (enrolment && term != null) {
        final enrollmentTerm = GradeRosterTerm.semesterOf(
          p['semester'] as String?,
        );
        if (enrollmentTerm != null && enrollmentTerm != term) continue;
      }
      final name = (p[enrolment ? 'name' : 'subjectName'] as String?)?.trim();
      if (name == null || name.isEmpty) continue;
      final id = record.subjectId ?? p['subjectId'] as String?;
      final code = p[enrolment ? 'code' : 'subjectCode'] as String?;
      if (!scope.otherTerm(id, code, name)) identify(id, code, name);
    }

    final grouped = <String, List<GradeComponent>>{};
    final history = <String, List<GradeComponent>>{};
    for (final grade in grades) {
      if (grade.isHistorical) {
        (history[grade.academicYear ?? 'Year unavailable'] ??= []).add(grade);
      } else {
        final key = identify(
          grade.subjectId,
          grade.subjectCode,
          grade.subjectName,
        );
        (grouped[key] ??= []).add(grade);
      }
    }
    final formulas = <String, List<AcademicRecord>>{};
    for (final record in records.where(
      (item) => item.kind == AcademicRecordKind.gradeFormula,
    )) {
      final formula = AssessmentFormula.fromJson(record.payload);
      // A correctly imported second-semester FUC is not a current subject.
      if (scope.otherTerm(
        record.subjectId ?? formula.subjectId,
        formula.subjectCode,
        formula.subjectName ?? record.title,
      )) {
        continue;
      }
      final key = identify(
        record.subjectId ?? formula.subjectId,
        formula.subjectCode,
        formula.subjectName ?? record.title,
      );
      (formulas[key] ??= []).add(record);
    }
    final subjectKeys = titles.keys.toList()
      ..sort((a, b) => titles[a]!.compareTo(titles[b]!));
    final officialCount = grades
        .where(
          (item) =>
              !item.isHistorical &&
              item.value != null &&
              item.source == GradeValueSource.officialPortal,
        )
        .length;
    final manualCount = grades
        .where((item) => item.source == GradeValueSource.manual)
        .length;
    final earnedEcts = confirmedEarnedEcts(grades);
    final changes =
        ref
            .watch(academicChangesProvider)
            .valueOrNull
            ?.where((item) => item.kind == AcademicRecordKind.grade.name)
            .where((item) => item.recordKey.startsWith('portal:grade:'))
            .toList() ??
        const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${subjectKeys.length} current subjects · $officialCount official ${officialCount == 1 ? 'mark' : 'marks'}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if ((!manualPreview && !localOnly && subjects.isNotEmpty) ||
                history.isNotEmpty ||
                changes.isNotEmpty)
              PopupMenuButton<String>(
                tooltip: 'Grade options',
                onSelected: (choice) {
                  if (choice == 'manual') {
                    unawaited(_addGrade(context, ref));
                  } else {
                    unawaited(
                      showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        showDragHandle: true,
                        builder: (context) => FractionallySizedBox(
                          heightFactor: 0.8,
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                            children: [
                              SectionHeader(
                                choice == 'history'
                                    ? 'Official history'
                                    : 'Official grade changes',
                              ),
                              if (choice == 'history') ...[
                                Text(
                                  '${_compactNumber(earnedEcts)} confirmed earned ECTS',
                                ),
                                for (final year
                                    in (history.keys.toList()
                                      ..sort((a, b) => b.compareTo(a))))
                                  ExpansionTile(
                                    title: Text(
                                      '$year · ${history[year]!.length} ${history[year]!.length == 1 ? 'result' : 'results'}',
                                    ),
                                    children: [
                                      for (final item in history[year]!)
                                        ListTile(
                                          dense: true,
                                          title: Text(item.subjectName),
                                          subtitle: Text(
                                            [
                                              if (item.name != item.subjectName)
                                                item.name,
                                              if (item.ects != null)
                                                '${_compactNumber(item.ects!)} ECTS',
                                            ].join(' · '),
                                          ),
                                          trailing: Text(
                                            item.value?.toStringAsFixed(1) ??
                                                '—',
                                          ),
                                        ),
                                    ],
                                  ),
                              ] else
                                for (final change in changes)
                                  Builder(
                                    builder: (context) {
                                      final previous = GradeComponent.fromJson(
                                        jsonDecode(change.previousPayloadJson)
                                            as Map<String, dynamic>,
                                      );
                                      return ListTile(
                                        dense: true,
                                        title: Text(
                                          '${previous.subjectName} · ${previous.name}',
                                        ),
                                        subtitle: Text(
                                          'Previous official value · ${DateFormat.yMMMd().add_Hm().format(change.changedAt.toLocal())}',
                                        ),
                                        trailing: Text(
                                          previous.value?.toStringAsFixed(2) ??
                                              '—',
                                        ),
                                      );
                                    },
                                  ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }
                },
                itemBuilder: (context) => [
                  if (history.isNotEmpty)
                    const PopupMenuItem(
                      value: 'history',
                      child: Text('Official history'),
                    ),
                  if (changes.isNotEmpty)
                    const PopupMenuItem(
                      value: 'changes',
                      child: Text('Official grade changes'),
                    ),
                  if (!manualPreview && !localOnly && subjects.isNotEmpty)
                    PopupMenuItem(
                      value: 'manual',
                      child: Text(context.l10n.addAssessmentWeight),
                    ),
                ],
              ),
          ],
        ),
        if (localOnly)
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: () => _addGrade(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: Text(context.l10n.addAssessmentWeight),
            ),
          ),
        if (manualCount > 0)
          Text(context.l10n.manualGradeNotOfficial(manualCount)),
        if (subjectKeys.isEmpty)
          EmptyState(
            icon: Icons.calculate_outlined,
            title: context.l10n.noGradesCached,
            message: context.l10n.noGradesCachedHelp,
          )
        else
          for (final key in subjectKeys) ...[
            _SubjectGrades(
              key: PageStorageKey('grade-subject-$key'),
              title: titles[key]!,
              grades: grouped[key] ?? const [],
              formulaRecords: formulas[key] ?? const [],
              onConfirmFormula: (record) =>
                  ref.read(academicHubActionsProvider).confirmFormula(record),
            ),
            const SizedBox(height: 16),
          ],
      ],
    );
  }

  Future<void> _addGrade(BuildContext context, WidgetRef ref) async {
    final localOnly =
        ref.read(settingsProvider).valueOrNull?.isLocalAcademicOnly == true;
    var subject = subjects.firstOrNull;
    final subjectText = TextEditingController();
    final name = TextEditingController();
    final value = TextEditingController();
    final weight = TextEditingController();
    final minimum = TextEditingController();
    final validationErrorKey = GlobalKey();
    String? validationError;
    await _showManualAcademicInputDialog(
      context,
      (dialogContext) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: Text(dialogContext.l10n.addAssessmentWeight),
          // At large text with the keyboard open the heading and fields must
          // share the scrollable area; keep explicit save/cancel actions.
          scrollable: true,
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (validationError != null)
                  Padding(
                    key: validationErrorKey,
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          validationError!,
                          style: Theme.of(dialogContext).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  dialogContext,
                                ).colorScheme.error,
                              ),
                        ),
                      ),
                    ),
                  ),
                if (localOnly)
                  TextField(
                    controller: subjectText,
                    decoration: InputDecoration(
                      labelText: dialogContext.l10n.subjectLabel,
                      helperText: dialogContext.l10n.ownLocalSubject,
                      helperMaxLines: 2,
                    ),
                  )
                else
                  DropdownButtonFormField<AcademicSubject>(
                    isExpanded: true,
                    itemHeight: null,
                    initialValue: subject,
                    decoration: InputDecoration(
                      labelText: dialogContext.l10n.subjectLabel,
                    ),
                    items: subjects
                        .map(
                          (item) => DropdownMenuItem(
                            value: item,
                            child: Text(item.name),
                          ),
                        )
                        .toList(),
                    onChanged: (item) {
                      if (item != null) subject = item;
                    },
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: name,
                  decoration: InputDecoration(
                    labelText: dialogContext.l10n.assessmentLabel,
                    hintText: dialogContext.l10n.assessmentExample,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: value,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: dialogContext.l10n.optionalGrade,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: weight,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: dialogContext.l10n.gradeWeight,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: minimum,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: dialogContext.l10n.optionalMinimumGrade,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(dialogContext.l10n.cancelAction),
            ),
            FilledButton(
              onPressed: () async {
                final subjectName = localOnly
                    ? subjectText.text.trim()
                    : subject?.name ?? '';
                final numbers = ManualGradeNumbers.tryFromForm(
                  value: value.text,
                  weight: weight.text,
                  minimum: minimum.text,
                );
                if (subjectName.isEmpty ||
                    name.text.trim().isEmpty ||
                    numbers == null) {
                  final l10n = dialogContext.l10n;
                  // Reuse the domain validator with other fields neutral to
                  // identify the first invalid input without duplicating rules.
                  final message =
                      subjectName.isEmpty || name.text.trim().isEmpty
                      ? l10n.manualGradeRequiredError
                      : ManualGradeNumbers.tryFromForm(
                              value: value.text,
                              weight: '100',
                              minimum: '',
                            ) ==
                            null
                      ? l10n.manualGradeValueError
                      : ManualGradeNumbers.tryFromForm(
                              value: '',
                              weight: weight.text,
                              minimum: '',
                            ) ==
                            null
                      ? l10n.manualGradeWeightError
                      : l10n.manualGradeMinimumError;
                  setDialogState(() => validationError = message);
                  // The error belongs to the modal, not a Snackbar behind its
                  // barrier. Keep the keyboard and values, scroll to the message.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    final errorContext = validationErrorKey.currentContext;
                    if (errorContext != null) {
                      Scrollable.ensureVisible(errorContext, alignment: 0);
                    }
                  });
                  return;
                }
                await ref
                    .read(academicHubActionsProvider)
                    .addManualGrade(
                      GradeComponent(
                        externalId: 'manual-${const Uuid().v4()}',
                        subjectName: subjectName,
                        subjectId: localOnly ? null : subject?.notionId,
                        name: name.text.trim(),
                        value: numbers.value,
                        weight: numbers.weight,
                        minimum: numbers.minimum,
                        source: GradeValueSource.manual,
                      ),
                    );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: Text(dialogContext.l10n.saveAction),
            ),
          ],
        ),
      ),
    );
    subjectText.dispose();
    name.dispose();
    value.dispose();
    weight.dispose();
    minimum.dispose();
  }
}

class _SubjectGrades extends StatelessWidget {
  const _SubjectGrades({
    super.key,
    required this.title,
    required this.grades,
    required this.formulaRecords,
    required this.onConfirmFormula,
  });
  final String title;
  final List<GradeComponent> grades;
  final List<AcademicRecord> formulaRecords;
  final Future<void> Function(AcademicRecord) onConfirmFormula;

  @override
  Widget build(BuildContext context) {
    final current = grades.where((item) => !item.isHistorical).toList();
    final weighted = current
        .where((item) => item.weight != null && item.confirmed)
        .toList();
    final formula = AssessmentFormula(
      id: 'current',
      label: 'Confirmed formula',
      // Include all confirmed current components; an unknown weight is not
      // permission to guess a complete grade formula.
      components: current,
      confirmed: current.every((item) => item.confirmed),
    );
    final targets = weighted.isEmpty
        ? const <double, GradeCalculation>{}
        : {
            for (final target in [9.5, 14.0, 16.0, 18.0])
              target: GradeCalculator.calculate(formula, target: target),
          };
    final confirmedFucs = formulaRecords
        .where((item) => AssessmentFormula.fromJson(item.payload).confirmed)
        .length;
    final published = current
        .where(
          (item) =>
              item.source == GradeValueSource.officialPortal &&
              item.value != null,
        )
        .length;
    if (current.isEmpty && formulaRecords.isEmpty) {
      return Card(
        child: ListTile(
          dense: true,
          title: Text(title),
          subtitle: const Text('No marks or assessment weights in this copy'),
        ),
      );
    }
    return Card(
      child: ExpansionTile(
        dense: true,
        title: Text(title),
        subtitle: Text(
          [
            if (current.isNotEmpty)
              '$published published ${published == 1 ? 'mark' : 'marks'}',
            if (confirmedFucs > 0)
              'Assessment weights available'
            else if (formulaRecords.isNotEmpty)
              'FUC rules available',
          ].join(' · '),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(13, 0, 13, 10),
        children: [
          for (final item in current)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(item.name),
              subtitle: Text(
                [
                  _gradeSourceLabel(context, item.source),
                  if (item.weight != null)
                    '${_compactNumber(item.weight! * 100)}%',
                  if (item.minimum != null) 'minimum ${item.minimum}',
                ].join(' · '),
              ),
              trailing: Text(
                item.value?.toStringAsFixed(2) ?? '—',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          if (targets.isNotEmpty)
            ExpansionTile(
              key: PageStorageKey('grade-targets:$title'),
              title: const Text('Grade targets'),
              dense: true,
              children: [
                if (!targets.values.first.calculable)
                  Text(
                    'Grade estimate unavailable: ${targets.values.first.blockers.join(' ')}',
                  )
                else ...[
                  const Text(
                    'Weighted average needed; every component minimum still applies.',
                  ),
                  for (final entry in targets.entries)
                    ListTile(
                      dense: true,
                      title: Text('Target ${entry.key}'),
                      trailing: Text(
                        entry.value.possible
                            ? '${entry.value.requiredAverage?.toStringAsFixed(2) ?? 'done'} needed'
                            : 'Not reachable',
                      ),
                    ),
                ],
              ],
            ),
          if (formulaRecords.isNotEmpty)
            ExpansionTile(
              dense: true,
              key: PageStorageKey('fuc-details:$title'),
              title: const Text('FUC weights and rules'),
              children: [
                for (final record in formulaRecords)
                  _FormulaSummary(
                    record: record,
                    grades: current,
                    onConfirm: () => onConfirmFormula(record),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _FormulaSummary extends ConsumerWidget {
  const _FormulaSummary({
    required this.record,
    required this.grades,
    required this.onConfirm,
  });

  final AcademicRecord record;
  final List<GradeComponent> grades;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final formula = AssessmentFormula.fromJson(record.payload);
    final source = formula.components.firstOrNull?.sourceUrl;
    final year = formula.components.firstOrNull?.academicYear;
    final official = formula.id.startsWith('edition:') && formula.confirmed;
    final officialMarks = grades
        .where(
          (g) =>
              g.source == GradeValueSource.officialPortal &&
              !g.isHistorical &&
              g.value != null &&
              (year == null ||
                  g.academicYear == null ||
                  g.academicYear == year),
        )
        .toList();
    String key(String name) =>
        SubjectMapper.normalize(name).replaceFirst(RegExp(r' (?:nr|r)$'), '');
    final linked = <GradeComponent>{};
    final components = formula.components.map((component) {
      final keys = {
        key(component.name),
        if (component.assessmentLabel != null) key(component.assessmentLabel!),
        ...component.name.split(' / ').map(key),
      }..remove('');
      final componentCode = SubjectMapper.normalize(
        component.subjectCode ?? '',
      );
      final candidates = officialMarks.where((g) {
        final markCode = SubjectMapper.normalize(g.subjectCode ?? '');
        // Sharing a display group/title is not proof of a matching
        // course edition. Contradictory published course identifiers
        // leave the mark visible and the estimate unavailable.
        return (componentCode.isEmpty ||
                markCode.isEmpty ||
                componentCode == markCode) &&
            (component.subjectId == null ||
                g.subjectId == null ||
                component.subjectId == g.subjectId) &&
            (component.academicYear == null ||
                g.academicYear == component.academicYear) &&
            keys.contains(key(g.name));
      }).toList();
      final uniqueWeight =
          formula.components
              .where(
                (other) => {
                  key(other.name),
                  if (other.assessmentLabel != null)
                    key(other.assessmentLabel!),
                  ...other.name.split(' / ').map(key),
                }.intersection(keys).isNotEmpty,
              )
              .length ==
          1;
      final grade = uniqueWeight && candidates.length == 1
          ? candidates.single
          : null;
      if (grade != null) linked.add(grade);
      return component.copyWith(value: grade?.value, keepValue: false);
    }).toList();
    final unlinked = officialMarks.where((g) => !linked.contains(g)).toList();
    final effective = formula.copyWith(components: components);
    final weight = components.fold<double>(
      0,
      (sum, component) => sum + (component.weight ?? 0),
    );
    final validation = GradeCalculator.validationErrors(
      effective.copyWith(confirmed: true),
    );
    final targets =
        linked.isEmpty ||
            unlinked.isNotEmpty ||
            !formula.confirmed ||
            validation.isNotEmpty
        ? const <double, GradeCalculation>{}
        : {
            for (final target in [9.5, 14.0, 16.0, 18.0])
              target: GradeCalculator.calculate(effective, target: target),
          };
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(formula.label)),
              if (!formula.confirmed)
                FilledButton.tonal(
                  onPressed: validation.isEmpty ? onConfirm : null,
                  child: const Text('Review and confirm'),
                )
              else
                Text(
                  official ? 'Portal verified' : 'Confirmed',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              if (source != null)
                IconButton(
                  tooltip: 'Open official course fiche',
                  icon: const Icon(Icons.open_in_new_rounded),
                  onPressed: () => unawaited(
                    ref.read(academicHubActionsProvider).openSource(source),
                  ),
                ),
            ],
          ),
          if (year != null)
            Text(year, style: Theme.of(context).textTheme.labelSmall),
          for (final component in components)
            _WeightLine(component: component, hasUnlinked: unlinked.isNotEmpty),
          if (unlinked.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'The Portal lists ${unlinked.map((g) => g.name).join(', ')}, but does not link '
                '${unlinked.length == 1 ? 'that mark' : 'those marks'} to a weight. '
                'No final-grade estimate is shown.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          if (validation.isNotEmpty)
            Text(
              'Grade estimate unavailable. Weights total ${_compactNumber(weight * 100)}%. ${validation.join(' ')}',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (!formula.confirmed)
            const Text(
              'Imported from FUC. Calculations stay disabled until you confirm this structure.',
            ),
          if (targets.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Average needed on ungraded components'),
              children: [
                const Text(
                  'Weighted average needed; every component minimum still applies.',
                ),
                for (final entry in targets.entries)
                  ListTile(
                    title: Text('For a final mark of ${entry.key}'),
                    trailing: Text(
                      entry.value.possible
                          ? entry.value.requiredAverage?.toStringAsFixed(2) ??
                                'Achieved'
                          : 'Not reachable',
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _MoodleSection extends ConsumerWidget {
  const _MoodleSection({required this.records, required this.subjects});
  final List<AcademicRecord> records;
  final List<AcademicSubject> subjects;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final courses = records
        .where((item) => item.kind == AcademicRecordKind.moodleCourse)
        .toList();
    final news =
        records
            .where((item) => item.kind == AcademicRecordKind.announcement)
            .toList()
          ..sort(
            (a, b) => (b.startsAt ?? DateTime(0)).compareTo(
              a.startsAt ?? DateTime(0),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader('Courses (${courses.length})'),
        if (courses.isEmpty)
          EmptyState(
            icon: Icons.school_outlined,
            title: 'No Moodle courses cached',
            message:
                ref
                        .watch(academicConnectionStateProvider)
                        .valueOrNull
                        ?.moodleConfigured ==
                    true
                ? 'Moodle is connected. Courses appear after their first successful refresh; check update details above if they stay empty.'
                : 'Connect your ISEP account under Connections to load Moodle courses.',
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final course in courses)
                ActionChip(
                  avatar: Icon(
                    course.subjectId == null
                        ? Icons.link_off_rounded
                        : Icons.check_rounded,
                    size: 18,
                  ),
                  label: Text(course.title),
                  tooltip: course.subjectId == null
                      ? 'Choose the matching ClassSync subject'
                      : 'Open Moodle course',
                  onPressed: course.subjectId == null
                      ? () => _mapCourse(context, ref, course)
                      : () => unawaited(
                          ref
                              .read(academicHubActionsProvider)
                              .openSource(
                                course.payload['url'] as String? ?? '',
                              ),
                        ),
                ),
            ],
          ),
        const SizedBox(height: 24),
        const SectionHeader('Announcements'),
        if (news.isEmpty)
          const Text('No announcements cached.')
        else
          Card(
            child: Column(
              children: [
                for (var index = 0; index < news.length; index++) ...[
                  ListTile(
                    title: Text(news[index].title),
                    subtitle: Text(
                      [
                        if (news[index].startsAt != null)
                          DateFormat.yMMMd().format(
                            news[index].startsAt!.toLocal(),
                          ),
                        if (news[index].payload['preview']
                            case final String preview when preview.isNotEmpty)
                          preview,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: () => unawaited(
                      ref
                          .read(academicHubActionsProvider)
                          .openSource(
                            news[index].payload['url'] as String? ?? '',
                          ),
                    ),
                  ),
                  if (index < news.length - 1) const Divider(),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _mapCourse(
    BuildContext context,
    WidgetRef ref,
    AcademicRecord course,
  ) async {
    if (subjects.isEmpty) return;
    var selected = subjects.first;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Map ${course.title}'),
        content: DropdownButtonFormField<AcademicSubject>(
          initialValue: selected,
          decoration: const InputDecoration(labelText: 'ClassSync subject'),
          items: [
            for (final subject in subjects)
              DropdownMenuItem(value: subject, child: Text(subject.name)),
          ],
          onChanged: (value) {
            if (value != null) selected = value;
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await ref
                  .read(academicHubActionsProvider)
                  .setMoodleCourseSubject(course, selected);
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            child: const Text('Save mapping'),
          ),
        ],
      ),
    );
  }
}

DateTime _startOfWeek(DateTime value) {
  final local = DateTime(value.year, value.month, value.day);
  return DateTime(
    local.year,
    local.month,
    local.day - (local.weekday - DateTime.monday),
  );
}

// Full app localizations load the date symbols for the chosen UI locale.
// Standalone feature previews have an English string fallback but no app
// localization delegate: keep Intl's existing default date formatting there.
String? _academicDateLocale(BuildContext context) =>
    AppLocalizations.of(context)?.localeName;

String _minutesLabel(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _gradeSourceLabel(BuildContext context, GradeValueSource source) =>
    switch (source) {
      GradeValueSource.officialPortal => 'Official Portal value',
      GradeValueSource.fuc => 'FUC-derived',
      GradeValueSource.manual => context.l10n.manualProvisionalValue,
      GradeValueSource.inferred => 'Inferred — review required',
    };
