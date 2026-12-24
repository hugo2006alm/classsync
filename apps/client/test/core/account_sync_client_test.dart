import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('recovery code round-trips and encrypted snapshot decrypts', () async {
    final client = AccountSyncClient();
    const source = SyncAccount(
      id: '12345678-1234-1234-1234-123456789012',
      authSecret: 'abcdefghijklmnopqrstuvwxyz1234567890ABCDEFG',
      encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
      deviceId: 'device-original',
    );
    final restored = client.parseRecoveryCode(source.recoveryCode);
    expect(restored.id, source.id);
    expect(restored.authSecret, source.authSecret);
    expect(restored.encryptionKey, source.encryptionKey);
    expect(restored.deviceId, isNot(source.deviceId));

    final encrypted = await client.encrypt(source, {
      'credentials': {'notion': 'secret-value'},
    });
    final clear = await client.decrypt(
      source,
      EncryptedSnapshot(
        revision: 1,
        ciphertext: encrypted.ciphertext,
        nonce: encrypted.nonce,
      ),
    );
    expect(clear['credentials'], {'notion': 'secret-value'});
    expect(encrypted.ciphertext, isNot(contains('secret-value')));
  });

  test('rejects malformed account recovery codes', () {
    expect(
      () => AccountSyncClient().parseRecoveryCode('CS1.short.bad.code'),
      throwsFormatException,
    );
  });

  test('discovers open registration without a credential', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.path, 'https://relay.test/registration');
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: const {'mode': 'open', 'protocolVersion': 3},
            ),
          );
        },
      ),
    );

    final policy = await AccountSyncClient(
      dio: dio,
    ).registrationPolicy(baseUrl: 'https://relay.test');

    expect(policy.mode, AccountRegistrationMode.open);
    expect(policy.needsCredential, isFalse);
  });

  test(
    'older relay registration discovery fails closed to token mode',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.reject(
            DioException(
              requestOptions: options,
              response: Response<void>(
                requestOptions: options,
                statusCode: 404,
              ),
              type: DioExceptionType.badResponse,
            ),
          ),
        ),
      );

      final policy = await AccountSyncClient(
        dio: dio,
      ).registrationPolicy(baseUrl: 'https://legacy-relay.test');

      expect(policy.mode, AccountRegistrationMode.token);
      expect(policy.needsCredential, isTrue);
    },
  );

  test(
    'joining persists every account field on a serialized secure store',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response<void>(requestOptions: options, statusCode: 200),
          ),
        ),
      );
      final client = AccountSyncClient(dio: dio);
      final store = _SerializedCredentialStore();
      const source = SyncAccount(
        id: '12345678-1234-1234-1234-123456789012',
        authSecret: 'abcdefghijklmnopqrstuvwxyz1234567890ABCDEFG',
        encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
        deviceId: 'device-original',
      );

      await client.joinAccount(
        baseUrl: 'https://relay.test',
        recoveryCode: source.recoveryCode,
        store: store,
      );

      final restored = await client.readAccount(store);
      expect(restored, isNotNull);
      expect(restored?.id, source.id);
      expect(restored?.authSecret, source.authSecret);
      expect(restored?.encryptionKey, source.encryptionKey);
    },
  );

  group('credential-store silent failure readback', () {
    const source = SyncAccount(
      id: '12345678-1234-1234-1234-123456789012',
      authSecret: 'abcdefghijklmnopqrstuvwxyz1234567890ABCDEFG',
      encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
      deviceId: 'original',
    );

    late AccountSyncClient client;
    late _SerializedCredentialStore store;
    Future<SyncAccount> join() => client.joinAccount(
      baseUrl: 'https://relay.test',
      recoveryCode: source.recoveryCode,
      store: store,
    );

    setUp(() {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response<void>(requestOptions: options, statusCode: 200),
          ),
        ),
      );
      client = AccountSyncClient(dio: dio);
      store = _SerializedCredentialStore();
    });

    test(
      'join stops before rotating if active ID deletion is ignored',
      () async {
        final original = await join();
        final generation = await store.read(
          CredentialKey.syncPairingGeneration,
        );
        store.ignoreDelete = CredentialKey.syncAccountId;
        await expectLater(join(), throwsFormatException);
        expect(
          await store.read(CredentialKey.syncPairingGeneration),
          generation,
        );
        expect((await client.readAccount(store))?.deviceId, original.deviceId);
      },
    );

    test(
      'disconnect refuses false active-ID deletion acknowledgement',
      () async {
        final original = await join();
        final generation = await store.read(
          CredentialKey.syncPairingGeneration,
        );
        store.ignoreDelete = CredentialKey.syncAccountId;
        await expectLater(client.disconnect(store), throwsFormatException);
        expect(
          await store.read(CredentialKey.syncPairingGeneration),
          generation,
        );
        expect((await client.readAccount(store))?.deviceId, original.deviceId);
      },
    );

    test('unpaired disconnect must verify generation was persisted', () async {
      store.ignoreWrite = CredentialKey.syncPairingGeneration;
      await expectLater(client.disconnect(store), throwsFormatException);
      expect(await store.read(CredentialKey.syncAccountId), isNull);
      expect(await store.read(CredentialKey.syncPairingGeneration), isNull);
      store.ignoreWrite = null;
      await client.disconnect(store);
      expect(await store.read(CredentialKey.syncPairingGeneration), isNotNull);
    });

    test('disconnect reports failure if pairing material remains', () async {
      final original = await join();
      store.ignoreDelete = CredentialKey.syncDeviceId;
      await expectLater(client.disconnect(store), throwsFormatException);
      expect(await client.readAccount(store), isNull);
      expect(await store.read(CredentialKey.syncDeviceId), original.deviceId);
      expect(await store.read(CredentialKey.syncLocalOwnerId), source.id);
      store.ignoreDelete = null;
      await client.disconnect(store);
      expect(await store.read(CredentialKey.syncDeviceId), isNull);
      expect(await store.read(CredentialKey.syncLocalOwnerId), source.id);
    });
  });

  test(
    'partial pairing write stays unpaired and preserves the same local owner',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 200),
            );
          },
        ),
      );
      final client = AccountSyncClient(dio: dio);
      final store = _SerializedCredentialStore();
      const source = SyncAccount(
        id: '12345678-1234-1234-1234-123456789012',
        authSecret: 'abcdefghijklmnopqrstuvwxyz1234567890ABCDEFG',
        encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
        deviceId: 'original',
      );
      await client.joinAccount(
        baseUrl: 'https://relay.test',
        recoveryCode: source.recoveryCode,
        store: store,
      );
      final generation = await store.read(CredentialKey.syncPairingGeneration);
      expect(generation, isNotNull);
      store.failWrite = CredentialKey.syncDeviceId;
      await expectLater(
        client.joinAccount(
          baseUrl: 'https://relay.test',
          recoveryCode: source.recoveryCode,
          store: store,
        ),
        throwsStateError,
      );
      expect(await client.readAccount(store), isNull);
      expect(await store.read(CredentialKey.syncLocalOwnerId), source.id);
      expect(
        await store.read(CredentialKey.syncPairingGeneration),
        isNot(generation),
      );
      store.failWrite = null;
      final restored = await client.joinAccount(
        baseUrl: 'https://relay.test',
        recoveryCode: source.recoveryCode,
        store: store,
      );
      expect((await client.readAccount(store))!.deviceId, restored.deviceId);
      expect(store.lastWrite, CredentialKey.syncAccountId);
    },
  );

  test('setup credential batch serializes every secure write', () async {
    final store = _SerializedCredentialStore();

    await store.writeAll(const {
      CredentialKey.firefliesApiKey: 'fireflies-key',
      CredentialKey.geminiApiKey: 'gemini-key',
      CredentialKey.notionToken: 'notion-key',
    });

    expect(await store.read(CredentialKey.firefliesApiKey), 'fireflies-key');
    expect(await store.read(CredentialKey.geminiApiKey), 'gemini-key');
    expect(await store.read(CredentialKey.notionToken), 'notion-key');
  });

  test('open account creation sends no bearer bootstrap credential', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.headers['authorization'], isNull);
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 201,
              data: const {
                'accountId': '12345678-1234-1234-1234-123456789012',
                'authSecret': 'abcdefghijklmnopqrstuvwxyz1234567890ABCDEFG',
              },
            ),
          );
        },
      ),
    );
    final store = _SerializedCredentialStore();

    await AccountSyncClient(
      dio: dio,
    ).createAccount(baseUrl: 'https://relay.test', store: store);

    expect(await store.read(CredentialKey.syncAccountId), isNotNull);
    expect(await store.read(CredentialKey.syncDeviceId), isNotNull);
  });

  test('legacy setup credential remains compatible and is removed', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(
            options.headers['authorization'],
            'Bearer bootstrap-token-that-is-not-account-auth',
          );
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 201,
              data: const {
                'accountId': '12345678-1234-1234-1234-123456789012',
                'authSecret': 'abcdefghijklmnopqrstuvwxyz1234567890ABCDEFG',
              },
            ),
          );
        },
      ),
    );
    final store = _SerializedCredentialStore();
    await store.write(
      CredentialKey.relayDeviceToken,
      'bootstrap-token-that-is-not-account-auth',
    );

    await AccountSyncClient(dio: dio).createAccount(
      baseUrl: 'https://relay.test',
      setupToken: 'bootstrap-token-that-is-not-account-auth',
      store: store,
    );

    expect(await store.read(CredentialKey.relayDeviceToken), isNull);
    expect(await store.read(CredentialKey.syncAccountId), isNotNull);
    expect(await store.read(CredentialKey.syncDeviceId), isNotNull);
  });
}

class _SerializedCredentialStore extends SecureCredentialStore {
  final _values = <CredentialKey, String>{};
  var _writeInProgress = false;
  CredentialKey? failWrite, lastWrite, ignoreDelete, ignoreWrite;

  @override
  Future<String?> read(CredentialKey key) async => _values[key];

  @override
  Future<void> write(CredentialKey key, String value) async {
    if (key == failWrite) throw StateError('synthetic secure write error');
    if (key == ignoreWrite) return;
    if (_writeInProgress) return;
    _writeInProgress = true;
    await Future<void>.delayed(Duration.zero);
    _values[key] = value;
    lastWrite = key;
    _writeInProgress = false;
  }

  @override
  Future<void> delete(CredentialKey key) async {
    if (key != ignoreDelete) _values.remove(key);
  }
}
