import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../l10n/classsync_localization.dart';

import '../../core/providers.dart';
import '../../domain/academic/academic_models.dart';
import '../../domain/sync/sync_models.dart';
import '../shared/page_frame.dart';

class ClassesScreen extends ConsumerStatefulWidget {
  const ClassesScreen({super.key});

  @override
  ConsumerState<ClassesScreen> createState() => _ClassesScreenState();
}

class _ClassesScreenState extends ConsumerState<ClassesScreen> {
  var _refreshing = false;
  final _query = TextEditingController();
  String _term = '';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(syncCoordinatorProvider).refreshActiveSubjects();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Classes refreshed from Notion.')),
        );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not refresh classes: $error')),
        );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subjects = ref.watch(subjectsProvider);
    final jobs = ref.watch(syncJobsProvider).valueOrNull ?? const [];
    return PageFrame(
      folio: AtlasFolio.classes,
      title: context.l10n.navClasses,
      subtitle: context.l10n.classesSubtitle,
      actions: [
        OutlinedButton.icon(
          onPressed: _refreshing ? null : _refresh,
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 18),
          label: Text(
            _refreshing ? context.l10n.refreshing : context.l10n.refresh,
          ),
        ),
      ],
      child: subjects.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => EmptyState(
          icon: Icons.cloud_off_rounded,
          title: context.l10n.classesLoadError,
          message: error.toString(),
        ),
        data: (items) {
          final needle = _term.trim().toLowerCase();
          final matches = needle.isEmpty
              ? items
              : items
                    .where(
                      (subject) =>
                          '${subject.name} ${subject.semesterLabel} ${subject.status}'
                              .toLowerCase()
                              .contains(needle),
                    )
                    .toList();
          final active = items.where((item) => item.isActive).toList();
          final previous = items.where(_isDone).toList();
          final future = items
              .where((item) => !item.isActive && !_isDone(item))
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (items.isNotEmpty) ...[
                TextField(
                  controller: _query,
                  onChanged: (value) => setState(() => _term = value),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    labelText: 'Find a class',
                    hintText: 'Name, semester or status',
                    suffixIcon: _term.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear class search',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _query.clear();
                              setState(() => _term = '');
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 18),
              ],
              if (needle.isNotEmpty) ...[
                SectionHeader(
                  'Search results',
                  meta: '${matches.length} found',
                ),
                if (matches.isEmpty)
                  const EmptyState(
                    icon: Icons.search_off_rounded,
                    title: 'No matching classes',
                    message: 'Try a shorter name, semester or status.',
                  )
                else
                  _SubjectLedger(items: matches, jobs: jobs),
              ] else ...[
                SectionHeader(
                  'Active classes',
                  meta: active.isEmpty ? null : '${active.length} in progress',
                ),
                if (active.isEmpty)
                  const EmptyState(
                    icon: Icons.school_outlined,
                    title: 'No active classes found',
                    message:
                        'Mark current subjects In progress in Notion, then refresh.',
                  )
                else
                  _SubjectLedger(items: active, jobs: jobs),
                const SizedBox(height: 24),
                _ClassDrawer(
                  icon: Icons.upcoming_outlined,
                  title: 'Future classes',
                  hint: 'Not Done',
                  items: future,
                  jobs: jobs,
                ),
                const SizedBox(height: 12),
                _ClassDrawer(
                  icon: Icons.history_rounded,
                  title: 'Previous classes',
                  hint: 'Done',
                  items: previous,
                  jobs: jobs,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

bool _isDone(AcademicSubject subject) =>
    subject.status.trim().toLowerCase() == 'done';

class _SubjectLedger extends StatelessWidget {
  const _SubjectLedger({required this.items, required this.jobs});

  final List<AcademicSubject> items;
  final List<SyncJob> jobs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var index = 0; index < items.length; index++) ...[
            _SubjectRow(
              subject: items[index],
              compact: false,
              jobs: jobs
                  .where((job) => job.subjectId == items[index].notionId)
                  .toList(),
            ),
            if (index < items.length - 1)
              Divider(height: 1, color: scheme.outlineVariant),
          ],
        ],
      ),
    );
  }
}

class _SubjectRow extends StatelessWidget {
  const _SubjectRow({
    required this.subject,
    required this.jobs,
    required this.compact,
  });

  final AcademicSubject subject;
  final List<SyncJob> jobs;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final summaries = jobs.where((job) => job.summaryTitle != null).toList();
    final localCount = jobs
        .where((job) => job.summaryJson != null || job.transcriptJson != null)
        .length;
    final needsReview = jobs
        .where((job) => job.status == SyncJobStatus.needsReview)
        .length;

    return InkWell(
      onTap: () =>
          context.go('/classes/${Uri.encodeComponent(subject.notionId)}'),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 18,
          vertical: compact ? 12 : 16,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(
              compact ? Icons.book_outlined : Icons.menu_book_outlined,
              size: 20,
              color: compact ? scheme.onSurfaceVariant : scheme.primary,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        subject.name,
                        style: compact
                            ? text.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              )
                            : text.titleMedium,
                      ),
                      Text(
                        subject.semesterLabel,
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  if (!compact) ...[
                    const SizedBox(height: 4),
                    Text(
                      summaries.isEmpty
                          ? 'No local summaries yet'
                          : 'Latest: ${summaries.first.summaryTitle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (compact)
              Text(
                subject.status,
                style: text.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (needsReview > 0)
                    _SubjectMetaPill(
                      icon: Icons.rule_rounded,
                      label: '$needsReview review',
                      color: scheme.tertiary,
                    ),
                  if (localCount > 0)
                    _SubjectMetaPill(
                      icon: Icons.offline_pin_outlined,
                      label: '$localCount local',
                      color: scheme.primary,
                    )
                  else if (summaries.isNotEmpty)
                    _SubjectMetaPill(
                      icon: Icons.cloud_done_outlined,
                      label: '${summaries.length} synced',
                      color: scheme.onSurfaceVariant,
                    ),
                ],
              ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _SubjectMetaPill extends StatelessWidget {
  const _SubjectMetaPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClassDrawer extends StatelessWidget {
  const _ClassDrawer({
    required this.icon,
    required this.title,
    required this.hint,
    required this.items,
    required this.jobs,
  });

  final IconData icon;
  final String title;
  final String hint;
  final List<AcademicSubject> items;
  final List<SyncJob> jobs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey(title),
          leading: Icon(icon, size: 20, color: scheme.onSurfaceVariant),
          title: Text(
            title,
            style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            '${items.length} · $hint',
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          children: [
            Divider(height: 1, color: scheme.outlineVariant),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(18),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'No ${title.toLowerCase()} found.',
                    style: text.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              Column(
                children: [
                  for (var index = 0; index < items.length; index++) ...[
                    _SubjectRow(
                      subject: items[index],
                      compact: true,
                      jobs: jobs
                          .where(
                            (job) => job.subjectId == items[index].notionId,
                          )
                          .toList(),
                    ),
                    if (index < items.length - 1)
                      Divider(height: 1, color: scheme.outlineVariant),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}
