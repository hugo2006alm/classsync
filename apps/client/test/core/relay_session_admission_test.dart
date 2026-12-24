import 'dart:async';

import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/integrations/relay/relay_client.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/local_disconnect_fixture.dart';

const _base = 'https://relay.test';
const _bootstrap = 'synthetic-bootstrap-token-0000000000';
const _legacy = 'legacy-device-0000.synthetic-legacy-secret-0000000000';
final _denied = throwsA(
  isA<IntegrationException>().having(
    (error) => error.code,
    'code',
    'account_not_connected',
  ),
);

class _Fixture {
  final store = DisconnectStore();
  final paths = <String>[];
  final entered = Completer<void>();
  final resume = Completer<void>();
  bool pauseEnroll = false;
  late final Dio dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final path = Uri.parse(options.path).path;
          paths.add(path);
          if (path == '/devices/enroll') {
            if (pauseEnroll) {
              entered.complete();
              await resume.future;
            }
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 201),
            );
          } else if (path == '/account/session') {
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 200),
            );
          } else if (path == '/events' || path == '/account/events') {
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: {'events': <Object>[]},
              ),
            );
          } else {
            handler.reject(
              DioException(
                requestOptions: options,
                error: 'Unexpected synthetic path',
              ),
            );
          }
        },
      ),
    );
  late final relay = RelayClient(dio: dio);

  void legacy({bool existing = true}) {
    store.values[CredentialKey.relayDeviceToken] = _bootstrap;
    if (existing) store.values[CredentialKey.relayDeviceCredential] = _legacy;
  }

  Future<String> session({String base = _base}) => relay.ensureDeviceSession(
    baseUrl: base,
    bootstrapToken: _bootstrap,
    credentials: store,
  );
  Future<List<RelayEvent>> events({String base = _base}) async =>
      relay.pendingEvents(
        baseUrl: base,
        token: await session(base: base),
      );
}

void main() {
  test(
    'complete modern pairing uses account events, including old ownerless v3 profiles',
    () async {
      for (final legacyOwner in [false, true]) {
        final f = _Fixture()..legacy();
        f.store.placePairing(syntheticInitial, 'synthetic-generation');
        if (legacyOwner) {
          f.store.values.remove(CredentialKey.syncLocalOwnerId);
          f.store.values.remove(CredentialKey.syncPairingGeneration);
        }
        expect(await f.session(), syntheticInitial.relaySession);
        expect(await f.events(), isEmpty);
        expect(f.paths, ['/account/events']);
        expect(f.store.writes, isEmpty);
        expect(f.store.deletes, isEmpty);
      }
    },
  );

  test(
    'retained owner, partial modern pairing, owner mismatch and generation-only state cannot enter legacy events',
    () async {
      for (final shape in [
        <CredentialKey, String>{CredentialKey.syncLocalOwnerId: syntheticOwner},
        <CredentialKey, String>{
          CredentialKey.syncAccountId: syntheticOwner,
          CredentialKey.syncAccountAuthSecret: syntheticInitial.authSecret,
          CredentialKey.syncDeviceId: syntheticInitial.deviceId,
        },
        <CredentialKey, String>{
          CredentialKey.syncLocalOwnerId: 'synthetic-different-owner',
          CredentialKey.syncAccountId: syntheticOwner,
          CredentialKey.syncAccountAuthSecret: syntheticInitial.authSecret,
          CredentialKey.syncEncryptionKey: syntheticInitial.encryptionKey,
          CredentialKey.syncDeviceId: syntheticInitial.deviceId,
        },
        <CredentialKey, String>{
          CredentialKey.syncPairingGeneration: 'synthetic-previous-transition',
        },
        <CredentialKey, String>{CredentialKey.syncAccountId: syntheticOwner},
      ]) {
        for (final existing in [false, true]) {
          final f = _Fixture()..legacy(existing: existing);
          f.store.values.addAll(shape);
          final before = Map.of(f.store.values);
          await expectLater(f.events(), _denied);
          expect(f.paths, isEmpty);
          expect(f.store.values, before);
          expect(f.store.writes, isEmpty);
          expect(f.store.deletes, isEmpty);
        }
      }
    },
  );

  test(
    'never-paired legacy session continues to reach legacy events',
    () async {
      final f = _Fixture()..legacy();
      expect(await f.session(), _legacy);
      expect(await f.events(), isEmpty);
      expect(f.paths, ['/events']);
      expect(f.store.writes, isEmpty);
    },
  );

  test(
    'never-paired legacy bootstrap enrollment remains supported with verified local credential',
    () async {
      final f = _Fixture()..legacy(existing: false);
      final session = await f.session();
      expect(session, f.store.values[CredentialKey.relayDeviceCredential]);
      expect(await f.events(), isEmpty);
      expect(f.paths, ['/devices/enroll', '/events']);
      expect(f.store.writes, [CredentialKey.relayDeviceCredential]);
    },
  );

  test(
    'legacy enroll cannot resurrect a credential after a concurrent real mocked account join',
    () async {
      final f = _Fixture()..legacy(existing: false);
      f.pauseEnroll = true;
      final pending = f.events();
      final expected = expectLater(pending, _denied);
      try {
        await f.entered.future;
        final paired = await AccountSyncClient(dio: f.dio).joinAccount(
          baseUrl: _base,
          recoveryCode: syntheticInitial.recoveryCode,
          store: f.store,
        );
        expect(paired.id, syntheticOwner);
        final before = Map.of(f.store.values);
        f.store.clearOperations();
        f.resume.complete();
        await expected;
        expect(f.store.values, before);
        expect(f.store.writes, isEmpty);
        expect(f.store.deletes, isEmpty);
        expect(f.paths, ['/devices/enroll', '/account/session']);
      } finally {
        if (!f.resume.isCompleted) f.resume.complete();
      }
    },
  );

  test(
    'missing relay URL and stale removed bootstrap cannot initiate legacy access',
    () async {
      final f = _Fixture()..legacy();
      await expectLater(f.events(base: ''), _denied);
      expect(f.paths, isEmpty);
      f.store.values.remove(CredentialKey.relayDeviceCredential);
      f.store.values.remove(CredentialKey.relayDeviceToken);
      await expectLater(f.events(), _denied);
      expect(f.paths, isEmpty);
    },
  );

  test(
    'legacy enrollment with non-persisted credential denies further events',
    () async {
      final f = _Fixture()..legacy(existing: false);
      f.store.ignoreWrite = CredentialKey.relayDeviceCredential;
      await expectLater(f.events(), _denied);
      expect(f.store.values[CredentialKey.relayDeviceCredential], isNull);
      expect(f.paths, ['/devices/enroll']);
    },
  );
}
