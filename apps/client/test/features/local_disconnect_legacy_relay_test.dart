import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/relay/relay_client.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/local_disconnect_fixture.dart';

void main() {
  testWidgets(
    'obsolete legacy relay credential failure is not success and cannot reach events; explicit retry removes residue',
    (t) async {
      final f = LocalDisconnectFixture();
      await f.initialize();
      try {
        await f.pump(t);
        const oldToken = 'synthetic-bootstrap-0000000000000000';
        const oldCredential =
            'legacy-device-000.synthetic-legacy-secret-0000000000';
        f.store.values.addAll({
          CredentialKey.relayDeviceToken: oldToken,
          CredentialKey.relayDeviceCredential: oldCredential,
        });
        f.store.ignoreDelete = CredentialKey.relayDeviceCredential;
        await f.tap(t, 'Disconnect this device');
        await f.tap(t, 'Disconnect');
        expect(f.store.values[CredentialKey.syncAccountId], isNull);
        expect(f.store.values[CredentialKey.relayDeviceToken], isNull);
        expect(
          f.store.values[CredentialKey.relayDeviceCredential],
          oldCredential,
        );
        expect(await f.container.read(syncAccountProvider.future), isNull);
        expect(find.text('Retry local disconnect'), findsOneWidget);
        expect(
          find.textContaining('cloud account and other devices are unchanged'),
          findsNothing,
        );
        final paths = <String>[];
        final relay = RelayClient(
          dio: Dio()
            ..interceptors.add(
              InterceptorsWrapper(
                onRequest: (options, handler) {
                  paths.add(Uri.parse(options.path).path);
                  handler.resolve(
                    Response<Map<String, dynamic>>(
                      requestOptions: options,
                      statusCode: 200,
                      data: {'events': <Object>[]},
                    ),
                  );
                },
              ),
            ),
        );
        Future<List<RelayEvent>> attemptEvents() async => relay.pendingEvents(
          baseUrl: 'https://relay.test',
          token: await relay.ensureDeviceSession(
            baseUrl: 'https://relay.test',
            bootstrapToken: oldToken,
            credentials: f.store,
          ),
        );
        await expectLater(
          attemptEvents(),
          throwsA(
            isA<IntegrationException>().having(
              (error) => error.code,
              'code',
              'account_not_connected',
            ),
          ),
        );
        expect(paths, isEmpty);
        f.store.ignoreDelete = null;
        await f.tap(t, 'Retry local disconnect');
        await f.tap(t, 'Disconnect');
        expect(f.store.values[CredentialKey.relayDeviceCredential], isNull);
        expect(f.store.values[CredentialKey.syncLocalOwnerId], syntheticOwner);
        expect(find.text('Retry local disconnect'), findsNothing);
        expect(
          find.textContaining('cloud account and other devices are unchanged'),
          findsOneWidget,
        );
        await f.preserved();
        expect(t.takeException(), isNull);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
