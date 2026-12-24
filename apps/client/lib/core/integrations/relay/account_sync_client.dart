import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../domain/academic/academic_snapshot.dart';
import '../../academic/academic_account_guard.dart';
import '../../security/secure_credential_store.dart';
import '../integration_exception.dart';

enum AccountRegistrationMode { open, invite, token }

class AccountRegistrationPolicy {
  const AccountRegistrationPolicy(this.mode);

  final AccountRegistrationMode mode;
  bool get needsCredential => mode != AccountRegistrationMode.open;
}

class SyncAccount {
  const SyncAccount({
    required this.id,
    required this.authSecret,
    required this.encryptionKey,
    required this.deviceId,
  });

  final String id;
  final String authSecret;
  final String encryptionKey;
  final String deviceId;

  String get recoveryCode => 'CS1.$id.$authSecret.$encryptionKey';
  String get relaySession => 'account:$id.$authSecret.$deviceId';
}

class AccountWebhookConfig {
  const AccountWebhookConfig({
    required this.webhookUrl,
    required this.signingSecret,
    this.lastReceivedAt,
    this.lastEventType,
  });
  final String webhookUrl;
  final String signingSecret;
  final DateTime? lastReceivedAt;
  final String? lastEventType;
}

class EncryptedSnapshot {
  const EncryptedSnapshot({
    required this.revision,
    this.ciphertext,
    this.nonce,
  });
  final int revision;
  final String? ciphertext;
  final String? nonce;
  bool get exists => revision > 0 && ciphertext != null && nonce != null;
}

/// A typed read carries the relay's advertised capability bound to the exact
/// HTTPS endpoint, account and observed revision. The constructor stays private
/// so a v2 publisher cannot mistake an unguarded legacy relay for the new one.
class AcademicSnapshotRead {
  const AcademicSnapshotRead._({
    required this.revision,
    required this.snapshot,
    required this.maxSchemaVersion,
    required String accountId,
    required String baseUrl,
  }) : _accountId = accountId,
       _baseUrl = baseUrl;
  final int revision, maxSchemaVersion;
  final AcademicSnapshot snapshot;
  final String _accountId, _baseUrl;
}

/// Local secure-store state captured before an asynchronous pairing request.
/// Never serialize, log or return these values to UI.
class _PairingStamp {
  _PairingStamp(this.values);
  final List<String?> values;
  String? get owner =>
      values.first?.isNotEmpty == true ? values.first : values[1];

  bool matches(_PairingStamp other) {
    for (var index = 0; index < values.length; index++) {
      if (values[index] != other.values[index]) return false;
    }
    return true;
  }
}

/// In-memory confirmation capability for a single local credential state.
/// Do not persist, log, or expose the contained pairing material.
final class LocalDisconnectApproval {
  LocalDisconnectApproval._(this._store, this._stamp);
  final SecureCredentialStore _store;
  final _PairingStamp _stamp;
}

/// No credential mutation was attempted because the shown pairing is stale.
final class LocalDisconnectChanged implements Exception {
  const LocalDisconnectChanged();
}

class AccountSyncClient {
  AccountSyncClient({Dio? dio}) : _dio = dio ?? createDio();

  final Dio _dio;
  final AesGcm _cipher = AesGcm.with256bits();

  Future<AccountRegistrationPolicy> registrationPolicy({
    required String baseUrl,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '${_base(baseUrl)}/registration',
      );
      final raw = response.data?['mode']?.toString().trim().toLowerCase();
      final mode = switch (raw) {
        'open' => AccountRegistrationMode.open,
        'invite' => AccountRegistrationMode.invite,
        'token' => AccountRegistrationMode.token,
        _ => throw const FormatException(
          'This relay returned an unsupported account registration mode.',
        ),
      };
      return AccountRegistrationPolicy(mode);
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) {
        return const AccountRegistrationPolicy(AccountRegistrationMode.token);
      }
      throw IntegrationException.fromDio('Device sync', error);
    }
  }

  Future<SyncAccount?> readAccount(SecureCredentialStore store) =>
      AcademicAccountGuard.exclusive(() async {
        final values = await Future.wait([
          store.read(CredentialKey.syncAccountId),
          store.read(CredentialKey.syncAccountAuthSecret),
          store.read(CredentialKey.syncEncryptionKey),
          store.read(CredentialKey.syncDeviceId),
        ]);
        if (values.any((value) => value == null || value.isEmpty)) return null;
        final owner = await store.read(CredentialKey.syncLocalOwnerId);
        if (owner?.isNotEmpty == true && owner != values.first) return null;
        await store.delete(CredentialKey.relayDeviceToken);
        await store.delete(CredentialKey.relayDeviceCredential);
        return SyncAccount(
          id: values[0]!,
          authSecret: values[1]!,
          encryptionKey: values[2]!,
          deviceId: values[3]!,
        );
      });

  Future<SyncAccount> createAccount({
    required String baseUrl,
    String? registrationCredential,
    String? setupToken,
    required SecureCredentialStore store,
  }) async {
    final expected = await AcademicAccountGuard.exclusive(
      () => _readPairingStamp(store),
    );
    if (expected.owner?.isNotEmpty == true) {
      throw const FormatException(
        'This local profile already belongs to an account. Rejoin that account with its recovery code.',
      );
    }
    try {
      final credential = (registrationCredential ?? setupToken)?.trim();
      final response = await _dio.post<Map<String, dynamic>>(
        '${_base(baseUrl)}/accounts',
        options: Options(
          headers: credential?.isNotEmpty == true
              ? {'authorization': 'Bearer $credential'}
              : const {},
        ),
      );
      final data = response.data ?? const {};
      final account = SyncAccount(
        id: data['accountId'] as String,
        authSecret: data['authSecret'] as String,
        encryptionKey: _randomSecret(32),
        deviceId: const Uuid().v4(),
      );
      await _saveAccount(store, account, expected: expected);
      return account;
    } on DioException catch (error) {
      throw IntegrationException.fromDio('Device sync', error);
    }
  }

  Future<SyncAccount> joinAccount({
    required String baseUrl,
    required String recoveryCode,
    required SecureCredentialStore store,
  }) async {
    final account = parseRecoveryCode(recoveryCode);
    final expected = await AcademicAccountGuard.exclusive(
      () => _readPairingStamp(store),
    );
    _requireCompatibleOwner(expected, account);
    try {
      await _dio.get<void>(
        '${_base(baseUrl)}/account/session',
        options: Options(headers: _headers(account)),
      );
      await _saveAccount(store, account, expected: expected);
      return account;
    } on DioException catch (error) {
      throw IntegrationException.fromDio('Device sync', error);
    }
  }

  SyncAccount parseRecoveryCode(String value) {
    final parts = value.trim().split('.');
    if (parts.length != 4 ||
        parts[0].toUpperCase() != 'CS1' ||
        parts.skip(1).any((part) => part.length < 20)) {
      throw const FormatException('This ClassSync account code is invalid.');
    }
    return SyncAccount(
      id: parts[1],
      authSecret: parts[2],
      encryptionKey: parts[3],
      deviceId: const Uuid().v4(),
    );
  }

  /// Bind confirmation to the pairing that Settings showed, before opening
  /// its dialog. A retry of partial cleanup is allowed only for the same
  /// retained owner while the active account marker is absent.
  Future<LocalDisconnectApproval> prepareLocalDisconnect(
    SecureCredentialStore store, {
    SyncAccount? displayedAccount,
    String? expectedUnpairedOwner,
  }) => AcademicAccountGuard.exclusive(() async {
    if ((displayedAccount == null) == (expectedUnpairedOwner == null)) {
      throw const LocalDisconnectChanged();
    }
    final stamp = await _readPairingStamp(store);
    if (displayedAccount != null) {
      if (stamp.owner != displayedAccount.id ||
          stamp.values[1] != displayedAccount.id ||
          stamp.values[2] != displayedAccount.authSecret ||
          stamp.values[3] != displayedAccount.encryptionKey ||
          stamp.values[4] != displayedAccount.deviceId) {
        throw const LocalDisconnectChanged();
      }
    } else if (expectedUnpairedOwner!.isEmpty ||
        stamp.owner != expectedUnpairedOwner ||
        stamp.values[1]?.isNotEmpty == true) {
      throw const LocalDisconnectChanged();
    }
    return LocalDisconnectApproval._(store, stamp);
  });

  Future<void> disconnect(
    SecureCredentialStore store, {
    LocalDisconnectApproval? approval,
  }) => AcademicAccountGuard.exclusive(() async {
    const failure = FormatException(
      'Pairing could not be disconnected completely. Retry from the current workspace.',
    );
    if (approval != null) {
      if (!identical(approval._store, store)) {
        throw const LocalDisconnectChanged();
      }
      final current = await _readPairingStamp(store);
      if (!approval._stamp.matches(current)) {
        throw const LocalDisconnectChanged();
      }
      // Old profiles may have a valid active ID but no durable local owner.
      // Preserve the confirmed owner before removing that fallback identity.
      // Fail closed on write/readback failure, before deleting any access.
      final activeId = current.values[1];
      if (current.values.first?.isNotEmpty != true &&
          activeId?.isNotEmpty == true) {
        await store.write(CredentialKey.syncLocalOwnerId, activeId!);
        if (await store.read(CredentialKey.syncLocalOwnerId) != activeId) {
          throw failure;
        }
      }
    }
    // Deactivate before changing any other pairing field. Rotate even for
    // an already unpaired profile, so an earlier HTTP join cannot undo it.
    await store.delete(CredentialKey.syncAccountId);
    if (await store.read(CredentialKey.syncAccountId) != null) {
      throw failure;
    }
    final generation = const Uuid().v4();
    await store.write(CredentialKey.syncPairingGeneration, generation);
    if (await store.read(CredentialKey.syncPairingGeneration) != generation) {
      throw failure;
    }
    final keys = [
      CredentialKey.syncAccountAuthSecret,
      CredentialKey.syncEncryptionKey,
      CredentialKey.syncDeviceId,
      CredentialKey.syncConfigRevision,
      CredentialKey.syncJobsRevision,
      // Explicit local disconnection also cleans obsolete v2 relay access,
      // even if native storage previously acknowledged but ignored deletion.
      if (approval != null) ...[
        CredentialKey.relayDeviceToken,
        CredentialKey.relayDeviceCredential,
      ],
    ];
    for (final key in keys) {
      await store.delete(key);
    }
    // Native secure storage may acknowledge an operation that did not
    // persist. Never report a complete disconnect with pairing material
    // left behind; the active ID remains absent and retry is safe.
    for (final key in keys) {
      if (await store.read(key) != null) throw failure;
    }
  });

  Future<AccountWebhookConfig> webhookConfig({
    required String baseUrl,
    required SyncAccount account,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '${_base(baseUrl)}/account/webhook-config',
        options: Options(headers: _headers(account)),
      );
      return AccountWebhookConfig(
        webhookUrl: response.data?['webhookUrl'] as String,
        signingSecret: response.data?['signingSecret'] as String,
        lastReceivedAt: DateTime.tryParse(
          response.data?['lastReceivedAt'] as String? ?? '',
        )?.toUtc(),
        lastEventType: response.data?['lastEventType'] as String?,
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('Device sync', error);
    }
  }

  Future<EncryptedSnapshot> readSnapshot({
    required String baseUrl,
    required SyncAccount account,
    required String scope,
  }) async {
    if (scope == AcademicSnapshot.scope) {
      throw ArgumentError('Use the typed academic snapshot reader.');
    }
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '${_base(baseUrl)}/account/sync/${Uri.encodeComponent(scope)}',
        options: Options(headers: _headers(account)),
      );
      final data = response.data ?? const {};
      return EncryptedSnapshot(
        revision: (data['revision'] as num? ?? 0).toInt(),
        ciphertext: data['ciphertext'] as String?,
        nonce: data['nonce'] as String?,
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('Device sync', error);
    }
  }

  Future<int> writeSnapshot({
    required String baseUrl,
    required SyncAccount account,
    required String scope,
    required int baseRevision,
    required Map<String, dynamic> payload,
  }) async {
    if (scope == AcademicSnapshot.scope) {
      throw ArgumentError('Use the typed academic snapshot writer.');
    }
    final encrypted = await encrypt(account, payload);
    try {
      final response = await _dio.put<Map<String, dynamic>>(
        '${_base(baseUrl)}/account/sync/${Uri.encodeComponent(scope)}',
        data: {
          'baseRevision': baseRevision,
          'ciphertext': encrypted.ciphertext,
          'nonce': encrypted.nonce,
          'schemaVersion': (payload['schemaVersion'] as num?)?.toInt() ?? 1,
        },
        options: Options(headers: _headers(account)),
      );
      return (response.data?['revision'] as num).toInt();
    } on DioException catch (error) {
      throw IntegrationException.fromDio('Device sync', error);
    }
  }

  /// Typed, opt-in transport for the isolated academic protocol. Nothing in
  /// the current synchronization service calls this until the persistent
  /// owner/mutation/merge adapter is ready. Never fall back to jobs/config.
  Future<AcademicSnapshotRead> readAcademicSnapshot({
    required String baseUrl,
    required SyncAccount account,
  }) async {
    final safeBaseUrl = academicRelayBaseUrl(baseUrl);
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$safeBaseUrl/account/sync/${AcademicSnapshot.scope}',
        options: Options(headers: _headers(account), followRedirects: false),
      );
      final data = response.data;
      final revision = data?['revision'];
      final advertised = response.headers['x-classsync-academic-max-schema'];
      final maxSchemaVersion = advertised == null
          ? AcademicSnapshot.schemaVersion
          : advertised.length == 1
          ? int.tryParse(advertised.single) ?? 0
          : 0;
      if (revision is! int || revision < 0 || revision > 9007199254740991) {
        throw const FormatException();
      }
      if (revision == 0) {
        // Only the explicit absent-snapshot response is an empty remote state.
        if (data!.length != 1) throw const FormatException();
        return AcademicSnapshotRead._(
          revision: 0,
          snapshot: AcademicSnapshot.empty(account.id),
          maxSchemaVersion: maxSchemaVersion,
          accountId: account.id,
          baseUrl: safeBaseUrl,
        );
      }
      if (!AcademicSnapshot.supportsSchema(data?['schema_version']) ||
          data?['ciphertext'] is! String ||
          data?['nonce'] is! String) {
        throw const FormatException();
      }
      return AcademicSnapshotRead._(
        revision: revision,
        maxSchemaVersion: maxSchemaVersion,
        accountId: account.id,
        baseUrl: safeBaseUrl,
        snapshot: await decryptAcademicSnapshot(
          account,
          EncryptedSnapshot(
            revision: revision,
            ciphertext: data!['ciphertext'] as String,
            nonce: data['nonce'] as String,
          ),
          schemaVersion: data['schema_version'] as int,
        ),
      );
    } on DioException catch (error) {
      throw _academicTransportError(error);
    } on FormatException {
      throw _invalidAcademicSnapshot();
    }
  }

  Future<int> writeAcademicSnapshot({
    required String baseUrl,
    required SyncAccount account,
    required int baseRevision,
    required AcademicSnapshot snapshot,
    AcademicSnapshotRead? observed,
  }) async {
    final safeBaseUrl = academicRelayBaseUrl(baseUrl);
    if (snapshot.wireSchemaVersion > AcademicSnapshot.schemaVersion &&
        (observed == null ||
            observed.revision != baseRevision ||
            observed._accountId != account.id ||
            observed._baseUrl != safeBaseUrl ||
            observed.maxSchemaVersion < snapshot.wireSchemaVersion)) {
      throw const IntegrationException(
        integration: 'Academic device sync',
        code: 'academic_schema_unavailable',
        userMessage:
            'Update the academic relay before synchronizing account choices. Local changes were kept.',
        retryable: false,
      );
    }
    if (observed != null &&
        observed.snapshot.wireSchemaVersion > snapshot.wireSchemaVersion) {
      throw const IntegrationException(
        integration: 'Academic device sync',
        code: 'academic_schema_downgrade',
        userMessage:
            'A newer academic workspace must not be overwritten. Local changes were kept.',
        retryable: false,
      );
    }
    if (baseRevision < 0 || baseRevision >= 9007199254740991) {
      throw _invalidAcademicSnapshot();
    }
    final encrypted = await encryptAcademicSnapshot(
      account,
      snapshot,
      revision: baseRevision + 1,
    );
    try {
      final response = await _dio.put<Map<String, dynamic>>(
        '$safeBaseUrl/account/sync/${AcademicSnapshot.scope}',
        data: {
          'baseRevision': baseRevision,
          'ciphertext': encrypted.ciphertext,
          'nonce': encrypted.nonce,
          'schemaVersion': snapshot.wireSchemaVersion,
        },
        options: Options(headers: _headers(account), followRedirects: false),
      );
      final revision = response.data?['revision'];
      if (revision is! int || revision != baseRevision + 1) {
        throw _invalidAcademicSnapshot();
      }
      return revision;
    } on DioException catch (error) {
      throw _academicTransportError(error);
    }
  }

  /// Keep the new bearer-authenticated protocol on its configured HTTPS
  /// endpoint. In addition to this URL check, requests forbid redirects.
  static String academicRelayBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException(
        'Academic device sync requires a valid HTTPS relay.',
      );
    }
    return uri.toString().replaceFirst(RegExp(r'/+$'), '');
  }

  /// Bind opaque ciphertext to this account and wire protocol. Legacy config
  /// and jobs encryption remain byte-compatible and deliberately use their
  /// existing format. No academic ciphertext is readable as a legacy snapshot.
  Future<({String ciphertext, String nonce})> encryptAcademicSnapshot(
    SyncAccount account,
    AcademicSnapshot snapshot, {
    required int revision,
  }) async {
    if (snapshot.accountId != account.id ||
        revision < 1 ||
        revision > 9007199254740991) {
      throw _invalidAcademicSnapshot();
    }
    final box = await _cipher.encrypt(
      utf8.encode(snapshot.encode()),
      secretKey: SecretKey(_decodeKey(account.encryptionKey)),
      aad: _academicAad(account, revision, snapshot.wireSchemaVersion),
    );
    return (
      ciphertext: base64UrlEncode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64UrlEncode(box.nonce),
    );
  }

  Future<AcademicSnapshot> decryptAcademicSnapshot(
    SyncAccount account,
    EncryptedSnapshot snapshot, {
    int schemaVersion = AcademicSnapshot.schemaVersion,
  }) async {
    try {
      if (!AcademicSnapshot.supportsSchema(schemaVersion)) {
        throw const FormatException();
      }
      if (snapshot.revision == 0 &&
          snapshot.ciphertext == null &&
          snapshot.nonce == null) {
        if (schemaVersion != AcademicSnapshot.schemaVersion) {
          throw const FormatException();
        }
        return AcademicSnapshot.empty(account.id);
      }
      final ciphertext = snapshot.ciphertext;
      final encodedNonce = snapshot.nonce;
      if (snapshot.revision < 1 ||
          snapshot.revision > 9007199254740991 ||
          ciphertext == null ||
          ciphertext.length > 700 * 1024 ||
          encodedNonce == null ||
          encodedNonce.length > 64) {
        throw const FormatException();
      }
      final combined = base64Url.decode(base64Url.normalize(ciphertext));
      final nonce = base64Url.decode(base64Url.normalize(encodedNonce));
      if (combined.length < 17 ||
          combined.length > AcademicSnapshot.maxPlaintextBytes + 16 ||
          nonce.length != 12) {
        throw const FormatException();
      }
      final clear = await _cipher.decrypt(
        SecretBox(
          combined.sublist(0, combined.length - 16),
          nonce: nonce,
          mac: Mac(combined.sublist(combined.length - 16)),
        ),
        secretKey: SecretKey(_decodeKey(account.encryptionKey)),
        aad: _academicAad(account, snapshot.revision, schemaVersion),
      );
      final decoded = AcademicSnapshot.decode(
        utf8.decode(clear),
        expectedAccountId: account.id,
      );
      if (decoded.wireSchemaVersion != schemaVersion) {
        throw const FormatException();
      }
      return decoded;
    } catch (_) {
      throw _invalidAcademicSnapshot();
    }
  }

  // Binding the intended revision also prevents relabeling old ciphertext as
  // a new successful commit. Persistent rollback detection across sessions is
  // a separate obligation of the owner/mutation adapter.
  List<int> _academicAad(
    SyncAccount account,
    int revision,
    int schemaVersion,
  ) => utf8.encode(
    jsonEncode([
      'ClassSync',
      AcademicSnapshot.scope,
      schemaVersion,
      account.id,
      revision,
    ]),
  );

  IntegrationException _academicTransportError(DioException error) {
    final response = error.response;
    final data = response?.data;
    if (response?.statusCode == 412 &&
        data is Map &&
        data['error'] == 'academic_schema_downgrade') {
      return const IntegrationException(
        integration: 'Academic device sync',
        code: 'academic_schema_downgrade',
        userMessage:
            'This academic workspace uses a newer version. Update before synchronizing. Local changes were kept.',
        retryable: false,
        statusCode: 412,
      );
    }
    if (response?.statusCode == 404 ||
        (response?.statusCode == 400 &&
            data is Map &&
            data['error'] == 'invalid_scope')) {
      return IntegrationException(
        integration: 'Academic device sync',
        code: 'academic_scope_unavailable',
        userMessage:
            'The relay does not yet support academic device sync. Keep local changes and update the relay before retrying.',
        retryable: false,
        statusCode: response?.statusCode,
      );
    }
    return IntegrationException.fromDio('Academic device sync', error);
  }

  IntegrationException _invalidAcademicSnapshot() => const IntegrationException(
    integration: 'Academic device sync',
    code: 'invalid_academic_snapshot',
    userMessage:
        'The saved academic data is invalid, unsupported, or belongs to a different account. Local data was kept.',
    retryable: false,
  );

  Future<Map<String, dynamic>> decrypt(
    SyncAccount account,
    EncryptedSnapshot snapshot,
  ) async {
    if (!snapshot.exists) return const {};
    try {
      final combined = base64Url.decode(
        base64Url.normalize(snapshot.ciphertext!),
      );
      if (combined.length < 17) throw const FormatException();
      final box = SecretBox(
        combined.sublist(0, combined.length - 16),
        nonce: base64Url.decode(base64Url.normalize(snapshot.nonce!)),
        mac: Mac(combined.sublist(combined.length - 16)),
      );
      final clear = await _cipher.decrypt(
        box,
        secretKey: SecretKey(_decodeKey(account.encryptionKey)),
      );
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } catch (_) {
      throw const IntegrationException(
        integration: 'Device sync',
        code: 'decrypt_failed',
        userMessage: 'The account code cannot decrypt this synced data.',
        retryable: false,
      );
    }
  }

  Future<({String ciphertext, String nonce})> encrypt(
    SyncAccount account,
    Map<String, dynamic> payload,
  ) async {
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(payload)),
      secretKey: SecretKey(_decodeKey(account.encryptionKey)),
    );
    return (
      ciphertext: base64UrlEncode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64UrlEncode(box.nonce),
    );
  }

  Future<_PairingStamp> _readPairingStamp(SecureCredentialStore store) async =>
      _PairingStamp(
        await Future.wait(
          const [
            CredentialKey.syncLocalOwnerId,
            CredentialKey.syncAccountId,
            CredentialKey.syncAccountAuthSecret,
            CredentialKey.syncEncryptionKey,
            CredentialKey.syncDeviceId,
            CredentialKey.syncPairingGeneration,
          ].map(store.read),
        ),
      );

  static void _requireCompatibleOwner(
    _PairingStamp stamp,
    SyncAccount account,
  ) {
    final owner = stamp.owner;
    if (owner != null && owner.isNotEmpty && owner != account.id) {
      throw const FormatException(
        'This local ClassSync profile belongs to another person. Use a different OS user or clear the local app profile first.',
      );
    }
  }

  Future<void> _saveAccount(
    SecureCredentialStore store,
    SyncAccount account, {
    required _PairingStamp expected,
  }) => AcademicAccountGuard.exclusive(() async {
    // Only credential persistence is inside the guard; the authenticated
    // HTTP request already completed outside it. Reject stale responses,
    // including an earlier join superseded by a no-op disconnect.
    final current = await _readPairingStamp(store);
    if (!current.matches(expected)) {
      throw const FormatException(
        'The local pairing changed. Retry from the current workspace.',
      );
    }
    _requireCompatibleOwner(current, account);

    // Keep an incomplete transition unpaired even if native secure storage
    // fails between sequential writes. Publish the active account ID last.
    await store.delete(CredentialKey.syncAccountId);
    if (await store.read(CredentialKey.syncAccountId) != null) {
      // Do not rotate any field while the old active marker is still present.
      throw const FormatException(
        'Pairing could not be saved completely. Join the same account again.',
      );
    }
    final values = {
      CredentialKey.syncPairingGeneration: const Uuid().v4(),
      CredentialKey.syncLocalOwnerId: account.id,
      CredentialKey.syncAccountAuthSecret: account.authSecret,
      CredentialKey.syncEncryptionKey: account.encryptionKey,
      CredentialKey.syncDeviceId: account.deviceId,
      CredentialKey.syncConfigRevision: '0',
      CredentialKey.syncJobsRevision: '0',
    };
    await store.writeAll(values);
    await store.delete(CredentialKey.relayDeviceToken);
    await store.delete(CredentialKey.relayDeviceCredential);
    for (final entry in values.entries) {
      if (await store.read(entry.key) != entry.value) {
        throw const FormatException(
          'Pairing could not be saved completely. Join the same account again.',
        );
      }
    }
    await store.write(CredentialKey.syncAccountId, account.id);
    if (await store.read(CredentialKey.syncAccountId) != account.id) {
      throw const FormatException(
        'Pairing could not be saved completely. Join the same account again.',
      );
    }
  });

  Map<String, String> _headers(SyncAccount account) => {
    'authorization': 'Bearer ${account.authSecret}',
    'x-classsync-account-id': account.id,
    'x-classsync-device-id': account.deviceId,
  };

  List<int> _decodeKey(String value) =>
      base64Url.decode(base64Url.normalize(value));

  String _randomSecret(int bytes) {
    final random = Random.secure();
    return base64UrlEncode(
      List<int>.generate(bytes, (_) => random.nextInt(256)),
    );
  }

  String _base(String value) => value.trim().replaceFirst(RegExp(r'/+$'), '');
}
