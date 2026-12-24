import 'dart:async';
import 'dart:convert';

import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/core/sync/manual_academic_device_sync_service.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const owner = 'synthetic-owner-for-recovery-suite';
const url = 'https://relay.test';
const kind = AcademicSnapshotKind.manualEvaluation;
const gradeKind = AcademicSnapshotKind.manualGrade;
const evaluation = 'synthetic-evaluation';
const rowKey = 'manual:evaluation:$evaluation';
const grade = 'synthetic-grade';
const gradeKey = 'manual:grade:$grade';

SyncAccount makeAccount(String device) => SyncAccount(
  id: owner,
  authSecret: 'synthetic-secret-only',
  encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  deviceId: device,
);

Map<String, Map<String, Object?>> evaluationGroups({
  String title = 'Synthetic exercise',
  int? reminder = 30,
}) => {
  'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
  'label': {'title': title, 'type': 'Test'},
  'schedule': {
    'start': '2027-01-03T10:00:00.000Z',
    'end': null,
    'location': null,
  },
  'reminder': {'minutes': reminder},
};
Map<String, Map<String, Object?>> gradeGroups({double? value}) => {
  'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
  'label': {'name': 'Project', 'assessmentLabel': null, 'academicYear': null},
  'mark': {'value': value, 'weight': 0.4, 'minimum': null},
};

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
  int deviceReadsUntilPause = 0;
  Completer<void>? blockedRead, releaseRead;

  void holdReceiptFinalRead() {
    // observe() verifies before transaction, inside, then immediately before
    // completion. Capture the old device value in the final verify.
    deviceReadsUntilPause = 3;
    blockedRead = Completer<void>();
    releaseRead = Completer<void>();
  }

  @override
  Future<String?> read(CredentialKey key) async {
    final captured = values[key];
    if (key == CredentialKey.syncDeviceId &&
        deviceReadsUntilPause > 0 &&
        --deviceReadsUntilPause == 0) {
      blockedRead!.complete();
      await releaseRead!.future;
    }
    return captured;
  }

  @override
  Future<void> write(CredentialKey key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(CredentialKey key) async {
    values.remove(key);
  }
}

/// HTTP interceptor implements only the tested isolated opaque relay scope.
/// No request leaves this process; tests use real client AES-GCM and SQLite.
class _Relay {
  Map<String, dynamic> remote = {'revision': 0};
  int gets = 0, puts = 0, accepted = 0, conflicts = 0, forceConflicts = 0;
  bool unsupported = false, loseAck = false;
  Future<void> Function()? afterGet;
  Future<void> Function()? afterAccepted;
  int barrierReads = 0;
  Completer<void>? _readsReady;
  void holdTwoReads() {
    barrierReads = 2;
    _readsReady = Completer<void>();
  }

  AccountSyncClient client() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          expect(options.path, '$url/account/sync/academic');
          expect(options.headers['x-classsync-account-id'], owner);
          expect(
            options.headers['authorization'],
            'Bearer synthetic-secret-only',
          );
          if (options.method == 'GET') {
            gets++;
            if (unsupported) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                  response: Response(
                    requestOptions: options,
                    statusCode: 400,
                    data: {'error': 'invalid_scope'},
                  ),
                ),
              );
              return;
            }
            final captured = Map<String, dynamic>.from(remote);
            if (barrierReads > 0) {
              barrierReads--;
              if (barrierReads == 0) _readsReady!.complete();
              await _readsReady!.future;
            }
            final callback = afterGet;
            afterGet = null;
            await callback?.call();
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: captured,
              ),
            );
            return;
          }
          expect(options.method, 'PUT');
          puts++;
          final body = options.data as Map<String, dynamic>;
          expect(body.keys.toSet(), {
            'baseRevision',
            'ciphertext',
            'nonce',
            'schemaVersion',
          });
          expect(body['schemaVersion'], 1);
          expect(jsonEncode(body), isNot(contains('Synthetic exercise')));
          if (forceConflicts > 0 ||
              body['baseRevision'] != remote['revision']) {
            if (forceConflicts > 0) forceConflicts--;
            conflicts++;
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: {
                    'error': 'revision_conflict',
                    'revision': remote['revision'],
                  },
                ),
              ),
            );
            return;
          }
          final revision = (remote['revision'] as int) + 1;
          remote = {
            'revision': revision,
            'ciphertext': body['ciphertext'],
            'nonce': body['nonce'],
            'schema_version': 1,
          };
          accepted++;
          final callback = afterAccepted;
          afterAccepted = null;
          await callback?.call();
          if (loseAck) {
            loseAck = false;
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
                error: 'Synthetic lost acknowledgement',
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {'revision': revision},
            ),
          );
        },
      ),
    );
    return AccountSyncClient(dio: dio);
  }
}

class _Device {
  _Device(String deviceId, _Relay relay)
    : account = accountFor(deviceId),
      db = ClassSyncDatabase(NativeDatabase.memory()) {
    credentials = _Credentials(account);
    repository = ManualAcademicSnapshotRepository(
      database: db,
      credentials: credentials,
      now: () => DateTime.utc(2027),
    );
    service = ManualAcademicDeviceSyncService(
      repository: repository,
      client: relay.client(),
    );
  }
  static SyncAccount accountFor(String device) => makeAccount(device);
  final SyncAccount account;
  final ClassSyncDatabase db;
  late final _Credentials credentials;
  late final ManualAcademicSnapshotRepository repository;
  late final ManualAcademicDeviceSyncService service;
  Future<ManualAcademicSyncView> initialize() => repository.initialize(owner);
  Future<ManualAcademicDeviceSyncResult> sync() =>
      service.synchronize(baseUrl: url, account: account);
  Future<ManualAcademicSyncView> mutate(
    AcademicSnapshot Function(AcademicSnapshot, String) mutation,
  ) async {
    final current = await repository.read(owner);
    return repository.mutate(
      accountId: owner,
      expectedGeneration: current.checkpoint.generation,
      mutation: mutation,
    );
  }

  Future<void> addEvaluation() async {
    await initialize();
    await mutate(
      (snapshot, writer) => snapshot.edit(
        kind: kind,
        id: evaluation,
        writer: writer,
        changes: evaluationGroups(),
      ),
    );
  }

  Future<void> close() => db.close();
}

void main() {
  late _Relay relay;
  late _Device pc;
  late _Device phone;
  setUp(() {
    relay = _Relay();
    pc = _Device('synthetic-windows', relay);
    phone = _Device('synthetic-iphone', relay);
  });
  tearDown(() async {
    await pc.close();
    await phone.close();
  });

  test(
    'paired synthetic Windows/iPhone converge on create, manual grade null/zero, edit and delete',
    () async {
      await pc.addEvaluation();
      await pc.mutate(
        (snapshot, writer) => snapshot.edit(
          kind: gradeKind,
          id: grade,
          writer: writer,
          changes: gradeGroups(),
        ),
      );
      expect((await pc.sync()).uploaded, isTrue);
      final firstPhone = await phone.sync();
      expect(firstPhone.uploaded, isFalse);
      expect(
        (await phone.db.readAcademicRecord(rowKey))!.title,
        'Synthetic exercise',
      );
      expect(
        (await phone.db.readAcademicRecord(gradeKey))!.payload['value'],
        isNull,
      );
      await phone.mutate(
        (snapshot, writer) => snapshot.edit(
          kind: gradeKind,
          id: grade,
          writer: writer,
          changes: gradeGroups(value: 0),
        ),
      );
      await phone.mutate(
        (snapshot, writer) => snapshot.edit(
          kind: kind,
          id: evaluation,
          writer: writer,
          changes: {
            'reminder': {'minutes': null},
          },
        ),
      );
      expect((await phone.sync()).uploaded, isTrue);
      final pcUpdated = await pc.sync();
      expect(pcUpdated.changedEvaluationKeys, {rowKey});
      expect((await pc.db.readAcademicRecord(gradeKey))!.payload['value'], 0.0);
      expect(
        (await pc.db.readAcademicRecord(rowKey))!.payload['reminderMinutes'],
        isNull,
      );
      expect(
        pcUpdated.view.checkpoint.snapshot.encode(),
        (await phone.repository.read(owner)).checkpoint.snapshot.encode(),
      );
      await phone.mutate(
        (snapshot, writer) =>
            snapshot.remove(kind: kind, id: evaluation, writer: writer),
      );
      await phone.sync();
      final removed = await pc.sync();
      expect(removed.changedEvaluationKeys, {rowKey});
      expect(await pc.db.readAcademicRecord(rowKey), isNull);
      expect(await phone.db.readAcademicRecord(rowKey), isNull);
      expect(
        removed.view.checkpoint.snapshot.record(kind, evaluation)!.isDeleted,
        isTrue,
      );
      expect(
        removed.view.checkpoint.snapshot.encode(),
        (await phone.repository.read(owner)).checkpoint.snapshot.encode(),
      );
      expect(relay.accepted, 3);
    },
  );

  test(
    'two simultaneous offline edits: actual revision conflict retries, conflict retained until user resolves',
    () async {
      await pc.addEvaluation();
      await pc.sync();
      await phone.sync();
      await pc.mutate(
        (snapshot, writer) => snapshot.edit(
          kind: kind,
          id: evaluation,
          writer: writer,
          changes: {
            'label': {'title': 'PC edit', 'type': 'Test'},
          },
        ),
      );
      await phone.mutate(
        (snapshot, writer) => snapshot.edit(
          kind: kind,
          id: evaluation,
          writer: writer,
          changes: {
            'label': {'title': 'Phone edit', 'type': 'Test'},
          },
        ),
      );
      relay.holdTwoReads();
      final results = await Future.wait([pc.sync(), phone.sync()]);
      expect(relay.conflicts, 1);
      expect(results.any((result) => result.attempts == 2), isTrue);
      // The device that won the first revision learns the conflict next trigger.
      final pcView = await pc.sync();
      final phoneView = await phone.sync();
      for (final view in [pcView.view, phoneView.view]) {
        expect(
          view.conflicts.single
              .valuesFor('label')
              .map((item) => item['title'])
              .toSet(),
          {'PC edit', 'Phone edit'},
        );
      }
      expect(await pc.db.readAcademicRecord(rowKey), isNull);
      expect(await phone.db.readAcademicRecord(rowKey), isNull);
      await pc.mutate(
        (snapshot, writer) => snapshot.edit(
          kind: kind,
          id: evaluation,
          writer: writer,
          changes: {
            'label': {'title': 'Resolved', 'type': 'Test'},
          },
          resolveConflict: true,
        ),
      );
      await pc.sync();
      final finalPhone = await phone.sync();
      expect(finalPhone.view.conflicts, isEmpty);
      expect((await phone.db.readAcademicRecord(rowKey))!.title, 'Resolved');
      expect(
        finalPhone.view.checkpoint.snapshot.encode(),
        (await pc.repository.read(owner)).checkpoint.snapshot.encode(),
      );
    },
  );

  test(
    'lost acknowledgement after accepted write is reconciled without duplicate upload',
    () async {
      await pc.addEvaluation();
      relay.loseAck = true;
      await expectLater(pc.sync(), throwsA(isA<IntegrationException>()));
      expect(relay.accepted, 1);
      expect((await pc.repository.read(owner)).checkpoint.confirmedRevision, 0);
      final retry = await pc.sync();
      expect(retry.uploaded, isFalse);
      expect(retry.view.checkpoint.confirmedRevision, 1);
      expect(relay.puts, 1);
      expect(
        (await pc.db.readAcademicRecord(rowKey))!.title,
        'Synthetic exercise',
      );
    },
  );

  test(
    'local edit during upload survives receipt and bounded follow-up uploads it',
    () async {
      await pc.addEvaluation();
      relay.afterAccepted = () async {
        await pc.mutate(
          (snapshot, writer) => snapshot.edit(
            kind: kind,
            id: evaluation,
            writer: writer,
            changes: {
              'label': {'title': 'New while uploading', 'type': 'Test'},
            },
          ),
        );
      };
      final result = await pc.sync();
      expect(result.attempts, 2);
      expect(result.pending, isFalse);
      expect(relay.accepted, 2);
      expect(
        (await pc.db.readAcademicRecord(rowKey))!.title,
        'New while uploading',
      );
      await phone.sync();
      expect(
        (await phone.db.readAcademicRecord(rowKey))!.title,
        'New while uploading',
      );
    },
  );

  test(
    'contention is bounded and retains pending local state without fake revision',
    () async {
      await pc.addEvaluation();
      final before = (await pc.repository.read(
        owner,
      )).checkpoint.snapshot.encode();
      relay.forceConflicts = 10;
      await expectLater(
        pc.sync(),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.statusCode,
            'status',
            409,
          ),
        ),
      );
      expect(relay.gets, ManualAcademicDeviceSyncService.maxAttempts);
      expect(relay.puts, ManualAcademicDeviceSyncService.maxAttempts);
      expect(relay.accepted, 0);
      final saved = (await pc.repository.read(owner)).checkpoint;
      expect(saved.snapshot.encode(), before);
      expect(saved.confirmedRevision, 0);
    },
  );

  test(
    're-pair with same owner during remote GET prevents stale upload/apply',
    () async {
      await pc.addEvaluation();
      await phone.addEvaluation();
      await phone.sync();
      // PC still has its own pending record; change its session after the GET.
      final before = (await pc.repository.read(
        owner,
      )).checkpoint.snapshot.encode();
      relay.afterGet = () async {
        pc.credentials.values[CredentialKey.syncDeviceId] =
            'replacement-device';
      };
      final writes = relay.puts;
      await expectLater(pc.sync(), throwsFormatException);
      expect(relay.puts, writes);
      final saved = (await pc.repository.read(owner)).checkpoint;
      expect(saved.snapshot.encode(), before);
      expect(saved.confirmedRevision, 0);
    },
  );

  test(
    'disconnected account after in-flight PUT cannot commit local receipt',
    () async {
      await pc.addEvaluation();
      relay.afterAccepted = () async {
        pc.credentials.values.remove(CredentialKey.syncAccountId);
      };
      await expectLater(pc.sync(), throwsFormatException);
      expect(relay.accepted, 1);
      expect((await pc.db.readAcademicCheckpoint(owner))!.confirmedRevision, 0);
      expect(
        (await pc.db.readAcademicRecord(rowKey))!.title,
        'Synthetic exercise',
      );
    },
  );

  Future<void> replaceWriterDuringSyntheticRecovery(_Device device) async {
    await device.repository.renewWriterForRecovery(
      account: device.account,
      expected: await device.repository.read(owner),
    );
  }

  test(
    'an in-flight GET from the old writer cannot start a write after recovery',
    () async {
      await pc.addEvaluation();
      final before = (await pc.repository.read(owner)).checkpoint;
      relay.afterGet = () => replaceWriterDuringSyntheticRecovery(pc);
      await expectLater(pc.sync(), throwsFormatException);
      expect(relay.gets, 1);
      expect(relay.puts, 0);
      final current = (await pc.repository.read(owner)).checkpoint;
      expect(current.writerId, isNot(before.writerId));
      expect(current.confirmedRevision, 0);
      expect(current.snapshot.encode(), before.snapshot.encode());
    },
  );

  test(
    'an in-flight PUT from the old writer cannot confirm the recovered workspace',
    () async {
      await pc.addEvaluation();
      relay.afterAccepted = () => replaceWriterDuringSyntheticRecovery(pc);
      await expectLater(pc.sync(), throwsFormatException);
      expect(relay.gets, 1);
      expect(relay.puts, 1);
      expect(relay.accepted, 1);
      expect((await pc.repository.read(owner)).checkpoint.confirmedRevision, 0);
      final retry = await pc.sync();
      expect(retry.uploaded, isFalse);
      expect(retry.view.checkpoint.confirmedRevision, 1);
      expect(relay.puts, 1);
    },
  );

  test('recovery cannot renew a writer using a stale paired session', () async {
    await pc.addEvaluation();
    final before = await pc.repository.read(owner);
    pc.credentials.values[CredentialKey.syncDeviceId] = 'new-pairing';
    await expectLater(
      pc.repository.renewWriterForRecovery(
        account: pc.account,
        expected: before,
      ),
      throwsFormatException,
    );
    expect(relay.gets + relay.puts, 0);
    final current = (await pc.db.readAcademicCheckpoint(owner))!;
    expect(current.writerId, before.checkpoint.writerId);
    expect(current.generation, before.checkpoint.generation);
    expect(current.snapshot.encode(), before.checkpoint.snapshot.encode());
  });

  test(
    'a queued user request remains bound to its old writer after recovery',
    () async {
      await pc.addEvaluation();
      final oldWriter = (await pc.repository.read(owner)).checkpoint.writerId;
      final entered = Completer<void>();
      final released = Completer<void>();
      relay.afterGet = () async {
        entered.complete();
        await released.future;
      };
      final running = expectLater(pc.sync(), throwsFormatException);
      await entered.future;
      final queued = expectLater(
        pc.service.synchronize(
          baseUrl: url,
          account: pc.account,
          expectedWriterId: oldWriter,
        ),
        throwsFormatException,
      );
      try {
        await replaceWriterDuringSyntheticRecovery(pc);
      } finally {
        released.complete();
      }
      await running;
      await queued;
      expect(relay.gets, 1);
      expect(relay.puts, 0);
      expect((await pc.repository.read(owner)).checkpoint.pending, isTrue);
    },
  );

  AccountSyncClient delayedPairingClient(
    Completer<void> started,
    Completer<void> finish,
  ) {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          expect(options.path, '$url/account/session');
          started.complete();
          await finish.future;
          handler.resolve(
            Response<void>(requestOptions: options, statusCode: 200),
          );
        },
      ),
    );
    return AccountSyncClient(dio: dio);
  }

  test(
    'real AccountSyncClient re-pair cannot persist while an accepted receipt is committing',
    () async {
      await pc.addEvaluation();
      final pairingStarted = Completer<void>(),
          pairingFinish = Completer<void>();
      final client = delayedPairingClient(pairingStarted, pairingFinish);
      final pairing = client.joinAccount(
        baseUrl: url,
        recoveryCode: pc.account.recoveryCode,
        store: pc.credentials,
      );
      await pairingStarted.future;
      relay.afterAccepted = () async {
        pc.credentials.holdReceiptFinalRead();
      };
      final running = pc.sync();
      // Wait until the mock PUT has passed its remote acknowledgement and
      // the final old-session verification has captured its device value.
      while (pc.credentials.blockedRead == null) {
        await Future<void>.delayed(Duration.zero);
      }
      await pc.credentials.blockedRead!.future;
      pairingFinish.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final changedBeforeCommit =
          pc.credentials.values[CredentialKey.syncDeviceId] !=
          pc.account.deviceId;
      pc.credentials.releaseRead!.complete();
      final result = await running;
      final newAccount = await pairing;
      expect(changedBeforeCommit, isFalse);
      expect(result.view.checkpoint.confirmedRevision, 1);
      expect(newAccount.deviceId, isNot(pc.account.deviceId));
      expect(
        (await client.readAccount(pc.credentials))!.deviceId,
        newAccount.deviceId,
      );
      await expectLater(
        pc.repository.verifySession(pc.account),
        throwsFormatException,
      );
    },
  );

  test(
    'real AccountSyncClient disconnect cannot remove active credentials mid-commit',
    () async {
      await pc.addEvaluation();
      relay.afterAccepted = () async {
        pc.credentials.holdReceiptFinalRead();
      };
      final running = pc.sync();
      while (pc.credentials.blockedRead == null) {
        await Future<void>.delayed(Duration.zero);
      }
      await pc.credentials.blockedRead!.future;
      final client = AccountSyncClient();
      final disconnecting = client.disconnect(pc.credentials);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final removedBeforeCommit =
          pc.credentials.values[CredentialKey.syncAccountId] == null;
      pc.credentials.releaseRead!.complete();
      final result = await running;
      await disconnecting;
      expect(removedBeforeCommit, isFalse);
      expect(result.view.checkpoint.confirmedRevision, 1);
      expect(await client.readAccount(pc.credentials), isNull);
      expect(pc.credentials.values[CredentialKey.syncLocalOwnerId], owner);
      await expectLater(
        pc.repository.verifySession(pc.account),
        throwsFormatException,
      );
    },
  );

  test(
    'a delayed join cannot undo a later explicit disconnect from an unpaired profile',
    () async {
      await AccountSyncClient().disconnect(pc.credentials);
      final started = Completer<void>(), finish = Completer<void>();
      final client = delayedPairingClient(started, finish);
      final joining = expectLater(
        client.joinAccount(
          baseUrl: url,
          recoveryCode: pc.account.recoveryCode,
          store: pc.credentials,
        ),
        throwsFormatException,
      );
      await started.future;
      await client.disconnect(pc.credentials);
      finish.complete();
      await joining;
      expect(await client.readAccount(pc.credentials), isNull);
      expect(pc.credentials.values[CredentialKey.syncLocalOwnerId], owner);
    },
  );

  test(
    'invalid HTTPS target or unsupported relay never leaks via fallback',
    () async {
      await expectLater(
        pc.service.synchronize(
          baseUrl: 'http://relay.test',
          account: pc.account,
        ),
        throwsFormatException,
      );
      expect(relay.gets + relay.puts, 0);
      expect(await pc.db.readAcademicCheckpoint(owner), isNull);
      await pc.addEvaluation();
      relay.unsupported = true;
      await expectLater(
        pc.sync(),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'academic_scope_unavailable',
          ),
        ),
      );
      expect(relay.gets, 1);
      expect(relay.puts, 0);
      expect(
        (await pc.db.readAcademicRecord(rowKey))!.title,
        'Synthetic exercise',
      );
    },
  );
}
