import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:classsync/app/router/app_router.dart';
import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/features/setup/setup_wizard.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/notion/notion_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:classsync/features/sync/lecture_connectivity.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/lecture_design_preview.dart';

class _PreviewCredentials extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

final _previewNow = DateTime(2026, 12, 14, 9, 30);

final _subjects = <AcademicSubject>[
  AcademicSubject(
    notionId: 'sub-alg',
    name: 'Algorithms & Graph Theory',
    year: '2',
    semester: '1',
    status: 'In progress',
    lastSyncedAt: _previewNow,
  ),
  AcademicSubject(
    notionId: 'sub-sys',
    name: 'Systems Architecture',
    year: '2',
    semester: '1',
    status: 'In progress',
    lastSyncedAt: _previewNow,
  ),
  AcademicSubject(
    notionId: 'sub-net',
    name: 'Computer Networks',
    year: '2',
    semester: '1',
    status: 'In progress',
    lastSyncedAt: _previewNow,
  ),
  AcademicSubject(
    notionId: 'sub-comp',
    name: 'Compiler Construction',
    year: '2',
    semester: '2',
    status: 'Not started',
    lastSyncedAt: _previewNow,
  ),
  AcademicSubject(
    notionId: 'sub-math',
    name: 'Discrete Mathematics',
    year: '1',
    semester: '2',
    status: 'Done',
    lastSyncedAt: _previewNow,
  ),
];

final _librarySummaries = <NotionSummaryRecord>[
  NotionSummaryRecord(
    id: 'page-bfs',
    title: 'Breadth-first search and shortest paths',
    subjectIds: const ['sub-alg'],
    date: DateTime(2026, 12, 12),
    url: 'https://www.notion.so/fictional-bfs',
  ),
  NotionSummaryRecord(
    id: 'page-hash',
    title: 'Open addressing vs chaining in hash tables',
    subjectIds: const ['sub-alg'],
    date: DateTime(2026, 12, 9),
    url: 'https://www.notion.so/fictional-hash',
  ),
  NotionSummaryRecord(
    id: 'page-cache',
    title: 'Set-associative CPU caches and locality',
    subjectIds: const ['sub-sys'],
    date: DateTime(2026, 12, 11),
    url: 'https://www.notion.so/fictional-cache',
  ),
  NotionSummaryRecord(
    id: 'page-dns',
    title: 'Iterative DNS resolution and TTL caching',
    subjectIds: const ['sub-net'],
    date: DateTime(2026, 12, 10),
    url: 'https://www.notion.so/fictional-dns',
  ),
  NotionSummaryRecord(
    id: 'page-graphs',
    title: 'Induction proofs on planar graphs',
    subjectIds: const ['sub-math'],
    date: DateTime(2026, 5, 18),
    url: 'https://www.notion.so/fictional-planar',
  ),
];

final _sampleBlocks = <NotionContentBlock>[
  const NotionContentBlock(
    type: 'heading_1',
    text: 'Breadth-first search',
    depth: 0,
  ),
  const NotionContentBlock(
    type: 'paragraph',
    text:
        'Breadth-first search explores a graph level by level using a FIFO queue. On unweighted graphs, the first path discovered to any vertex is guaranteed to use the fewest edges.',
    depth: 0,
  ),
  const NotionContentBlock(
    type: 'callout',
    text:
        'Mark each vertex as visited when pushing it to the queue, not when popping it, to avoid duplicate entries.',
    depth: 0,
  ),
  const NotionContentBlock(type: 'heading_2', text: 'Complexity', depth: 0),
  const NotionContentBlock(
    type: 'bulleted_list_item',
    text: 'Time complexity: O(V + E) with adjacency lists.',
    depth: 0,
  ),
  const NotionContentBlock(
    type: 'bulleted_list_item',
    text: 'Space complexity: O(V) for the queue and parent pointers.',
    depth: 0,
  ),
  const NotionContentBlock(
    type: 'code',
    language: 'python',
    text:
        'queue = deque([start])\nvisited = {start}\nwhile queue:\n    node = queue.popleft()',
    depth: 0,
  ),
];

final _sampleAcademicRecords = <AcademicRecord>[
  AcademicRecord(
    key: 'portal:timetable:slot-1',
    source: AcademicSource.portal,
    kind: AcademicRecordKind.timetable,
    externalId: 'slot-1',
    title: 'Algorithms & Graph Theory',
    subjectId: 'sub-alg',
    startsAt: DateTime.now().add(const Duration(hours: 1)),
    endsAt: DateTime.now().add(const Duration(hours: 3)),
    payload: TimetableSlot(
      externalId: 'slot-1',
      subjectCode: 'ALG',
      subjectName: 'Algorithms & Graph Theory',
      start: DateTime.now().add(const Duration(hours: 1)),
      end: DateTime.now().add(const Duration(hours: 3)),
      className: '2DB',
      lessonType: 'TP',
      room: 'B204',
      lecturer: 'Dr. Helena Costa',
    ).toJson(),
    syncedAt: _previewNow,
  ),
  AcademicRecord(
    key: 'manual:lectureTask:task-1',
    source: AcademicSource.manual,
    kind: AcademicRecordKind.lectureTask,
    externalId: 'task-1',
    title: 'Implement Dijkstra priority queue lab',
    subjectId: 'sub-alg',
    startsAt: DateTime.now().add(const Duration(days: 2)),
    payload: LectureTask(
      id: 'task-1',
      title: 'Implement Dijkstra priority queue lab',
      description: 'Submit adjacency list benchmark and unit tests.',
      sourceLectureId: 'ready',
      sourceLectureTitle: 'Breadth-first search',
      confidence: LectureActionConfidence.certain,
      supportingSegment: 'Practice lab due Friday.',
      status: LectureTaskStatus.pending,
      dueAt: DateTime.now().add(const Duration(days: 2)),
      subjectId: 'sub-alg',
      subjectName: 'Algorithms & Graph Theory',
    ).toJson(),
    syncedAt: _previewNow,
  ),
];

ProviderContainer _fullAppContainer({bool setupComplete = true}) {
  final database = ClassSyncDatabase(NativeDatabase.memory());
  final jobs = <SyncJob>[
    SyncJob(
      id: 'ready',
      firefliesId: 'fictional-ready',
      title: 'Breadth-first search',
      meetingDate: sampleDate,
      status: SyncJobStatus.success,
      sourceType: 'manual',
      attemptCount: 1,
      discoveredAt: sampleDate,
      updatedAt: sampleDate,
      subjectId: 'sub-alg',
      subjectName: 'Algorithms & Graph Theory',
      transcriptJson: sampleJobs[0].transcriptJson,
      summaryJson: sampleJobs[0].summaryJson,
      summaryTitle: 'Breadth-first search and shortest paths',
      notionPageId: 'page-bfs',
    ),
    sampleJobs[1],
    sampleJobs[2],
    sampleJobs[3],
    SyncJob(
      id: 'remote',
      firefliesId: 'fictional-remote',
      title: 'How DNS resolves a name',
      meetingDate: sampleDate,
      status: SyncJobStatus.success,
      sourceType: 'fireflies',
      attemptCount: 1,
      discoveredAt: sampleDate,
      updatedAt: sampleDate,
      subjectId: 'sub-net',
      subjectName: 'Computer Networks',
      summaryTitle: 'Iterative DNS resolution and TTL caching',
      notionPageId: 'page-dns',
    ),
  ];
  final subjectMap = {for (final s in _subjects) s.notionId: s};

  return ProviderContainer(
    overrides: [
      lectureOfflineProvider.overrideWith((ref) => Stream.value(false)),
      databaseProvider.overrideWith((ref) {
        ref.onDispose(database.close);
        return database;
      }),
      credentialStoreProvider.overrideWithValue(_PreviewCredentials()),
      settingsProvider.overrideWith(
        (ref) => Stream.value(
          AppSettings.defaults.copyWith(
            setupComplete: setupComplete,
            displayName: 'Alex',
            academicIntegrationsEnabled: true,
            automaticSync:
                false, // Render local sample data; never consult a live Portal.
          ),
        ),
      ),
      subjectsProvider.overrideWith((ref) => Stream.value(_subjects)),
      activeSubjectsProvider.overrideWith(
        (ref) => Stream.value(_subjects.where((s) => s.isActive).toList()),
      ),
      syncJobsProvider.overrideWith((ref) => Stream.value(jobs)),
      for (final job in jobs) ...[
        syncJobProvider(job.id).overrideWith((ref) => Stream.value(job)),
        jobTimelineProvider(
          job.id,
        ).overrideWith((ref) => Stream.value(const [])),
      ],
      notionLibraryProvider.overrideWith(
        (ref) async => NotionLibraryData(
          subjects: subjectMap,
          summaries: _librarySummaries,
        ),
      ),
      notionSubjectSummariesProvider('sub-alg').overrideWith(
        (ref) async => _librarySummaries
            .where((s) => s.subjectIds.contains('sub-alg'))
            .toList(),
      ),
      notionPageContentProvider(
        'page-bfs',
      ).overrideWith((ref) async => _sampleBlocks),
      academicConnectionStateProvider.overrideWith(
        (ref) async => const AcademicConnectionState(
          portalConfigured: true,
          moodleConfigured: true,
        ),
      ),
      academicRecordsProvider.overrideWith(
        (ref) => Stream.value(_sampleAcademicRecords),
      ),
      academicFreshnessProvider(
        'timetable',
      ).overrideWith((ref) async => _previewNow),
      firefliesConnectionsProvider.overrideWith((ref) async => const []),
      syncAccountProvider.overrideWith((ref) async => null),
    ],
  );
}

void main() {
  final output = Platform.environment['CLASSSYNC_APP_CAPTURES'];
  if (output == null) return;

  for (final (name, size, mode, platform) in [
    ('desktop', const Size(1440, 960), ThemeMode.light, TargetPlatform.windows),
    ('phone', const Size(412, 892), ThemeMode.dark, TargetPlatform.android),
    ('iphone', const Size(390, 844), ThemeMode.light, TargetPlatform.iOS),
  ]) {
    testWidgets('$name full app captures', (tester) async {
      await tester.runAsync(() async {
        final fonts =
            jsonDecode(await rootBundle.loadString('FontManifest.json'))
                as List<dynamic>;
        for (final font in fonts) {
          final loader = FontLoader(font['family'] as String);
          for (final asset in font['fonts'] as List<dynamic>) {
            loader.addFont(rootBundle.load(asset['asset'] as String));
          }
          await loader.load();
        }
        // flutter_test substitutes Ahem blocks for missing system families.
        // Match a platform monospace face when inspecting reader code blocks.
        final mono = File(
          '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
        );
        if (await mono.exists()) {
          final bytes = await mono.readAsBytes();
          await (FontLoader(
            'monospace',
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        }
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      Future<void> captureRoute(
        String label,
        String route, {
        bool setupComplete = true,
        String? tapLabel,
      }) async {
        final frame = GlobalKey();
        final container = _fullAppContainer(setupComplete: setupComplete);
        container.read(routerProvider).go(route);
        await tester.pumpWidget(
          RepaintBoundary(
            key: frame,
            child: setupComplete
                ? sampleLectureApp(container, mode: mode, captureFonts: true)
                : UncontrolledProviderScope(
                    container: container,
                    child: MaterialApp(
                      debugShowCheckedModeBanner: false,
                      theme: ClassSyncTheme.light(),
                      darkTheme: ClassSyncTheme.dark(),
                      themeMode: mode,
                      home: const SetupWizard(),
                    ),
                  ),
          ),
        );
        await tester.pumpAndSettle();
        if (!setupComplete) {
          expect(find.byType(SetupWizard), findsOneWidget);
          expect(
            find.text('From lecture to study notes, quietly.'),
            findsOneWidget,
          );
        }
        if (tapLabel != null) {
          final target = find.text(tapLabel).first;
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
          if (route.startsWith('/academic')) {
            expect(find.text('ISEP connection'), findsOneWidget);
            expect(
              find.byType(TextField),
              findsNothing,
              reason:
                  'Linked accounts should not display credential forms by default.',
            );
          }
        }
        expect(tester.takeException(), isNull, reason: 'Route $route failed');
        final boundary =
            frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File('$output/$name-$label.png');
          await file.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        });
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      }

      await captureRoute('setup', '/overview', setupComplete: false);
      await captureRoute('overview', '/overview');
      await captureRoute('classes', '/classes');
      await captureRoute('class-detail', '/classes/sub-alg');
      await captureRoute('library', '/library');
      await captureRoute(
        'library-reader',
        '/library/page-bfs?title=Breadth-first+search+and+shortest+paths',
      );
      await captureRoute('academic', '/academic');
      await captureRoute('queue', '/sync');
      await captureRoute('queue-detail', '/sync/ready');
      for (final (index, label) in [
        (1, 'tasks'),
        (2, 'evaluations'),
        (3, 'absences'),
        (4, 'grades'),
        (5, 'finance'),
        (6, 'calendar'),
      ]) {
        await captureRoute('academic-$label', '/academic?section=$index');
      }
      await captureRoute(
        'academic-connections',
        '/academic',
        tapLabel: 'Connections',
      );
      await captureRoute('settings', '/settings');
      for (final (id, label) in [
        ('connections', 'Connections'),
        ('account', 'Account & device sync'),
        ('automation', 'Automation'),
        (
          'updates',
          platform == TargetPlatform.android
              ? 'App updates & widget'
              : 'App updates',
        ),
        ('ai', 'AI & summaries'),
        ('notion', 'Notion workspace'),
        ('privacy', 'Storage & privacy'),
        ('diagnostics', 'Diagnostics'),
      ]) {
        await captureRoute('settings-$id', '/settings', tapLabel: label);
      }
    }, variant: TargetPlatformVariant({platform}));
  }
}
