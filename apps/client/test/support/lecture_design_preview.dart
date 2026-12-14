import 'dart:convert';

import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:classsync/features/sync/lecture_connectivity.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class _EmptyCredentials extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

final sampleDate = DateTime(2026, 12, 8, 10, 30);

final sampleSubject = AcademicSubject(
  notionId: 'sample-subject',
  name: 'Algorithms',
  year: '2',
  semester: '1',
  status: 'In progress',
  lastSyncedAt: sampleDate,
);

const sampleLines = [
  'Today we use the campus shuttle map to model a problem as a graph. Each stop becomes a vertex, and a direct connection becomes an edge.',
  'Start with the Library in the queue. When it leaves the queue, mark its unvisited neighbours and add them to the back.',
  'Why do we mark a stop when we add it to the queue?',
  'Two routes can lead to the same stop. Marking it on discovery prevents duplicate entries and preserves the first route we found.',
  'Breadth-first search gives the fewest stops on an unweighted route. If each road has its own travel time, that guarantee no longer applies.',
  'For practice, draw six stops and list the queue after each step. Then reconstruct the path backwards from the last stop.',
];

SyncJob _job(
  String id,
  String title,
  SyncJobStatus status, {
  bool localTranscript = false,
  bool localSummary = false,
  bool published = false,
}) => SyncJob(
  id: id,
  firefliesId: 'fictional-$id',
  title: title,
  meetingDate: sampleDate,
  status: status,
  sourceType: localTranscript ? 'manual' : 'fireflies',
  attemptCount: 1,
  discoveredAt: sampleDate,
  updatedAt: sampleDate,
  subjectId: localSummary ? sampleSubject.notionId : null,
  subjectName: localSummary ? sampleSubject.name : null,
  lastErrorType: status == SyncJobStatus.failedRetryable ? 'offline' : null,
  lastErrorMessage: status == SyncJobStatus.failedRetryable
      ? 'Could not download the recording. The connection was interrupted.'
      : null,
  classificationCandidatesJson: status == SyncJobStatus.needsReview
      ? jsonEncode(
          const ClassificationResult(
            decision: ClassificationDecision.uncertain,
            confidence: 0.62,
            reasoningSummary: [],
            candidates: [
              ClassificationCandidate(
                subjectId: 'sample-subject',
                subjectName: 'Algorithms',
                confidence: 0.62,
              ),
            ],
          ).toJson(),
        )
      : null,
  transcriptJson: localTranscript
      ? LectureTranscript(
          firefliesId: 'fictional-$id',
          title: title,
          date: sampleDate,
          sentences: [
            for (var index = 0; index < sampleLines.length; index++)
              TranscriptSentence(
                text: sampleLines[index],
                speakerName: index == 2 ? 'Student' : 'Instructor',
                startTimeSeconds: index * 36.0,
              ),
          ],
        ).toStoredJson()
      : null,
  summaryJson: localSummary
      ? const LectureSummary(
          title: 'Breadth-first search',
          context:
              'Use a campus shuttle map to find the shortest path in an unweighted graph.',
          sections: [
            LectureSummarySection(
              title: 'Follow the queue',
              content:
                  'Visit each stop in discovery order. Mark each neighbour as soon as it enters the queue.',
            ),
          ],
        ).encode()
      : null,
  notionPageId: published ? 'fictional-page-$id' : null,
);

final sampleJobs = [
  _job(
    'ready',
    'Breadth-first search',
    SyncJobStatus.success,
    localTranscript: true,
    localSummary: true,
    published: true,
  ),
  _job(
    'review',
    'Hash tables and collisions',
    SyncJobStatus.needsReview,
    localTranscript: true,
  ),
  _job('failed', 'Normal forms in practice', SyncJobStatus.failedRetryable),
  _job('working', 'Thread scheduling', SyncJobStatus.summarizing),
  _job(
    'remote',
    'How DNS resolves a name',
    SyncJobStatus.success,
    published: true,
  ),
  _job('pending', 'Binary heaps', SyncJobStatus.queued),
];

ProviderContainer sampleLectureContainer({
  List<SyncJob>? jobs,
  bool? offline = false,
}) {
  final entries = jobs ?? sampleJobs;
  final database = ClassSyncDatabase(NativeDatabase.memory());
  return ProviderContainer(
    overrides: [
      if (offline != null)
        lectureOfflineProvider.overrideWith((ref) => Stream.value(offline)),
      databaseProvider.overrideWith((ref) {
        ref.onDispose(database.close);
        return database;
      }),
      credentialStoreProvider.overrideWithValue(_EmptyCredentials()),
      notionLibraryProvider.overrideWith(
        (ref) async => throw StateError('Offline fixture'),
      ),
      syncJobsProvider.overrideWith((ref) => Stream.value(entries)),
      for (final job in entries) ...[
        syncJobProvider(job.id).overrideWith((ref) => Stream.value(job)),
        jobTimelineProvider(job.id).overrideWith(
          (ref) => Stream.value([
            JobTimelineEvent(
              id: 1,
              jobId: job.id,
              stage: job.status.wireName,
              message: switch (job.id) {
                'ready' => 'Summary published',
                'review' => 'Waiting for a class choice',
                'failed' => 'Connection interrupted',
                'remote' => 'Status synced from another device: completed',
                _ => 'Lecture added to the queue',
              },
              createdAt: sampleDate,
            ),
          ]),
        ),
        if (job.notionPageId case final pageId?)
          notionPageContentProvider(pageId).overrideWith((ref) async => []),
      ],
      activeSubjectsProvider.overrideWith(
        (ref) => Stream.value([sampleSubject]),
      ),
      firefliesConnectionsProvider.overrideWith((ref) async => []),
    ],
  );
}

Widget sampleLectureApp(
  ProviderContainer container, {
  ThemeMode mode = ThemeMode.light,
  double? textScale,
  bool captureFonts = false,
}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp.router(
    debugShowCheckedModeBanner: false,
    theme: captureFonts
        ? _previewFonts(ClassSyncTheme.light())
        : ClassSyncTheme.light(),
    darkTheme: captureFonts
        ? _previewFonts(ClassSyncTheme.dark())
        : ClassSyncTheme.dark(),
    themeMode: mode,
    routerConfig: container.read(routerProvider),
    builder: textScale == null
        ? null
        : (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
  ),
);

ThemeData _previewFonts(ThemeData theme) {
  ButtonStyle withFamily(ButtonStyle? style) =>
      (style ?? const ButtonStyle()).copyWith(
        textStyle: WidgetStateProperty.resolveWith(
          (states) =>
              (style?.textStyle?.resolve(states) ?? theme.textTheme.labelLarge!)
                  .copyWith(fontFamily: 'Manrope'),
        ),
      );
  return theme.copyWith(
    filledButtonTheme: FilledButtonThemeData(
      style: withFamily(theme.filledButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: withFamily(theme.outlinedButtonTheme.style),
    ),
    navigationRailTheme: theme.navigationRailTheme.copyWith(
      selectedLabelTextStyle: theme.navigationRailTheme.selectedLabelTextStyle
          ?.copyWith(fontFamily: 'Manrope'),
    ),
  );
}
