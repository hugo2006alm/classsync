import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../academic/academic_account_guard.dart';
import '../../security/secure_credential_store.dart';
import '../integration_exception.dart';

class RelayEvent {
  const RelayEvent({
    required this.id,
    required this.firefliesTranscriptId,
    required this.eventType,
    required this.receivedAt,
  });

  final String id;
  final String firefliesTranscriptId;
  final String eventType;
  final DateTime receivedAt;
}

class RelayClient {
  RelayClient({Dio? dio}) : _dio = dio ?? createDio();

  final Dio _dio;

  Future<void> testConnection(String baseUrl, {required String token}) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '${_base(baseUrl)}/session',
        options: Options(headers: {'authorization': 'Bearer $token'}),
      );
      if (response.data?['protocolVersion'] != 2) {
        throw const IntegrationException(
          integration: 'ClassSync Relay',
          code: 'protocol_mismatch',
          userMessage: 'This relay does not support the required protocol.',
          retryable: false,
        );
      }
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  Future<String> ensureDeviceSession({
    required String baseUrl,
    required String bootstrapToken,
    required SecureCredentialStore credentials,
  }) async {
    if (baseUrl.trim().isEmpty) throw _relayAccessUnavailable;
    final admission = await AcademicAccountGuard.exclusive(
      () => _readRelayAdmission(credentials),
    );
    final session = admission.session;
    if (session != null) return session;
    // The caller read this token before entering the shared guard. Do not
    // use a stale bootstrap credential removed or replaced in the meantime.
    if (bootstrapToken.isEmpty || admission.bootstrap != bootstrapToken) {
      throw _relayAccessUnavailable;
    }
    const uuid = Uuid();
    final deviceId = uuid.v4();
    final random = Random.secure();
    final secret = base64UrlEncode(
      List<int>.generate(48, (_) => random.nextInt(256)),
    );
    try {
      await _dio.post<void>(
        '${_base(baseUrl)}/devices/enroll',
        data: {'deviceId': deviceId, 'credential': secret},
        options: Options(headers: {'authorization': 'Bearer $bootstrapToken'}),
      );
      final enrolled = '$deviceId.$secret';
      // Do not retain the pairing guard over HTTP. A late response from a
      // legacy enrollment must never restore access after a modern pairing
      // commit, local disconnect, or replacement of its bootstrap.
      return await AcademicAccountGuard.exclusive(() async {
        if (await _readRelayAdmission(credentials) != admission) {
          throw _relayAccessUnavailable;
        }
        await credentials.write(CredentialKey.relayDeviceCredential, enrolled);
        if (await credentials.read(CredentialKey.relayDeviceCredential) !=
            enrolled) {
          throw _relayAccessUnavailable;
        }
        return enrolled;
      });
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  static const _relayAccessUnavailable = IntegrationException(
    integration: 'ClassSync Relay',
    code: 'account_not_connected',
    userMessage: 'Reconnect this device to your ClassSync account.',
    retryable: false,
  );

  /// Called only under the same-isolate pairing guard. Only genuinely
  /// never-paired profiles may use the old v2 device credentials. A generation
  /// by itself records a previous pairing transition (possibly interrupted).
  /// Pre-generation, ownerless v3 profiles still work if entirely paired.
  Future<({String? session, String? bootstrap})> _readRelayAdmission(
    SecureCredentialStore credentials,
  ) async {
    final values = await Future.wait(
      const [
        CredentialKey.syncLocalOwnerId,
        CredentialKey.syncAccountId,
        CredentialKey.syncAccountAuthSecret,
        CredentialKey.syncEncryptionKey,
        CredentialKey.syncDeviceId,
        CredentialKey.syncPairingGeneration,
      ].map(credentials.read),
    );
    final owner = values[0];
    final id = values[1];
    final auth = values[2];
    final encryption = values[3];
    final device = values[4];
    bool present(String? value) => value?.isNotEmpty == true;
    if (present(id) &&
        present(auth) &&
        present(encryption) &&
        present(device) &&
        (!present(owner) || owner == id)) {
      return (session: 'account:$id.$auth.$device', bootstrap: null);
    }
    // Never downgrade a modern, retained-owner or interrupted pairing to v2.
    if (values.any(present)) throw _relayAccessUnavailable;

    final existing = await credentials.read(
      CredentialKey.relayDeviceCredential,
    );
    if (present(existing)) return (session: existing, bootstrap: null);
    return (
      session: null,
      bootstrap: await credentials.read(CredentialKey.relayDeviceToken),
    );
  }

  Future<List<RelayEvent>> pendingEvents({
    required String baseUrl,
    required String token,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '${_base(baseUrl)}${_path(token, '/events', '/account/events')}',
        options: Options(headers: _sessionHeaders(token)),
      );
      return (response.data?['events'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(
            (event) => RelayEvent(
              id: event['id'] as String,
              firefliesTranscriptId: event['fireflies_transcript_id'] as String,
              eventType: event['event_type'] as String,
              receivedAt: DateTime.parse(
                event['received_at'] as String,
              ).toUtc(),
            ),
          )
          .toList();
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  Future<void> acknowledge({
    required String baseUrl,
    required String token,
    required String eventId,
  }) async {
    try {
      await _dio.post<void>(
        '${_base(baseUrl)}${_path(token, '/events', '/account/events')}/${Uri.encodeComponent(eventId)}/ack',
        options: Options(headers: _sessionHeaders(token)),
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  Future<void> registerPushToken({
    required String baseUrl,
    required String deviceToken,
    required String pushToken,
  }) async {
    try {
      await _dio.post<void>(
        '${_base(baseUrl)}${_path(deviceToken, '/devices/register', '/account/devices/register')}',
        data: {'pushToken': pushToken, 'platform': 'android'},
        options: Options(headers: _sessionHeaders(deviceToken)),
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  Future<void> unregisterPushToken({
    required String baseUrl,
    required String deviceToken,
    required String pushToken,
  }) async {
    try {
      await _dio.delete<void>(
        '${_base(baseUrl)}${_path(deviceToken, '/devices/register', '/account/devices/register')}',
        data: {'pushToken': pushToken, 'platform': 'android'},
        options: Options(headers: _sessionHeaders(deviceToken)),
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  Future<RelayClaim> claim({
    required String baseUrl,
    required String token,
    required String firefliesId,
    String? reprocessPageId,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '${_base(baseUrl)}${_path(token, '/claims', '/account/claims')}/${Uri.encodeComponent(firefliesId)}',
        options: Options(
          headers: {
            ..._sessionHeaders(token),
            'x-classsync-reprocess-page-id': ?reprocessPageId,
            'x-classsync-publication-guard': '1',
          },
        ),
      );
      return RelayClaim(
        acquired: response.data?['acquired'] == true,
        completed: response.data?['completed'] == true,
        notionPageId: response.data?['notionPageId'] as String?,
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  /// The relay remembers an initial Notion create authorization across lease
  /// takeover. A lost response must never grant a second POST.
  Future<bool> reservePublication({
    required String baseUrl,
    required String token,
    required String firefliesId,
    required String intent,
  }) async {
    final result = await _publicationIntent(
      baseUrl,
      token,
      firefliesId,
      intent,
      'reserve',
    );
    final allowed = result['createAllowed'];
    if (allowed is! bool) throw _publicationProtocolMismatch;
    return allowed;
  }

  /// Only invoke after an explicit server response proving Notion rejected
  /// the create. Uncertain transport/5xx outcomes remain reserved.
  Future<void> releasePublication({
    required String baseUrl,
    required String token,
    required String firefliesId,
    required String intent,
  }) async {
    final result = await _publicationIntent(
      baseUrl,
      token,
      firefliesId,
      intent,
      'release',
    );
    if (result['released'] != true) throw _publicationProtocolMismatch;
  }

  Future<Map<String, dynamic>> _publicationIntent(
    String baseUrl,
    String token,
    String firefliesId,
    String intent,
    String action,
  ) async {
    try {
      final result = await _dio.post<Map<String, dynamic>>(
        '${_base(baseUrl)}${_path(token, '/claims', '/account/claims')}/${Uri.encodeComponent(firefliesId)}/publication',
        data: {'action': action, 'intent': intent},
        options: Options(headers: _sessionHeaders(token)),
      );
      return result.data ?? const {};
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) throw _publicationProtocolMismatch;
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  static const _publicationProtocolMismatch = IntegrationException(
    integration: 'ClassSync Relay',
    code: 'publication_guard_unavailable',
    userMessage:
        'The relay does not support safe summary publication yet. Update the relay and retry; no new page was created.',
    retryable: false,
  );

  Future<void> completeClaim({
    required String baseUrl,
    required String token,
    required String firefliesId,
    required String notionPageId,
  }) async {
    try {
      await _dio.post<void>(
        '${_base(baseUrl)}${_path(token, '/claims', '/account/claims')}/${Uri.encodeComponent(firefliesId)}/complete',
        data: {'notionPageId': notionPageId},
        options: Options(
          headers: {
            ..._sessionHeaders(token),
            'x-classsync-publication-guard': '1',
          },
        ),
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  Future<void> revokeDevice({
    required String baseUrl,
    required String token,
  }) async {
    try {
      await _dio.delete<void>(
        '${_base(baseUrl)}/session',
        options: Options(headers: _deviceHeaders(token)),
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ClassSync Relay', error);
    }
  }

  String _base(String value) => value.trim().replaceFirst(RegExp(r'/+$'), '');

  String _path(String session, String legacy, String account) =>
      session.startsWith('account:') ? account : legacy;

  Map<String, String> _sessionHeaders(String session) =>
      session.startsWith('account:')
      ? _accountHeaders(session)
      : _deviceHeaders(session);

  Map<String, String> _accountHeaders(String session) {
    final parts = session.substring('account:'.length).split('.');
    if (parts.length != 3 || parts.any((part) => part.isEmpty)) {
      throw const IntegrationException(
        integration: 'ClassSync Relay',
        code: 'account_not_connected',
        userMessage: 'Reconnect this device to your ClassSync account.',
        retryable: false,
      );
    }
    return {
      'authorization': 'Bearer ${parts[1]}',
      'x-classsync-account-id': parts[0],
      'x-classsync-device-id': parts[2],
    };
  }

  Map<String, String> _deviceHeaders(String session) {
    final separator = session.indexOf('.');
    if (separator < 1 || separator == session.length - 1) {
      throw const IntegrationException(
        integration: 'ClassSync Relay',
        code: 'device_not_enrolled',
        userMessage: 'This device must be enrolled with the relay again.',
        retryable: false,
      );
    }
    return {
      'authorization': 'Bearer ${session.substring(separator + 1)}',
      'x-classsync-device-id': session.substring(0, separator),
    };
  }
}

class RelayClaim {
  const RelayClaim({
    required this.acquired,
    required this.completed,
    this.notionPageId,
  });
  final bool acquired;
  final bool completed;
  final String? notionPageId;
}
