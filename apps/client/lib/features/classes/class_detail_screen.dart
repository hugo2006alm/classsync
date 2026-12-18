import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/integrations/notion/notion_client.dart';
import '../../core/providers.dart';
import '../../core/security/trusted_url_launcher.dart';
import '../../domain/sync/sync_models.dart';
import '../shared/page_frame.dart';
import '../shared/status_badge.dart';

class ClassDetailScreen extends ConsumerWidget {
  const ClassDetailScreen({required this.subjectId, super.key});
  final String subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subjectsValue = ref.watch(subjectsProvider);
    if (subjectsValue.isLoading) {
      return const PageFrame(
        title: 'Opening class',
        child: SizedBox(
          height: 240,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (subjectsValue.hasError) {
      return PageFrame(
        title: 'Class unavailable',
        child: EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Could not load this class',
          message: subjectsValue.error.toString(),
          action: FilledButton(
            onPressed: () => context.go('/classes'),
            child: const Text('Back to classes'),
          ),
        ),
      );
    }
    final subjects = subjectsValue.valueOrNull ?? const [];
    final subject = subjects
        .where((item) => item.notionId == subjectId)
        .firstOrNull;
    final jobs = (ref.watch(syncJobsProvider).valueOrNull ?? const [])
        .where((job) => job.subjectId == subjectId)
        .toList();
    final notionValue = ref.watch(notionSubjectSummariesProvider(subjectId));
    final summaries = _recentSummaries(
      jobs,
      notionValue.valueOrNull ?? const [],
    );
    if (subject == null) {
      return PageFrame(
        title: 'Class unavailable',
        child: EmptyState(
          icon: Icons.search_off_rounded,
          title: 'Class is not in the active cache',
          message: 'Refresh classes to load its latest Notion status.',
          action: FilledButton(
            onPressed: () => context.go('/classes'),
            child: const Text('Back to classes'),
          ),
        ),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final needsReview = jobs
        .where((job) => job.status == SyncJobStatus.needsReview)
        .length;
    final savedLocally = jobs
        .where((job) => job.summaryJson != null || job.transcriptJson != null)
        .length;

    return PageFrame(
      folio: AtlasFolio.classes,
      title: subject.name,
      subtitle: '${subject.semesterLabel} · ${subject.status}',
      actions: [
        OutlinedButton.icon(
          onPressed: () => context.go('/classes'),
          icon: const Icon(Icons.arrow_back_rounded, size: 18),
          label: const Text('All classes'),
        ),
        if (subject.notionUrl case final url?)
          OutlinedButton.icon(
            onPressed: () async {
              final opened = await launchTrustedUrl(
                url,
                allowedHosts: trustedNotionHosts,
              );
              if (!opened && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Could not open this Notion page.'),
                  ),
                );
              }
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('Open in Notion'),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                child: Wrap(
                  spacing: 24,
                  runSpacing: 10,
                  children: [
                    _ClassStat(
                      icon: Icons.auto_stories_outlined,
                      label: 'Recent summaries',
                      value: '${summaries.length}',
                    ),
                    _ClassStat(
                      icon: Icons.offline_pin_outlined,
                      label: 'Saved locally',
                      value: '$savedLocally',
                    ),
                    _ClassStat(
                      icon: Icons.rule_rounded,
                      label: 'Needs review',
                      value: '$needsReview',
                      accent: needsReview > 0 ? scheme.tertiary : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          SectionHeader(
            'Recent summaries',
            action: notionValue.hasError && summaries.isNotEmpty
                ? TextButton.icon(
                    onPressed: () => ref.invalidate(
                      notionSubjectSummariesProvider(subjectId),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry Notion refresh'),
                  )
                : null,
          ),
          if (notionValue.isLoading && summaries.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (notionValue.hasError && summaries.isEmpty)
            EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Could not load Notion summaries',
              message: notionValue.error.toString(),
              action: FilledButton.icon(
                onPressed: () =>
                    ref.invalidate(notionSubjectSummariesProvider(subjectId)),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try again'),
              ),
            )
          else if (summaries.isEmpty)
            const EmptyState(
              icon: Icons.notes_rounded,
              title: 'No summaries for this class',
              message:
                  'No local or Notion summaries were found. Check that the summaries database is shared with your Notion integration.',
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Material(
                  color: scheme.surfaceContainerLowest,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: scheme.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (
                        var index = 0;
                        index < summaries.length;
                        index++
                      ) ...[
                        _ClassSummaryRow(summary: summaries[index]),
                        if (index < summaries.length - 1)
                          Divider(height: 1, color: scheme.outlineVariant),
                      ],
                    ],
                  ),
                ),
                if (summaries.length == 20)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Showing 20 most recent summaries. Open Library to browse everything.',
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ClassStat extends StatelessWidget {
  const _ClassStat({
    required this.icon,
    required this.label,
    required this.value,
    this.accent,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: accent ?? scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Text(
          value,
          style: text.titleMedium?.copyWith(
            color: accent ?? scheme.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _ClassSummaryRow extends StatelessWidget {
  const _ClassSummaryRow({required this.summary});
  final _RecentSummary summary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hasLocal =
        summary.job?.summaryJson != null || summary.job?.transcriptJson != null;
    final sourceLabel = summary.isNotionOnly
        ? 'Notion'
        : hasLocal
        ? 'ClassSync · Saved locally'
        : 'ClassSync · Synced';

    return InkWell(
      onTap: () => _openRecentSummary(context, summary),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    summary.title,
                    style: text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${DateFormat.yMMMd().format(summary.date.toLocal())} · $sourceLabel',
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (summary.job == null)
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              )
            else
              StatusBadge(summary.job!.status),
          ],
        ),
      ),
    );
  }
}

List<_RecentSummary> _recentSummaries(
  List<SyncJob> jobs,
  List<NotionSummaryRecord> notionSummaries,
) {
  final linkedNotionPages = jobs
      .map((job) => job.notionPageId)
      .whereType<String>()
      .toSet();
  final output =
      <_RecentSummary>[
        ...jobs
            .where(
              (job) =>
                  job.summaryJson != null ||
                  job.summaryTitle != null ||
                  job.notionPageId != null,
            )
            .map(_RecentSummary.fromJob),
        ...notionSummaries
            .where((summary) => !linkedNotionPages.contains(summary.id))
            .map(_RecentSummary.fromNotion),
      ]..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        return byDate == 0 ? b.id.compareTo(a.id) : byDate;
      });
  return output.take(20).toList();
}

void _openRecentSummary(BuildContext context, _RecentSummary summary) {
  if (summary.job case final job?) {
    if (job.notionPageId case final pageId?) {
      context.go(
        Uri(
          path: '/library/${Uri.encodeComponent(pageId)}',
          queryParameters: {
            'title': job.summaryTitle ?? job.title,
            if (job.notionUrl != null) 'url': job.notionUrl!,
          },
        ).toString(),
      );
      return;
    }
    context.go('/sync/${job.id}');
    return;
  }
  final notion = summary.notion!;
  context.go(
    Uri(
      path: '/library/${Uri.encodeComponent(notion.id)}',
      queryParameters: {
        'title': notion.title,
        if (notion.url != null) 'url': notion.url!,
      },
    ).toString(),
  );
}

class _RecentSummary {
  const _RecentSummary._({
    required this.id,
    required this.title,
    required this.date,
    this.job,
    this.notion,
  });

  factory _RecentSummary.fromJob(SyncJob job) => _RecentSummary._(
    id: job.id,
    title: job.summaryTitle ?? job.title,
    date: job.meetingDate,
    job: job,
  );

  factory _RecentSummary.fromNotion(NotionSummaryRecord summary) =>
      _RecentSummary._(
        id: summary.id,
        title: summary.title,
        date: summary.date ?? DateTime(0),
        notion: summary,
      );

  final String id;
  final String title;
  final DateTime date;
  final SyncJob? job;
  final NotionSummaryRecord? notion;

  bool get isNotionOnly => notion != null;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
