import 'dart:convert';

import 'package:classsync/core/academic/academic_user_intent_repository.dart';
import 'package:classsync/core/academic/lecture_intent_scope.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/sync/sync_models.dart';
import 'package:uuid/uuid.dart';
import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/notifications/classsync_notification_service.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/core/sync/manual_academic_device_sync_service.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_intent_projection.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/academic/academic_user_intent.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'academic_snapshot_transport_test.dart' as transport;
import 'manual_academic_snapshot_repository_test.dart' as fixture;

final owner = transport.account.id;
const updates = AcademicUserIntentType.academicUpdates;
const defaults = AcademicUserIntentType.evaluationTypeReminder;
final off = AcademicUserIntent.set(updates, 'portal', false);
final inherited = AcademicUserIntent.inherit(updates, 'portal');

class _Credentials extends SecureCredentialStore {
  _Credentials(SyncAccount account)
    : values = {
        CredentialKey.syncAccountId: account.id,
        CredentialKey.syncLocalOwnerId: account.id,
        CredentialKey.syncAccountAuthSecret: account.authSecret,
        CredentialKey.syncEncryptionKey: account.encryptionKey,
        CredentialKey.syncDeviceId: account.deviceId,
      };
  final Map<CredentialKey, String> values;
  @override
  Future<String?> read(CredentialKey key) async => values[key];
}

class _Relay {
  int gets = 0, puts = 0;
  bool supportsV2 = true;
  Map<String, dynamic> remote = {'revision': 0};
  AccountSyncClient client() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.path, 'https://relay.test/account/sync/academic');
          expect(options.headers['x-classsync-account-id'], owner);
          if (options.method == 'GET') {
            gets++;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: Map<String, dynamic>.from(remote),
                headers: Headers.fromMap(
                  supportsV2
                      ? {
                          'x-classsync-academic-max-schema': ['2'],
                        }
                      : {},
                ),
              ),
            );
          } else {
            puts++;
            final data = options.data as Map<String, dynamic>;
            expect(data.keys.toSet(), {
              'schemaVersion',
              'baseRevision',
              'ciphertext',
              'nonce',
            });
            expect(data['baseRevision'], remote['revision']);
            expect(data['ciphertext'], isNot(contains('portal')));
            remote = {
              'revision': (remote['revision'] as int) + 1,
              'schema_version': data['schemaVersion'],
              'ciphertext': data['ciphertext'],
              'nonce': data['nonce'],
            };
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'revision': remote['revision']},
              ),
            );
          }
        },
      ),
    );
    return AccountSyncClient(dio: dio);
  }
}

class _Device {
  _Device(this.account, _Relay relay) : credentials = _Credentials(account) {
    repository = ManualAcademicSnapshotRepository(
      database: db,
      credentials: credentials,
    );
    intents = AcademicUserIntentRepository(repository);
    sync = ManualAcademicDeviceSyncService(
      repository: repository,
      client: relay.client(),
    );
  }
  final SyncAccount account;
  final _Credentials credentials;
  final db = ClassSyncDatabase(NativeDatabase.memory());
  late final ManualAcademicSnapshotRepository repository;
  late final AcademicUserIntentRepository intents;
  late final ManualAcademicDeviceSyncService sync;
  Future<ManualAcademicSyncView> view() =>
      repository.read(owner, expectedSession: account);
  Future<void> start() async {
    await db.initialize();
    await repository.initialize(owner, expectedSession: account);
  }

  Future<void> save(AcademicUserIntent intent) async {
    await intents.save(
      account: account,
      expected: await view(),
      intent: intent,
    );
  }

  Future<void> synchronize() async {
    await sync.synchronize(baseUrl: 'https://relay.test', account: account);
  }
}

const _sourceId = 'synthetic-lecture-source';
const _generatedTitle = 'Original generated task';
final _jobId = const Uuid().v5(Namespace.url.value, 'fireflies:$_sourceId');
final _due = DateTime.utc(2027, 2, 1, 13);
final _taskId = const Uuid().v5(
  Namespace.url.value,
  'classsync:task:$_sourceId:${SubjectMapper.normalize(_generatedTitle)}:${_due.toIso8601String()}',
);
const _titleField = AcademicUserIntentType.lectureTitle;
const _descriptionField = AcademicUserIntentType.lectureDescription;
const _deadlineField = AcademicUserIntentType.lectureDeadline;
const _statusField = AcademicUserIntentType.lectureStatus;
LectureIntentScope _scope(_Device d) => LectureIntentScope(
  database: d.db,
  credentials: d.credentials,
  intents: d.intents,
);
Future<AcademicRecord> _seedLecture(
  _Device d, {
  String title = _generatedTitle,
  bool userEdited = false,
  bool summary = false,
  String evidence = 'synthetic local audio evidence',
  String? alternateJob,
}) async {
  final jobId = alternateJob ?? _jobId;
  await d.db.discoverJob(
    id: jobId,
    firefliesId: _sourceId,
    title: 'Synthetic recording',
    meetingDate: DateTime.utc(2026, 12, 10),
  );
  await d.db.setJobStatus(
    jobId,
    SyncJobStatus.success,
    'Synthetic complete',
    terminal: true,
  );
  if (summary) {
    await d.db.saveSummary(
      jobId,
      LectureSummary(
        title: 'Synthetic summary',
        context: 'Synthetic',
        sections: const [],
        actionItems: [
          LectureActionCandidate(
            title: _generatedTitle,
            description: 'Generated detail',
            confidence: LectureActionConfidence.certain,
            supportingSegment: 'Synthetic segment',
            dueAt: _due,
          ),
        ],
      ),
    );
  }
  final task = LectureTask(
    id: _taskId,
    title: title,
    description: 'Generated detail',
    sourceLectureId: jobId,
    sourceLectureTitle: 'Synthetic recording',
    confidence: LectureActionConfidence.certain,
    supportingSegment: evidence,
    status: LectureTaskStatus.pending,
    dueAt: _due,
  );
  final record = AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.lectureTask,
      _taskId,
    ),
    source: AcademicSource.manual,
    kind: AcademicRecordKind.lectureTask,
    externalId: _taskId,
    title: task.title,
    payload: {...task.toJson(), 'userEdited': userEdited},
    syncedAt: DateTime.utc(2026, 12, 22),
    startsAt: _due,
  );
  await d.db.upsertAcademicRecord(record);
  return (await d.db.readAcademicRecord(record.key))!;
}

AcademicUserIntent _set(
  LectureIntentReview review,
  AcademicUserIntentType type,
  Object? value,
) => AcademicUserIntent.set(type, review.target.digest, value);

void main() {
  test(
    'v2 ciphertext requires actual declared version; v1 bytes and old peers fail closed',
    () async {
      final client = AccountSyncClient();
      final legacy = transport.local();
      final v2 = legacy.editUserIntent(off, 'device-iphone');
      final first = await client.encryptAcademicSnapshot(
        transport.account,
        legacy,
        revision: 1,
      );
      final second = await client.encryptAcademicSnapshot(
        transport.account,
        v2,
        revision: 2,
      );
      final v1Cipher = EncryptedSnapshot(
        revision: 1,
        ciphertext: first.ciphertext,
        nonce: first.nonce,
      );
      final v2Cipher = EncryptedSnapshot(
        revision: 2,
        ciphertext: second.ciphertext,
        nonce: second.nonce,
      );
      expect(
        (await client.decryptAcademicSnapshot(
          transport.paired,
          v1Cipher,
        )).encode(),
        legacy.encode(),
      );
      expect(
        (await client.decryptAcademicSnapshot(
          transport.paired,
          v2Cipher,
          schemaVersion: 2,
        )).encode(),
        v2.encode(),
      );
      // An old preview client only knows v1 and cannot decrypt or write back a
      // v2 snapshot. A relay relabel cannot make either version valid.
      await expectLater(
        client.decryptAcademicSnapshot(transport.paired, v2Cipher),
        throwsA(transport.invalidSnapshot),
      );
      await expectLater(
        client.decryptAcademicSnapshot(
          transport.paired,
          v1Cipher,
          schemaVersion: 2,
        ),
        throwsA(transport.invalidSnapshot),
      );
      await expectLater(
        client.decryptAcademicSnapshot(
          transport.paired,
          v2Cipher,
          schemaVersion: 3,
        ),
        throwsA(transport.invalidSnapshot),
      );
      await expectLater(
        client.decryptAcademicSnapshot(
          transport.paired,
          const EncryptedSnapshot(revision: 0),
          schemaVersion: 2,
        ),
        throwsA(transport.invalidSnapshot),
      );
      await expectLater(
        client.decryptAcademicSnapshot(
          transport.foreignSameKey,
          v2Cipher,
          schemaVersion: 2,
        ),
        throwsA(transport.invalidSnapshot),
      );
    },
  );

  test(
    'two SQLite peers upgrade opaque relay to v2 without removing manual data or copying provider records',
    () async {
      final relay = _Relay();
      final a = _Device(transport.account, relay),
          b = _Device(transport.paired, relay);
      addTearDown(a.db.close);
      addTearDown(b.db.close);
      await a.db.initialize();
      await a.db.upsertAcademicRecord(fixture.evaluation());
      final portal = fixture.evaluation(
        id: 'official-test',
        source: AcademicSource.portal,
        title: 'Synthetic official evidence',
      );
      await b.db.initialize();
      await b.db.upsertAcademicRecord(portal);
      await b.db.upsertAcademicRecord(fixture.ignoredLecture());
      await a.start();
      await b.start();
      await a.synchronize();
      expect(relay.remote['schema_version'], 1);
      await b.synchronize();
      expect((await b.view()).checkpoint.snapshot.wireSchemaVersion, 1);
      final original = await b.view();
      final gets = relay.gets, puts = relay.puts;
      await b.save(off);
      expect(relay.gets, gets);
      expect(relay.puts, puts);
      await expectLater(
        b.intents.save(
          account: b.account,
          expected: original,
          intent: inherited,
        ),
        throwsFormatException,
      );
      await b.synchronize();
      expect(relay.remote['schema_version'], 2);
      // A disconnected v1-local device can retain a pending manual grade and
      // merge the authenticated v2 state instead of overwriting it.
      final before = await a.view();
      await a.repository.mutate(
        accountId: owner,
        expectedGeneration: before.checkpoint.generation,
        expectedSession: a.account,
        mutation: (s, w) => s.edit(
          kind: fixture.gradeKind,
          id: fixture.gradeId,
          writer: w,
          changes: fixture.gradeGroups(value: 0),
        ),
      );
      await a.synchronize();
      await b.synchronize();
      final left = (await a.view()).checkpoint.snapshot,
          right = (await b.view()).checkpoint.snapshot;
      expect(left.encode(), right.encode());
      expect(right.wireSchemaVersion, 2);
      expect(
        AcademicIntentChoice.forTarget(right, updates, 'portal').value,
        false,
      );
      expect(
        (await b.db.readAcademicRecord(fixture.gradeKey))!.payload['value'],
        0,
      );
      expect(await a.db.readAcademicRecord(portal.key), isNull);
      expect(
        (await b.db.readAcademicRecord(portal.key))!.payload,
        portal.payload,
      );
      expect(
        (await b.db.readAcademicRecord(fixture.ignoredLecture().key))!.payload,
        fixture.ignoredLecture().payload,
      );
      expect(right.encode(), isNot(contains('Synthetic official evidence')));
      expect(right.encode(), isNot(contains('supportingSegment')));
    },
  );
  test(
    'concurrent explicit preferences persist and resolve without legacy cache overwrite',
    () async {
      final relay = _Relay();
      final a = _Device(transport.account, relay),
          b = _Device(transport.paired, relay);
      addTearDown(a.db.close);
      addTearDown(b.db.close);
      await a.start();
      await b.start();
      await a.save(off);
      await b.save(inherited);
      await a.synchronize();
      await b.synchronize();
      await a.synchronize();
      final state = await a.view();
      final conflict = AcademicIntentChoice.forTarget(
        state.checkpoint.snapshot,
        updates,
        'portal',
      );
      expect(conflict.requiresReview, true);
      await expectLater(
        a.intents.resolve(
          account: a.account,
          expected: state,
          selected: AcademicUserIntent.set(updates, 'portal', true),
        ),
        throwsFormatException,
      );
      await a.intents.resolve(
        account: a.account,
        expected: state,
        selected: off,
      );
      await a.synchronize();
      await b.synchronize();
      expect(
        AcademicIntentChoice.forTarget(
          (await b.view()).checkpoint.snapshot,
          updates,
          'portal',
        ).value,
        false,
      );
      expect((await b.view()).checkpoint.snapshot.records.length, 1);
      // User intent remains in its typed checkpoint, not a provider cache row.
      expect(
        await b.db.readAcademicRecords(
          kind: AcademicRecordKind.reminderPreference,
        ),
        isEmpty,
      );
      final saved = await a.view();
      a.credentials.values[CredentialKey.syncAccountAuthSecret] = 'rotated';
      await expectLater(
        a.intents.save(
          account: a.account,
          expected: saved,
          intent: AcademicUserIntent.set(defaults, 'Test', 30),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'notification navigation strips only an exact versioned manual schedule suffix',
    () {
      final fingerprint = List.filled(64, 'a').join();
      expect(
        ClassSyncNotificationService.academicNavigationRecord(
          'manual:evaluation:record:v1:$fingerprint',
        ),
        'manual:evaluation:record',
      );
      expect(
        ClassSyncNotificationService.academicNavigationRecord(
          'manual:evaluation:record',
        ),
        'manual:evaluation:record',
      );
      expect(
        ClassSyncNotificationService.academicNavigationRecord(
          'portal:evaluation:record:v1:$fingerprint',
        ),
        'portal:evaluation:record:v1:$fingerprint',
      );
      expect(
        ClassSyncNotificationService.academicNavigationRecord(
          'manual:evaluation:record:v1:bad',
        ),
        'manual:evaluation:record:v1:bad',
      );
    },
  );

  test(
    'old relay without schema-guard capability cannot receive v2 data',
    () async {
      final relay = _Relay()..supportsV2 = false;
      final device = _Device(transport.account, relay);
      addTearDown(device.db.close);
      await device.start();
      await device.save(off);
      final before = await device.view();
      await expectLater(
        device.synchronize(),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'academic_schema_unavailable',
          ),
        ),
      );
      expect(relay.puts, 0);
      expect(
        (await device.view()).checkpoint.snapshot.encode(),
        before.checkpoint.snapshot.encode(),
      );
      relay.supportsV2 = true;
      await device.synchronize();
      expect(relay.remote['schema_version'], 2);
    },
  );

  test(
    'v2 capability is bound to the exact authenticated read and revision',
    () async {
      final relay = _Relay();
      final client = relay.client();
      final snapshot = AcademicSnapshot.empty(owner).editUserIntent(off, 'a');
      final observed = await client.readAcademicSnapshot(
        baseUrl: 'https://relay.test',
        account: transport.account,
      );
      final unsupported = throwsA(
        isA<IntegrationException>().having(
          (e) => e.code,
          'code',
          'academic_schema_unavailable',
        ),
      );
      await expectLater(
        client.writeAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: transport.account,
          baseRevision: 0,
          snapshot: snapshot,
        ),
        unsupported,
      );
      await expectLater(
        client.writeAcademicSnapshot(
          baseUrl: 'https://other.test',
          account: transport.account,
          baseRevision: 0,
          snapshot: snapshot,
          observed: observed,
        ),
        unsupported,
      );
      await expectLater(
        client.writeAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: transport.account,
          baseRevision: 1,
          snapshot: snapshot,
          observed: observed,
        ),
        unsupported,
      );
      expect(relay.puts, 0);
      await client.writeAcademicSnapshot(
        baseUrl: 'https://relay.test',
        account: transport.account,
        baseRevision: 0,
        snapshot: snapshot,
        observed: observed,
      );
      final newer = await client.readAcademicSnapshot(
        baseUrl: 'https://relay.test',
        account: transport.account,
      );
      await expectLater(
        client.writeAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: transport.account,
          baseRevision: 1,
          snapshot: AcademicSnapshot.empty(owner),
          observed: newer,
        ),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'academic_schema_downgrade',
          ),
        ),
      );
      expect(relay.puts, 1);
    },
  );
  test(
    '412 schema downgrade is actionable, not a retryable revision conflict',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 412,
                  data: {
                    'error': 'academic_schema_downgrade',
                    'revision': 2,
                    'schema_version': 2,
                  },
                ),
              ),
            );
          },
        ),
      );
      final client = AccountSyncClient(dio: dio);
      await expectLater(
        client.writeAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: transport.account,
          baseRevision: 2,
          snapshot: transport.local(),
        ),
        throwsA(
          isA<IntegrationException>()
              .having((e) => e.code, 'code', 'academic_schema_downgrade')
              .having((e) => e.retryable, 'retryable', false),
        ),
      );
    },
  );

  test(
    'scoped edit requires a matching account-keyed source handle and source type',
    () async {
      final relay = _Relay();
      final device = _Device(transport.account, relay);
      addTearDown(device.db.close);
      await device.start();
      final initial = await device.view();
      final key = base64Url.decode(
        base64Url.normalize(device.account.encryptionKey),
      );
      final identity = AcademicOverlayIdentity(accountId: owner, key: key);
      final site = Uri.parse('https://moodle.synthetic.test');
      final course = identity.moodleCourse(
        site: site,
        verifiedUserId: '100',
        courseId: '20',
      );
      final assignment = identity.moodleAssignment(
        site: site,
        verifiedUserId: '100',
        courseId: '20',
        assignmentId: '21',
      );
      final wrongKey = AcademicOverlayIdentity(
        accountId: owner,
        key: List.filled(32, 9),
      ).moodleCourse(site: site, verifiedUserId: '100', courseId: '20');
      final intent = AcademicUserIntent.set(
        AcademicUserIntentType.moodleCourseSubject,
        course.digest,
        'subject-a',
      );
      await expectLater(
        Future.sync(
          () => device.intents.save(
            account: device.account,
            expected: initial,
            intent: intent,
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        Future.sync(
          () => device.intents.save(
            account: device.account,
            expected: initial,
            intent: intent,
            verifiedTarget: assignment,
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        Future.sync(
          () => device.intents.save(
            account: device.account,
            expected: initial,
            intent: AcademicUserIntent.set(
              AcademicUserIntentType.moodleCourseSubject,
              wrongKey.digest,
              'subject-a',
            ),
            verifiedTarget: wrongKey,
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        Future.sync(
          () => device.intents.save(
            account: device.account,
            expected: initial,
            intent: AcademicUserIntent.set(
              AcademicUserIntentType.moodleCourseSubject,
              assignment.digest,
              'subject-a',
            ),
            verifiedTarget: assignment,
          ),
        ),
        throwsFormatException,
      );
      await device.intents.save(
        account: device.account,
        expected: initial,
        intent: intent,
        verifiedTarget: course,
        reverifyTarget: () async => course,
      );
      expect(
        (await device.view()).checkpoint.snapshot.records.single.id,
        intent.recordId,
      );
      expect(
        await device.db.readAcademicRecords(
          kind: AcademicRecordKind.moodleCourse,
        ),
        isEmpty,
      );
      expect(relay.puts, 0);
    },
  );
  test(
    'explicit lecture batch leaves jobs baseline and evidence intact; imports only selected fields',
    () async {
      final device = _Device(transport.account, _Relay());
      addTearDown(device.db.close);
      await device.start();
      final record = await _seedLecture(
        device,
        title: 'Locally edited title',
        userEdited: true,
        summary: true,
      );
      final scope = _scope(device);
      final review = (await scope.open(
        account: device.account,
        record: record,
      ))!;
      final initial = await device.view();
      expect(initial.checkpoint.snapshot.wireSchemaVersion, 1);
      expect(initial.checkpoint.snapshot.records, isEmpty);
      final edited = await scope.save(
        review: review,
        expected: initial,
        importOnly: true,
        choices: [_set(review, _titleField, 'Locally edited title')],
      );
      expect(edited.checkpoint.snapshot.records, hasLength(1));
      final next = await scope.save(
        review: review,
        expected: edited,
        choices: [
          _set(review, _deadlineField, null),
          _set(review, _statusField, 'completed'),
        ],
      );
      expect(next.checkpoint.snapshot.records, hasLength(3));
      final selected = await scope.preview(review, next.checkpoint.snapshot);
      expect(selected!.task!.title, 'Locally edited title');
      expect(selected.task!.dueAt, isNull);
      expect(selected.task!.status, LectureTaskStatus.completed);
      expect(selected.task!.description, 'Generated detail');
      expect(
        selected.task!.supportingSegment,
        'synthetic local audio evidence',
      );
      final serialized = next.checkpoint.snapshot.encode();
      for (final forbidden in [
        _sourceId,
        _jobId,
        _taskId,
        'Synthetic recording',
        'Generated detail',
        'synthetic local audio evidence',
        'Synthetic segment',
      ]) {
        expect(serialized, isNot(contains(forbidden)));
      }
      expect(
        (await device.db.readAcademicRecord(record.key))!.fingerprint,
        record.fingerprint,
      );
      expect((await device.db.readJob(_jobId))!.status, SyncJobStatus.success);
      await expectLater(
        Future.sync(
          () => scope.save(
            review: review,
            expected: next,
            importOnly: true,
            choices: [
              _set(review, _descriptionField, 'deliberate'),
              _set(review, _titleField, 'duplicate'),
            ],
          ),
        ),
        throwsFormatException,
      );
      expect((await device.view()).checkpoint.snapshot.records, hasLength(3));
      await expectLater(
        Future.sync(
          () => scope.save(
            review: review,
            expected: next,
            choices: [
              _set(review, _descriptionField, 'one'),
              _set(review, _descriptionField, 'two'),
            ],
          ),
        ),
        throwsFormatException,
      );
      expect((await device.view()).checkpoint.snapshot.records, hasLength(3));
    },
  );

  test(
    'unbound IDs and changed legacy title require independent original action evidence',
    () async {
      final wrong = _Device(transport.account, _Relay());
      addTearDown(wrong.db.close);
      await wrong.start();
      final invalid = await _seedLecture(
        wrong,
        alternateJob: 'noncanonical-job',
      );
      expect(
        await _scope(wrong).open(account: wrong.account, record: invalid),
        isNull,
      );
      final device = _Device(transport.account, _Relay());
      addTearDown(device.db.close);
      await device.start();
      final record = await _seedLecture(
        device,
        title: 'Locally edited title',
        userEdited: true,
      );
      final scope = _scope(device);
      expect(await scope.open(account: device.account, record: record), isNull);
      final withEvidence = await _seedLecture(
        device,
        title: 'Locally edited title',
        userEdited: true,
        summary: true,
      );
      final review = (await scope.open(
        account: device.account,
        record: withEvidence,
      ))!;
      final initial = await device.view();
      await device.db.setJobStatus(
        _jobId,
        SyncJobStatus.ignored,
        'Synthetic dismiss',
        terminal: true,
      );
      expect(
        await scope.open(account: device.account, record: withEvidence),
        isNull,
      );
      expect(await scope.preview(review, initial.checkpoint.snapshot), isNull);
      await expectLater(
        scope.save(
          review: review,
          expected: initial,
          choices: [_set(review, _statusField, 'pending')],
        ),
        throwsFormatException,
      );
      expect((await device.view()).checkpoint.snapshot.records, isEmpty);
    },
  );

  test(
    'scoped multi-field edit is atomic when source changes inside verification',
    () async {
      final device = _Device(transport.account, _Relay());
      addTearDown(device.db.close);
      await device.start();
      final record = await _seedLecture(device);
      final scope = _scope(device);
      final review = (await scope.open(
        account: device.account,
        record: record,
      ))!;
      final initial = await device.view();
      var calls = 0;
      await expectLater(
        device.intents.saveScopedBatch(
          account: device.account,
          expected: initial,
          intents: [
            _set(review, _titleField, 'explicit'),
            _set(review, _deadlineField, null),
          ],
          verifiedTarget: review.target,
          reverifyTarget: () async {
            if (++calls == 2) {
              device.credentials.values[CredentialKey.syncLocalOwnerId] =
                  'different-owner';
            }
            return scope.reverifyInsideGuard(review);
          },
        ),
        throwsFormatException,
      );
      device.credentials.values[CredentialKey.syncLocalOwnerId] = owner;
      expect((await device.view()).checkpoint.snapshot.records, isEmpty);
      expect(
        (await device.db.readAcademicRecord(record.key))!.fingerprint,
        record.fingerprint,
      );
      await device.db.deleteAcademicRecord(record.key);
      expect(await scope.preview(review, initial.checkpoint.snapshot), isNull);
      await expectLater(
        scope.save(
          review: review,
          expected: initial,
          choices: [_set(review, _titleField, 'explicit')],
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'two offline SQLite lecture peers converge explicit fields, retain conflicts and never revive ignored source',
    () async {
      final relay = _Relay();
      final a = _Device(transport.account, relay),
          b = _Device(transport.paired, relay);
      addTearDown(a.db.close);
      addTearDown(b.db.close);
      await a.start();
      await b.start();
      final ra = await _seedLecture(a, evidence: 'private synthetic A'),
          rb = await _seedLecture(b, evidence: 'private synthetic B');
      final sa = _scope(a), sb = _scope(b);
      final ja = (await sa.open(account: a.account, record: ra))!,
          jb = (await sb.open(account: b.account, record: rb))!;
      expect(ja.target.digest, jb.target.digest);
      await sa.save(
        review: ja,
        expected: await a.view(),
        choices: [
          _set(ja, _titleField, 'explicit title'),
          _set(ja, _statusField, 'completed'),
        ],
      );
      await sb.save(
        review: jb,
        expected: await b.view(),
        choices: [
          _set(jb, _descriptionField, 'explicit description'),
          _set(jb, _statusField, 'dismissed'),
        ],
      );
      await a.synchronize();
      await b.synchronize();
      await a.synchronize();
      final merged = await a.view();
      final pending = await sa.preview(ja, merged.checkpoint.snapshot);
      expect(pending!.conflicts, [_statusField]);
      expect(pending.task, isNull);
      final conflict = ja.choices(merged.checkpoint.snapshot, _statusField);
      final choice = conflict.alternatives.singleWhere(
        (c) => c.value == 'dismissed',
      );
      await sa.resolve(review: ja, expected: merged, selected: choice);
      await a.synchronize();
      await b.synchronize();
      final result = await sb.preview(jb, (await b.view()).checkpoint.snapshot);
      expect(result!.task!.title, 'explicit title');
      expect(result.task!.description, 'explicit description');
      expect(result.task!.status, LectureTaskStatus.dismissed);
      expect(result.task!.supportingSegment, 'private synthetic B');
      expect(
        (await a.db.readAcademicRecord(ra.key))!.fingerprint,
        ra.fingerprint,
      );
      expect(
        (await b.db.readAcademicRecord(rb.key))!.fingerprint,
        rb.fingerprint,
      );
      await b.db.setJobStatus(
        _jobId,
        SyncJobStatus.ignored,
        'Synthetic ignore',
        terminal: true,
      );
      expect(
        await sb.preview(jb, (await b.view()).checkpoint.snapshot),
        isNull,
      );
    },
  );
}
