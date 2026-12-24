import 'dart:async';
import '../../l10n/classsync_localization.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_models.dart';
import '../../domain/academic/next_class.dart';
import '../../domain/sync/sync_coordinator.dart';
import '../../domain/sync/sync_models.dart';
import '../shared/page_frame.dart';
import '../shared/status_badge.dart';
import '../sync/lecture_connectivity.dart';

class OverviewScreen extends ConsumerStatefulWidget {
  const OverviewScreen({super.key, this.clock = DateTime.now});

  final DateTime Function() clock;

  @override
  ConsumerState<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends ConsumerState<OverviewScreen>
    with WidgetsBindingObserver {
  Timer? _boundaryTimer;
  String? _selectedClassId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    _boundaryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final subjects = ref.watch(activeSubjectsProvider).valueOrNull ?? const [];
    final jobs = ref.watch(syncJobsProvider).valueOrNull ?? const [];
    final academicRecords =
        ref.watch(academicRecordsProvider).valueOrNull ?? const [];
    final displayName = ref
        .watch(settingsProvider)
        .valueOrNull
        ?.displayName
        .trim();
    final offline = ref.watch(lectureOfflineProvider).valueOrNull == true;
    final syncState = ref.watch(syncControllerProvider);
    final semester = AcademicSemester.derive(subjects);
    final pending = jobs
        .where((job) => !job.status.isTerminal && !job.status.isProcessing)
        .length;
    final processing = jobs.where((job) => job.status.isProcessing).length;
    final attention = jobs
        .where((job) => job.status == SyncJobStatus.needsReview)
        .length;
    final failures = jobs
        .where(
          (job) =>
              job.status == SyncJobStatus.failedRetryable ||
              job.status == SyncJobStatus.failedTerminal,
        )
        .length;
    final recent = jobs
        .where((job) => job.status == SyncJobStatus.success)
        .take(5)
        .toList();
    final now = widget.clock();
    final slots = currentAndUpcomingClasses(academicRecords, now);
    final current = slots.takeWhile((slot) => !slot.start.isAfter(now));
    final next = slots.skip(current.length).firstOrNull;
    final choices = [...current, ?next];
    final selectedIndex = choices.indexWhere(
      (slot) => slot.externalId == _selectedClassId,
    );
    final index = selectedIndex < 0 ? 0 : selectedIndex;
    DateTime? boundary = next?.start;
    for (final slot in current) {
      if (boundary == null || slot.end.isBefore(boundary)) boundary = slot.end;
    }
    _boundaryTimer?.cancel();
    _boundaryTimer = boundary == null
        ? null
        : Timer(boundary.difference(now), () => setState(() {}));
    final showSyncHealth =
        attention + failures > 0 || syncState.isLoading || syncState.hasError;

    final subtitleParts = [
      semester?.label ?? 'University overview',
      if (displayName != null && displayName.isNotEmpty) displayName,
    ];

    final nextClassWidget = choices.isEmpty
        ? null
        : _NextClassCard(
            slot: choices[index],
            isCurrent: !choices[index].start.isAfter(now),
            onPrevious: index > 0
                ? () => setState(
                    () => _selectedClassId = choices[index - 1].externalId,
                  )
                : null,
            onNext: index + 1 < choices.length
                ? () => setState(
                    () => _selectedClassId = choices[index + 1].externalId,
                  )
                : null,
            showNavigation: choices.length > 1,
          );

    final healthWidget = showSyncHealth
        ? _SyncHealthCard(
            attention: attention,
            failures: failures,
            pending: pending,
            state: syncState,
          )
        : null;

    final offlineBanner = offline ? const _OfflineStrip() : null;

    final generalWidget = _GeneralInfo(
      activeClasses: subjects.length,
      pending: pending,
      processing: processing,
      needsAttention: attention + failures,
    );

    final summariesWidget = _RecentSummaries(jobs: recent);

    return PageFrame(
      folio: AtlasFolio.desk,
      title: context.l10n.studyDesk,
      subtitle: subtitleParts.join(' · '),
      actions: [
        FilledButton.icon(
          onPressed: syncState.isLoading
              ? null
              : () async {
                  await ref
                      .read(syncControllerProvider.notifier)
                      .run(SyncReason.manual);
                  if (!context.mounted) return;
                  final nextState = ref.read(syncControllerProvider);
                  final messenger = ScaffoldMessenger.of(context);
                  messenger.hideCurrentSnackBar();
                  if (nextState.hasError) {
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          context.l10n.syncFailed(nextState.error.toString()),
                        ),
                        action: SnackBarAction(
                          label: context.l10n.openQueue,
                          onPressed: () => context.go('/sync'),
                        ),
                      ),
                    );
                  } else if (nextState.valueOrNull case final result?) {
                    final summary =
                        result.discovered == 0 &&
                            result.processed == 0 &&
                            result.failed == 0
                        ? context.l10n.syncComplete
                        : context.l10n.syncCompleteCounts(
                                result.discovered,
                                result.processed,
                              ) +
                              (result.failed > 0
                                  ? context.l10n.syncFailedSuffix(result.failed)
                                  : '');
                    messenger.showSnackBar(SnackBar(content: Text(summary)));
                  }
                },
          icon: syncState.isLoading
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_rounded, size: 18),
          label: Text(context.l10n.syncNow),
        ),
      ],
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 860 && nextClassWidget != null;
          if (!wide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (offlineBanner != null) ...[
                  offlineBanner,
                  const SizedBox(height: 16),
                ],
                if (nextClassWidget != null) ...[
                  nextClassWidget,
                  const SizedBox(height: 20),
                ],
                if (healthWidget != null) ...[
                  healthWidget,
                  const SizedBox(height: 20),
                ],
                generalWidget,
                const SizedBox(height: 24),
                summariesWidget,
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 7,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (offlineBanner != null) ...[
                      offlineBanner,
                      const SizedBox(height: 16),
                    ],
                    if (healthWidget != null) ...[
                      healthWidget,
                      const SizedBox(height: 20),
                    ],
                    summariesWidget,
                    const SizedBox(height: 24),
                    generalWidget,
                  ],
                ),
              ),
              const SizedBox(width: 24),
              Expanded(flex: 4, child: nextClassWidget),
            ],
          );
        },
      ),
    );
  }
}

class _OfflineStrip extends StatelessWidget {
  const _OfflineStrip();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.wifi_off_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Offline · Saved summaries remain readable locally. Sync resumes when back online.',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SyncHealthCard extends StatelessWidget {
  const _SyncHealthCard({
    required this.attention,
    required this.failures,
    required this.pending,
    required this.state,
  });
  final int attention;
  final int failures;
  final int pending;
  final AsyncValue<SyncRunResult?> state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hasIssue = attention + failures > 0 || state.hasError;
    final title = state.isLoading
        ? 'Syncing lectures'
        : hasIssue
        ? '${attention + failures} ${attention + failures == 1 ? 'item needs' : 'items need'} attention'
        : pending > 0
        ? '$pending transcripts waiting'
        : 'All caught up';

    final breakdown = <String>[
      if (attention > 0) '$attention needs review',
      if (failures > 0) '$failures failed',
    ];
    final message = state.when(
      loading: () => 'Checking relay, Fireflies, and local queue.',
      error: (error, stack) => error.toString(),
      data: (result) {
        if (breakdown.isNotEmpty) {
          return '${breakdown.join(' · ')}. Open the lecture queue to resolve.';
        }
        return result == null
            ? 'ClassSync stays quiet while everything is healthy.'
            : '${result.discovered} discovered · ${result.processed} processed · ${result.failed} failed';
      },
    );

    final fg = hasIssue ? scheme.onErrorContainer : scheme.onPrimaryContainer;
    final bg = hasIssue
        ? scheme.errorContainer.withValues(alpha: 0.65)
        : scheme.primaryContainer;
    final border = hasIssue
        ? scheme.error.withValues(alpha: 0.35)
        : scheme.primary.withValues(alpha: 0.25);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 420;
            final actionButton = hasIssue
                ? OutlinedButton(
                    onPressed: () => context.go('/sync'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: fg,
                      side: BorderSide(color: fg.withValues(alpha: 0.35)),
                    ),
                    child: const Text('Review queue'),
                  )
                : null;
            final summaryRow = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    hasIssue
                        ? Icons.rule_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 20,
                    color: fg,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: text.titleMedium?.copyWith(color: fg)),
                      const SizedBox(height: 2),
                      Text(
                        message,
                        style: text.bodySmall?.copyWith(
                          color: fg.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
            if (compact || actionButton == null) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  summaryRow,
                  if (actionButton != null) ...[
                    const SizedBox(height: 12),
                    actionButton,
                  ],
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: summaryRow),
                const SizedBox(width: 12),
                actionButton,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _NextClassCard extends StatelessWidget {
  const _NextClassCard({
    required this.slot,
    required this.isCurrent,
    required this.onPrevious,
    required this.onNext,
    required this.showNavigation,
  });

  final TimetableSlot slot;
  final bool isCurrent;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final bool showNavigation;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final details = [
      if (slot.lessonType?.trim().isNotEmpty == true) slot.lessonType!,
      if (slot.className?.trim().isNotEmpty == true) slot.className!,
      if (slot.room?.trim().isNotEmpty == true) 'Room ${slot.room!}',
      if (slot.lecturer?.trim().isNotEmpty == true) 'Teacher ${slot.lecturer!}',
    ];
    final dayLabel = DateFormat.EEEE().add_MMMd().format(slot.start.toLocal());
    final timeLabel =
        '${DateFormat.Hm().format(slot.start.toLocal())}–${DateFormat.Hm().format(slot.end.toLocal())}';

    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isCurrent
              ? scheme.primary.withValues(alpha: 0.5)
              : scheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/academic?section=0'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isCurrent
                        ? Icons.schedule_rounded
                        : Icons.event_available_outlined,
                    size: 16,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      isCurrent ? 'Current class' : 'Next class',
                      style: text.labelLarge?.copyWith(color: scheme.primary),
                    ),
                  ),
                  Text(
                    'Timetable',
                    style: text.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(slot.subjectName, style: text.headlineSmall),
              const SizedBox(height: 8),
              Text(
                '$dayLabel · $timeLabel',
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
              ),
              if (details.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  details.join(' · '),
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (showNavigation) ...[
                const SizedBox(height: 12),
                Divider(height: 1, color: scheme.outlineVariant),
                const SizedBox(height: 6),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Previous class',
                      onPressed: onPrevious,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: 'Following class',
                      onPressed: onNext,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GeneralInfo extends StatelessWidget {
  const _GeneralInfo({
    required this.activeClasses,
    required this.pending,
    required this.processing,
    required this.needsAttention,
  });

  final int activeClasses;
  final int pending;
  final int processing;
  final int needsAttention;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('General'),
        Material(
          color: scheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _CompactMetric(
                    icon: Icons.school_outlined,
                    label:
                        '$activeClasses active ${activeClasses == 1 ? 'class' : 'classes'}',
                    tooltip: 'Open classes',
                    onTap: () => context.go('/classes'),
                  ),
                  if (pending > 0)
                    _CompactMetric(
                      icon: Icons.schedule_rounded,
                      label: '$pending pending',
                      tooltip: 'Open lecture queue',
                      onTap: () => context.go('/sync'),
                    ),
                  if (processing > 0)
                    _CompactMetric(
                      icon: Icons.autorenew_rounded,
                      label: '$processing processing',
                      tooltip: 'Open lecture queue',
                      onTap: () => context.go('/sync'),
                    ),
                  _CompactMetric(
                    icon: needsAttention > 0
                        ? Icons.warning_amber_rounded
                        : Icons.check_circle_outline_rounded,
                    label: needsAttention > 0
                        ? '$needsAttention need attention'
                        : 'Sync healthy',
                    color: needsAttention > 0 ? scheme.error : scheme.primary,
                    tooltip: 'Open lecture queue',
                    onTap: () => context.go('/sync'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactMetric extends StatelessWidget {
  const _CompactMetric({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: color ?? scheme.onSurfaceVariant),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentSummaries extends StatelessWidget {
  const _RecentSummaries({required this.jobs});
  final List<SyncJob> jobs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          'Recent summaries',
          meta: jobs.isEmpty ? null : '${jobs.length} ready',
          action: TextButton(
            onPressed: () => context.go('/sync'),
            child: const Text('View sync'),
          ),
        ),
        if (jobs.isEmpty)
          const EmptyState(
            icon: Icons.auto_stories_outlined,
            title: 'No summaries yet',
            message: 'Completed lecture summaries will appear here.',
          )
        else
          Material(
            color: scheme.surfaceContainerLowest,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: scheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var index = 0; index < jobs.length; index++) ...[
                  _RecentSummaryRow(job: jobs[index]),
                  if (index < jobs.length - 1)
                    Divider(height: 1, color: scheme.outlineVariant),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _RecentSummaryRow extends StatelessWidget {
  const _RecentSummaryRow({required this.job});
  final SyncJob job;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hasLocal = job.summaryJson != null || job.transcriptJson != null;
    final provenance = hasLocal ? 'Saved locally' : 'Synced state';
    final date = DateFormat.MMMd().format(job.meetingDate.toLocal());

    return InkWell(
      onTap: () => context.go('/sync/${job.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final stack = constraints.maxWidth < 400 || scale >= 1.4;
            final details = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  job.summaryTitle ?? job.title,
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${job.subjectName ?? 'Unclassified'} · $date',
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          hasLocal
                              ? Icons.offline_pin_outlined
                              : Icons.cloud_done_outlined,
                          size: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            provenance,
                            style: text.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            );
            if (stack) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  details,
                  const SizedBox(height: 8),
                  StatusBadge(job.status),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: details),
                const SizedBox(width: 12),
                StatusBadge(job.status),
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
