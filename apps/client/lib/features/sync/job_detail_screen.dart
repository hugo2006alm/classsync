import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:go_router/go_router.dart';

import '../../core/integrations/integration_exception.dart';
import '../../core/logging/redactor.dart';
import '../../core/providers.dart';
import '../../core/security/trusted_url_launcher.dart';
import '../../domain/academic/academic_models.dart';
import '../../domain/sync/sync_models.dart';
import '../shared/page_frame.dart';
import '../shared/status_badge.dart';
import 'lecture_connectivity.dart';
import 'recording_actions.dart';

class JobDetailScreen extends ConsumerWidget {
  const JobDetailScreen({required this.jobId, this.showBack = true, super.key});

  final String jobId;
  final bool showBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobValue = ref.watch(syncJobProvider(jobId));
    final timeline =
        ref.watch(jobTimelineProvider(jobId)).valueOrNull ?? const [];
    final subjects = ref.watch(activeSubjectsProvider).valueOrNull ?? const [];
    final connections =
        ref.watch(firefliesConnectionsProvider).valueOrNull ?? const [];
    final offline = ref.watch(lectureOfflineProvider).valueOrNull == true;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return ColoredBox(
      color: scheme.surfaceContainerLowest,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showBack)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => context.pop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                      label: const Text('Back to queue'),
                    ),
                  ),
                jobValue.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: LinearProgressIndicator(
                      semanticsLabel: 'Loading lecture',
                    ),
                  ),
                  error: (error, stack) => EmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Could not load lecture',
                    message: 'Reload this lecture to try again.',
                    action: TextButton(
                      onPressed: () => ref.invalidate(syncJobProvider(jobId)),
                      child: const Text('Reload lecture'),
                    ),
                  ),
                  data: (job) {
                    if (job == null) {
                      return const EmptyState(
                        icon: Icons.search_off_rounded,
                        title: 'This lecture is unavailable',
                        message: 'It may have been cleared from this device.',
                      );
                    }
                    final source = job.sourceType == 'manual'
                        ? 'Manual import'
                        : connections
                                  .where(
                                    (item) =>
                                        job.sourceType ==
                                        'fireflies:${item.id}',
                                  )
                                  .firstOrNull
                                  ?.name ??
                              'Fireflies';
                    final effectiveTimeline = _effectiveTimeline(job, timeline);
                    final statusSynced = timeline.any(
                      (event) =>
                          event.stage == job.status.wireName &&
                          event.message.startsWith(
                            'Status synced from another device:',
                          ),
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 8),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              StatusBadge(job.status),
                              if (offline)
                                const _ContentLabel(
                                  icon: Icons.cloud_off_outlined,
                                  label: 'Offline',
                                ),
                              if (statusSynced)
                                const _ContentLabel(
                                  icon: Icons.cloud_done_outlined,
                                  label: 'Status synced from another device',
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        AtlasHeading(folio: AtlasFolio.queue, title: job.title),
                        const SizedBox(height: 8),
                        Text(
                          [
                            DateFormat.yMMMd().add_Hm().format(
                              job.meetingDate.toLocal(),
                            ),
                            source,
                            ?job.subjectName,
                          ].join(' · '),
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 20),
                        _JobContent(
                          job: job,
                          subjects: subjects,
                          events: effectiveTimeline,
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

List<JobTimelineEvent> _effectiveTimeline(
  SyncJob job,
  List<JobTimelineEvent> local,
) {
  if (!job.status.isTerminal ||
      local.any((event) => event.stage == job.status.wireName)) {
    return local;
  }
  return [
    ...local,
    JobTimelineEvent(
      id: -1,
      jobId: job.id,
      stage: job.status.wireName,
      message: switch (job.status) {
        SyncJobStatus.success => 'Summary completed',
        SyncJobStatus.duplicate => 'Summary already completed for this account',
        SyncJobStatus.ignored => 'Lecture ignored',
        SyncJobStatus.failedTerminal => 'Processing failed',
        _ => 'Status: ${job.status.wireName}',
      },
      createdAt: job.completedAt ?? job.updatedAt,
    ),
  ];
}

Future<void> _openUrl(
  BuildContext context,
  String value,
  Set<String> hosts,
) async {
  if (await launchTrustedUrl(value, allowedHosts: hosts)) return;
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Blocked invalid external link.')),
  );
}

class _JobContent extends ConsumerWidget {
  const _JobContent({
    required this.job,
    required this.subjects,
    required this.events,
  });

  final SyncJob job;
  final List<AcademicSubject> subjects;
  final List<JobTimelineEvent> events;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(lectureOfflineProvider).valueOrNull == true;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final summary = job.summaryJson == null || job.replacementPending
        ? null
        : LectureSummary.decode(job.summaryJson!);
    final transcript = job.transcriptJson == null
        ? null
        : LectureTranscript.fromStoredJson(job.transcriptJson!).plainText;
    final candidates = _candidates(job.classificationCandidatesJson);
    final review = job.status == SyncJobStatus.needsReview;
    final stale = _isStaleProcessing(job);
    final retryable =
        job.status == SyncJobStatus.failedRetryable ||
        job.status == SyncJobStatus.failedTerminal ||
        stale;
    final canReprocess =
        job.notionPageId != null &&
        job.summaryReplacement == null &&
        !job.isBusyAt(DateTime.now());
    final canDiscard = job.canDiscardAt(DateTime.now());
    final library = recordingLibraryLocation(job);
    final mainAction =
        retryable ||
        review ||
        (summary == null && (library != null || job.notionUrl != null));
    final browseTranscript = transcript == null
        ? null
        : () => _showFullTranscript(context, job.title, transcript);
    final activeCandidates = [
      for (final candidate in candidates)
        if (subjects
                .where((subject) => subject.notionId == candidate.subjectId)
                .firstOrNull
            case final subject?)
          (candidate, subject),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (review ||
            retryable ||
            job.status.isProcessing ||
            job.status == SyncJobStatus.corrupt)
          Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: retryable
                    ? scheme.errorContainer
                    : scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        switch (job.status) {
                          SyncJobStatus.needsReview => 'Confirm the class',
                          SyncJobStatus.corrupt =>
                            'Lecture status is unavailable',
                          _ when stale => 'Processing was interrupted',
                          _ when retryable => 'Processing failed',
                          SyncJobStatus.fetchingTranscript =>
                            'Fetching transcript',
                          SyncJobStatus.classifying => 'Identifying the class',
                          SyncJobStatus.summarizing => 'Writing the summary',
                          _ => 'Publishing the summary',
                        },
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: retryable
                              ? scheme.onErrorContainer
                              : scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      switch (job.status) {
                        SyncJobStatus.needsReview when subjects.isEmpty =>
                          'No active classes are available on this device. Check Classes before confirming.',
                        SyncJobStatus.needsReview =>
                          'Choose the active class for this lecture to continue processing.',
                        SyncJobStatus.corrupt =>
                          'Open Diagnostics to see the stored job status.',
                        _ when _showsCurrentError(job) => job.lastErrorMessage!,
                        _ when stale =>
                          'Recover this lecture to restart the interrupted step.',
                        _ when retryable =>
                          'Open Diagnostics for details, or retry this lecture.',
                        _ =>
                          'The summary will appear here when it is available.',
                      },
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: retryable
                            ? scheme.onErrorContainer
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    if (review && subjects.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (final (candidate, subject) in activeCandidates.take(
                        3,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: FilledButton.tonal(
                            onPressed: () =>
                                applyRecordingClass(context, ref, job, subject),
                            child: Text(
                              '${candidate.subjectName} · ${(candidate.confidence * 100).round()}% match',
                            ),
                          ),
                        ),
                      TextButton.icon(
                        onPressed: () =>
                            chooseRecordingClass(context, ref, job, subjects),
                        icon: const Icon(Icons.list_alt_rounded),
                        label: Text(
                          activeCandidates.isEmpty
                              ? 'Choose class'
                              : 'Choose another class',
                        ),
                      ),
                    ],
                    if (retryable) ...[
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () =>
                            ref.read(syncCoordinatorProvider).retryJob(job.id),
                        icon: const Icon(Icons.replay_rounded),
                        label: Text(stale ? 'Recover' : 'Retry lecture'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        if (job.summaryReplacement case final journal?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    journal.published
                        ? 'The replacement is ready; the old page still needs archiving.'
                        : 'The old page stays in Notion while this replacement is pending.',
                  ),
                  if (journal.published ||
                      (retryable &&
                          !journal.createAttempted &&
                          journal.newPageId == null))
                    TextButton(
                      onPressed: () async {
                        final service = ref.read(syncCoordinatorProvider);
                        try {
                          if (journal.published) {
                            await service.retryPreviousSummaryArchive(job.id);
                          } else {
                            await service.restorePreviousSummary(job.id);
                          }
                          if (context.mounted) refreshNotionLists(ref);
                        } on IntegrationException catch (error) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(error.userMessage)),
                            );
                          }
                        }
                      },
                      child: Text(
                        journal.published
                            ? 'Retry Notion archive'
                            : 'Restore previous summary',
                      ),
                    ),
                ],
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!retryable && !review && summary == null && library != null)
              FilledButton.icon(
                onPressed: () => context.push(library),
                icon: const Icon(Icons.menu_book_outlined),
                label: const Text('Read in Library'),
              ),
            if (job.notionUrl case final url?
                when !retryable &&
                    !review &&
                    summary == null &&
                    library == null)
              FilledButton.icon(
                onPressed: () => _openUrl(context, url, trustedNotionHosts),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Open in Notion'),
              ),
            if (browseTranscript == null && job.sourceType != 'manual')
              OutlinedButton.icon(
                onPressed: offline
                    ? null
                    : () => _showRemoteTranscript(context, job),
                icon: const Icon(Icons.cloud_download_outlined),
                label: const Text('Read from Fireflies'),
              ),
            if (browseTranscript != null)
              Tooltip(
                message: 'Open full transcript',
                child: mainAction || summary != null
                    ? OutlinedButton.icon(
                        onPressed: browseTranscript,
                        icon: const Icon(Icons.article_outlined),
                        label: const Text('Read transcript'),
                      )
                    : FilledButton.icon(
                        onPressed: browseTranscript,
                        icon: const Icon(Icons.article_outlined),
                        label: const Text('Read transcript'),
                      ),
              ),
            if (library != null && (retryable || review || summary != null))
              TextButton.icon(
                onPressed: () => context.push(library),
                icon: const Icon(Icons.menu_book_outlined),
                label: const Text('Read in Library'),
              ),
            if (job.notionUrl case final url?
                when retryable || review || summary != null || library != null)
              TextButton.icon(
                onPressed: () => _openUrl(context, url, trustedNotionHosts),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Open in Notion'),
              ),
            if (job.firefliesUrl case final url?)
              TextButton.icon(
                onPressed: () => _openUrl(context, url, const {'fireflies.ai'}),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Fireflies'),
              ),
            if (!review &&
                subjects.isNotEmpty &&
                !job.status.isProcessing &&
                job.summaryReplacement == null)
              TextButton(
                onPressed: () =>
                    chooseRecordingClass(context, ref, job, subjects),
                child: Text(
                  job.subjectId == null ? 'Choose class' : 'Change class',
                ),
              ),
            if (canReprocess || canDiscard)
              PopupMenuButton<_RecordingAction>(
                tooltip: 'Recording actions',
                onSelected: (action) async {
                  if (action == _RecordingAction.discard) {
                    final discarded = await confirmDiscardRecording(
                      context,
                      ref,
                      job,
                    );
                    if (discarded && context.mounted) context.go('/sync');
                  } else {
                    await _confirmReprocess(context, ref, job, action);
                  }
                },
                itemBuilder: (context) => [
                  if (canReprocess) ...const [
                    PopupMenuItem(
                      value: _RecordingAction.regenerate,
                      child: Text('Regenerate summary'),
                    ),
                    PopupMenuItem(
                      value: _RecordingAction.reclassify,
                      child: Text('Reclassify subject'),
                    ),
                    PopupMenuItem(
                      value: _RecordingAction.republish,
                      child: Text('Republish summary'),
                    ),
                  ],
                  if (canDiscard)
                    PopupMenuItem(
                      value: _RecordingAction.discard,
                      child: discardRecordingLabel(context),
                    ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (transcript != null)
          const _ContentLabel(
            icon: Icons.download_done_rounded,
            label: 'Transcript on this device',
          )
        else
          _ContentLabel(
            icon: Icons.cloud_outlined,
            label: job.sourceType == 'manual'
                ? 'No transcript stored for this manual import'
                : 'Transcript not stored on this device',
          ),
        const SizedBox(height: 24),
        const Divider(),
        if (summary != null) ...[
          const SizedBox(height: 20),
          const _ContentLabel(
            icon: Icons.download_done_rounded,
            label: 'Summary on this device',
          ),
          const SizedBox(height: 12),
          _SummaryPreview(summary: summary, lectureTitle: job.title),
          const SizedBox(height: 24),
          const Divider(),
        ] else if (job.hasPublishedSummary && !job.replacementPending) ...[
          const SizedBox(height: 20),
          _ContentLabel(
            icon: Icons.cloud_outlined,
            label: library != null || job.notionUrl != null
                ? 'Summary in Notion'
                : 'Summary unavailable on this device',
          ),
          const SizedBox(height: 8),
          Text(
            job.summaryTitle ?? 'Published summary',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 20),
          const Divider(),
        ],
        _DetailSection(
          title: 'Classification',
          icon: Icons.route_outlined,
          child: candidates.isEmpty
              ? Text(_classificationMessage(job))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (job.classificationConfidence case final confidence?)
                      Text(
                        '${(confidence * 100).round()}% classification confidence',
                      ),
                    for (final candidate in candidates)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${candidate.subjectName} · ${(candidate.confidence * 100).round()}%',
                        ),
                      ),
                  ],
                ),
        ),
        const Divider(),
        _DetailSection(
          title: 'Pipeline timeline',
          icon: Icons.history_rounded,
          child: _Timeline(events: events),
        ),
        const Divider(),
        _DetailSection(
          title: 'Diagnostics',
          icon: Icons.monitor_heart_outlined,
          child: SelectableText(
            SecretRedactor.redact(
              'Job ${job.id}\nSource ${job.firefliesId}\nStatus ${job.status.wireName}\nAttempts ${job.attemptCount}\nError ${job.lastErrorType ?? 'none'}',
            ),
          ),
        ),
      ],
    );
  }
}

class _ContentLabel extends StatelessWidget {
  const _ContentLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({
    required this.title,
    required this.icon,
    required this.child,
  });
  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    shape: const Border(),
    collapsedShape: const Border(),
    leading: Icon(icon, size: 20),
    title: Text(title),
    childrenPadding: const EdgeInsets.only(bottom: 16),
    children: [
      Align(alignment: AlignmentDirectional.centerStart, child: child),
    ],
  );
}

class _SummaryPreview extends StatelessWidget {
  const _SummaryPreview({required this.summary, required this.lectureTitle});
  final LectureSummary summary;
  final String lectureTitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (summary.title != lectureTitle) ...[
        Text(summary.title, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
      ],
      Text(summary.context, style: Theme.of(context).textTheme.bodyLarge),
      for (final section in summary.sections) ...[
        const SizedBox(height: 18),
        Text(section.title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(section.content, style: Theme.of(context).textTheme.bodyLarge),
        for (final point in section.keyPoints)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text('• $point'),
          ),
      ],
      ..._summaryGroup(context, 'Ênfase do docente', summary.teacherEmphasis),
      ..._summaryGroup(
        context,
        'Detalhes pequenos mas importantes',
        summary.importantDetails,
      ),
      ..._summaryGroup(
        context,
        'Perguntas e respostas',
        summary.questionsAndAnswers,
      ),
      ..._summaryGroup(
        context,
        'Tarefas, prazos e avisos',
        summary.assignmentsAndDeadlines,
      ),
      ..._summaryGroup(context, 'Pistas para avaliação', summary.examHints),
      if (summary.conclusions.isNotEmpty) ...[
        const SizedBox(height: 18),
        Text(
          'Conclusões e Pontos-Chave',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final point in summary.conclusions)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text('• $point'),
          ),
      ],
    ],
  );
}

bool _showsCurrentError(SyncJob job) =>
    job.lastErrorMessage != null &&
    (job.status == SyncJobStatus.failedRetryable ||
        job.status == SyncJobStatus.failedTerminal);

bool _isStaleProcessing(SyncJob job) {
  if (!job.status.isProcessing) return false;
  final now = DateTime.now().toUtc();
  if (job.leaseExpiresAt case final expires?) return !expires.isAfter(now);
  final started = job.startedAt;
  return started != null &&
      now.difference(started.toUtc()) >= const Duration(minutes: 30);
}

String _classificationMessage(SyncJob job) {
  if (job.subjectName != null) {
    return 'Selected class: ${job.subjectName}. Detailed classification evidence is not stored on this device.';
  }
  if (job.status == SyncJobStatus.success ||
      job.status == SyncJobStatus.duplicate) {
    return 'The selected class is unavailable on this device.';
  }
  return 'Classification has not run yet.';
}

Future<void> _showFullTranscript(
  BuildContext context,
  String title,
  String transcript,
) => showDialog<void>(
  context: context,
  useSafeArea: false,
  builder: (context) => Dialog.fullscreen(
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
      },
      child: _TranscriptReader(title: title, transcript: transcript),
    ),
  ),
);

final _remoteTranscriptProvider = FutureProvider.autoDispose
    .family<LectureTranscript, String>(
      (ref, jobId) =>
          ref.watch(syncCoordinatorProvider).readTranscriptForDisplay(jobId),
    );

Future<void> _showRemoteTranscript(BuildContext context, SyncJob job) =>
    showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (context) =>
          Dialog.fullscreen(child: _RemoteTranscriptReader(job: job)),
    );

class _RemoteTranscriptReader extends ConsumerWidget {
  const _RemoteTranscriptReader({required this.job});
  final SyncJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = _remoteTranscriptProvider(job.id);
    return ref
        .watch(provider)
        .when(
          data: (value) => _TranscriptReader(
            title: job.title,
            transcript: value.plainText,
            remote: true,
          ),
          loading: () => Scaffold(
            appBar: AppBar(title: const Text('Transcript')),
            body: const Center(
              child: CircularProgressIndicator(
                semanticsLabel: 'Reading transcript from Fireflies',
              ),
            ),
          ),
          error: (error, stack) => Scaffold(
            appBar: AppBar(title: const Text('Transcript')),
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: EmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Could not open this transcript',
                message: error is IntegrationException
                    ? error.userMessage
                    : 'Fireflies could not return this recording.',
                action: TextButton(
                  onPressed: () => ref.invalidate(provider),
                  child: const Text('Try again'),
                ),
              ),
            ),
          ),
        );
  }
}

class _TranscriptReader extends StatelessWidget {
  const _TranscriptReader({
    required this.title,
    required this.transcript,
    this.remote = false,
  });

  final String title;
  final String transcript;
  final bool remote;

  static final _timedLine = RegExp(r'^\[(\d{2}:\d{2}:\d{2})\] ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lines = transcript.split('\n');

    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: scheme.surfaceContainerLow,
        leading: IconButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          tooltip: 'Close transcript',
          icon: const Icon(Icons.close_rounded),
        ),
        title: const Text('Transcript'),
        actions: [
          IconButton(
            tooltip: 'Copy full transcript',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await Clipboard.setData(ClipboardData(text: transcript));
              if (context.mounted) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Transcript copied')),
                );
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Scrollbar(
          child: SingleChildScrollView(
            primary: true,
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 56),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 660),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(title, style: theme.textTheme.headlineLarge),
                    ),
                    const SizedBox(height: 8),
                    _ContentLabel(
                      icon: remote
                          ? Icons.cloud_outlined
                          : Icons.download_done_rounded,
                      label: remote
                          ? 'Read from Fireflies • Not saved'
                          : 'Transcript on this device',
                    ),
                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 20),
                    SelectionArea(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            for (var index = 0; index < lines.length; index++)
                              ..._readingLine(lines[index], index, scheme),
                          ],
                        ),
                        style: theme.textTheme.bodyLarge?.copyWith(
                          height: 1.65,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static List<TextSpan> _readingLine(
    String line,
    int index,
    ColorScheme scheme,
  ) {
    final timestamp = _timedLine.matchAsPrefix(line);
    if (timestamp == null) {
      return [TextSpan(text: index == 0 ? line : '\n$line')];
    }
    return [
      if (index != 0) const TextSpan(text: '\n\n'),
      TextSpan(
        text: '${timestamp.group(1)}  ',
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
      TextSpan(text: line.substring(timestamp.end)),
    ];
  }
}

List<Widget> _summaryGroup(
  BuildContext context,
  String title,
  List<String> items,
) => items.isEmpty
    ? const []
    : [
        const SizedBox(height: 18),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text('• $item'),
          ),
      ];

class _Timeline extends StatelessWidget {
  const _Timeline({required this.events});
  final List<JobTimelineEvent> events;

  @override
  Widget build(BuildContext context) => events.isEmpty
      ? const Text('No pipeline events recorded.')
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final event in events)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '${DateFormat.Hm().format(event.createdAt.toLocal())} · ${event.message}',
                ),
              ),
          ],
        );
}

List<ClassificationCandidate> _candidates(String? source) {
  if (source == null) return const [];
  try {
    final json = jsonDecode(source) as Map<String, dynamic>;
    return ClassificationResult.fromJson(json).candidates;
  } catch (_) {
    return const [];
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

enum _RecordingAction { regenerate, reclassify, republish, discard }

Future<void> _confirmReprocess(
  BuildContext context,
  WidgetRef ref,
  SyncJob job,
  _RecordingAction action,
) async {
  final label = switch (action) {
    _RecordingAction.regenerate => 'regenerate this summary',
    _RecordingAction.reclassify => 'reclassify this lecture',
    _RecordingAction.republish => 'republish this summary',
    _RecordingAction.discard => throw ArgumentError.value(action),
  };
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Reprocess lecture?'),
      content: Text(
        action == _RecordingAction.republish
            ? 'ClassSync will $label on the existing page.'
            : 'ClassSync will $label and publish a new page. The old page will be archived only after its replacement is ready.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Continue'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final coordinator = ref.read(syncCoordinatorProvider);
  try {
    switch (action) {
      case _RecordingAction.regenerate:
        await coordinator.regenerateSummary(job.id);
      case _RecordingAction.reclassify:
        await coordinator.reclassifyJob(job.id);
      case _RecordingAction.republish:
        await coordinator.republishJob(job.id);
      case _RecordingAction.discard:
        throw ArgumentError.value(action);
    }
    if (context.mounted) refreshNotionLists(ref);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }
}
