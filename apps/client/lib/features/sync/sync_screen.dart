import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/integrations/integration_exception.dart';
import '../../core/providers.dart';
import '../../domain/academic/academic_models.dart';
import '../../domain/sync/sync_models.dart';
import '../shared/page_frame.dart';
import 'job_detail_screen.dart';
import 'lecture_connectivity.dart';
import 'recording_actions.dart';

enum _JobGroup {
  review('Needs review', Icons.rule_rounded),
  failed('Failed', Icons.error_outline_rounded),
  ready('Ready to study', Icons.menu_book_outlined),
  processing('Processing', Icons.autorenew_rounded),
  pending('Pending', Icons.schedule_rounded),
  completed('Completed', Icons.task_alt_rounded);

  const _JobGroup(this.label, this.icon);
  final String label;
  final IconData icon;

  static _JobGroup? of(SyncJob job) => switch (job.status) {
    SyncJobStatus.ignored => null,
    SyncJobStatus.needsReview => review,
    SyncJobStatus.failedRetryable ||
    SyncJobStatus.failedTerminal ||
    SyncJobStatus.corrupt => failed,
    SyncJobStatus.success || SyncJobStatus.duplicate =>
      job.summaryJson != null ||
              job.notionUrl != null ||
              recordingLibraryLocation(job) != null
          ? ready
          : completed,
    _ when job.status.isProcessing => processing,
    _ => pending,
  };
}

SyncJob? _suggestedLecture(List<SyncJob> jobs) {
  for (final group in _JobGroup.values) {
    final job = jobs.where((job) => _JobGroup.of(job) == group).firstOrNull;
    if (job != null) return job;
  }
  return null;
}

class SyncWorkspace extends ConsumerWidget {
  const SyncWorkspace({required this.child, this.jobId, super.key});

  final Widget child;
  final String? jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(syncJobsProvider).value ?? const <SyncJob>[];
    return LayoutBuilder(
      builder: (context, constraints) {
        const queueWidth = 384.0;
        final wide = constraints.maxWidth >= 940;
        final selected = jobId ?? (wide ? _suggestedLecture(jobs)?.id : null);
        return Stack(
          children: [
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: wide ? queueWidth : constraints.maxWidth,
              child: Visibility(
                visible: wide || jobId == null,
                maintainState: true,
                child: SyncScreen(selectedJobId: selected),
              ),
            ),
            PositionedDirectional(
              start: wide ? queueWidth + 1 : 0,
              end: 0,
              top: 0,
              bottom: 0,
              child: Visibility(
                visible: wide || jobId != null,
                maintainState: true,
                child: child,
              ),
            ),
            if (wide)
              const PositionedDirectional(
                top: 0,
                bottom: 0,
                start: queueWidth,
                child: VerticalDivider(width: 1),
              ),
          ],
        );
      },
    );
  }
}

class SyncLanding extends ConsumerWidget {
  const SyncLanding({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(syncJobsProvider).valueOrNull ?? const [];
    final job = _suggestedLecture(jobs);
    if (job != null) {
      return JobDetailScreen(
        key: ValueKey(job.id),
        jobId: job.id,
        showBack: false,
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Lecture details will appear here',
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

enum _JobAction { openSummary, changeSubject, language, discard }

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({this.selectedJobId, super.key});

  final String? selectedJobId;

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> {
  _JobGroup? _filter;

  void _sync() =>
      ref.read(syncControllerProvider.notifier).run(SyncReason.manual);

  @override
  Widget build(BuildContext context) {
    final jobsValue = ref.watch(syncJobsProvider);
    final syncState = ref.watch(syncControllerProvider);
    final offline = ref.watch(lectureOfflineProvider).valueOrNull == true;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final syncError = syncState.error;
    final syncOffline =
        syncError is IntegrationException && syncError.code == 'offline';
    final groups = <_JobGroup, List<SyncJob>>{};
    for (final job in jobsValue.value ?? const <SyncJob>[]) {
      final group = _JobGroup.of(job);
      if (group != null) (groups[group] ??= []).add(job);
    }

    return ColoredBox(
      color: scheme.surface,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: CustomScrollView(
            primary: false,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(
                        width: double.infinity,
                        child: AtlasHeading(
                          folio: AtlasFolio.queue,
                          title: 'Lecture queue',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: syncState.isLoading ? null : _sync,
                            icon: const Icon(Icons.sync_rounded),
                            label: Text(
                              syncState.isLoading ? 'Syncing…' : 'Sync now',
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => _showManualImport(context),
                            icon: const Icon(Icons.note_add_outlined),
                            label: const Text('Import transcript'),
                          ),
                        ],
                      ),
                      if (syncState.isLoading) ...[
                        const SizedBox(height: 12),
                        const LinearProgressIndicator(
                          semanticsLabel: 'Sync in progress',
                        ),
                      ],
                      if (offline || syncOffline || syncState.hasError) ...[
                        const SizedBox(height: 16),
                        Semantics(
                          liveRegion: true,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                offline || syncOffline
                                    ? Icons.cloud_off_outlined
                                    : Icons.error_outline_rounded,
                                color: offline || syncOffline
                                    ? scheme.onSurfaceVariant
                                    : scheme.error,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  offline
                                      ? 'Offline. Saved lectures are still available.'
                                      : syncOffline
                                      ? 'The last sync lost its connection. Use Sync now to try again.'
                                      : syncError is IntegrationException
                                      ? syncError.userMessage
                                      : 'Sync failed. Use Sync now to try again.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (groups.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            _filterChip(null, 'All'),
                            for (final group in _JobGroup.values)
                              if (groups.containsKey(group) || _filter == group)
                                _filterChip(
                                  group,
                                  '${group.label} (${groups[group]?.length ?? 0})',
                                ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (jobsValue.isLoading && !jobsValue.hasValue)
                const SliverToBoxAdapter(
                  child: LinearProgressIndicator(
                    semanticsLabel: 'Loading lectures',
                  ),
                )
              else if (jobsValue.hasError && !jobsValue.hasValue)
                _queueMessage(
                  EmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Could not load lecture queue',
                    message: 'Reload the list to try again.',
                    action: TextButton(
                      onPressed: () => ref.invalidate(syncJobsProvider),
                      child: const Text('Reload queue'),
                    ),
                  ),
                )
              else if (groups.isEmpty)
                _queueMessage(
                  const EmptyState(
                    icon: Icons.inbox_outlined,
                    title: 'No transcripts discovered yet',
                    message:
                        'Sync to look for completed recordings, or import a transcript.',
                  ),
                )
              else if (_filter != null && !groups.containsKey(_filter))
                _queueMessage(
                  EmptyState(
                    icon: Icons.filter_alt_off_rounded,
                    title: 'No matching lectures',
                    message:
                        'This queue no longer has lectures with that status.',
                    action: TextButton(
                      onPressed: () => setState(() => _filter = null),
                      child: const Text('Show all lectures'),
                    ),
                  ),
                )
              else
                for (final group in _JobGroup.values)
                  if (groups[group] case final entries?
                      when _filter == null || _filter == group)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                      sliver: SliverMainAxisGroup(
                        slivers: [
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                children: [
                                  Icon(
                                    group.icon,
                                    size: 20,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Semantics(
                                      header: true,
                                      child: Text(
                                        group.label,
                                        style: text.titleMedium,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SliverToBoxAdapter(child: Divider()),
                          SliverList.separated(
                            itemCount: entries.length,
                            itemBuilder: (context, index) {
                              final job = entries[index];
                              return _JobRow(
                                key: ValueKey(job.id),
                                job: job,
                                selected: job.id == widget.selectedJobId,
                              );
                            },
                            separatorBuilder: (context, index) =>
                                const Divider(),
                          ),
                          const SliverToBoxAdapter(child: Divider()),
                        ],
                      ),
                    ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterChip(_JobGroup? group, String label) => ChoiceChip(
    label: Text(label),
    selected: _filter == group,
    onSelected: (_) => setState(() => _filter = group),
  );

  Widget _queueMessage(Widget child) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
    sliver: SliverToBoxAdapter(child: child),
  );

  Future<void> _showManualImport(BuildContext context) async {
    final titleController = TextEditingController();
    final transcriptController = TextEditingController();
    var importing = false;
    String? importError;
    final jobId = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Import transcript'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleController,
                    decoration: const InputDecoration(
                      labelText: 'Lecture title',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: transcriptController,
                    minLines: 8,
                    maxLines: 16,
                    decoration: const InputDecoration(
                      labelText: 'Transcript',
                      alignLabelWithHint: true,
                    ),
                  ),
                  if (importError != null)
                    Text(
                      importError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: importing ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: importing
                  ? null
                  : () async {
                      if (transcriptController.text.trim().isEmpty) {
                        setDialogState(
                          () => importError = 'Transcript cannot be empty.',
                        );
                        return;
                      }
                      setDialogState(() {
                        importing = true;
                        importError = null;
                      });
                      try {
                        final id = await ref
                            .read(syncCoordinatorProvider)
                            .importTranscript(
                              title: titleController.text,
                              transcriptText: transcriptController.text,
                            );
                        if (context.mounted) Navigator.pop(context, id);
                      } catch (error) {
                        if (context.mounted) {
                          setDialogState(() {
                            importing = false;
                            importError = switch (error) {
                              FormatException() => error.message,
                              IntegrationException() => error.userMessage,
                              _ => 'Import failed. Try again.',
                            };
                          });
                        }
                      }
                    },
              child: const Text('Queue import'),
            ),
          ],
        ),
      ),
    );
    titleController.dispose();
    transcriptController.dispose();
    if (jobId != null && mounted) this.context.go('/sync/$jobId');
  }
}

class _JobRow extends ConsumerWidget {
  const _JobRow({required this.job, required this.selected, super.key});
  final SyncJob job;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connections =
        ref.watch(firefliesConnectionsProvider).valueOrNull ?? const [];
    final subjects =
        ref.watch(activeSubjectsProvider).valueOrNull ??
        const <AcademicSubject>[];
    final sourceName = job.sourceType == 'manual'
        ? 'Manual import'
        : connections
                  .where((item) => job.sourceType == 'fireflies:${item.id}')
                  .firstOrNull
                  ?.name ??
              'Fireflies';

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final note = switch (job.status) {
      SyncJobStatus.needsReview => 'Choose a class',
      SyncJobStatus.failedRetryable ||
      SyncJobStatus.failedTerminal => 'Open to see what failed',
      SyncJobStatus.corrupt => 'Open diagnostics',
      SyncJobStatus.fetchingTranscript => 'Fetching transcript',
      SyncJobStatus.classifying => 'Identifying class',
      SyncJobStatus.summarizing => 'Writing summary',
      SyncJobStatus.publishing => 'Publishing summary',
      _ => null,
    };
    final available = [
      if (job.summaryJson != null)
        'Local summary'
      else if (recordingLibraryLocation(job) != null || job.notionUrl != null)
        'Summary in Notion',
      if (job.transcriptJson != null) 'Local transcript',
    ];
    return Material(
      color: selected ? scheme.primaryContainer : Colors.transparent,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              selected: selected,
              button: true,
              child: InkWell(
                focusColor: scheme.primary.withValues(alpha: 0.20),
                onTap: () => _openJob(context, job),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(job.title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        [
                          job.subjectName ?? sourceName,
                          DateFormat.MMMd().format(job.meetingDate.toLocal()),
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (note != null || available.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          [?note, ...available].join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color:
                                note != null &&
                                    _JobGroup.of(job) == _JobGroup.failed
                                ? scheme.error
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          PopupMenuButton<_JobAction>(
            tooltip: 'Transcript actions',
            onSelected: (action) =>
                _handleAction(context, ref, subjects, action),
            itemBuilder: (context) => [
              if (recordingLibraryLocation(job) != null)
                const PopupMenuItem(
                  value: _JobAction.openSummary,
                  child: Text('Read summary'),
                ),
              if (!job.status.isProcessing && subjects.isNotEmpty)
                const PopupMenuItem(
                  value: _JobAction.changeSubject,
                  child: Text('Change class'),
                ),
              PopupMenuItem(
                value: _JobAction.language,
                enabled: !job.status.isProcessing,
                child: Text(
                  'Summary language${job.summaryLanguageOverride == null ? '' : ': ${job.summaryLanguageOverride}'}',
                ),
              ),
              if (job.canDiscardAt(DateTime.now()))
                PopupMenuItem(
                  value: _JobAction.discard,
                  child: discardRecordingLabel(context),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    List<AcademicSubject> subjects,
    _JobAction action,
  ) async {
    switch (action) {
      case _JobAction.openSummary:
        if (recordingLibraryLocation(job) case final location?) {
          context.push(location);
        }
      case _JobAction.changeSubject:
        await _chooseSubject(context, ref, subjects);
      case _JobAction.language:
        await _chooseLanguage(context, ref);
      case _JobAction.discard:
        await confirmDiscardRecording(context, ref, job);
    }
  }

  Future<void> _chooseSubject(
    BuildContext context,
    WidgetRef ref,
    List<AcademicSubject> subjects,
  ) async {
    if (subjects.isEmpty) return;
    var selectedId =
        subjects.any((subject) => subject.notionId == job.subjectId)
        ? job.subjectId!
        : subjects.first.notionId;
    final selected = await showDialog<AcademicSubject>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final reconfirming = selectedId == job.subjectId;
          return AlertDialog(
            title: Text(
              job.subjectId == null ? 'Choose class' : 'Change class',
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: selectedId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Active class',
                    ),
                    items: subjects
                        .map(
                          (subject) => DropdownMenuItem(
                            value: subject.notionId,
                            child: Text(
                              subject.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedId = value);
                      }
                    },
                  ),
                  if (job.notionPageId != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      reconfirming
                          ? 'Using the current class again regenerates the summary with this class as authoritative and updates the existing Notion page.'
                          : 'Changing the class regenerates the summary, updates the existing Notion page, and refreshes lecture tasks without creating a duplicate.',
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  subjects.firstWhere(
                    (subject) => subject.notionId == selectedId,
                  ),
                ),
                child: Text(
                  reconfirming && job.notionPageId != null
                      ? 'Regenerate summary'
                      : 'Use class',
                ),
              ),
            ],
          );
        },
      ),
    );
    if (selected == null || !context.mounted) return;
    final reconfirmed = selected.notionId == job.subjectId;
    try {
      await ref.read(syncCoordinatorProvider).confirmSubject(job.id, selected);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reconfirmed
                ? 'Summary regenerated using ${selected.name} as the authoritative class.'
                : 'Class changed to ${selected.name}.',
          ),
        ),
      );
    } on IntegrationException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.userMessage)));
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not update class: $error')));
    }
  }

  Future<void> _chooseLanguage(BuildContext context, WidgetRef ref) async {
    final settings = ref.read(settingsProvider).valueOrNull;
    final defaultLanguage = settings?.summaryLanguage ?? 'app default';
    final controller = TextEditingController(
      text: job.summaryLanguageOverride ?? '',
    );
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Summary language'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Language for this transcript',
                  hintText: 'e.g. English',
                  helperText:
                      'Leave blank to use the app default: $defaultLanguage',
                ),
                onSubmitted: (value) =>
                    Navigator.pop(dialogContext, value.trim()),
              ),
              if (job.summaryJson != null || job.notionPageId != null) ...[
                const SizedBox(height: 14),
                const Text(
                  'This transcript already has a summary. Changing the language will regenerate it and update the published Library entry.',
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, ''),
            child: const Text('Use default'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (selected == null || !context.mounted) return;
    try {
      await ref
          .read(syncCoordinatorProvider)
          .setSummaryLanguage(job.id, selected.isEmpty ? null : selected);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            selected.isEmpty
                ? 'This transcript now uses the default summary language.'
                : 'Summary language set to $selected.',
          ),
        ),
      );
    } on IntegrationException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.userMessage)));
    }
  }
}

void _openJob(BuildContext context, SyncJob job) {
  context.go('/sync/${job.id}');
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
