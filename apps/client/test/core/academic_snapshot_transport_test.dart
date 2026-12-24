import 'dart:convert';

import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const account = SyncAccount(
  id: 'synthetic-account-a',
  authSecret: 'synthetic-auth-secret-for-test-only',
  encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  deviceId: 'device-windows',
);
const paired = SyncAccount(
  id: 'synthetic-account-a',
  authSecret: 'synthetic-auth-secret-for-test-only',
  encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  deviceId: 'device-iphone',
);
const foreignSameKey = SyncAccount(
  id: 'synthetic-account-b',
  authSecret: 'synthetic-foreign-auth-secret-test-only',
  encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  deviceId: 'device-foreign',
);
const wrongKey = SyncAccount(
  id: 'synthetic-account-a',
  authSecret: 'synthetic-auth-secret-for-test-only',
  encryptionKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
  deviceId: 'device-iphone',
);
final invalidSnapshot = isA<IntegrationException>().having(
  (e) => e.code,
  'code',
  'invalid_academic_snapshot',
);

AcademicSnapshot local() => AcademicSnapshot.empty(account.id).edit(
  kind: AcademicSnapshotKind.manualEvaluation,
  id: 'synthetic-record',
  writer: 'device-windows',
  changes: {
    'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
    'label': {'title': 'Synthetic private exercise', 'type': 'Test'},
    'schedule': {
      'start': '2027-01-03T10:00:00.000Z',
      'end': null,
      'location': null,
    },
    'reminder': {'minutes': null},
  },
);

void main() {
  test(
    'paired-device ciphertext binds account, scope and exact revision',
    () async {
      final client = AccountSyncClient();
      final snapshot = local();
      final first = await client.encryptAcademicSnapshot(
        account,
        snapshot,
        revision: 1,
      );
      final second = await client.encryptAcademicSnapshot(
        account,
        snapshot,
        revision: 1,
      );
      expect(first.nonce, isNot(second.nonce));
      expect(first.ciphertext, isNot(contains('Synthetic private exercise')));
      final encrypted = EncryptedSnapshot(
        revision: 1,
        ciphertext: first.ciphertext,
        nonce: first.nonce,
      );
      expect(
        (await client.decryptAcademicSnapshot(paired, encrypted)).encode(),
        snapshot.encode(),
      );
      await expectLater(
        client.decryptAcademicSnapshot(foreignSameKey, encrypted),
        throwsA(invalidSnapshot),
      );
      await expectLater(
        client.decryptAcademicSnapshot(wrongKey, encrypted),
        throwsA(invalidSnapshot),
      );
      await expectLater(
        client.decryptAcademicSnapshot(
          paired,
          EncryptedSnapshot(
            revision: 2,
            ciphertext: first.ciphertext,
            nonce: first.nonce,
          ),
        ),
        throwsA(invalidSnapshot),
      );
      await expectLater(
        client.encryptAcademicSnapshot(foreignSameKey, snapshot, revision: 1),
        throwsA(invalidSnapshot),
      );
      await expectLater(
        client.decrypt(paired, encrypted),
        throwsA(isA<IntegrationException>()),
      );
      final old = await client.encrypt(
        account,
        jsonDecode(snapshot.encode()) as Map<String, dynamic>,
      );
      await expectLater(
        client.decryptAcademicSnapshot(
          paired,
          EncryptedSnapshot(
            revision: 1,
            ciphertext: old.ciphertext,
            nonce: old.nonce,
          ),
        ),
        throwsA(invalidSnapshot),
      );
    },
  );

  test(
    'corrupt ciphertext, malformed envelopes and invalid nonce do not become empty data',
    () async {
      final client = AccountSyncClient();
      final first = await client.encryptAcademicSnapshot(
        account,
        local(),
        revision: 1,
      );
      final modified = base64Url.decode(first.ciphertext)..[0] ^= 1;
      for (final snapshot in [
        EncryptedSnapshot(
          revision: 1,
          ciphertext: base64UrlEncode(modified),
          nonce: first.nonce,
        ),
        EncryptedSnapshot(
          revision: 0,
          ciphertext: first.ciphertext,
          nonce: first.nonce,
        ),
        EncryptedSnapshot(revision: 1, nonce: first.nonce),
        EncryptedSnapshot(
          revision: 1,
          ciphertext: first.ciphertext,
          nonce: 'YQ==',
        ),
        EncryptedSnapshot(
          revision: 1,
          ciphertext: 'x' * (700 * 1024 + 1),
          nonce: first.nonce,
        ),
        const EncryptedSnapshot(revision: -1),
      ]) {
        await expectLater(
          client.decryptAcademicSnapshot(account, snapshot),
          throwsA(invalidSnapshot),
        );
      }
      expect(
        (await client.decryptAcademicSnapshot(
          account,
          const EncryptedSnapshot(revision: 0),
        )).records,
        isEmpty,
      );
    },
  );

  test(
    'HTTP typed methods use academic only; two paired devices get opaque versioned data',
    () async {
      final dio = Dio();
      Map<String, dynamic> remote = {'revision': 0};
      int requests = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests++;
            expect(options.path, 'https://relay.test/account/sync/academic');
            expect(options.headers['x-classsync-account-id'], account.id);
            if (options.method == 'PUT') {
              final body = options.data as Map<String, dynamic>;
              expect(body.keys.toSet(), {
                'baseRevision',
                'ciphertext',
                'nonce',
                'schemaVersion',
              });
              expect(body['schemaVersion'], 1);
              expect(body['baseRevision'], remote['revision']);
              expect(
                jsonEncode(body),
                isNot(contains('Synthetic private exercise')),
              );
              remote = {
                'revision': (remote['revision'] as int) + 1,
                'ciphertext': body['ciphertext'],
                'nonce': body['nonce'],
                'schema_version': 1,
              };
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {'revision': remote['revision']},
                ),
              );
            } else {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: remote,
                ),
              );
            }
          },
        ),
      );
      final client = AccountSyncClient(dio: dio);
      final first = await client.readAcademicSnapshot(
        baseUrl: 'https://relay.test',
        account: account,
      );
      expect(first.revision, 0);
      expect(first.snapshot.records, isEmpty);
      expect(
        await client.writeAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: account,
          baseRevision: 0,
          snapshot: local(),
        ),
        1,
      );
      final read = await client.readAcademicSnapshot(
        baseUrl: 'https://relay.test',
        account: paired,
      );
      expect(read.revision, 1);
      expect(read.snapshot.encode(), local().encode());
      await expectLater(
        client.readSnapshot(
          baseUrl: 'https://relay.test',
          account: account,
          scope: 'academic',
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.writeSnapshot(
          baseUrl: 'https://relay.test',
          account: account,
          scope: 'academic',
          baseRevision: 1,
          payload: {},
        ),
        throwsArgumentError,
      );
      expect(requests, 3);
    },
  );

  test(
    'reject malformed or future HTTP snapshot and invalid write acknowledgement',
    () async {
      final dio = Dio();
      Map<String, dynamic> response = {};
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: response),
          ),
        ),
      );
      final client = AccountSyncClient(dio: dio);
      final encrypted = await client.encryptAcademicSnapshot(
        account,
        local(),
        revision: 1,
      );
      for (final malformed in <Map<String, dynamic>>[
        {},
        {'revision': 0, 'ciphertext': 'unexpected'},
        {'revision': 1.0},
        {
          'revision': 1,
          'schema_version': 1,
          'ciphertext': encrypted.ciphertext,
        },
        {
          'revision': 1,
          'schema_version': 2,
          'ciphertext': encrypted.ciphertext,
          'nonce': encrypted.nonce,
        },
        {
          'revision': 2,
          'schema_version': 1,
          'ciphertext': encrypted.ciphertext,
          'nonce': encrypted.nonce,
        },
      ]) {
        response = malformed;
        await expectLater(
          client.readAcademicSnapshot(
            baseUrl: 'https://relay.test',
            account: account,
          ),
          throwsA(invalidSnapshot),
        );
      }
      response = {'revision': 8};
      await expectLater(
        client.writeAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: account,
          baseRevision: 0,
          snapshot: local(),
        ),
        throwsA(invalidSnapshot),
      );
    },
  );

  test(
    'academic typed HTTP rejects credential-unsafe URLs and never follows redirects',
    () async {
      final dio = Dio();
      final redirects = <bool>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            redirects.add(options.followRedirects);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'revision': options.method == 'GET' ? 0 : 1},
              ),
            );
          },
        ),
      );
      final client = AccountSyncClient(dio: dio);
      for (final url in [
        'http://relay.test',
        'https://user@relay.test',
        'https://relay.test/?redirect=x',
        'https://relay.test/#fragment',
      ]) {
        await expectLater(
          client.readAcademicSnapshot(baseUrl: url, account: account),
          throwsFormatException,
        );
        await expectLater(
          client.writeAcademicSnapshot(
            baseUrl: url,
            account: account,
            baseRevision: 0,
            snapshot: local(),
          ),
          throwsFormatException,
        );
      }
      expect(redirects, isEmpty);
      await client.readAcademicSnapshot(
        baseUrl: 'https://relay.test',
        account: account,
      );
      await client.writeAcademicSnapshot(
        baseUrl: 'https://relay.test',
        account: account,
        baseRevision: 0,
        snapshot: local(),
      );
      expect(redirects, [false, false]);
    },
  );

  test(
    'older relay capability failure and revision conflict stay distinct without fallback',
    () async {
      final dio = Dio();
      var status = 400;
      var requests = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests++;
            expect(options.path, 'https://relay.test/account/sync/academic');
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: status,
                  data: {
                    'error': status == 400
                        ? 'invalid_scope'
                        : 'revision_conflict',
                  },
                ),
              ),
            );
          },
        ),
      );
      final client = AccountSyncClient(dio: dio);
      await expectLater(
        client.readAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: account,
        ),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'academic_scope_unavailable',
          ),
        ),
      );
      status = 409;
      await expectLater(
        client.writeAcademicSnapshot(
          baseUrl: 'https://relay.test',
          account: account,
          baseRevision: 0,
          snapshot: local(),
        ),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.statusCode,
            'status',
            409,
          ),
        ),
      );
      expect(requests, 2);
    },
  );
}
