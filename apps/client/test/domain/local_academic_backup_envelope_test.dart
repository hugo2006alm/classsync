import 'dart:convert';
import 'dart:typed_data';

import 'package:classsync/domain/academic/local_academic_backup_envelope.dart';
import 'package:classsync/domain/academic/local_academic_backup_payload.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

final _header = <int>[...ascii.encode('CSLOCALB'), 1];
const _prefix = 'CSLB1.';
const _overhead = 9 + 12 + 16;

Map<String, Object?> _evaluation() => {
  'id': 'manual-synthetic-eval',
  'subjectName': 'Unidade sintética',
  'subjectIdHint': 'hint-only',
  'title': 'Avaliação "TP" {[]} \\',
  'type': 'Evaluation',
  'startUtc': DateTime.utc(2027, 1, 3, 10, 30, 0, 0, 7).toIso8601String(),
  'endUtc': null,
  'location': 'São João',
  'reminderMinutes': 0,
};

Map<String, Object?> _grade() => {
  'id': 'manual-synthetic-grade',
  'subjectName': 'Unidade sintética',
  'subjectIdHint': null,
  'name': 'Teste 1',
  'assessmentLabel': 'M1',
  'academicYear': '2026/27',
  'value': -0.0,
  'weight': 0.125,
  'minimum': 8.5,
};

Map<String, Object?> _task(int number, {String description = 'Ação 📚\n'}) => {
  'id':
      'local-task-00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}',
  'title': 'Tarefa sintética',
  'subjectName': null,
  'description': description,
  'dueAtUtc': null,
  'status': 'pending',
};

Map<String, Object?> _json({
  List<Object?> evaluations = const [],
  List<Object?> grades = const [],
  List<Object?> tasks = const [],
}) => {
  'format': LocalAcademicBackupPayload.format,
  'schemaVersion': LocalAcademicBackupPayload.schemaVersion,
  'manualEvaluations': evaluations,
  'manualGrades': grades,
  'localTasks': tasks,
};

LocalAcademicBackupPayload _mixed() => LocalAcademicBackupPayload.fromJson(
  _json(evaluations: [_evaluation()], grades: [_grade()], tasks: [_task(1)]),
);

// Ordinary locally synthesized fixtures from the same existing library. The
// fixed header is expressed independently of the codec, so this also checks
// actual format compatibility, not just two methods round-tripping each other.
Future<({Uint8List bytes, String code})> _authenticatedFixture(
  List<int> clear, {
  List<int>? aad,
}) async {
  final cipher = AesGcm.with256bits();
  final key = await cipher.newSecretKey();
  try {
    final code =
        '$_prefix${base64UrlEncode(await key.extractBytes()).replaceFirst(RegExp(r'=$'), '')}';
    final box = await cipher.encrypt(
      clear,
      secretKey: key,
      aad: aad ?? _header,
    );
    return (
      bytes: Uint8List.fromList([..._header, ...box.concatenation()]),
      code: code,
    );
  } finally {
    key.destroy();
  }
}

final _invalid = throwsA(
  isA<FormatException>()
      .having(
        (error) => error.message,
        'generic message',
        'Invalid local academic backup or recovery key.',
      )
      .having((error) => error.source, 'no input source', isNull),
);

Future<void> _reject(Uint8List bytes, String code) => expectLater(
  LocalAcademicBackupEnvelope.open(bytes, recoveryKeyCode: code),
  _invalid,
);

Future<void> _rejectAuthenticated(List<int> clear) async {
  final fixture = await _authenticatedFixture(clear);
  await _reject(fixture.bytes, fixture.code);
}

bool _equalBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _containsBytes(List<int> bytes, List<int> part) {
  for (var i = 0; i <= bytes.length - part.length; i++) {
    if (_equalBytes(bytes.sublist(i, i + part.length), part)) return true;
  }
  return false;
}

void main() {
  test(
    'round trip preserves every typed kind, UTC, Unicode and signed zero',
    () async {
      final payload = _mixed();
      final sealed = await LocalAcademicBackupEnvelope.seal(payload);
      final restored = await LocalAcademicBackupEnvelope.open(
        sealed.bytes,
        recoveryKeyCode: sealed.recoveryKeyCode,
      );
      expect(jsonEncode(restored.toJson()), jsonEncode(payload.toJson()));
      expect(restored.manualGrades.single.value!.isNegative, isTrue);
      expect(restored.manualEvaluations.single.startUtc.isUtc, isTrue);
      expect(restored.manualEvaluations.single.startUtc.microsecond, 7);
      expect(restored.manualEvaluations.single.subjectIdHint, 'hint-only');
      expect(restored.localTasks.single.description, 'Ação 📚\n');
    },
  );

  test(
    'versioned binary format interoperates with the pinned library',
    () async {
      final payload = _mixed();
      final clear = utf8.encode(jsonEncode(payload.toJson()));
      final sealed = await LocalAcademicBackupEnvelope.seal(payload);
      final bytes = sealed.bytes;
      expect(bytes.sublist(0, 9), _header);
      expect(bytes.length, _overhead + clear.length);
      final code = sealed.recoveryKeyCode;
      expect(code.startsWith(_prefix), isTrue);
      expect(code.length, 49);
      final rawKey = base64Url.decode('${code.substring(_prefix.length)}=');
      final cipher = AesGcm.with256bits();
      final key = await cipher.newSecretKeyFromBytes(rawKey);
      try {
        final box = SecretBox.fromConcatenation(
          bytes.sublist(9),
          nonceLength: 12,
          macLength: 16,
        );
        expect(box.nonce.length, 12);
        expect(box.mac.bytes.length, 16);
        final independentlyOpened = await cipher.decrypt(
          box,
          secretKey: key,
          aad: _header,
        );
        expect(_equalBytes(independentlyOpened, clear), isTrue);
        independentlyOpened.fillRange(0, independentlyOpened.length, 0);
      } finally {
        key.destroy();
        rawKey.fillRange(0, rawKey.length, 0);
      }
      final fixture = await _authenticatedFixture(clear);
      final opened = await LocalAcademicBackupEnvelope.open(
        fixture.bytes,
        recoveryKeyCode: fixture.code,
      );
      expect(jsonEncode(opened.toJson()), jsonEncode(payload.toJson()));
    },
  );

  test(
    'new export has independent key and nonce; bytes are reusable copies',
    () async {
      final payload = _mixed();
      final first = await LocalAcademicBackupEnvelope.seal(payload);
      final second = await LocalAcademicBackupEnvelope.seal(payload);
      expect(first.recoveryKeyCode == second.recoveryKeyCode, isFalse);
      expect(
        _equalBytes(first.bytes.sublist(9, 21), second.bytes.sublist(9, 21)),
        isFalse,
      );
      expect(_equalBytes(first.bytes, second.bytes), isFalse);
      final copy = first.bytes;
      final expected = first.bytes;
      copy[0] = 0;
      expect(_equalBytes(first.bytes, expected), isTrue);
      final raw = base64Url.decode(
        '${first.recoveryKeyCode.substring(_prefix.length)}=',
      );
      try {
        expect(_containsBytes(first.bytes, raw), isFalse);
        expect(
          _containsBytes(first.bytes, utf8.encode(first.recoveryKeyCode)),
          isFalse,
        );
        expect(
          _containsBytes(first.bytes, utf8.encode('manual-synthetic-eval')),
          isFalse,
        );
        expect(first.toString().contains(first.recoveryKeyCode), isFalse);
      } finally {
        raw.fillRange(0, raw.length, 0);
      }
      await _reject(first.bytes, second.recoveryKeyCode);
      await _reject(second.bytes, first.recoveryKeyCode);
    },
  );

  test(
    'snapshots bounded caller file bytes before asynchronous key creation',
    () async {
      final sealed = await LocalAcademicBackupEnvelope.seal(_mixed());
      final mutable = sealed.bytes;
      final future = LocalAcademicBackupEnvelope.open(
        mutable,
        recoveryKeyCode: sealed.recoveryKeyCode,
      );
      mutable.fillRange(0, mutable.length, 0);
      final restored = await future;
      expect(jsonEncode(restored.toJson()), jsonEncode(_mixed().toJson()));
    },
  );

  test(
    'strict canonical independent recovery key code; no account or password fallback',
    () async {
      final sealed = await LocalAcademicBackupEnvelope.seal(_mixed());
      final valid = sealed.recoveryKeyCode;
      final encoded = valid.substring(_prefix.length);
      const alphabet =
          'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
      final last = alphabet.indexOf(encoded[encoded.length - 1]);
      // The final base64url symbol of 32 bytes has two unused zero bits.
      final nonCanonical =
          '$_prefix${encoded.substring(0, 42)}${alphabet[last + 1]}';
      for (final code in [
        '',
        'not-a-recovery-key',
        'CS1.synthetic.account.key',
        'CSLB2.$encoded',
        'CSLB1.${encoded.substring(1)}',
        '$valid=',
        '$valid ',
        ' $valid',
        '$_prefix${encoded.substring(0, 42)}+',
        '$_prefix${encoded.substring(0, 42)}/',
        '$_prefix${encoded.substring(0, 42)}\n',
        nonCanonical,
      ]) {
        await _reject(sealed.bytes, code);
      }
    },
  );

  test(
    'invalid envelope bounds, magic, version, truncation, surplus and contents',
    () async {
      final sealed = await LocalAcademicBackupEnvelope.seal(_mixed());
      final bytes = sealed.bytes;
      final badMagic = sealed.bytes..[0] = 0;
      final badVersion = sealed.bytes..[8] = 2;
      final badNonce = sealed.bytes..[9] ^= 1;
      final badCiphertext = sealed.bytes..[21] ^= 1;
      final badTag = sealed.bytes..[bytes.length - 1] ^= 1;
      for (final invalid in [
        Uint8List(0),
        Uint8List(_overhead),
        Uint8List(LocalAcademicBackupEnvelope.maxEnvelopeBytes + 1),
        badMagic,
        badVersion,
        Uint8List.sublistView(bytes, 0, 20),
        Uint8List.sublistView(bytes, 0, bytes.length - 1),
        Uint8List.fromList([...bytes, 0]),
        badNonce,
        badCiphertext,
        badTag,
      ]) {
        await _reject(invalid, sealed.recoveryKeyCode);
      }
    },
  );

  test('different authenticated format header is refused', () async {
    final fixture = await _authenticatedFixture(
      utf8.encode(jsonEncode(_mixed().toJson())),
      aad: [...ascii.encode('CSLOCALB'), 2],
    );
    await _reject(fixture.bytes, fixture.code);
  });

  test(
    'authenticated empty typed payload is valid, empty plaintext is not',
    () async {
      final empty = LocalAcademicBackupPayload.fromJson(_json());
      final sealed = await LocalAcademicBackupEnvelope.seal(empty);
      final result = await LocalAcademicBackupEnvelope.open(
        sealed.bytes,
        recoveryKeyCode: sealed.recoveryKeyCode,
      );
      expect(result.toJson(), empty.toJson());
      await _rejectAuthenticated([]);
    },
  );

  test(
    'authenticated noncanonical JSON cannot silently become a typed payload',
    () async {
      final canonical = jsonEncode(_mixed().toJson());
      final reorder = jsonEncode({
        'schemaVersion': 1,
        'format': LocalAcademicBackupPayload.format,
        ...(_mixed().toJson()
          ..remove('format')
          ..remove('schemaVersion')),
      });
      final duplicate = canonical.replaceFirst(
        '"schemaVersion":1',
        '"schemaVersion":1,"schemaVersion":1',
      );
      final escapedKey = canonical.replaceFirst(
        '"schemaVersion"',
        r'"schemaVersio\u006e"',
      );
      for (final text in [
        '$canonical ',
        ' $canonical',
        '$canonical{}',
        reorder,
        duplicate,
        escapedKey,
        canonical.replaceFirst('"value":-0.0', '"value":0'),
        canonical.replaceFirst('"value":-0.0', '"value":-0'),
      ]) {
        expect(text == canonical, isFalse);
        await _rejectAuthenticated(utf8.encode(text));
      }
    },
  );

  test(
    'authenticated invalid UTF-8, type, shape and unsupported owned schema are rejected',
    () async {
      final canonical = utf8.encode(jsonEncode(_mixed().toJson()));
      await _rejectAuthenticated([...canonical, 0xff]);
      for (final value in <Object?>[
        null,
        [],
        {..._json(), 'schemaVersion': 2},
        {..._json(), 'manualGrades': {}},
        {..._json(), 'credentials': 'synthetic-only'},
        _json(
          grades: [
            {..._grade(), 'value': 21},
          ],
        ),
        _json(tasks: [_task(1), _task(1)]),
        _json(
          tasks: [
            {..._task(1), 'sourceLectureId': 'synthetic-only'},
          ],
        ),
      ]) {
        await _rejectAuthenticated(utf8.encode(jsonEncode(value)));
      }
    },
  );

  test(
    'fixed shallow payload shape and max record containers reject malformed excess',
    () async {
      final deep = '{"format":"synthetic","other":[[[[]]]]}';
      await _rejectAuthenticated(utf8.encode(deep));
      final excess = _json(
        tasks: List.generate(1001, (i) => _task(i + 1, description: '')),
      );
      await _rejectAuthenticated(utf8.encode(jsonEncode(excess)));
      final max = LocalAcademicBackupPayload.fromJson(
        _json(tasks: List.generate(1000, (i) => _task(i + 1, description: ''))),
      );
      final sealed = await LocalAcademicBackupEnvelope.seal(max);
      final opened = await LocalAcademicBackupEnvelope.open(
        sealed.bytes,
        recoveryKeyCode: sealed.recoveryKeyCode,
      );
      expect(opened.localTasks.length, 1000);
      expect(jsonEncode(opened.toJson()), jsonEncode(max.toJson()));
    },
  );

  test(
    'authenticated UTF-8 byte order mark is not canonical payload bytes',
    () async {
      final canonical = utf8.encode(jsonEncode(_mixed().toJson()));
      await _rejectAuthenticated([0xef, 0xbb, 0xbf, ...canonical]);
    },
  );

  test(
    'exact 512KiB canonical payload accepted; max + 1 file refused',
    () async {
      final rows = List.generate(130, (i) => _task(i + 1, description: ''));
      final input = _json(tasks: rows);
      var remaining =
          LocalAcademicBackupPayload.maxCanonicalBytes -
          utf8.encode(jsonEncode(input)).length;
      for (final row in rows) {
        final size = remaining > 4000 ? 4000 : remaining;
        row['description'] = 'x' * size;
        remaining -= size;
      }
      expect(remaining, 0);
      final payload = LocalAcademicBackupPayload.fromJson(input);
      final clear = utf8.encode(jsonEncode(payload.toJson()));
      expect(clear.length, LocalAcademicBackupPayload.maxCanonicalBytes);
      final sealed = await LocalAcademicBackupEnvelope.seal(payload);
      expect(sealed.bytes.length, LocalAcademicBackupEnvelope.maxEnvelopeBytes);
      final opened = await LocalAcademicBackupEnvelope.open(
        sealed.bytes,
        recoveryKeyCode: sealed.recoveryKeyCode,
      );
      expect(
        jsonEncode(opened.toJson()) == jsonEncode(payload.toJson()),
        isTrue,
      );
      await _reject(
        Uint8List.fromList([...sealed.bytes, 0]),
        sealed.recoveryKeyCode,
      );
      final oversized = await _authenticatedFixture([...clear, 0x20]);
      expect(
        oversized.bytes.length,
        LocalAcademicBackupEnvelope.maxEnvelopeBytes + 1,
      );
      await _reject(oversized.bytes, oversized.code);
    },
  );
}
