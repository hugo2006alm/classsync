import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/academic/academic_sync_service.dart';
import 'package:classsync/core/academic/academic_user_intent_repository.dart';
import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/portal/isep_portal_client.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/notifications/classsync_notification_service.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:drift/native.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:classsync/domain/academic/academic_user_intent.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

final identity = AcademicOverlayIdentity(
  accountId: 'synthetic-account',
  key: List<int>.generate(32, (i) => i),
);
const token = 'synthetic-current-token';
final due =
    DateTime.now()
        .toUtc()
        .add(const Duration(days: 2))
        .millisecondsSinceEpoch ~/
    1000;
MoodleClient client({
  int user = 10,
  bool revoked = false,
  bool Function()? isRevoked,
  bool malformedAssignments = false,
  bool partial = false,
  bool empty = false,
}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        expect(request.followRedirects, false);
        final params = request.data as Map;
        expect(params['wstoken'], token);
        final data = switch (params['wsfunction']) {
          'core_webservice_get_site_info' => {'userid': user},
          'core_enrol_get_users_courses' =>
            empty
                ? []
                : [
                    {'id': 42, 'fullname': 'Synthetic course'},
                    if (partial)
                      {'id': 43, 'fullname': 'Synthetic other course'},
                  ],
          'mod_assign_get_assignments' =>
            (revoked || (isRevoked?.call() ?? false))
                ? {'exception': 'moodle_exception', 'errorcode': 'invalidtoken'}
                : malformedAssignments
                ? {'courses': 'broken'}
                : {
                    'courses': [
                      {
                        'id': 42,
                        'assignments': [
                          {
                            'id': 20,
                            'name': 'Synthetic assignment',
                            'cmid': 400,
                            'duedate': due,
                            'timemodified': due - 100,
                          },
                        ],
                      },
                    ],
                  },
          'mod_assign_get_submission_status' => {},
          'mod_forum_get_forums_by_courses' => [],
          _ => throw StateError('Unexpected fixture request'),
        };
        handler.resolve(
          Response(requestOptions: request, statusCode: 200, data: data),
        );
      },
    ),
  );
  return MoodleClient(dio: dio);
}

const paired = SyncAccount(
  id: 'synthetic-account',
  authSecret: 'synthetic-pair-secret',
  encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  deviceId: 'device-1',
);

class _MemoryCredentials extends SecureCredentialStore {
  final values = <CredentialKey, String>{
    CredentialKey.moodleToken: token,
    CredentialKey.syncAccountId: paired.id,
    CredentialKey.syncLocalOwnerId: paired.id,
    CredentialKey.syncAccountAuthSecret: paired.authSecret,
    CredentialKey.syncEncryptionKey: paired.encryptionKey,
    CredentialKey.syncDeviceId: paired.deviceId,
  };
  @override
  Future<String?> read(CredentialKey key) async => values[key];
  @override
  Future<void> write(CredentialKey key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(CredentialKey key) async {
    values.remove(key);
  }
}

class _NoNotifications extends ClassSyncNotificationService {
  @override
  Future<void> cancelAcademicReminder(String id) async {}
  @override
  Future<void> scheduleAcademicReminder({
    required String id,
    required String title,
    required DateTime scheduledAt,
    int section = 2,
    bool repeatDaily = false,
  }) async => throw StateError('No real reminder actions in synthetic test');
  @override
  Future<void> requestPermissions() async =>
      throw StateError('No permission prompt');
}

void main() {
  test(
    'authenticated Moodle user and exact enrolled course/assignment determine opaque targets',
    () async {
      final bundle = await client().synchronize(token);
      final proof = bundle.verifiedEnrollment!;
      expect(proof.matchesToken(token), true);
      final course = proof.courseTarget(
        account: identity,
        currentToken: token,
        courseId: '42',
      )!;
      final assignment = proof.assignmentTarget(
        account: identity,
        currentToken: token,
        courseId: '42',
        assignmentId: '20',
        moduleId: '400',
      )!;
      expect(course.digest, isNot(assignment.digest));
      expect(
        proof.courseTarget(
          account: identity,
          currentToken: token,
          courseId: '99',
        ),
        isNull,
      );
      expect(
        proof.assignmentTarget(
          account: identity,
          currentToken: token,
          courseId: '42',
          assignmentId: '99',
        ),
        isNull,
      );
      expect(
        proof.assignmentTarget(
          account: identity,
          currentToken: token,
          courseId: '42',
          assignmentId: '20',
          moduleId: '401',
        ),
        isNull,
      );
      expect(
        proof.assignmentTarget(
          account: identity,
          currentToken: token,
          courseId: '99',
          assignmentId: '20',
        ),
        isNull,
      );
      expect(
        proof.courseTarget(
          account: identity,
          currentToken: 'rotated',
          courseId: '42',
        ),
        isNull,
      );
      final other = (await client(
        user: 11,
      ).synchronize(token)).verifiedEnrollment!;
      expect(
        other
            .courseTarget(
              account: identity,
              currentToken: token,
              courseId: '42',
            )!
            .digest,
        isNot(course.digest),
      );
    },
  );
  test(
    'empty enrollment cannot establish a course target from stale local cache',
    () async {
      final proof = (await client(
        empty: true,
      ).synchronize(token)).verifiedEnrollment!;
      expect(
        proof.courseTarget(
          account: identity,
          currentToken: token,
          courseId: '42',
        ),
        isNull,
      );
    },
  );
  test(
    'partial or malformed assignments cannot authorize per-assignment overlay',
    () async {
      await expectLater(
        client(malformedAssignments: true).synchronize(token),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'invalid_assignments_response',
          ),
        ),
      );
      final bundle = await client(partial: true).synchronize(token);
      expect(bundle.assignmentsVerified, false);
      final proof = bundle.verifiedEnrollment!;
      expect(
        proof.courseTarget(
          account: identity,
          currentToken: token,
          courseId: '42',
        ),
        isNotNull,
      );
      expect(
        proof.assignmentTarget(
          account: identity,
          currentToken: token,
          courseId: '42',
          assignmentId: '20',
        ),
        isNull,
      );
    },
  );
  test(
    'revoked credential cannot create a usable overlay source proof',
    () async {
      try {
        final bundle = await client(revoked: true).synchronize(token);
        expect(bundle.authenticationFailure, isNotNull);
        expect(bundle.verifiedEnrollment, isNull);
      } on IntegrationException catch (error) {
        // Authentication refusal may abort the primary feed instead of
        // returning a partial bundle. Either path must not issue a proof.
        expect(error.code, 'invalidtoken');
        expect(error.toString(), isNot(contains(token)));
      }
    },
  );

  test(
    'actual academic synchronization exposes scope only for current saved Moodle records',
    () async {
      final db = ClassSyncDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.initialize();
      await db.saveSettings(
        (await db.readSettings()).copyWith(academicIntegrationsEnabled: true),
      );
      final creds = _MemoryCredentials();
      var revoked = false;
      final academic = AcademicSyncService(
        database: db,
        credentials: creds,
        portal: IsepPortalClient(),
        moodle: client(isRevoked: () => revoked),
        notifications: _NoNotifications(),
      );
      addTearDown(academic.dispose);
      expect(academic.moodleIntentScope, isNull);
      final result = await academic.synchronize(onlyStages: {'moodle'});
      expect(result.errors, isEmpty);
      final scope = academic.moodleIntentScope!;
      final course = (await db.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.moodleCourse,
      )).single;
      final assignment = (await db.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.evaluation,
      )).single;
      expect(
        (await scope.targetFor(account: paired, record: course))!.digest,
        identity
            .moodleCourse(
              site: Uri.parse('https://moodle.isep.ipp.pt'),
              verifiedUserId: '10',
              courseId: '42',
            )
            .digest,
      );
      expect(
        (await scope.targetFor(account: paired, record: assignment))!.digest,
        identity
            .moodleAssignment(
              site: Uri.parse('https://moodle.isep.ipp.pt'),
              verifiedUserId: '10',
              courseId: '42',
              assignmentId: '20',
            )
            .digest,
      );
      final repo = ManualAcademicSnapshotRepository(
        database: db,
        credentials: creds,
      );
      final initial = await repo.initialize(paired.id, expectedSession: paired);
      final intents = AcademicUserIntentRepository(repo);
      final proof = (await scope.targetFor(account: paired, record: course))!;
      final intent = AcademicUserIntent.set(
        AcademicUserIntentType.moodleCourseSubject,
        proof.digest,
        'synthetic-subject',
      );
      var validations = 0;
      await expectLater(
        intents.save(
          account: paired,
          expected: initial,
          intent: intent,
          verifiedTarget: proof,
          reverifyTarget: () async {
            if (++validations == 2) {
              creds.values[CredentialKey.moodleToken] = 'replacement';
            }
            return scope.validateInsideGuard(account: paired, record: course);
          },
        ),
        throwsFormatException,
      );
      expect(
        (await repo.read(
          paired.id,
          expectedSession: paired,
        )).checkpoint.snapshot.records,
        isEmpty,
      );
      expect(await scope.targetFor(account: paired, record: course), isNull);
      creds.values[CredentialKey.moodleToken] = token;
      creds.values[CredentialKey.syncLocalOwnerId] = 'different-owner';
      expect(await scope.targetFor(account: paired, record: course), isNull);
      creds.values[CredentialKey.syncLocalOwnerId] = paired.id;
      // A failed refresh must revoke even an outstanding direct reference,
      // regardless of whether the cached row remains intact.
      expect(await scope.targetFor(account: paired, record: course), isNotNull);
      revoked = true;
      final failed = await academic.synchronize(onlyStages: {'moodle'});
      expect(failed.errors, isNotEmpty);
      expect(academic.moodleIntentScope, isNull);
      expect(await scope.targetFor(account: paired, record: course), isNull);
      await db.clearAcademicSourceCache(portal: false);
      expect(await scope.targetFor(account: paired, record: course), isNull);
    },
  );
}
