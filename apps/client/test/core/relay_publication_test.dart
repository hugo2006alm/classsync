import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/relay/relay_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'old relay and malformed response cannot authorize initial create',
    () async {
      for (final status in [404, 200]) {
        final dio = Dio(BaseOptions());
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              expect(
                request.path,
                endsWith('/account/claims/recording/publication'),
              );
              expect(request.data['action'], 'reserve');
              final response = Response<Map<String, dynamic>>(
                requestOptions: request,
                statusCode: status,
                data: {'unexpected': true},
              );
              if (status == 404) {
                handler.reject(
                  DioException(requestOptions: request, response: response),
                );
              } else {
                handler.resolve(response);
              }
            },
          ),
        );
        await expectLater(
          RelayClient(dio: dio).reservePublication(
            baseUrl: 'https://relay.test',
            token: 'account:account.secret.device',
            firefliesId: 'recording',
            intent: '12345678-1234-4234-8234-123456789abc',
          ),
          throwsA(
            isA<IntegrationException>().having(
              (e) => e.code,
              'code',
              'publication_guard_unavailable',
            ),
          ),
        );
      }
    },
  );
}
