import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/local_academic_backup_payload.dart';
import '../../domain/academic/local_academic_backup_projection.dart';
import '../../domain/academic/local_academic_restore_comparison.dart';
import '../../domain/academic/local_academic_restore_decisions.dart';
import 'classsync_database.dart';

/// Cache inventory observed with the portable target in a single SQLite read
/// transaction. Blocked identities are solely a subset of the supplied incoming
/// identities, not identifiers or content copied from excluded rows.
///
/// This is not ownership, admission, subject resolution, history/collision
/// clearance outside the cache, storage capacity proof, or a permit to restore.
/// It must be re-read under the eventual actual write boundary.
final class LocalAcademicRestoreTargetInventory {
  LocalAcademicRestoreTargetInventory._({
    required this.target,
    required Set<LocalAcademicRestoreIdentity> blockedIdentities,
  }) : blockedIdentities = Set.unmodifiable(blockedIdentities);

  final LocalAcademicBackupProjection target;
  final Set<LocalAcademicRestoreIdentity> blockedIdentities;

  /// Remaining count headroom within the existing portable and raw snapshot
  /// row limits. This is not a byte, disk or actual workspace storage quota.
  int get availableAdditionSlots {
    final portable =
        LocalAcademicBackupPayload.maxRecords - target.includedRecords;
    final supplied =
        LocalAcademicBackupProjection.maxSuppliedRows - target.suppliedRows;
    return portable < supplied ? portable : supplied;
  }
}

/// Dormant, read-only snapshot adapter. A consistent raw classification is not
/// proof of a user's ownership or permission to export a real workspace.
/// The future caller must obtain and recheck durable local admission separately.
/// No file, encryption, account, provider, mutation or restore call here.
final class LocalAcademicBackupReader {
  LocalAcademicBackupReader(this._database);

  final ClassSyncDatabase _database;

  // Portable fields are bounded (e.g. task description 4000, subject 500,
  // title 300 UTF-16 code units). Even 6-byte JSON escapes plus raw model fields
  // and indexed metadata fit these raw candidate bounds. Allow extra space for
  // legacy formatting but never materialize arbitrary unbounded stored JSON.
  static const maxEligibleRawRowBytes = 64 * 1024;
  static const maxEligibleRawBytes = 4 * 1024 * 1024;
  // Derived metadata must be proved without transferring its payload. Bound
  // native JSON processing too; oversized ambiguous rows block, not truncate.
  static const maxDerivedRawRowBytes = 512 * 1024;
  static const maxDerivedRawBytes = 32 * 1024 * 1024;
  static const maxRawIdentityBytes = 1024;
  // Keep parameter batches below the older SQLite variable limits.
  static const _batchSize = 200;

  Future<LocalAcademicBackupProjection> readSnapshot() =>
      _readVerified(_readSnapshot);

  /// Inspect only the canonical cache keys of validated incoming records.
  /// Excluded provider/derived/manual records are still not projected, and
  /// their IDs, titles, payloads, and history are never read for occupancy.
  Future<LocalAcademicRestoreTargetInventory> readRestoreTargetInventory(
    LocalAcademicBackupPayload incoming,
  ) => _readVerified(() async {
    final target = await _readSnapshot();
    final blocked = await _inspectIncomingKeys(target.payload, incoming);
    return LocalAcademicRestoreTargetInventory._(
      target: target,
      blockedIdentities: blocked,
    );
  });

  Future<T> _readVerified<T>(Future<T> Function() read) async {
    try {
      return await _database.transaction(read);
    } on _ReadRefusal catch (error) {
      throw FormatException(error.message);
    } catch (_) {
      // Driver/JSON parser exceptions can contain raw SQL/data. Do not expose
      // any failed raw value or cause a fallback to the legacy row mapper.
      throw const FormatException('Unable to verify local academic snapshot.');
    }
  }

  Future<LocalAcademicBackupProjection> _readSnapshot() async {
    // First pass deliberately selects only exact recognized category names.
    // Unknown names stay null rather than falling back to manual/evaluation,
    // and no potentially huge raw invalid name or provider payload is copied.
    final sources = AcademicSource.values.map((source) => source.name).toList();
    final kinds = AcademicRecordKind.values.map((kind) => kind.name).toList();
    final categories = await _select(
      '''
      SELECT CASE WHEN source IN (${_placeholders(sources.length)}) THEN source END AS known_source,
             CASE WHEN kind IN (${_placeholders(kinds.length)}) THEN kind END AS known_kind
      FROM academic_cache_records
      LIMIT ?
      ''',
      [
        for (final name in sources) Variable<String>(name),
        for (final name in kinds) Variable<String>(name),
        const Variable<int>(LocalAcademicBackupProjection.maxSuppliedRows + 1),
      ],
    );
    if (categories.length > LocalAcademicBackupProjection.maxSuppliedRows) {
      throw const _ReadRefusal('Too many local academic snapshot rows.');
    }
    final imported = <AcademicSource, int>{};
    final otherManual = <AcademicRecordKind, int>{};
    final manualCandidates = <AcademicRecordKind, int>{};
    for (final category in categories) {
      final sourceName = category.readNullable<String>('known_source');
      final kindName = category.readNullable<String>('known_kind');
      if (sourceName == null || kindName == null) {
        throw const _ReadRefusal('Unknown academic row category.');
      }
      final source = AcademicSource.values.byName(sourceName);
      final kind = AcademicRecordKind.values.byName(kindName);
      if (source != AcademicSource.manual) {
        _count(imported, source);
      } else if (_candidateKind(kind)) {
        _count(manualCandidates, kind);
      } else {
        _count(otherManual, kind);
      }
    }

    // Only manual candidate rows have their payload byte length examined.
    // No title, subject value, fingerprint, history or payload is returned.
    // The row key is checked in SQL, avoiding a huge malformed key transfer.
    final descriptors = await _select(
      '''
      SELECT kind,
             CASE WHEN typeof(external_id) = 'text'
                    AND length(CAST(external_id AS BLOB)) BETWEEN 1 AND ?
                  THEN CAST(external_id AS BLOB) END AS candidate_id,
             CASE WHEN typeof(record_key) = 'text'
                    AND record_key = 'manual:' || kind || ':' || external_id
                  THEN 1 ELSE 0 END AS coherent_key,
             CASE WHEN typeof(payload_json) = 'text'
                    AND typeof(title) = 'text'
                    AND typeof(subject_id) IN ('null', 'text')
                  THEN 1 ELSE 0 END AS coherent_types,
             CASE WHEN typeof(starts_at) IN ('null', 'integer')
                    AND typeof(ends_at) IN ('null', 'integer')
                    AND typeof(synced_at) = 'integer'
                  THEN 1 ELSE 0 END AS coherent_index_columns,
             length(CAST(payload_json AS BLOB)) AS payload_bytes,
             length(CAST(title AS BLOB)) AS title_bytes,
             coalesce(length(CAST(subject_id AS BLOB)), 0) AS subject_bytes
      FROM academic_cache_records
      WHERE source = 'manual' AND kind IN ('evaluation', 'grade', 'lectureTask')
      LIMIT ?
      ''',
      const [
        Variable<int>(maxRawIdentityBytes),
        Variable<int>(LocalAcademicBackupProjection.maxSuppliedRows + 1),
      ],
    );

    final eligible = <_Candidate>[];
    final derived = <_Candidate>[];
    final observed = <AcademicRecordKind, int>{};
    var eligibleBytes = 0;
    var derivedBytes = 0;
    for (final row in descriptors) {
      final kind = AcademicRecordKind.values.byName(row.read<String>('kind'));
      final id = _rawText(row, 'candidate_id');
      if (id == null ||
          id.isEmpty ||
          id != id.trim() ||
          id.contains('\u0000') ||
          row.read<int>('coherent_key') != 1 ||
          row.read<int>('coherent_types') != 1) {
        throw const _ReadRefusal('Ambiguous manual academic row identity.');
      }
      final bytes =
          row.read<int>('payload_bytes') +
          row.read<int>('title_bytes') +
          row.read<int>('subject_bytes');
      if (bytes < 1) {
        throw const _ReadRefusal('Invalid manual academic row size.');
      }
      final candidate = _Candidate(kind, id);
      _count(observed, kind);
      // Dart's case conversion (not SQLite ASCII-only lower()) enforces the
      // existing reserved namespace classification before any JSON is read.
      if (kind == AcademicRecordKind.lectureTask &&
          !id.toLowerCase().startsWith('local-task-')) {
        derivedBytes += bytes;
        if (bytes > maxDerivedRawRowBytes ||
            derivedBytes > maxDerivedRawBytes) {
          throw const _ReadRefusal(
            'Derived task metadata exceeds read limits.',
          );
        }
        derived.add(candidate);
      } else {
        if (row.read<int>('coherent_index_columns') != 1) {
          throw const _ReadRefusal(
            'Unsupported indexed local academic values.',
          );
        }
        if (kind == AcademicRecordKind.lectureTask &&
            !LocalAcademicBackupPayload.isCanonicalLocalTaskIdentity(id)) {
          throw const _ReadRefusal('Invalid reserved local task identity.');
        }
        eligibleBytes += bytes;
        if (bytes > maxEligibleRawRowBytes ||
            eligibleBytes > maxEligibleRawBytes ||
            eligible.length >= LocalAcademicBackupPayload.maxRecords) {
          throw const _ReadRefusal(
            'Local academic candidate exceeds read limits.',
          );
        }
        eligible.add(candidate);
      }
    }
    if (observed.length != manualCandidates.length ||
        observed.entries.any(
          (entry) => manualCandidates[entry.key] != entry.value,
        )) {
      throw const _ReadRefusal('Inconsistent classified academic snapshot.');
    }

    // A nonreserved manual task is excluded only after the actual stored
    // identity and nonempty canonical lecture link are proven. JSON evidence
    // is examined within SQLite, never returned as excluded task content.
    await _verifyDerived(derived);
    final rows = await _readEligible(eligible);
    return LocalAcademicBackupProjection.fromClassifiedRows(
      eligibleRows: rows,
      suppliedRows: categories.length,
      excludedImportedRows: imported,
      excludedDerivedTasks: derived.length,
      excludedOtherManualRows: otherManual,
    );
  }

  Future<Set<LocalAcademicRestoreIdentity>> _inspectIncomingKeys(
    LocalAcademicBackupPayload target,
    LocalAcademicBackupPayload incoming,
  ) async {
    final targetKeys = {
      for (final item in _portableCandidates(target)) item.identity,
    };
    final candidates = _portableCandidates(incoming);
    final blocked = <LocalAcademicRestoreIdentity>{};
    for (var start = 0; start < candidates.length; start += _batchSize) {
      final end = start + _batchSize;
      final batch = candidates.sublist(
        start,
        end > candidates.length ? candidates.length : end,
      );
      // The CTE binds only incoming identity data, within 800 variables per
      // batch. The primary key is matched regardless of the stored source.
      // Even a raw BLOB alias of the exact key is an ambiguous occupied key,
      // not a free namespace. Return only ordinals and classification codes;
      // excluded row contents and raw identifiers never leave SQLite.
      final rows = await _select(
        '''
        WITH incoming_keys(slot, expected_key, expected_kind, expected_id) AS (
          VALUES ${List.filled(batch.length, '(?, ?, ?, ?)').join(', ')}
        )
        SELECT c.slot,
          CASE
            WHEN r.record_key IS NULL THEN 0
            WHEN typeof(r.record_key) = 'text'
              AND typeof(r.source) = 'text' AND r.source = 'manual'
              AND typeof(r.kind) = 'text' AND r.kind = c.expected_kind
              AND typeof(r.external_id) = 'text' AND r.external_id = c.expected_id
              THEN 1
            ELSE 2
          END AS occupancy
        FROM incoming_keys AS c
        LEFT JOIN academic_cache_records AS r
          ON r.record_key = c.expected_key OR r.record_key = CAST(c.expected_key AS BLOB)
        LIMIT ${batch.length + 1}
        ''',
        [
          for (var index = 0; index < batch.length; index++) ...[
            Variable<int>(index),
            Variable<String>(batch[index].key),
            Variable<String>(batch[index].kind.name),
            Variable<String>(batch[index].id),
          ],
        ],
      );
      if (rows.length != batch.length) {
        throw const _ReadRefusal('Ambiguous local restore key inventory.');
      }
      final seen = <int>{};
      for (final row in rows) {
        final slot = row.read<int>('slot');
        final occupancy = row.read<int>('occupancy');
        if (slot < 0 ||
            slot >= batch.length ||
            !seen.add(slot) ||
            occupancy < 0 ||
            occupancy > 2) {
          throw const _ReadRefusal('Invalid local restore key inventory.');
        }
        final identity = batch[slot].identity;
        // A portable row present in the projection must be exactly the
        // physical manual record with that key, and vice versa.
        if (targetKeys.contains(identity) != (occupancy == 1)) {
          throw const _ReadRefusal('Inconsistent local restore key inventory.');
        }
        if (occupancy == 2) blocked.add(identity);
      }
    }
    return blocked;
  }

  static List<_Candidate> _portableCandidates(
    LocalAcademicBackupPayload payload,
  ) => [
    for (final item in payload.manualEvaluations)
      _Candidate(AcademicRecordKind.evaluation, item.id),
    for (final item in payload.manualGrades)
      _Candidate(AcademicRecordKind.grade, item.id),
    for (final item in payload.localTasks)
      _Candidate(AcademicRecordKind.lectureTask, item.id),
  ];

  Future<void> _verifyDerived(List<_Candidate> candidates) async {
    for (final batch in _batches(candidates)) {
      // json_each exposes decoded keys and types; using counts plus atom
      // comparisons prevents duplicate critical keys or non-string coercion.
      // CASE guards JSON functions from invalid stored JSON. Only the bounded
      // lecture ID and already selected record key cross the SQL boundary.
      final rows = await _select(
        '''
        SELECT CAST(record_key AS BLOB) AS record_key,
          CASE WHEN json_valid(payload_json) THEN
            CASE WHEN json_type(payload_json) = 'object'
              AND (SELECT count(*) FROM json_each(payload_json) WHERE key = 'id') = 1
              AND (SELECT type FROM json_each(payload_json) WHERE key = 'id') = 'text'
              AND (SELECT atom FROM json_each(payload_json) WHERE key = 'id') = external_id
              AND (SELECT count(*) FROM json_each(payload_json) WHERE key = 'title') = 1
              AND (SELECT type FROM json_each(payload_json) WHERE key = 'title') = 'text'
              AND (SELECT atom FROM json_each(payload_json) WHERE key = 'title') = title
              AND (
                ((SELECT count(*) FROM json_each(payload_json) WHERE key = 'subjectId') = 0 AND subject_id IS NULL)
                OR (
                  (SELECT count(*) FROM json_each(payload_json) WHERE key = 'subjectId') = 1
                  AND (
                    ((SELECT type FROM json_each(payload_json) WHERE key = 'subjectId') = 'null' AND subject_id IS NULL)
                    OR ((SELECT type FROM json_each(payload_json) WHERE key = 'subjectId') = 'text'
                      AND (SELECT atom FROM json_each(payload_json) WHERE key = 'subjectId') = subject_id)
                  )
                )
              )
              AND (SELECT count(*) FROM json_each(payload_json) WHERE key = 'sourceLectureId') = 1
              AND (SELECT type FROM json_each(payload_json) WHERE key = 'sourceLectureId') = 'text'
              AND length(CAST((SELECT atom FROM json_each(payload_json) WHERE key = 'sourceLectureId') AS BLOB)) BETWEEN 1 AND ?
            THEN CAST((SELECT atom FROM json_each(payload_json) WHERE key = 'sourceLectureId') AS BLOB) END
          END AS lecture_id
        FROM academic_cache_records
        WHERE source = 'manual' AND kind = 'lectureTask'
          AND record_key IN (${_placeholders(batch.length)})
        LIMIT ?
        ''',
        [
          const Variable<int>(maxRawIdentityBytes),
          for (final candidate in batch) Variable<String>(candidate.key),
          Variable<int>(batch.length + 1),
        ],
      );
      _requireBatch(rows, batch);
      for (final row in rows) {
        final lectureId = _rawText(row, 'lecture_id');
        if (lectureId == null ||
            lectureId.isEmpty ||
            lectureId != lectureId.trim() ||
            lectureId.contains('\u0000')) {
          throw const _ReadRefusal('Ambiguous derived academic task scope.');
        }
      }
    }
  }

  Future<List<AcademicRecord>> _readEligible(
    List<_Candidate> candidates,
  ) async {
    final result = <AcademicRecord>[];
    for (final batch in _batches(candidates)) {
      // Only exact bounded candidate keys are eligible for materialization.
      // Legacy JSON whitespace/order is allowed, but duplicate keys at any
      // object level and malformed data are not silently decoded.
      final rows = await _select(
        '''
        SELECT CAST(record_key AS BLOB) AS record_key, kind,
          CAST(external_id AS BLOB) AS external_id,
          CAST(title AS BLOB) AS title,
          CAST(subject_id AS BLOB) AS subject_id,
          starts_at, ends_at, synced_at,
          CASE WHEN json_valid(payload_json) THEN
            CASE WHEN json_type(payload_json) = 'object'
              AND NOT EXISTS (
                SELECT 1 FROM json_tree(payload_json)
                GROUP BY parent, key HAVING count(*) > 1
              )
            THEN CAST(payload_json AS BLOB) END
          END AS verified_payload
        FROM academic_cache_records
        WHERE source = 'manual' AND kind IN ('evaluation', 'grade', 'lectureTask')
          AND record_key IN (${_placeholders(batch.length)})
        LIMIT ?
        ''',
        [
          for (final candidate in batch) Variable<String>(candidate.key),
          Variable<int>(batch.length + 1),
        ],
      );
      _requireBatch(rows, batch);
      final expected = {for (final item in batch) item.key: item};
      for (final row in rows) {
        final key = _requiredRawText(row, 'record_key');
        final candidate = expected[key]!;
        final raw = _rawText(row, 'verified_payload');
        if (raw == null ||
            row.read<String>('kind') != candidate.kind.name ||
            _requiredRawText(row, 'external_id') != candidate.id) {
          throw const _ReadRefusal('Invalid local academic candidate.');
        }
        result.add(
          AcademicRecord(
            key: key,
            source: AcademicSource.manual,
            kind: candidate.kind,
            externalId: candidate.id,
            title: _requiredRawText(row, 'title'),
            subjectId: _rawText(row, 'subject_id'),
            startsAt: row.readNullable<DateTime>('starts_at'),
            endsAt: row.readNullable<DateTime>('ends_at'),
            syncedAt: row.read<DateTime>('synced_at'),
            payload: jsonDecode(raw) as Map<String, dynamic>,
          ),
        );
      }
    }
    return result;
  }

  Future<List<QueryRow>> _select(String sql, List<Variable> variables) =>
      _database
          .customSelect(
            sql,
            variables: variables,
            readsFrom: {_database.academicCacheRecords},
          )
          .get();

  static void _requireBatch(List<QueryRow> rows, List<_Candidate> batch) {
    final expected = batch.map((item) => item.key).toSet();
    if (rows.length != batch.length ||
        rows.any(
          (row) => !expected.remove(_requiredRawText(row, 'record_key')),
        ) ||
        expected.isNotEmpty) {
      throw const _ReadRefusal('Inconsistent classified academic snapshot.');
    }
  }

  // sqlite3's TEXT decoding consumes a leading UTF-8 BOM. Fetch variable
  // raw text as bounded BLOB instead so identity/trim checks and portable data
  // see the actual value. Prefix a single ASCII byte only when necessary to
  // prevent the decoder treating a real leading U+FEFF as transport syntax.
  // Strict UTF-8 plus re-encoding equality refuses lossy representations.
  // Category names alone are returned as TEXT: SQL admits only the exact
  // known ASCII enum spellings, not arbitrary source/kind strings.
  static String? _rawText(QueryRow row, String column) {
    final bytes = row.readNullable<Uint8List>(column);
    if (bytes == null) return null;
    final String decoded;
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
      final prefixed = Uint8List(bytes.length + 1);
      prefixed[0] = 0x20;
      prefixed.setAll(1, bytes);
      decoded = utf8.decode(prefixed).substring(1);
    } else {
      decoded = utf8.decode(bytes);
    }
    final encoded = utf8.encode(decoded);
    if (encoded.length != bytes.length) {
      throw const _ReadRefusal('Invalid local academic text encoding.');
    }
    for (var index = 0; index < bytes.length; index++) {
      if (encoded[index] != bytes[index]) {
        throw const _ReadRefusal('Invalid local academic text encoding.');
      }
    }
    return decoded;
  }

  static String _requiredRawText(QueryRow row, String column) =>
      _rawText(row, column) ??
      (throw const _ReadRefusal('Missing local academic text.'));

  static Iterable<List<_Candidate>> _batches(List<_Candidate> rows) sync* {
    for (var start = 0; start < rows.length; start += _batchSize) {
      final end = start + _batchSize;
      yield rows.sublist(start, end > rows.length ? rows.length : end);
    }
  }

  static String _placeholders(int count) => List.filled(count, '?').join(', ');
  static void _count<T>(Map<T, int> counts, T key) =>
      counts.update(key, (value) => value + 1, ifAbsent: () => 1);
  static bool _candidateKind(AcademicRecordKind kind) =>
      kind == AcademicRecordKind.evaluation ||
      kind == AcademicRecordKind.grade ||
      kind == AcademicRecordKind.lectureTask;
}

final class _Candidate {
  const _Candidate(this.kind, this.id);
  final AcademicRecordKind kind;
  final String id;
  String get key => AcademicRecord.keyFor(AcademicSource.manual, kind, id);
  LocalAcademicRestoreIdentity get identity => (
    switch (kind) {
      AcademicRecordKind.evaluation => LocalAcademicRestoreKind.evaluation,
      AcademicRecordKind.grade => LocalAcademicRestoreKind.grade,
      AcademicRecordKind.lectureTask => LocalAcademicRestoreKind.task,
      _ => throw const _ReadRefusal('Invalid local restore candidate kind.'),
    },
    id,
  );
}

final class _ReadRefusal implements Exception {
  const _ReadRefusal(this.message);
  final String message;
}
