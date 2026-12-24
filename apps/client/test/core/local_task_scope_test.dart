import 'dart:convert';

import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/core/sync/device_sync_service.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

const _account = SyncAccount(
  id: '12345678-1234-4234-8234-123456789012',
  authSecret: 'synthetic-only-auth-secret-0000000000',
  encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  deviceId: 'synthetic-device-0000',
);
const _baseUrl = 'https://relay.test';
const _localPrivateTitle = 'synthetic local-only task not for account';
const _localPrivateDetails = 'synthetic local-only task details';
const _reservedId = 'local-task-12345678-1234-4234-8234-123456789012';

class _WireFixture {
  final f = AcademicOnlyFixture();
  final wire = <String, Map<String, dynamic>>{};
  final writes = <String, Map<String, dynamic>>{};
  final requests = <String>[];
  late final AccountSyncClient client;
  late final DeviceSyncService sync;
  late AcademicRecord localTask;
  late AcademicRecord localEvaluation;
  late AcademicRecord localGrade;
  final full = fullAcademicSettings.copyWith(
    relayBaseUrl: _baseUrl,
    automaticSync: false,
  );
  Future<void> start() async {
    await f.initialize();
    client = AccountSyncClient(
      dio: Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              final path = Uri.parse(options.path).path;
              final scope = path.split('/').last;
              if (!path.startsWith('/account/sync/') ||
                  !['config', 'jobs'].contains(scope)) {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    error: StateError('Unexpected synthetic relay route'),
                  ),
                );
                return;
              }
              requests.add('${options.method} $scope');
              final old = wire[scope] ?? {'revision': 0};
              if (options.method == 'GET') {
                handler.resolve(
                  Response<Map<String, dynamic>>(
                    requestOptions: options,
                    data: Map.of(old),
                    statusCode: 200,
                  ),
                );
                return;
              }
              if (options.method != 'PUT') {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    error: StateError('Unexpected synthetic relay method'),
                  ),
                );
                return;
              }
              final body = Map<String, dynamic>.from(options.data as Map);
              if (body['baseRevision'] != old['revision']) {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    error: StateError('Unexpected synthetic revision'),
                  ),
                );
                return;
              }
              final revision = (old['revision'] as int) + 1;
              final payload = await client.decrypt(
                _account,
                EncryptedSnapshot(
                  revision: revision,
                  ciphertext: body['ciphertext'] as String,
                  nonce: body['nonce'] as String,
                ),
              );
              writes[scope] = payload;
              wire[scope] = {
                'revision': revision,
                'ciphertext': body['ciphertext'],
                'nonce': body['nonce'],
              };
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: {'revision': revision},
                ),
              );
            },
          ),
        ),
    );
    sync = DeviceSyncService(
      database: f.database,
      credentials: f.credentials,
      client: client,
    );
    // Prime the synthetic config and empty jobs snapshots. Exact same
    // configuration is used after the purely synthetic mode switch below, so
    // a jobs refusal cannot be mistaken for a configuration PUT.
    f.credentials.values.addAll({
      CredentialKey.syncAccountId: _account.id,
      CredentialKey.syncLocalOwnerId: _account.id,
      CredentialKey.syncAccountAuthSecret: _account.authSecret,
      CredentialKey.syncEncryptionKey: _account.encryptionKey,
      CredentialKey.syncDeviceId: _account.deviceId,
      CredentialKey.syncPairingGeneration: 'synthetic-generation',
    });
    await f.database.saveSettings(full);
    await sync.synchronize();
    expect(writes.keys, containsAll(['config', 'jobs']));
    await f.database.saveSettings(
      localAcademicSettings.copyWith(automaticSync: false),
    );
    final actions = f.container.read(academicHubActionsProvider);
    await actions.addLocalTask(
      title: _localPrivateTitle,
      subjectName: 'Synthetic subject',
      description: _localPrivateDetails,
      dueAt: DateTime.utc(2027, 1, 2),
    );
    await actions.addManualEvaluation(
      EvaluationEvent(
        externalId: 'synthetic-eval-local',
        title: 'Synthetic evaluation',
        type: 'Exam',
        subjectName: 'Synthetic subject',
        start: DateTime.utc(2027, 1, 2),
        provenance: const [
          AcademicProvenance(
            source: AcademicSource.manual,
            externalId: 'synthetic-eval-local',
          ),
        ],
      ),
    );
    await actions.addManualGrade(
      const GradeComponent(
        externalId: 'synthetic-grade-local',
        subjectName: 'Synthetic subject',
        name: 'Synthetic grade',
        value: 16,
        weight: .5,
        source: GradeValueSource.manual,
      ),
    );
    final records = await f.database.readAcademicRecords();
    localTask = records.singleWhere(
      (r) => r.kind == AcademicRecordKind.lectureTask,
    );
    localEvaluation = records.singleWhere(
      (r) => r.kind == AcademicRecordKind.evaluation,
    );
    localGrade = records.singleWhere((r) => r.kind == AcademicRecordKind.grade);
    expect(localTask.externalId, startsWith('local-task-'));
    expect(LectureTask.fromJson(localTask.payload).sourceLectureId, isEmpty);
    requests.clear();
    f.credentials.reads.clear();
    f.credentials.writes.clear();
    expect((await sync.synchronize()).connected, isFalse);
    expect(requests, isEmpty);
    expect(f.credentials.reads, isEmpty);
    expect(f.credentials.writes, isEmpty);
    // Not an implemented upgrade: only simulate the future paired workspace
    // while preserving records actually created through the local action.
    await f.database.saveSettings(full);
    requests.clear();
    writes.clear();
    f.credentials.reads.clear();
    f.credentials.writes.clear();
  }

  Future<void> setRemoteJobs(List<Map<String, dynamic>> tasks) async {
    final payload = {
      'schemaVersion': 2,
      'jobs': [_remoteJob()],
      'tasks': tasks,
    };
    final box = await client.encrypt(_account, payload);
    wire['jobs'] = {
      'revision': 2,
      'ciphertext': box.ciphertext,
      'nonce': box.nonce,
    };
  }

  Future<void> preserveLocal() async {
    for (final before in [localTask, localEvaluation, localGrade]) {
      final current = await f.database.readAcademicRecord(before.key);
      expect(current?.payload, before.payload);
      expect(current?.syncedAt, before.syncedAt);
    }
    expect(f.requests, isEmpty); // No Portal/Moodle/Gemini/Notion I/O.
  }

  Future<void> close() async {
    f.container.dispose();
    await f.database.close();
  }
}

Map<String, dynamic> _remoteJob() => {
  'id': 'synthetic-remote-lecture',
  'firefliesId': 'synthetic-fireflies-remote',
  'title': 'Synthetic remote lecture',
  'status': 'success',
  'sourceType': 'fireflies',
  'meetingDate': '2027-01-02T10:00:00.000Z',
  'discoveredAt': '2027-01-02T10:00:00.000Z',
  'updatedAt': '2027-01-02T10:00:00.000Z',
};

LectureTask _derived(
  String id, {
  String lectureId = 'synthetic-remote-lecture',
}) => LectureTask(
  id: id,
  title: 'Synthetic derived task',
  description: 'Synthetic derived details',
  sourceLectureId: lectureId,
  sourceLectureTitle: 'Synthetic lecture',
  confidence: LectureActionConfidence.certain,
  supportingSegment: 'synthetic evidence must stay local',
  status: LectureTaskStatus.pending,
);

Map<String, dynamic> _wireTask(
  String id, {
  String lectureId = 'synthetic-remote-lecture',
}) {
  final task = _derived(id, lectureId: lectureId);
  return {
    'key': AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.lectureTask,
      id,
    ),
    'externalId': id,
    'title': task.title,
    'syncedAt': '2027-01-02T10:00:00.000Z',
    'task': {...task.toJson(), 'supportingSegment': ''},
  };
}

Future<void> _putLocalTask(
  _WireFixture h,
  LectureTask task, {
  String? externalId,
}) async {
  await h.f.database.upsertAcademicRecord(
    AcademicRecord(
      key: AcademicRecord.keyFor(
        AcademicSource.manual,
        AcademicRecordKind.lectureTask,
        externalId ?? task.id,
      ),
      source: AcademicSource.manual,
      kind: AcademicRecordKind.lectureTask,
      externalId: externalId ?? task.id,
      title: task.title,
      payload: task.toJson(),
      syncedAt: DateTime.utc(2027, 1, 3),
    ),
  );
}

void main() {
  test(
    'actual mocked encrypted jobs PUT never includes a previously created local task',
    () async {
      final h = _WireFixture();
      await h.start();
      try {
        final derived = _derived(
          'local-derived-lecture-task',
          lectureId: 'local-lecture-job',
        );
        await h.f.database.discoverJob(
          id: 'local-lecture-job',
          firefliesId: 'synthetic-local-lecture',
          title: 'Synthetic local lecture',
          meetingDate: DateTime.utc(2027, 1, 3),
        );
        await _putLocalTask(h, derived);
        final uppercase = _derived(_reservedId.toUpperCase(), lectureId: '');
        await _putLocalTask(h, uppercase);
        final uppercaseKey = AcademicRecord.keyFor(
          AcademicSource.manual,
          AcademicRecordKind.lectureTask,
          uppercase.id,
        );
        final uppercaseBefore = await h.f.database.readAcademicRecord(
          uppercaseKey,
        );
        await h.setRemoteJobs([_wireTask('remote-derived-lecture-task')]);
        final result = await h.sync.synchronize();
        expect(result.connected, isTrue);
        expect(h.requests, contains('PUT jobs'));
        expect(h.requests.where((r) => r == 'PUT config'), isEmpty);
        final jobs = h.writes['jobs']!;
        final json = jsonEncode(jobs);
        // Actual AccountSyncClient encrypted PUT was intercepted and decrypted.
        expect(json, isNot(contains(h.localTask.externalId)));
        expect(json, isNot(contains(uppercase.id)));
        final uppercaseAfter = await h.f.database.readAcademicRecord(
          uppercaseKey,
        );
        expect(uppercaseAfter?.payload, uppercaseBefore?.payload);
        expect(uppercaseAfter?.syncedAt, uppercaseBefore?.syncedAt);
        expect(json, isNot(contains(_localPrivateTitle)));
        expect(json, isNot(contains(_localPrivateDetails)));
        // A valid grade and evaluation created by the real local actions
        // also stay outside this legacy jobs payload. This is not a claim
        // about future explicit adoption into the dormant academic scope.
        expect(json, isNot(contains(h.localGrade.externalId)));
        expect(json, isNot(contains(h.localEvaluation.externalId)));
        expect(json, isNot(contains('Synthetic grade')));
        expect(json, isNot(contains('Synthetic evaluation')));
        final tasks = (jobs['tasks'] as List).cast<Map<String, dynamic>>();
        expect(tasks.map((r) => r['externalId']).toSet(), {
          'local-derived-lecture-task',
          'remote-derived-lecture-task',
        });
        expect(json, isNot(contains('synthetic evidence must stay local')));
        expect(
          await h.f.database.readAcademicRecord(
            'manual:lectureTask:remote-derived-lecture-task',
          ),
          isNotNull,
        );
        await h.preserveLocal();
        final storedGrade = await h.f.database.readAcademicRecord(
          h.localGrade.key,
        );
        final canonicalGrade = GradeComponent.fromJson(storedGrade!.payload);
        expect(canonicalGrade.value, 16);
        expect(canonicalGrade.weight, .5);
        expect(canonicalGrade.source, GradeValueSource.manual);
        expect(
          (await h.f.database.readJobs()).map((j) => j.id),
          containsAll(['local-lecture-job', 'synthetic-remote-lecture']),
        );
      } finally {
        await h.close();
      }
    },
  );

  final invalidRemote = <String, List<Map<String, dynamic>> Function()>{
    'local namespace without lecture': () => [
      _wireTask(_reservedId, lectureId: ''),
    ],
    'canonical casefold local ID': () => [
      _wireTask(_reservedId.toUpperCase(), lectureId: ''),
    ],
    'mismatched non-reserved identity': () => [
      {..._wireTask('derived'), 'externalId': 'other-derived'},
    ],
    'casefold reserved external ID': () => [
      {..._wireTask('derived'), 'externalId': _reservedId.toUpperCase()},
    ],
    'reserved outer key despite derived payload': () => [
      {..._wireTask('derived'), 'key': 'manual:lectureTask:$_reservedId'},
    ],
    'reserved inner ID despite derived outer identity': () {
      final task = _wireTask('derived');
      return [
        {
          ...task,
          'task': {...task['task'] as Map, 'id': _reservedId},
        },
      ];
    },
    'ambiguous empty source lecture': () => [
      _wireTask('legacy-unknown', lectureId: ''),
    ],
    'duplicate conflicting remote identity': () {
      final original = _wireTask('duplicate-derived');
      return [
        original,
        {
          ...original,
          'title': 'Different synthetic title',
          'syncedAt': '2027-01-03T10:00:00.000Z',
          'task': {
            ...original['task'] as Map,
            'title': 'Different synthetic title',
            'description': 'Different synthetic details',
          },
        },
      ];
    },
    'padded source lecture identity': () => [
      _wireTask(
        'derived-padded-source',
        lectureId: ' synthetic-remote-lecture ',
      ),
    ],
    'reserved local namespace beyond old 500 cap': () => [
      for (var i = 0; i < 500; i++) _wireTask('derived-$i'),
      _wireTask(_reservedId, lectureId: ''),
    ],
  };
  for (final entry in invalidRemote.entries) {
    test(
      'rejects remote ${entry.key} without jobs mutation or revision acknowledgement',
      () async {
        final h = _WireFixture();
        await h.start();
        try {
          await _putLocalTask(h, _derived('existing-derived'));
          await h.setRemoteJobs([
            _wireTask('unrelated-remote'),
            ...entry.value(),
          ]);
          final before = Map.of(h.wire['jobs']!);
          final localBefore = (await h.f.database.readAcademicRecords())
              .map((r) => (r.key, r.fingerprint, r.syncedAt))
              .toList();
          final jobsBefore = (await h.f.database.readJobs())
              .map((j) => j.id)
              .toList();
          final revision =
              h.f.credentials.values[CredentialKey.syncJobsRevision];
          await expectLater(h.sync.synchronize(), throwsFormatException);
          expect(h.requests, contains('GET jobs'));
          expect(
            h.requests.where((r) => r == 'PUT jobs' || r == 'PUT config'),
            isEmpty,
          );
          expect(h.wire['jobs'], before);
          expect(
            h.f.credentials.values[CredentialKey.syncJobsRevision],
            revision,
          );
          expect(
            h.f.credentials.writes.where(
              (k) => k == CredentialKey.syncJobsRevision,
            ),
            isEmpty,
          );
          expect((await h.f.database.readJobs()).map((j) => j.id), jobsBefore);
          expect(
            (await h.f.database.readAcademicRecords()).map(
              (r) => (r.key, r.fingerprint, r.syncedAt),
            ),
            localBefore,
          );
          await h.preserveLocal();
        } finally {
          await h.close();
        }
      },
    );
  }

  for (final (label, id, lectureId, externalId) in [
    (
      'reserved ID with fabricated source',
      _reservedId,
      'made-up-lecture',
      null,
    ),
    ('unknown local ID without source', 'legacy-unknown', '', null),
    (
      'padded source lecture',
      'derived-padded-source',
      ' synthetic-remote-lecture ',
      null,
    ),
    ('malformed reserved ID', 'local-task-not-uuid', '', null),
    ('mismatched local identity', _reservedId, '', 'unrelated-record'),
    ('whitespace local identity', ' $_reservedId', 'made-up-lecture', null),
  ]) {
    test('rejects local $label before importing remote job', () async {
      final h = _WireFixture();
      await h.start();
      try {
        await _putLocalTask(
          h,
          _derived(id, lectureId: lectureId),
          externalId: externalId,
        );
        await h.setRemoteJobs([_wireTask('remote-derived')]);
        final before = Map.of(h.wire['jobs']!);
        final localBefore = (await h.f.database.readAcademicRecords())
            .map((r) => (r.key, r.fingerprint, r.syncedAt))
            .toList();
        final jobsBefore = (await h.f.database.readJobs())
            .map((j) => j.id)
            .toList();
        final revision = h.f.credentials.values[CredentialKey.syncJobsRevision];
        await expectLater(h.sync.synchronize(), throwsFormatException);
        expect(
          h.requests.where((r) => r == 'PUT jobs' || r == 'PUT config'),
          isEmpty,
        );
        expect(h.wire['jobs'], before);
        expect(
          h.f.credentials.values[CredentialKey.syncJobsRevision],
          revision,
        );
        expect((await h.f.database.readJobs()).map((j) => j.id), jobsBefore);
        expect(
          (await h.f.database.readAcademicRecords()).map(
            (r) => (r.key, r.fingerprint, r.syncedAt),
          ),
          localBefore,
        );
        await h.preserveLocal();
      } finally {
        await h.close();
      }
    });
  }
}
