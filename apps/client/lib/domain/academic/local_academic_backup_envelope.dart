import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'local_academic_backup_payload.dart';

/// Sealed portable bytes and their separate, explicitly retained recovery key.
/// The key is never part of [bytes] or an object's diagnostic representation.
final class SealedLocalAcademicBackup {
  SealedLocalAcademicBackup._(this._bytes, this.recoveryKeyCode);

  final Uint8List _bytes;
  final String recoveryKeyCode;

  /// A fresh copy; a save retry can reuse these exact sealed bytes.
  Uint8List get bytes => Uint8List.fromList(_bytes);
}

/// Independent local-file format. No account identity, pairing, DB, filesystem
/// or platform operation is involved. Knowing the key authenticates file bytes,
/// not an owner, academic source, provenance or freshness.
abstract final class LocalAcademicBackupEnvelope {
  static final _cipher = AesGcm.with256bits();

  static const recoveryCodePrefix = 'CSLB1.';
  static const _keyLength = 32;
  static const _nonceLength = 12;
  static const _tagLength = 16;

  // CSLOCALB + binary version 1. This exact header is authenticated as AAD.
  static const _header = <int>[
    0x43,
    0x53,
    0x4c,
    0x4f,
    0x43,
    0x41,
    0x4c,
    0x42,
    0x01,
  ];
  static const _overhead = 9 + _nonceLength + _tagLength;
  static const maxEnvelopeBytes =
      _overhead + LocalAcademicBackupPayload.maxCanonicalBytes;

  static final _keyAlphabet = RegExp(r'^[A-Za-z0-9_-]{43}$');

  /// Fresh independent random key and nonce per new backup. No user password
  /// interpretation or reuse of the relay account recovery/key format.
  static Future<SealedLocalAcademicBackup> seal(
    LocalAcademicBackupPayload payload,
  ) async {
    SecretKey? key;
    Uint8List? clear;
    try {
      clear = Uint8List.fromList(utf8.encode(jsonEncode(payload.toJson())));
      if (clear.isEmpty ||
          clear.length > LocalAcademicBackupPayload.maxCanonicalBytes) {
        throw _invalid();
      }
      key = await _cipher.newSecretKey();
      final keyBytes = await key.extractBytes();
      if (keyBytes.length != _keyLength) throw _invalid();
      final code = '$recoveryCodePrefix${_encodeKey(keyBytes)}';
      final box = await _cipher.encrypt(clear, secretKey: key, aad: _header);
      if (box.nonce.length != _nonceLength ||
          box.mac.bytes.length != _tagLength ||
          box.cipherText.length != clear.length) {
        throw _invalid();
      }
      final bytes = Uint8List(
        _header.length + clear.length + _nonceLength + _tagLength,
      );
      bytes.setAll(0, _header);
      bytes.setAll(_header.length, box.concatenation());
      return SealedLocalAcademicBackup._(bytes, code);
    } catch (_) {
      // Do not surface library/parser errors carrying plaintext or key data.
      throw StateError('Unable to create local academic backup.');
    } finally {
      key?.destroy();
      if (clear != null) clear.fillRange(0, clear.length, 0);
    }
  }

  /// Decrypt only after strict bounds and format checks. Decode and validate the
  /// canonical portable payload only after authentication succeeds.
  static Future<LocalAcademicBackupPayload> open(
    Uint8List bytes, {
    required String recoveryKeyCode,
  }) async {
    SecretKey? key;
    Uint8List? decodedKey;
    List<int>? clear;
    try {
      if (bytes.length <= _overhead || bytes.length > maxEnvelopeBytes) {
        throw _invalid();
      }
      for (var index = 0; index < _header.length; index++) {
        if (bytes[index] != _header[index]) throw _invalid();
      }
      if (recoveryKeyCode.length != recoveryCodePrefix.length + 43 ||
          !recoveryKeyCode.startsWith(recoveryCodePrefix)) {
        throw _invalid();
      }
      final encodedKey = recoveryKeyCode.substring(recoveryCodePrefix.length);
      if (!_keyAlphabet.hasMatch(encodedKey)) throw _invalid();
      decodedKey = base64Url.decode('$encodedKey=');
      if (decodedKey.length != _keyLength ||
          _encodeKey(decodedKey) != encodedKey) {
        throw _invalid();
      }

      // Snapshot the bounded caller bytes before any await. The pinned library
      // splits the fixed nonce/ciphertext/tag and copies their bytes.
      final box = SecretBox.fromConcatenation(
        Uint8List.sublistView(bytes, _header.length),
        nonceLength: _nonceLength,
        macLength: _tagLength,
      );
      key = await _cipher.newSecretKeyFromBytes(decodedKey);
      clear = await _cipher.decrypt(box, secretKey: key, aad: _header);
      if (clear.isEmpty ||
          clear.length > LocalAcademicBackupPayload.maxCanonicalBytes ||
          clear.length != box.cipherText.length) {
        throw _invalid();
      }
      _requireShallowPayload(clear);
      final canonicalText = utf8.decode(clear);
      final payload = LocalAcademicBackupPayload.fromJson(
        jsonDecode(canonicalText),
      );
      // Compare the actual authenticated UTF-8 bytes, not just decoded
      // strings: the UTF-8 decoder consumes a leading BOM. Canonical encoding
      // also rejects collapsed duplicate keys and alternate representations.
      final canonicalBytes = utf8.encode(jsonEncode(payload.toJson()));
      try {
        if (canonicalBytes.length != clear.length) throw _invalid();
        for (var index = 0; index < clear.length; index++) {
          if (canonicalBytes[index] != clear[index]) throw _invalid();
        }
      } finally {
        canonicalBytes.fillRange(0, canonicalBytes.length, 0);
      }
      return payload;
    } catch (_) {
      throw _invalid();
    } finally {
      key?.destroy();
      if (decodedKey != null) decodedKey.fillRange(0, decodedKey.length, 0);
      if (clear != null) clear.fillRange(0, clear.length, 0);
    }
  }

  static String _encodeKey(List<int> key) =>
      base64UrlEncode(key).replaceFirst(RegExp(r'=$'), '');

  // This is only a bounded structural preflight, not a JSON parser. Schema 1
  // has a root object, three arrays and at most maxRecords flat record
  // objects. Count containers outside quoted strings before jsonDecode;
  // the standard strict UTF-8/JSON decoder and typed schema remain authoritative.
  static void _requireShallowPayload(List<int> bytes) {
    var depth = 0;
    var containers = 0;
    var inString = false;
    var escaped = false;
    for (final byte in bytes) {
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (byte == 0x5c) {
          escaped = true;
        } else if (byte == 0x22) {
          inString = false;
        }
      } else if (byte == 0x22) {
        inString = true;
      } else if (byte == 0x7b || byte == 0x5b) {
        depth++;
        containers++;
        if (depth > 3 ||
            containers > 4 + LocalAcademicBackupPayload.maxRecords) {
          throw _invalid();
        }
      } else if (byte == 0x7d || byte == 0x5d) {
        if (--depth < 0) throw _invalid();
      }
    }
    if (depth != 0 || inString) throw _invalid();
  }

  static FormatException _invalid() =>
      const FormatException('Invalid local academic backup or recovery key.');
}
