import 'dart:convert';
import 'dart:io';

import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:dio/dio.dart';

// CI-only authenticated probe. No app startup or SQLite; submit only aggregates.
Future<int> runMoodleGradeProbe(String output) async {
  final target = File(output);
  if (!target.isAbsolute || await target.exists()) return 2;
  final checks = <String, Object>{
    'credentialAvailable': false,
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
    final token = await SecureCredentialStore().read(CredentialKey.moodleToken);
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
