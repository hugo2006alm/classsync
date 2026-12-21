import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// CI-only authenticated probe. No app startup or SQLite; submit only aggregates.
Future<int> runMoodleGradeProbe(String output) async {
  final target = File(output);
  if (!target.isAbsolute || await target.exists()) return 2;
  final checks = <String, Object>{
    'credentialAvailable': false,
    'storageMode': 'windows_secure_store_read_only_v1',
    'assignmentSyncSucceeded': false,
    'gradebookAttempts': 0,
    'gradebookHttpResponses': 0,
  };
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://moodle.isep.ipp.pt',
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
      responseType: ResponseType.json,
    ),
  );
  const gradeFunction = 'gradereport_user_get_grade_items';
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (r, h) {
        if (r.data is Map && (r.data as Map)['wsfunction'] == gradeFunction) {
          checks['gradebookAttempts'] =
              (checks['gradebookAttempts']! as int) + 1;
        }
        h.next(r);
      },
      onResponse: (r, h) {
        final body = r.requestOptions.data;
        if (body is Map && body['wsfunction'] == gradeFunction) {
          checks['gradebookHttpResponses'] =
              (checks['gradebookHttpResponses']! as int) + 1;
        }
        h.next(r);
      },
    ),
  );
  try {
    final token = await readWindowsProbeCredential(
      () => SecureCredentialStore(
        storage: const FlutterSecureStorage(
          wOptions: WindowsOptions(useBackwardCompatibility: false),
        ),
      ).read(CredentialKey.moodleToken),
    );
    final available = token != null && token.isNotEmpty;
    checks['credentialAvailable'] = available;
    if (available) {
      final result = await MoodleClient(dio: dio).synchronize(token);
      checks['assignmentSyncSucceeded'] = true;
      checks['assignmentListVerified'] = result.assignmentsVerified;
      checks['courses'] = result.courses.length;
      checks['assignments'] = result.assignments.length;
      checks['assignmentsWithGradebookCheck'] = result.assignments
          .where((a) => a.markChecked)
          .length;
      checks['assignmentsWithPublishedGrade'] = result.assignments
          .where((a) => a.mark != null)
          .length;
      checks['uniqueAssignmentRows'] = result.assignments
          .map((a) => (a.courseId, a.externalId))
          .toSet()
          .length;
    }
  } on IntegrationException catch (error) {
    checks['failure'] =
        const {
          'invalidtoken',
          'invaliduser',
          'accessexception',
          'invalid_response',
          'rate_limited',
        }.contains(error.code)
        ? error.code
        : 'moodle_read_failed';
  } catch (_) {
    checks['failure'] = 'configuration_or_read_failed';
  } finally {
    dio.close(force: true);
  }
  await target.writeAsString(jsonEncode(checks), flush: true);
  return 0;
}

/// Keep the production storage decoder, but deny filesystem mutations during
/// this diagnostic (including the plugin's corruption cleanup). The HTTP read
/// and the explicitly requested report file are outside this zone.
@visibleForTesting
Future<T> readWindowsProbeCredential<T>(Future<T> Function() read) async {
  final previousDebugPrint = debugPrint;
  debugPrint = (_, {wrapWidth}) {}; // The plugin may log decoder errors.
  try {
    return await IOOverrides.runWithIOOverrides(read, _ProbeReadOnly());
  } finally {
    debugPrint = previousDebugPrint;
  }
}

final class _ProbeReadOnly extends IOOverrides {
  @override
  File createFile(String path) => _ProbeFile(super.createFile(path));
  @override
  Directory createDirectory(String path) =>
      _ProbeDirectory(super.createDirectory(path));
}

class _ProbeFile implements File {
  _ProbeFile(this._file);
  final File _file;
  @override
  String get path => _file.path;
  @override
  bool existsSync() => _file.existsSync();
  @override
  Future<Uint8List> readAsBytes() => _file.readAsBytes();
  @override
  dynamic noSuchMethod(Invocation call) =>
      throw UnsupportedError('Diagnostic storage is read-only');
}

class _ProbeDirectory implements Directory {
  _ProbeDirectory(this._directory);
  final Directory _directory;
  @override
  String get path => _directory.path;
  @override
  bool existsSync() => _directory.existsSync();
  @override
  dynamic noSuchMethod(Invocation call) =>
      throw UnsupportedError('Diagnostic storage is read-only');
}
