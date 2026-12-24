import 'dart:convert';
import 'dart:typed_data';

import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:classsync/features/settings/settings_screen.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _EmptyCredentialStore extends SecureCredentialStore {
  @override
  Future<String?> read(CredentialKey key) async => null;
}

class _CaptureSaveDialog extends FilePickerPlatform {
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    this.bytes = bytes;
    // Simulate cancellation. No file or platform picker is actually opened.
    return null;
  }
}

SyncJob _fixtureJob({
  String errorType = 'Gemini.rate_limited',
  String sourceType = 'fireflies:private-source-canary',
}) => SyncJob(
  id: 'private-job-id-canary',
  firefliesId: 'private-transcript-id-canary',
  title: 'private-title-canary',
  meetingDate: DateTime.utc(2026, 12, 1),
  status: SyncJobStatus.failedRetryable,
  sourceType: sourceType,
  attemptCount: 2,
  discoveredAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 2),
  transcriptJson: '{"text":"private-transcript-canary"}',
  summaryJson: '{"body":"private-summary-canary"}',
  subjectName: 'private-subject-canary',
  notionPageId: 'private-notion-id-canary',
  lastErrorType: errorType,
  lastErrorMessage:
      'provider said private-error-body-canary https://private-url-canary.invalid '
      'password="private-password-canary", "unlabelled-private-identifier"',
);

Future<Map<String, dynamic>> _export(
  WidgetTester tester,
  ClassSyncDatabase database,
  List<SyncJob> jobs,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 900);
  addTearDown(tester.view.reset);
  final previous = FilePickerPlatform.instance;
  final capture = _CaptureSaveDialog();
  FilePickerPlatform.instance = capture;
  addTearDown(() => FilePickerPlatform.instance = previous);
  PackageInfo.setMockInitialValues(
    appName: 'ClassSync',
    packageName: 'app.classsync.test',
    version: '0.0.0-fixture',
    buildNumber: '1',
    buildSignature: '',
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(database),
        credentialStoreProvider.overrideWithValue(_EmptyCredentialStore()),
        settingsProvider.overrideWith(
          (ref) => Stream.value(AppSettings.defaults),
        ),
        syncJobsProvider.overrideWith((ref) => Stream.value(jobs)),
      ],
      child: MaterialApp(
        theme: ClassSyncTheme.light().copyWith(
          platform: TargetPlatform.windows,
        ),
        home: const Scaffold(body: SettingsScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Diagnostics').first);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Export redacted diagnostics'));
  await tester.tap(find.text('Export redacted diagnostics'));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final bytes = capture.bytes;
  expect(bytes, isNotNull);
  final json = utf8.decode(bytes!);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  return jsonDecode(json) as Map<String, dynamic>;
}

void main() {
  testWidgets('diagnostics export reports actual SQLite schema', (
    tester,
  ) async {
    final database = ClassSyncDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await database.initialize();
    final physical =
        (await database.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version');
    expect(physical, database.schemaVersion);
    final output = await _export(tester, database, [_fixtureJob()]);
    expect(output['database'], containsPair('schemaVersion', physical));
  });

  testWidgets(
    'diagnostics export excludes private job content and identifiers',
    (tester) async {
      final database = ClassSyncDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.initialize();
      final output = await _export(tester, database, [
        _fixtureJob(),
        _fixtureJob(errorType: 'Gemini.private-error-code-canary'),
      ]);
      final exported = jsonEncode(output);
      expect(exported, isNot(contains('private-')));
      expect(exported, isNot(contains('unlabelled-private-identifier')));
      final jobs = (output['jobs'] as List).cast<Map>();
      expect(jobs[0]['status'], 'failed_retryable');
      expect(jobs[0]['sourceType'], 'fireflies');
      expect(jobs[0]['lastErrorType'], 'Gemini.rate_limited');
      expect(jobs[1]['lastErrorType'], 'unclassified');
    },
  );
}
