import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/integrations/integration_exception.dart';
import '../../core/providers.dart';
import '../../domain/sync/sync_models.dart';
import '../../domain/academic/academic_models.dart';
import '../library/library_location.dart';

String? recordingLibraryLocation(SyncJob job) {
  final pageId = job.notionPageId?.trim();
  if (pageId == null || pageId.isEmpty) return null;
  return libraryLocation(
    pageId,
    title: job.summaryTitle ?? job.title,
    url: job.notionUrl,
  );
}

Widget discardRecordingLabel(BuildContext context) {
  final color = Theme.of(context).colorScheme.error;
  return Row(
    children: [
      Icon(Icons.delete_outline_rounded, color: color),
      const SizedBox(width: 8),
      Flexible(
        child: Text('Discard transcript', style: TextStyle(color: color)),
      ),
    ],
  );
}

Future<bool> confirmDiscardRecording(
  BuildContext context,
  WidgetRef ref,
  SyncJob job,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final colors = Theme.of(context).colorScheme;
      return AlertDialog(
        title: const Text('Discard transcript?'),
        content: Text(
          '“${job.title}” will leave Recordings. ClassSync will clear its '
          'cached transcript and partial summaries, remove derived lecture '
          'tasks, and keep a record to prevent rediscovery. '
          'The original recording stays in Fireflies.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      );
    },
  );
  if (confirmed != true || !context.mounted) return false;
  String message;
  var discarded = false;
  try {
    await ref.read(syncCoordinatorProvider).discardJob(job.id);
    discarded = true;
    message = 'Transcript discarded.';
  } on IntegrationException catch (error) {
    message = error.userMessage;
  } catch (_) {
    message = 'Could not discard the transcript. Try again.';
  }
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
  return discarded;
}

Future<void> chooseRecordingClass(
  BuildContext context,
  WidgetRef ref,
  SyncJob job,
  List<AcademicSubject> subjects,
) async {
  if (subjects.isEmpty) return;
  var selectedId = subjects.any((subject) => subject.notionId == job.subjectId)
      ? job.subjectId!
      : subjects.first.notionId;
  final selected = await showDialog<AcademicSubject>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        scrollable: true,
        title: Text(job.subjectId == null ? 'Choose class' : 'Change class'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Active class'),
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
                const Text(
                  'ClassSync will regenerate the summary in the new class. The old summary is hidden here and archived in Notion only after the new page is published.',
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed:
                selectedId == job.subjectId &&
                    (job.status == SyncJobStatus.success ||
                        job.status == SyncJobStatus.duplicate)
                ? null
                : () => Navigator.pop(
                    context,
                    subjects.firstWhere(
                      (subject) => subject.notionId == selectedId,
                    ),
                  ),
            child: const Text('Use class'),
          ),
        ],
      ),
    ),
  );
  if (selected != null && context.mounted) {
    await applyRecordingClass(context, ref, job, selected);
  }
}

Future<void> applyRecordingClass(
  BuildContext context,
  WidgetRef ref,
  SyncJob job,
  AcademicSubject subject,
) async {
  try {
    await ref.read(syncCoordinatorProvider).confirmSubject(job.id, subject);
    if (!context.mounted) return;
    refreshNotionLists(ref);
    final current = await ref.read(databaseProvider).readJob(job.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          current?.replacementPending == true
              ? 'Class selected. Open this recording to see replacement progress.'
              : 'Class changed to ${subject.name}.',
        ),
      ),
    );
  } on IntegrationException catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error.userMessage)));
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not update the class.')),
    );
  }
}
