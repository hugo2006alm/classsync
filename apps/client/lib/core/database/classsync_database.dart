import 'dart:convert';
import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/academic/academic_models.dart';
import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_snapshot.dart';
import '../../domain/settings/app_settings.dart';
import '../../domain/sync/sync_models.dart';

part 'classsync_database.g.dart';

@DataClassName('CachedSubjectRow')
class CachedSubjects extends Table {
  TextColumn get notionId => text()();
  TextColumn get name => text()();
  TextColumn get year => text()();
  TextColumn get semester => text()();
  TextColumn get status => text()();
  TextColumn get notionUrl => text().nullable()();
  TextColumn get aliasesJson => text().withDefault(const Constant('[]'))();
  TextColumn get professorsJson => text().withDefault(const Constant('[]'))();
  TextColumn get scheduleHintsJson =>
      text().withDefault(const Constant('[]'))();
  DateTimeColumn get lastSyncedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {notionId};
}

@DataClassName('SyncJobRow')
class SyncJobs extends Table {
  TextColumn get id => text()();
  TextColumn get firefliesId => text().unique()();
  TextColumn get meetingTitle => text()();
  DateTimeColumn get meetingDate => dateTime()();
  TextColumn get firefliesUrl => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('discovered'))();
  TextColumn get sourceType =>
      text().withDefault(const Constant('fireflies'))();
  TextColumn get subjectId => text().nullable()();
  TextColumn get subjectName => text().nullable()();
  RealColumn get classificationConfidence => real().nullable()();
  TextColumn get classificationCandidatesJson => text().nullable()();
  TextColumn get transcriptJson => text().nullable()();
  TextColumn get summaryTitle => text().nullable()();
  TextColumn get summaryJson => text().nullable()();
  TextColumn get summaryPartialsJson => text().nullable()();
  TextColumn get summaryReplacementJson => text().nullable()();
  TextColumn get publicationAttemptSource => text().nullable()();
  TextColumn get notionPageId => text().nullable()();
  TextColumn get notionUrl => text().nullable()();
  TextColumn get reprocessMode => text().nullable()();
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextRetryAt => dateTime().nullable()();
  TextColumn get lastErrorType => text().nullable()();
  TextColumn get lastErrorMessage => text().nullable()();
  DateTimeColumn get discoveredAt => dateTime()();
  DateTimeColumn get startedAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  TextColumn get leaseOwner => text().nullable()();
  DateTimeColumn get leaseExpiresAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('JobEventRow')
class JobEvents extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get jobId => text().references(SyncJobs, #id)();
  TextColumn get stage => text()();
  TextColumn get message => text()();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('SyncCursorRow')
class SyncCursors extends Table {
  TextColumn get source => text()();
  DateTimeColumn get cursorAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {source};
}

@DataClassName('SettingsRow')
class SettingsRecords extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get displayName => text().withDefault(const Constant(''))();
  BoolColumn get setupComplete => boolean()();
  BoolColumn get automaticSync => boolean()();
  BoolColumn get launchWithWindows => boolean()();
  BoolColumn get startMinimized =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get syncOnLaunch => boolean()();
  BoolColumn get backgroundMobileSync => boolean()();
  BoolColumn get notificationsEnabled =>
      boolean().withDefault(const Constant(true))();
  IntColumn get pollingMinutes => integer()();
  IntColumn get overlapHours => integer()();
  IntColumn get workerCount => integer()();
  BoolColumn get keepTranscripts => boolean()();
  BoolColumn get cleanCompletedPayloads => boolean()();
  IntColumn get diagnosticsRetentionDays => integer()();
  BoolColumn get useAiClassification =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get academicIntegrationsEnabled =>
      boolean().withDefault(const Constant(true))();
  TextColumn get classificationModel => text()();
  TextColumn get summaryModel => text()();
  RealColumn get autoClassifyThreshold => real()();
  RealColumn get reviewThreshold => real()();
  TextColumn get summaryLanguage => text()();
  TextColumn get summaryDetail => text()();
  BoolColumn get notionMetadataEnabled => boolean()();
  TextColumn get notionSubjectsDataSourceId => text().nullable()();
  TextColumn get notionSummariesDataSourceId => text().nullable()();
  TextColumn get relayBaseUrl => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('ClassificationCorrectionRow')
class ClassificationCorrections extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get titlePattern => text().nullable()();
  TextColumn get speakerHint => text().nullable()();
  IntColumn get weekday => integer().nullable()();
  TextColumn get timeHint => text().nullable()();
  TextColumn get subjectId => text()();
  TextColumn get subjectName => text()();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('AcademicCacheRow')
class AcademicCacheRecords extends Table {
  TextColumn get recordKey => text()();
  TextColumn get source => text()();
  TextColumn get kind => text()();
  TextColumn get externalId => text()();
  TextColumn get subjectId => text().nullable()();
  TextColumn get title => text()();
  DateTimeColumn get startsAt => dateTime().nullable()();
  DateTimeColumn get endsAt => dateTime().nullable()();
  TextColumn get payloadJson => text()();
  TextColumn get fingerprint => text()();
  TextColumn get changedFieldsJson =>
      text().withDefault(const Constant('[]'))();
  DateTimeColumn get lastChangedAt => dateTime().nullable()();
  DateTimeColumn get syncedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {recordKey};
}

@DataClassName('AcademicChangeRow')
class AcademicChangeRecords extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get recordKey => text()();
  TextColumn get kind => text()();
  TextColumn get previousPayloadJson => text()();
  TextColumn get changedFieldsJson => text()();
  DateTimeColumn get changedAt => dateTime()();
}

/// Only account-owned typed academic state, not provider caches, credentials,
/// transcripts or notification schedules. A profile has at most one owner.
@DataClassName('AcademicSnapshotCheckpointRow')
class AcademicSnapshotCheckpoints extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get ownerAccountId => text()();
  TextColumn get writerId => text()();
  TextColumn get snapshotJson => text()();
  IntColumn get confirmedRevision => integer().withDefault(const Constant(0))();
  TextColumn get remoteFingerprint => text().nullable()();
  IntColumn get generation => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => const ['CHECK (id = 1)'];
}

/// Device-local transition ordering journal, not an account or admission fact.
/// No owner, credential, provider, payload or expiry is stored here.
@DataClassName('LocalAcademicTransitionRow')
class LocalAcademicTransitions extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  IntColumn get epoch => integer()();
  IntColumn get phase => integer()();
  IntColumn get kind => integer().nullable()();
  // ASCII UUID bytes: do not normalize malformed text or UTF-8 markers.
  BlobColumn get operationId => blob().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => const [
    'CHECK (id = 1)',
    "CHECK (typeof(epoch) = 'integer' AND epoch BETWEEN 0 AND 9007199254740991)",
    "CHECK (typeof(phase) = 'integer' AND phase IN (0, 1, 2))",
    // Explicit null predicates keep SQLite's UNKNOWN CHECK result from
    // accepting a partial pending tuple. Retain capacity for completion.
    'CHECK ((phase = 0 AND kind IS NULL AND operation_id IS NULL) OR '
        "(phase IN (1, 2) AND kind IS NOT NULL AND typeof(kind) = 'integer' "
        "AND kind BETWEEN 1 AND 7 AND operation_id IS NOT NULL "
        "AND typeof(operation_id) = 'blob' AND length(operation_id) = 36 "
        'AND ((phase = 1 AND epoch BETWEEN 1 AND 9007199254740989) OR '
        '(phase = 2 AND epoch BETWEEN 2 AND 9007199254740990))))',
  ];
}

class AcademicSyncCheckpoint {
  const AcademicSyncCheckpoint({
    required this.writerId,
    required this.snapshot,
    required this.confirmedRevision,
    required this.generation,
    this.remoteFingerprint,
  });

  final String writerId;
  final AcademicSnapshot snapshot;
  final int confirmedRevision;
  final int generation;
  final String? remoteFingerprint;

  bool get pending => confirmedRevision == 0
      ? snapshot.records.isNotEmpty
      : sha256.convert(utf8.encode(snapshot.encode())).toString() !=
            remoteFingerprint;
}

/// The persisted values relevant to the specific displayed tray action.
/// Not a general account identity or authorization; credential-only changes
/// that do not alter any of these database markers are outside this scope.
typedef _DesktopAutomationScope = ({
  bool automaticSync,
  bool academicIntegrationsEnabled,
  String? relay,
  String? subjects,
  String? summaries,
  String? checkpointOwner,
  int? academicEpoch,
});

/// Opaque, database-bound, single-use intent for the displayed Pause/Resume.
/// Only the displayed flag is exposed, never the integration or owner markers.
final class DesktopAutomationIntent {
  DesktopAutomationIntent._(this._database, this._scope, this._generation);

  final ClassSyncDatabase _database;
  final _DesktopAutomationScope _scope;
  final Object _generation;
  bool _used = false;

  bool get automaticSync => _scope.automaticSync;
}

@DriftDatabase(
  tables: [
    CachedSubjects,
    SyncJobs,
    JobEvents,
    SyncCursors,
    SettingsRecords,
    ClassificationCorrections,
    AcademicCacheRecords,
    AcademicChangeRecords,
    AcademicSnapshotCheckpoints,
    LocalAcademicTransitions,
  ],
)
class ClassSyncDatabase extends _$ClassSyncDatabase {
  ClassSyncDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'classsync'));

  // Same-instance tray generation only. No persisted revision or authority:
  // external same-value ABA and credential-only transitions remain outside
  // this fence. Ordinary unrelated preference saves do not invalidate it.
  Object _desktopAutomationGeneration = Object();
  bool _desktopAutomationApplying = false;

  @override
  int get schemaVersion => 13;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) => _migrateAtomically(0, schemaVersion, () async {
      final hadJournal = await _hasLocalTransitionTable();
      await migrator.createAll();
      if (!hadJournal) await _createIdleTransitionMarker();
    }),
    onUpgrade: (migrator, from, to) async {
      // Do not let Drift mark an unknown newer profile as this schema after
      // a no-op downgrade. Previous binaries cannot be assumed to share this
      // protection; their exclusion remains a separate activation gate.
      if (from > to) {
        throw StateError('This database needs a newer ClassSync version.');
      }
      await _migrateAtomically(from, to, () async {
        if (from < 2) {
          await migrator.addColumn(syncJobs, syncJobs.reprocessMode);
        }
        if (from < 3) {
          await migrator.addColumn(
            settingsRecords,
            settingsRecords.notificationsEnabled,
          );
        }
        if (from < 4) {
          await migrator.addColumn(syncJobs, syncJobs.summaryPartialsJson);
          await migrator.addColumn(syncJobs, syncJobs.leaseOwner);
          await migrator.addColumn(syncJobs, syncJobs.leaseExpiresAt);
        }
        if (from < 5) {
          await migrator.createTable(academicCacheRecords);
          await migrator.createTable(academicChangeRecords);
        }
        if (from < 6) {
          await migrator.addColumn(
            settingsRecords,
            settingsRecords.displayName,
          );
        }
        if (from < 7) {
          await migrator.addColumn(
            settingsRecords,
            settingsRecords.useAiClassification,
          );
          await customStatement(
            "UPDATE settings_records SET classification_model = "
            "'gemini-3.1-flash-lite' WHERE classification_model = "
            "'gemini-3.8-flash'",
          );
          final hasSyncJobs = await customSelect(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' "
            "AND name = 'sync_jobs' LIMIT 1",
          ).getSingleOrNull();
          if (hasSyncJobs != null) {
            await customStatement(
              "UPDATE sync_jobs SET last_error_type = NULL, "
              "last_error_message = NULL, next_retry_at = NULL "
              "WHERE status IN ('success', 'duplicate', 'ignored')",
            );
          }
        }
        if (from < 8) {
          await migrator.addColumn(
            settingsRecords,
            settingsRecords.academicIntegrationsEnabled,
          );
        }
        if (from < 9) {
          await migrator.addColumn(
            settingsRecords,
            settingsRecords.startMinimized,
          );
        }
        if (from < 10) {
          final table = await customSelect(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'sync_jobs' LIMIT 1",
          ).getSingleOrNull();
          if (table != null) {
            await migrator.addColumn(syncJobs, syncJobs.summaryReplacementJson);
          }
        }
        if (from < 11) {
          final table = await customSelect(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'sync_jobs' LIMIT 1",
          ).getSingleOrNull();
          if (table != null) {
            await migrator.addColumn(
              syncJobs,
              syncJobs.publicationAttemptSource,
            );
            // Older interrupted initial publications have no create journal.
            // Reconcile rather than issuing another possibly duplicate POST.
            await customStatement(
              "UPDATE sync_jobs SET publication_attempt_source = "
              "COALESCE((SELECT notion_summaries_data_source_id FROM settings_records WHERE id=1), '') "
              "WHERE notion_page_id IS NULL AND summary_replacement_json IS NULL "
              "AND (status='publishing' OR (summary_json IS NOT NULL AND "
              "status IN ('failed_retryable','failed_terminal') AND last_error_type LIKE 'Notion.%'))",
            );
          }
        }
        if (from < 12) {
          // Additive and empty: never infer a paired owner or seed from imported
          // cache on migration. An explicitly verified owner initializes later.
          await migrator.createTable(academicSnapshotCheckpoints);
        }
        if (from < 13) {
          // Add ordering metadata only. Table creation and first marker share
          // a transaction. If an interrupted version update left the table,
          // preserve it, including missing/malformed/pending state; never seed
          // again merely because the previous version marker is still present.
          if (!await _hasLocalTransitionTable()) {
            await migrator.createTable(localAcademicTransitions);
            await _createIdleTransitionMarker();
          }
        }
      });
    },
  );

  /// Keep the full ordered historical DDL/data chain, additive journal seed,
  /// and physical SQLite version in one commit. Drift 2.36's native dynamic
  /// version delegate repeats the target marker after this callback returns;
  /// a crash before that repeat must not leave the old marker with new DDL.
  Future<void> _migrateAtomically(
    int expectedVersion,
    int targetVersion,
    Future<void> Function() migrate,
  ) => transaction(() async {
    if (expectedVersion < 0 ||
        expectedVersion >= targetVersion ||
        targetVersion > 0x7fffffff) {
      throw StateError('Unsupported ClassSync database version.');
    }
    final physical = await _physicalSchemaVersion();
    // Another current-version connection may have opened first. Check again
    // inside the write transaction, not just Drift's pre-transaction version.
    if (physical == targetVersion) return;
    if (physical != expectedVersion) {
      throw StateError('The database version changed during migration.');
    }
    await migrate();
    await customStatement('PRAGMA user_version = $targetVersion');
    if (await _physicalSchemaVersion() != targetVersion) {
      throw StateError('Could not commit the database version.');
    }
  });

  Future<int> _physicalSchemaVersion() async {
    final version = (await customSelect(
      'PRAGMA user_version',
    ).getSingle()).data['user_version'];
    if (version is! int) throw StateError('Invalid database version.');
    return version;
  }

  Future<bool> _hasLocalTransitionTable() async =>
      await customSelect(
        "SELECT 1 FROM sqlite_master WHERE name = 'local_academic_transitions' LIMIT 1",
      ).getSingleOrNull() !=
      null;

  Future<void> _createIdleTransitionMarker() async {
    await into(
      localAcademicTransitions,
    ).insert(LocalAcademicTransitionsCompanion.insert(epoch: 0, phase: 0));
  }

  static const _maxAcademicSequence = 9007199254740991;

  Future<AcademicSnapshotCheckpointRow?> _ownedAcademicCheckpoint(
    String accountId,
  ) async {
    // Validate identity before reading the checkpoint. The pairing owner still
    // must be checked against the secure store by the calling service.
    AcademicSnapshot.empty(accountId);
    final row = await (select(
      academicSnapshotCheckpoints,
    )..where((row) => row.id.equals(1))).getSingleOrNull();
    if (row != null && row.ownerAccountId != accountId) {
      throw const FormatException(
        'The local academic checkpoint belongs to another account.',
      );
    }
    return row;
  }

  AcademicSyncCheckpoint _decodeAcademicCheckpoint(
    AcademicSnapshotCheckpointRow row,
  ) {
    if (row.generation < 0 ||
        row.generation > _maxAcademicSequence ||
        row.confirmedRevision < 0 ||
        row.confirmedRevision > _maxAcademicSequence ||
        (row.confirmedRevision == 0 && row.remoteFingerprint != null) ||
        (row.confirmedRevision > 0 &&
            (row.remoteFingerprint?.length != 64 ||
                !RegExp(
                  r'^[0-9a-f]{64}$',
                ).hasMatch(row.remoteFingerprint ?? '')))) {
      throw const FormatException(
        'Invalid saved academic checkpoint metadata.',
      );
    }
    if (row.writerId.length != 36 ||
        !RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(row.writerId)) {
      throw const FormatException('Invalid saved academic writer identity.');
    }
    return AcademicSyncCheckpoint(
      writerId: row.writerId,
      snapshot: AcademicSnapshot.decode(
        row.snapshotJson,
        expectedAccountId: row.ownerAccountId,
      ),
      confirmedRevision: row.confirmedRevision,
      generation: row.generation,
      remoteFingerprint: row.remoteFingerprint,
    );
  }

  /// Block legacy manual writers once a durable causal checkpoint exists.
  /// Must be used in the same transaction as the legacy write.
  Future<void> guardLegacyManualAcademicWrite() async {
    final row = await (select(
      academicSnapshotCheckpoints,
    )..where((row) => row.id.equals(1))).getSingleOrNull();
    if (row != null) {
      throw const FormatException(
        'Manage manual records in the academic workspace.',
      );
    }
  }

  Future<AcademicSyncCheckpoint?> readAcademicCheckpoint(
    String accountId,
  ) async {
    final row = await _ownedAcademicCheckpoint(accountId);
    return row == null ? null : _decodeAcademicCheckpoint(row);
  }

  /// Explicit initialization after the caller has verified the secure pairing
  /// owner. A fresh writer is generated and the optional local-only migration
  /// seed is committed in the same transaction. On retry never reseed/reset.
  Future<AcademicSyncCheckpoint> initializeAcademicCheckpoint({
    required String accountId,
    required AcademicSnapshot Function(String writerId) seed,
  }) => transaction(() async {
    final existing = await _ownedAcademicCheckpoint(accountId);
    if (existing != null) return _decodeAcademicCheckpoint(existing);
    final writer = const Uuid().v4();
    final snapshot = seed(writer);
    if (snapshot.accountId != accountId ||
        snapshot.clock.keys.any((key) => key != writer)) {
      throw const FormatException('Invalid local academic migration seed.');
    }
    final encoded = snapshot.encode();
    await into(academicSnapshotCheckpoints).insert(
      AcademicSnapshotCheckpointsCompanion.insert(
        ownerAccountId: accountId,
        writerId: writer,
        snapshotJson: encoded,
      ),
    );
    return AcademicSyncCheckpoint(
      writerId: writer,
      snapshot: snapshot,
      confirmedRevision: 0,
      generation: 0,
    );
  });

  /// Build a local mutation inside the transaction, from the latest persisted
  /// causal clock and identity. The generation guards stale UI actions. Actual
  /// UI materialization must share this transaction when the service is wired.
  Future<AcademicSyncCheckpoint> mutateAcademicCheckpoint({
    required String accountId,
    required int expectedGeneration,
    required AcademicSnapshot Function(
      AcademicSnapshot current,
      String writerId,
    )
    mutate,
  }) => transaction(() async {
    final row = await _ownedAcademicCheckpoint(accountId);
    if (row == null) {
      throw const FormatException('Academic checkpoint is not initialized.');
    }
    final current = _decodeAcademicCheckpoint(row);
    if (current.generation != expectedGeneration) {
      throw const FormatException(
        'The academic record changed. Reopen it before editing.',
      );
    }
    final next = mutate(current.snapshot, current.writerId);
    final encoded = next.encode();
    if (encoded == current.snapshot.encode()) return current;
    final before = current.snapshot.clock;
    final after = next.clock;
    final writer = current.writerId;
    if (next.accountId != accountId ||
        after[writer] != (before[writer] ?? 0) + 1 ||
        {...before.keys, ...after.keys}
            .where((key) => key != writer)
            .any((key) => before[key] != after[key]) ||
        next.merge(current.snapshot).encode() != encoded) {
      throw const FormatException(
        'Academic mutation would discard data or reuse a sequence.',
      );
    }
    return _persistAcademicCheckpoint(
      row,
      next,
      row.confirmedRevision,
      row.remoteFingerprint,
    );
  });

  /// A validated remote read or confirmed upload receipt never replaces local
  /// pending edits. Older revisions and different contents at a previously
  /// confirmed revision are rejected. A future remote counter for this local
  /// writer implies an older restored DB or reused identity; fail closed until
  /// explicit recovery allocates a fresh writer instead of reusing it.
  Future<AcademicSyncCheckpoint> mergeObservedAcademicCheckpoint({
    required String accountId,
    required int revision,
    required AcademicSnapshot remote,
  }) => transaction(() async {
    final row = await _ownedAcademicCheckpoint(accountId);
    if (row == null) {
      throw const FormatException('Academic checkpoint is not initialized.');
    }
    final current = _decodeAcademicCheckpoint(row);
    if (remote.accountId != accountId ||
        revision < row.confirmedRevision ||
        revision > _maxAcademicSequence ||
        (revision == 0 &&
            (remote.records.isNotEmpty || remote.clock.isNotEmpty))) {
      throw const FormatException(
        'Remote academic revision is invalid or older than the saved checkpoint.',
      );
    }
    final digest = revision == 0
        ? null
        : sha256.convert(utf8.encode(remote.encode())).toString();
    if (revision == row.confirmedRevision && digest != row.remoteFingerprint) {
      throw const FormatException(
        'Conflicting data for the same academic revision.',
      );
    }
    if ((remote.clock[current.writerId] ?? 0) >
        (current.snapshot.clock[current.writerId] ?? 0)) {
      throw const FormatException(
        'Academic writer sequence is ahead of this restored device. Recovery is required.',
      );
    }
    final merged = current.snapshot.merge(remote);
    if (merged.encode() == current.snapshot.encode() &&
        revision == row.confirmedRevision) {
      return current;
    }
    return _persistAcademicCheckpoint(row, merged, revision, digest);
  });

  /// A validated restore must adopt a fresh writer before edits. Keep the
  /// saved causal history and relay watermark; only the local writer/CAS
  /// identity changes. Not a way to forget data or recover across key changes.
  Future<AcademicSyncCheckpoint> renewAcademicWriterForRecovery({
    required String accountId,
    required AcademicSyncCheckpoint expected,
  }) => transaction(() async {
    final row = await _ownedAcademicCheckpoint(accountId);
    if (row == null) {
      throw const FormatException('Academic checkpoint is not initialized.');
    }
    final current = _decodeAcademicCheckpoint(row);
    if (expected.snapshot.accountId != accountId ||
        current.writerId != expected.writerId ||
        current.generation != expected.generation ||
        current.confirmedRevision != expected.confirmedRevision ||
        current.remoteFingerprint != expected.remoteFingerprint ||
        current.snapshot.encode() != expected.snapshot.encode()) {
      throw const FormatException(
        'The restored academic workspace changed. Review it again.',
      );
    }
    if (current.snapshot.clock.length >= AcademicSnapshot.maxWriters) {
      throw const FormatException(
        'Academic history reached its writer limit. Local records were kept.',
      );
    }
    final writer = const Uuid().v4();
    if (writer == current.writerId ||
        current.snapshot.clock.containsKey(writer)) {
      throw const FormatException('Could not allocate a new academic writer.');
    }
    return _persistAcademicCheckpoint(
      row,
      current.snapshot,
      current.confirmedRevision,
      current.remoteFingerprint,
      replacementWriterId: writer,
    );
  });

  Future<AcademicSyncCheckpoint> _persistAcademicCheckpoint(
    AcademicSnapshotCheckpointRow previous,
    AcademicSnapshot snapshot,
    int revision,
    String? remoteFingerprint, {
    String? replacementWriterId,
  }) async {
    final nextGeneration = previous.generation + 1;
    if (nextGeneration > _maxAcademicSequence) {
      throw const FormatException('Academic checkpoint generation exhausted.');
    }
    final updated =
        await (update(academicSnapshotCheckpoints)..where(
              (row) =>
                  row.id.equals(1) &
                  row.ownerAccountId.equals(previous.ownerAccountId) &
                  row.writerId.equals(previous.writerId) &
                  row.generation.equals(previous.generation),
            ))
            .write(
              AcademicSnapshotCheckpointsCompanion(
                writerId: replacementWriterId == null
                    ? const Value.absent()
                    : Value(replacementWriterId),
                snapshotJson: Value(snapshot.encode()),
                confirmedRevision: Value(revision),
                remoteFingerprint: Value(remoteFingerprint),
                generation: Value(nextGeneration),
              ),
            );
    if (updated != 1) {
      throw const FormatException(
        'Academic checkpoint changed. Retry from the saved state.',
      );
    }
    return AcademicSyncCheckpoint(
      writerId: replacementWriterId ?? previous.writerId,
      snapshot: snapshot,
      confirmedRevision: revision,
      generation: nextGeneration,
      remoteFingerprint: remoteFingerprint,
    );
  }

  Future<void> initialize() async {
    final existing = await (select(
      settingsRecords,
    )..where((row) => row.id.equals(1))).getSingleOrNull();
    if (existing == null) await saveSettings(AppSettings.defaults);
  }

  Stream<AppSettings> watchSettings() =>
      (select(
        settingsRecords,
      )..where((row) => row.id.equals(1))).watchSingleOrNull().map(
        (row) => row == null ? AppSettings.defaults : _settingsFromRow(row),
      );

  Future<AppSettings> readSettings() async {
    final row = await (select(
      settingsRecords,
    )..where((row) => row.id.equals(1))).getSingleOrNull();
    return row == null ? AppSettings.defaults : _settingsFromRow(row);
  }

  bool get _desktopAutomationAtTopLevel {
    // Drift 2.36 resolves a different engine inside a transaction/exclusive
    // callback. A nested savepoint is not a committed view or durable write.
    // ignore: invalid_use_of_internal_member
    return identical(resolvedEngine, this);
  }

  /// Capture the displayed flag and relevant eligibility/identity values from
  /// one physical SQLite snapshot. Do not synthesize defaults for an empty
  /// profile or normalize raw mappings and markers before comparing them.
  Future<DesktopAutomationIntent?> readDesktopAutomationIntent() async {
    if (!_desktopAutomationAtTopLevel || _desktopAutomationApplying) {
      return null;
    }
    final generation = _desktopAutomationGeneration;
    final scope = await _readDesktopAutomationScope();
    if (scope == null ||
        _desktopAutomationApplying ||
        !identical(generation, _desktopAutomationGeneration)) {
      return null;
    }
    return DesktopAutomationIntent._(this, scope, generation);
  }

  /// Apply the explicit inverse of the *displayed* flag, not a toggle of
  /// whichever state happens to be current. Compare and patch in one SQLite
  /// transaction; the existing settings stream observes the one-column update.
  Future<bool> applyDesktopAutomationIntent(
    DesktopAutomationIntent intent,
  ) async {
    if (!_desktopAutomationAtTopLevel ||
        !identical(intent._database, this) ||
        intent._used) {
      return false;
    }
    intent._used = true;
    if (_desktopAutomationApplying ||
        !identical(intent._generation, _desktopAutomationGeneration)) {
      return false;
    }
    // Serialize only tray intents in this DB instance. Advance generation
    // *after* a successful transaction, preventing an old untouched action
    // from becoming valid again after two earlier accepted tray toggles.
    _desktopAutomationApplying = true;
    try {
      final applied = await transaction(() async {
        final current = await _readDesktopAutomationScope();
        if (current != intent._scope) return false;
        final updated =
            await (update(
              settingsRecords,
            )..where((row) => row.id.equals(1))).write(
              SettingsRecordsCompanion(
                automaticSync: Value(!intent.automaticSync),
              ),
            );
        return updated == 1;
      });
      if (applied) _desktopAutomationGeneration = Object();
      return applied;
    } finally {
      _desktopAutomationApplying = false;
    }
  }

  Future<_DesktopAutomationScope?> _readDesktopAutomationScope() async {
    // All values are read in one SELECT. Exact types and bounded singleton
    // counts reject malformed or ambiguous rows. The account epoch denotes
    // an academic-source change, not the credential-store account identity.
    // The optional checkpoint marker is only a persisted ownership hint.
    final row = await customSelect(
      '''
      SELECT s.automatic_sync, s.academic_integrations_enabled,
        CASE WHEN s.relay_base_url IS NOT NULL
          THEN hex(s.relay_base_url) END AS relay,
        CASE WHEN s.notion_subjects_data_source_id IS NOT NULL
          THEN hex(s.notion_subjects_data_source_id) END AS subjects,
        CASE WHEN s.notion_summaries_data_source_id IS NOT NULL
          THEN hex(s.notion_summaries_data_source_id) END AS summaries,
        CASE WHEN c.id IS NOT NULL
          THEN hex(c.owner_account_id) END AS checkpoint_owner,
        e.cursor_at AS academic_epoch
      FROM settings_records s
      LEFT JOIN academic_snapshot_checkpoints c ON c.id = 1
      LEFT JOIN sync_cursors e ON e.source = 'account_epoch_academic'
      WHERE s.id = 1
        AND (SELECT count(*) FROM (SELECT id FROM settings_records LIMIT 2)) = 1
        AND typeof(s.setup_complete) = 'integer' AND s.setup_complete = 1
        AND typeof(s.automatic_sync) = 'integer' AND s.automatic_sync IN (0, 1)
        AND typeof(s.academic_integrations_enabled) = 'integer'
        AND s.academic_integrations_enabled IN (0, 1)
        AND typeof(s.relay_base_url) IN ('null', 'text')
        AND typeof(s.notion_subjects_data_source_id) IN ('null', 'text')
        AND typeof(s.notion_summaries_data_source_id) IN ('null', 'text')
        AND (SELECT count(*) FROM
          (SELECT id FROM academic_snapshot_checkpoints LIMIT 2))
          = CASE WHEN c.id IS NULL THEN 0 ELSE 1 END
        AND (c.id IS NULL OR typeof(c.owner_account_id) = 'text')
        AND NOT EXISTS(SELECT 1 FROM sync_cursors
          WHERE source = CAST('account_epoch_academic' AS BLOB))
        AND (e.source IS NULL OR (typeof(e.cursor_at) = 'integer'
          AND e.cursor_at BETWEEN 0 AND 8640000000000))
      ''',
      readsFrom: {settingsRecords, academicSnapshotCheckpoints, syncCursors},
    ).getSingleOrNull();
    if (row == null) return null;
    final relay = row.readNullable<String>('relay');
    final subjects = row.readNullable<String>('subjects');
    final summaries = row.readNullable<String>('summaries');
    final owner = row.readNullable<String>('checkpoint_owner');
    final academic = row.read<int>('academic_integrations_enabled') == 1;
    try {
      // Validate eligibility using the same two completed modes as AppSettings.
      // Keep original hex values for comparison, including exact UTF-8 bytes.
      final relayText = _desktopAutomationText(relay)?.trim();
      final subjectsText = _desktopAutomationText(subjects)?.trim();
      final summariesText = _desktopAutomationText(summaries)?.trim();
      final ownerText = _desktopAutomationText(owner);
      if (ownerText != null) {
        AcademicSnapshot.empty(ownerText);
      }
      final local =
          academic && relay == null && subjects == null && summaries == null;
      if (!local &&
          ((subjectsText?.isEmpty ?? true) ||
              (summariesText?.isEmpty ?? true))) {
        return null;
      }
      if (relayText != null && relayText.isNotEmpty) {
        final uri = Uri.tryParse(relayText);
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
          return null;
        }
      }
    } on FormatException {
      return null;
    }
    return (
      automaticSync: row.read<int>('automatic_sync') == 1,
      academicIntegrationsEnabled: academic,
      relay: relay,
      subjects: subjects,
      summaries: summaries,
      checkpointOwner: owner,
      academicEpoch: row.readNullable<int>('academic_epoch'),
    );
  }

  static String? _desktopAutomationText(String? hex) {
    if (hex == null) return null;
    // The prefix prevents the UTF-8 decoder from consuming a leading BOM.
    // Invalid UTF-8, BOM and NUL are not valid integration/owner identifiers.
    final value = utf8
        .decode([
          0x61,
          for (var index = 0; index < hex.length; index += 2)
            int.parse(hex.substring(index, index + 2), radix: 16),
        ])
        .substring(1);
    if (value.contains('\uFEFF') || value.contains('\u0000')) {
      throw const FormatException('Invalid automation scope.');
    }
    return value;
  }

  Future<void> saveSettings(AppSettings settings) {
    settings.validate();
    return into(settingsRecords).insertOnConflictUpdate(
      SettingsRecordsCompanion.insert(
        id: const Value(1),
        displayName: Value(settings.displayName),
        setupComplete: settings.setupComplete,
        automaticSync: settings.automaticSync,
        launchWithWindows: settings.launchWithWindows,
        startMinimized: Value(settings.startMinimized),
        syncOnLaunch: settings.syncOnLaunch,
        backgroundMobileSync: settings.backgroundMobileSync,
        notificationsEnabled: Value(settings.notificationsEnabled),
        pollingMinutes: settings.pollingMinutes,
        overlapHours: settings.overlapHours,
        workerCount: settings.workerCount,
        keepTranscripts: settings.keepTranscripts,
        cleanCompletedPayloads: settings.cleanCompletedPayloads,
        diagnosticsRetentionDays: settings.diagnosticsRetentionDays,
        useAiClassification: Value(settings.useAiClassification),
        academicIntegrationsEnabled: Value(
          settings.academicIntegrationsEnabled,
        ),
        classificationModel: settings.classificationModel,
        summaryModel: settings.summaryModel,
        autoClassifyThreshold: settings.autoClassifyThreshold,
        reviewThreshold: settings.reviewThreshold,
        summaryLanguage: settings.summaryLanguage,
        summaryDetail: settings.summaryDetail.name,
        notionMetadataEnabled: settings.notionMetadataEnabled,
        notionSubjectsDataSourceId: Value(settings.notionSubjectsDataSourceId),
        notionSummariesDataSourceId: Value(
          settings.notionSummariesDataSourceId,
        ),
        relayBaseUrl: Value(settings.relayBaseUrl),
      ),
    );
  }

  Stream<List<AcademicSubject>> watchActiveSubjects() =>
      (select(cachedSubjects)
            ..where((row) => row.status.lower().equals('in progress'))
            ..orderBy([(row) => OrderingTerm.asc(row.name)]))
          .watch()
          .map((rows) => rows.map(_subjectFromRow).toList());

  Stream<List<AcademicSubject>> watchSubjects() =>
      (select(cachedSubjects)..orderBy([(row) => OrderingTerm.asc(row.name)]))
          .watch()
          .map((rows) => rows.map(_subjectFromRow).toList());

  Future<List<AcademicSubject>> readSubjects() async =>
      (await (select(
            cachedSubjects,
          )..orderBy([(row) => OrderingTerm.asc(row.name)])).get())
          .map(_subjectFromRow)
          .toList();

  Future<List<AcademicSubject>> readActiveSubjects() async =>
      (await (select(cachedSubjects)
                ..where((row) => row.status.lower().equals('in progress'))
                ..orderBy([(row) => OrderingTerm.asc(row.name)]))
              .get())
          .map(_subjectFromRow)
          .toList();

  Future<void> replaceSubjects(List<AcademicSubject> subjects) =>
      transaction(() async {
        await delete(cachedSubjects).go();
        await batch((batch) {
          batch.insertAll(
            cachedSubjects,
            subjects
                .map(
                  (subject) => CachedSubjectsCompanion.insert(
                    notionId: subject.notionId,
                    name: subject.name,
                    year: subject.year,
                    semester: subject.semester,
                    status: subject.status,
                    notionUrl: Value(subject.notionUrl),
                    aliasesJson: Value(jsonEncode(subject.aliases)),
                    professorsJson: Value(jsonEncode(subject.professors)),
                    scheduleHintsJson: Value(jsonEncode(subject.scheduleHints)),
                    lastSyncedAt: subject.lastSyncedAt,
                  ),
                )
                .toList(),
            mode: InsertMode.insertOrReplace,
          );
        });
      });

  // An evaluation reminder applies to an actual physical row as presented,
  // not a reconstructed payload from a different account. The tag is private
  // to this DB instance and process; it never enters the row or public model.
  final _evaluationPresentationEpochs = Expando<int>();

  int? evaluationReminderPresentationEpoch(AcademicRecord row) =>
      _evaluationPresentationEpochs[row];

  JoinedSelectStatement<HasResultSet, dynamic> _academicRowsWithEpoch() =>
      select(academicCacheRecords).join([
        leftOuterJoin(syncCursors, syncCursors.source.equals(_epochKey)),
      ]);

  AcademicRecord _academicRecordWithEpoch(TypedResult result) {
    final physical = result.readTable(academicCacheRecords);
    final row = _academicRecordFromRow(physical);
    if (physical.kind == AcademicRecordKind.evaluation.name) {
      _evaluationPresentationEpochs[row] =
          result
              .readTableOrNull(syncCursors)
              ?.cursorAt
              .millisecondsSinceEpoch ??
          0;
    }
    return row;
  }

  Stream<List<AcademicRecord>> watchAcademicRecords({
    Set<AcademicRecordKind>? kinds,
  }) {
    if (kinds == null ||
        kinds.isEmpty ||
        kinds.contains(AcademicRecordKind.evaluation)) {
      // The physical row and the account epoch come from the SAME SQLite
      // SELECT snapshot, including the first owner-less epoch (0). A later
      // asynchronous cursor read could wrongly tag a prior owner's row.
      final query = _academicRowsWithEpoch()
        ..orderBy([
          OrderingTerm.asc(academicCacheRecords.startsAt),
          OrderingTerm.asc(academicCacheRecords.title),
        ]);
      if (kinds != null && kinds.isNotEmpty) {
        query.where(
          academicCacheRecords.kind.isIn(kinds.map((item) => item.name)),
        );
      }
      return query.watch().map(
        (rows) => rows.map(_academicRecordWithEpoch).toList(),
      );
    }
    final query = select(academicCacheRecords)
      ..orderBy([
        (row) => OrderingTerm.asc(row.startsAt),
        (row) => OrderingTerm.asc(row.title),
      ]);
    query.where((row) => row.kind.isIn(kinds.map((item) => item.name)));
    return query.watch().map(
      (rows) => rows.map(_academicRecordFromRow).toList(),
    );
  }

  Future<List<AcademicRecord>> readAcademicRecords({
    AcademicSource? source,
    AcademicRecordKind? kind,
  }) async {
    if (kind == null || kind == AcademicRecordKind.evaluation) {
      final query = _academicRowsWithEpoch();
      if (source != null) {
        query.where(academicCacheRecords.source.equals(source.name));
      }
      if (kind != null) {
        query.where(academicCacheRecords.kind.equals(kind.name));
      }
      return (await query.get()).map(_academicRecordWithEpoch).toList();
    }
    final query = select(academicCacheRecords);
    if (source != null) query.where((row) => row.source.equals(source.name));
    query.where((row) => row.kind.equals(kind.name));
    return (await query.get()).map(_academicRecordFromRow).toList();
  }

  Future<AcademicRecord?> readAcademicRecord(String key) async =>
      (await (_academicRowsWithEpoch()
                ..where(academicCacheRecords.recordKey.equals(key)))
              .getSingleOrNull())
          ?.let(_academicRecordWithEpoch);

  /// A mutation must match the persisted source and kind literally. The
  /// display decoder's fallback for unknown enum strings is not write authority.
  Future<AcademicRecord?> readAcademicRecordWithIdentity(
    String key, {
    required AcademicSource source,
    required AcademicRecordKind kind,
  }) async {
    if (kind == AcademicRecordKind.evaluation) {
      return (await (_academicRowsWithEpoch()..where(
                academicCacheRecords.recordKey.equals(key) &
                    academicCacheRecords.source.equals(source.name) &
                    academicCacheRecords.kind.equals(kind.name),
              ))
              .getSingleOrNull())
          ?.let(_academicRecordWithEpoch);
    }
    return (await (select(academicCacheRecords)..where(
              (row) =>
                  row.recordKey.equals(key) &
                  row.source.equals(source.name) &
                  row.kind.equals(kind.name),
            ))
            .getSingleOrNull())
        ?.let(_academicRecordFromRow);
  }

  // Background isolates can keep a network request alive across a foreground
  // account switch. Never let an old request reinsert rows or mark them fresh.
  static final _academicEpochScope = Object();
  static const _epochKey = 'account_epoch_academic';
  Future<int> _academicEpoch() async =>
      (await readCursor(_epochKey))?.millisecondsSinceEpoch ?? 0;
  Future<T> withAcademicAccountEpoch<T>(Future<T> Function() work) async {
    final epoch = await _academicEpoch();
    return runZoned(work, zoneValues: {_academicEpochScope: epoch});
  }

  Future<void> _ensureAcademicEpoch() async {
    final epoch = Zone.current[_academicEpochScope];
    if (epoch != null && epoch != await _academicEpoch()) {
      throw StateError('The academic account changed during refresh.');
    }
  }

  Future<void> replaceAcademicRecords({
    required AcademicSource source,
    required AcademicRecordKind kind,
    required List<AcademicRecord> records,
  }) => transaction(() async {
    await _ensureAcademicEpoch();
    final existingRows =
        await (select(academicCacheRecords)..where(
              (row) =>
                  row.source.equals(source.name) & row.kind.equals(kind.name),
            ))
            .get();
    final existing = {for (final row in existingRows) row.recordKey: row};
    final incomingKeys = records.map((item) => item.key).toSet();
    for (final record in records) {
      final old = existing[record.key];
      final payload = _preserveLocalAcademicFields(
        old == null
            ? null
            : jsonDecode(old.payloadJson) as Map<String, dynamic>,
        record.payload,
      );
      final fingerprint = jsonEncode(_canonicalJson(payload));
      final changedFields = old == null || old.fingerprint == fingerprint
          ? const <String>[]
          : _changedAcademicFields(
              jsonDecode(old.payloadJson) as Map<String, dynamic>,
              payload,
            );
      final changedAt = changedFields.isEmpty
          ? old?.lastChangedAt
          : DateTime.now().toUtc();
      if (old != null && changedFields.isNotEmpty) {
        await into(academicChangeRecords).insert(
          AcademicChangeRecordsCompanion.insert(
            recordKey: record.key,
            kind: kind.name,
            previousPayloadJson: old.payloadJson,
            changedFieldsJson: jsonEncode(changedFields),
            changedAt: changedAt!,
          ),
        );
      }
      await into(academicCacheRecords).insertOnConflictUpdate(
        AcademicCacheRecordsCompanion.insert(
          recordKey: record.key,
          source: source.name,
          kind: kind.name,
          externalId: record.externalId,
          subjectId: Value(record.subjectId),
          title: record.title,
          startsAt: Value(record.startsAt),
          endsAt: Value(record.endsAt),
          payloadJson: jsonEncode(payload),
          fingerprint: fingerprint,
          changedFieldsJson: Value(jsonEncode(changedFields)),
          lastChangedAt: Value(changedAt),
          syncedAt: record.syncedAt,
        ),
      );
    }
    for (final old in existingRows) {
      if (!incomingKeys.contains(old.recordKey)) {
        await (delete(
          academicCacheRecords,
        )..where((row) => row.recordKey.equals(old.recordKey))).go();
      }
    }
  });

  Future<void> upsertAcademicRecord(AcademicRecord record) =>
      transaction(() async {
        await _ensureAcademicEpoch();
        final old = await readAcademicRecord(record.key);
        final payload = record.payload;
        final changedFields = old == null
            ? const <String>[]
            : _changedAcademicFields(old.payload, payload);
        final changedAt = changedFields.isEmpty
            ? old?.lastChangedAt
            : DateTime.now().toUtc();
        if (old != null && changedFields.isNotEmpty) {
          await into(academicChangeRecords).insert(
            AcademicChangeRecordsCompanion.insert(
              recordKey: record.key,
              kind: record.kind.name,
              previousPayloadJson: jsonEncode(old.payload),
              changedFieldsJson: jsonEncode(changedFields),
              changedAt: changedAt!,
            ),
          );
        }
        await into(academicCacheRecords).insertOnConflictUpdate(
          AcademicCacheRecordsCompanion.insert(
            recordKey: record.key,
            source: record.source.name,
            kind: record.kind.name,
            externalId: record.externalId,
            subjectId: Value(record.subjectId),
            title: record.title,
            startsAt: Value(record.startsAt),
            endsAt: Value(record.endsAt),
            payloadJson: jsonEncode(payload),
            fingerprint: jsonEncode(_canonicalJson(payload)),
            changedFieldsJson: Value(jsonEncode(changedFields)),
            lastChangedAt: Value(changedAt),
            syncedAt: record.syncedAt,
          ),
        );
      });

  // Drop only private imported material for the changed source. Historical
  // payloads for already-removed rows must not survive an identity change.
  Future<void> clearAcademicSourceCache({required bool portal}) =>
      transaction(() async {
        final nextEpoch = DateTime.fromMillisecondsSinceEpoch(
          await _academicEpoch() + 1000,
          isUtc: true,
        );
        await saveCursor(_epochKey, nextEpoch);
        final sources = portal ? ['portal', 'fuc'] : ['moodle'];
        for (final source in sources) {
          await (delete(
            academicChangeRecords,
          )..where((row) => row.recordKey.like('$source:%'))).go();
        }
        await (delete(
          academicCacheRecords,
        )..where((row) => row.source.isIn(sources))).go();
        final cursors = await select(syncCursors).get();
        for (final cursor in cursors) {
          final name = cursor.source;
          final moodle =
              name == 'moodle_academic' ||
              name.endsWith('_moodle') ||
              name.endsWith('_courses');
          if (portal ? name.startsWith('academic_') && !moodle : moodle) {
            await clearCursor(name);
          }
        }
      });

  Future<void> clearCursor(String source) => transaction(() async {
    await _ensureAcademicEpoch();
    await (delete(syncCursors)..where((row) => row.source.equals(source))).go();
  });

  Future<void> deleteAcademicRecord(String key) => (delete(
    academicCacheRecords,
  )..where((row) => row.recordKey.equals(key))).go();

  Stream<List<AcademicChangeRow>> watchAcademicChanges({int limit = 100}) =>
      (select(academicChangeRecords)
            ..orderBy([(row) => OrderingTerm.desc(row.changedAt)])
            ..limit(limit))
          .watch();

  Stream<List<SyncJob>> watchJobs() =>
      (select(syncJobs)..orderBy([(row) => OrderingTerm.desc(row.updatedAt)]))
          .watch()
          .map((rows) => rows.map(_jobFromRow).toList());

  Future<List<SyncJob>> readJobs() async =>
      (await (select(
            syncJobs,
          )..orderBy([(row) => OrderingTerm.desc(row.updatedAt)])).get())
          .map(_jobFromRow)
          .toList();

  Future<SyncJob?> readJobByFirefliesId(String firefliesId) async =>
      (await (select(syncJobs)
                ..where((row) => row.firefliesId.equals(firefliesId)))
              .getSingleOrNull())
          ?.let(_jobFromRow);

  Future<SyncJob?> readJob(String id) async => (await (select(
    syncJobs,
  )..where((row) => row.id.equals(id))).getSingleOrNull())?.let(_jobFromRow);

  Future<void> setJobSourceType(String id, String sourceType) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        SyncJobsCompanion(
          sourceType: Value(sourceType),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

  Stream<SyncJob?> watchJob(String id) =>
      (select(syncJobs)..where((row) => row.id.equals(id)))
          .watchSingleOrNull()
          .map((row) => row?.let(_jobFromRow));

  Future<bool> discoverJob({
    required String id,
    required String firefliesId,
    required String title,
    required DateTime meetingDate,
    String? firefliesUrl,
    String sourceType = 'fireflies',
  }) async {
    final now = DateTime.now().toUtc();
    final existing = await (select(
      syncJobs,
    )..where((row) => row.firefliesId.equals(firefliesId))).getSingleOrNull();
    if (existing != null) {
      if (existing.status == SyncJobStatus.ignored.wireName) {
        final latestEvent =
            await (select(jobEvents)
                  ..where((row) => row.jobId.equals(existing.id))
                  ..orderBy([
                    (row) => OrderingTerm.desc(row.createdAt),
                    (row) => OrderingTerm.desc(row.id),
                  ])
                  ..limit(1))
                .getSingleOrNull();
        if (latestEvent?.message ==
            'Gemini classified recording as not a lecture') {
          await (update(
            syncJobs,
          )..where((row) => row.id.equals(existing.id))).write(
            SyncJobsCompanion(
              meetingTitle: Value(title),
              meetingDate: Value(meetingDate),
              firefliesUrl: Value(firefliesUrl ?? existing.firefliesUrl),
              status: Value(SyncJobStatus.needsReview.wireName),
              sourceType: Value(sourceType),
              nextRetryAt: const Value(null),
              lastErrorType: const Value(null),
              lastErrorMessage: const Value(null),
              completedAt: const Value(null),
              leaseOwner: const Value(null),
              leaseExpiresAt: const Value(null),
              updatedAt: Value(now),
            ),
          );
          await addJobEvent(
            existing.id,
            SyncJobStatus.needsReview,
            'Recovered automatic non-lecture classification for review',
          );
          return true;
        }
      }
      return false;
    }
    await into(syncJobs).insert(
      SyncJobsCompanion.insert(
        id: id,
        firefliesId: firefliesId,
        meetingTitle: title,
        meetingDate: meetingDate,
        firefliesUrl: Value(firefliesUrl),
        sourceType: Value(sourceType),
        discoveredAt: now,
        updatedAt: now,
      ),
      mode: InsertMode.insertOrIgnore,
    );
    final created = await (select(
      syncJobs,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    if (created == null) return false;
    await addJobEvent(id, SyncJobStatus.discovered, 'Transcript discovered');
    return true;
  }

  Future<void> mergeSyncedJob(SyncJob remote) => transaction(() async {
    var local = await readJobByFirefliesId(remote.firefliesId);
    final isNew = local == null;
    if (local == null) {
      await discoverJob(
        id: remote.id,
        firefliesId: remote.firefliesId,
        title: remote.title,
        meetingDate: remote.meetingDate,
        firefliesUrl: remote.firefliesUrl,
        sourceType: remote.sourceType,
      );
      local = await readJobByFirefliesId(remote.firefliesId);
    }
    if (local == null ||
        local.summaryReplacementJson != null ||
        local.publicationAttemptSource != null) {
      return;
    }
    if (local.leaseOwner != null &&
        local.leaseExpiresAt?.isAfter(DateTime.now().toUtc()) == true) {
      return;
    }
    if (!isNew && !remote.updatedAt.isAfter(local.updatedAt)) return;
    final previousStatus = local.status;
    final changedPage =
        remote.notionPageId != null &&
        local.notionPageId != null &&
        notionPageIdentity(remote.notionPageId!) !=
            notionPageIdentity(local.notionPageId!);
    final clearRemoteError = const {
      SyncJobStatus.success,
      SyncJobStatus.duplicate,
      SyncJobStatus.ignored,
    }.contains(remote.status);
    await (update(syncJobs)..where((row) => row.id.equals(local!.id))).write(
      SyncJobsCompanion(
        meetingTitle: Value(remote.title),
        meetingDate: Value(remote.meetingDate),
        firefliesUrl: Value(remote.firefliesUrl),
        status: Value(remote.status.wireName),
        sourceType: Value(remote.sourceType),
        subjectId: Value(remote.subjectId),
        subjectName: Value(remote.subjectName),
        classificationConfidence: Value(remote.classificationConfidence),
        summaryTitle: Value(remote.summaryTitle),
        summaryJson: changedPage ? const Value(null) : const Value.absent(),
        notionPageId: Value(remote.notionPageId ?? local.notionPageId),
        notionUrl: Value(
          remote.notionPageId == null ||
                  remote.notionPageId == local.notionPageId
              ? remote.notionUrl ?? local.notionUrl
              : remote.notionUrl,
        ),
        attemptCount: Value(remote.attemptCount),
        nextRetryAt: Value(remote.nextRetryAt),
        lastErrorType: Value(clearRemoteError ? null : remote.lastErrorType),
        lastErrorMessage: Value(
          clearRemoteError ? null : remote.lastErrorMessage,
        ),
        startedAt: Value(remote.startedAt),
        updatedAt: Value(remote.updatedAt),
        completedAt: Value(remote.completedAt),
        leaseOwner: const Value(null),
        leaseExpiresAt: const Value(null),
      ),
    );
    if (remote.status != previousStatus) {
      await addJobEvent(
        local.id,
        remote.status,
        'Status synced from another device: ${_remoteStatusLabel(remote.status)}',
      );
    }
  });

  Future<List<SyncJob>> claimRunnableJobs({
    required String owner,
    int limit = 50,
    Duration leaseDuration = const Duration(minutes: 30),
  }) => transaction(() async {
    final now = DateTime.now().toUtc();
    final statuses = [
      SyncJobStatus.discovered.wireName,
      SyncJobStatus.queued.wireName,
      SyncJobStatus.failedRetryable.wireName,
    ];
    final processing = SyncJobStatus.values
        .where((status) => status.isProcessing)
        .map((status) => status.wireName)
        .toList();
    final query = select(syncJobs)
      ..where(
        (row) =>
            ((row.status.isIn(statuses) &
                    (row.nextRetryAt.isNull() |
                        row.nextRetryAt.isSmallerOrEqualValue(now))) |
                (row.status.isIn(processing) &
                    (row.leaseExpiresAt.isNull() |
                        row.leaseExpiresAt.isSmallerOrEqualValue(now)))) &
            (row.leaseOwner.isNull() |
                row.leaseExpiresAt.isNull() |
                row.leaseExpiresAt.isSmallerOrEqualValue(now)),
      )
      ..orderBy([(row) => OrderingTerm.asc(row.discoveredAt)])
      ..limit(limit.clamp(1, 100));
    final candidates = await query.get();
    final claimed = <SyncJob>[];
    for (final candidate in candidates) {
      final changed =
          await (update(syncJobs)..where(
                (row) =>
                    row.id.equals(candidate.id) &
                    (row.leaseOwner.isNull() |
                        row.leaseExpiresAt.isNull() |
                        row.leaseExpiresAt.isSmallerOrEqualValue(now)),
              ))
              .write(
                SyncJobsCompanion(
                  leaseOwner: Value(owner),
                  leaseExpiresAt: Value(now.add(leaseDuration)),
                  updatedAt: Value(now),
                ),
              );
      if (changed == 1) {
        final row = await (select(
          syncJobs,
        )..where((item) => item.id.equals(candidate.id))).getSingle();
        claimed.add(_jobFromRow(row));
      }
    }
    return claimed;
  });

  Future<bool> claimJob({
    required String id,
    required String owner,
    Duration leaseDuration = const Duration(minutes: 30),
  }) => transaction(() async {
    final now = DateTime.now().toUtc();
    final row = await (select(
      syncJobs,
    )..where((item) => item.id.equals(id))).getSingleOrNull();
    if (row == null) return false;
    final status = SyncJobStatus.fromWire(row.status);
    final runnable =
        status == SyncJobStatus.discovered ||
        status == SyncJobStatus.queued ||
        (status == SyncJobStatus.failedRetryable &&
            (row.nextRetryAt == null || !row.nextRetryAt!.isAfter(now))) ||
        (status.isProcessing &&
            (row.leaseExpiresAt == null || !row.leaseExpiresAt!.isAfter(now)));
    if (!runnable ||
        (row.leaseOwner != null &&
            row.leaseExpiresAt != null &&
            row.leaseExpiresAt!.isAfter(now))) {
      return false;
    }
    final changed =
        await (update(syncJobs)..where(
              (item) =>
                  item.id.equals(id) &
                  (item.leaseOwner.isNull() |
                      item.leaseExpiresAt.isNull() |
                      item.leaseExpiresAt.isSmallerOrEqualValue(now)),
            ))
            .write(
              SyncJobsCompanion(
                leaseOwner: Value(owner),
                leaseExpiresAt: Value(now.add(leaseDuration)),
                updatedAt: Value(now),
              ),
            );
    return changed == 1;
  });

  Future<bool> renewLease(
    String id,
    String owner, {
    Duration duration = const Duration(minutes: 30),
  }) async {
    final now = DateTime.now().toUtc();
    final changed =
        await (update(
              syncJobs,
            )..where((row) => row.id.equals(id) & row.leaseOwner.equals(owner)))
            .write(
              SyncJobsCompanion(
                leaseExpiresAt: Value(now.add(duration)),
                updatedAt: Value(now),
              ),
            );
    return changed == 1;
  }

  Future<void> releaseLease(String id, String owner) =>
      (update(syncJobs)
            ..where((row) => row.id.equals(id) & row.leaseOwner.equals(owner)))
          .write(
            const SyncJobsCompanion(
              leaseOwner: Value(null),
              leaseExpiresAt: Value(null),
            ),
          );

  Future<void> setJobStatus(
    String id,
    SyncJobStatus status,
    String message, {
    bool terminal = false,
  }) async {
    final now = DateTime.now().toUtc();
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      SyncJobsCompanion(
        status: Value(status.wireName),
        startedAt: status.isProcessing ? Value(now) : const Value.absent(),
        updatedAt: Value(now),
        completedAt: terminal ? Value(now) : const Value.absent(),
        nextRetryAt: const Value(null),
        lastErrorType: const Value(null),
        lastErrorMessage: const Value(null),
        leaseOwner: status.isProcessing || status == SyncJobStatus.queued
            ? const Value.absent()
            : const Value(null),
        leaseExpiresAt: status.isProcessing || status == SyncJobStatus.queued
            ? const Value.absent()
            : const Value(null),
      ),
    );
    await addJobEvent(id, status, message);
  }

  Future<void> saveTranscript(String id, LectureTranscript transcript) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        SyncJobsCompanion(
          meetingTitle: Value(transcript.title),
          meetingDate: Value(transcript.date),
          firefliesUrl: Value(transcript.firefliesUrl),
          transcriptJson: Value(transcript.toStoredJson()),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

  Future<void> saveClassification(String id, ClassificationResult result) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        SyncJobsCompanion(
          subjectId: Value(result.subjectId),
          subjectName: Value(result.subjectName),
          classificationConfidence: Value(result.confidence),
          classificationCandidatesJson: Value(jsonEncode(result.toJson())),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

  Future<void> prepareManualSubject(String id, AcademicSubject subject) async {
    final current = await readJob(id);
    if (current == null) return;
    final subjectChanged = current.subjectId != subject.notionId;
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      SyncJobsCompanion(
        subjectId: Value(subject.notionId),
        subjectName: Value(subject.name),
        classificationConfidence: const Value(null),
        classificationCandidatesJson: const Value(null),
        summaryTitle: subjectChanged ? const Value(null) : const Value.absent(),
        summaryJson: subjectChanged ? const Value(null) : const Value.absent(),
        summaryPartialsJson: subjectChanged
            ? const Value(null)
            : const Value.absent(),
        reprocessMode: subjectChanged && current.notionPageId != null
            ? const Value('replace')
            : const Value.absent(),
        status: Value(SyncJobStatus.queued.wireName),
        nextRetryAt: const Value(null),
        lastErrorType: const Value(null),
        lastErrorMessage: const Value(null),
        completedAt: const Value(null),
        leaseOwner: const Value(null),
        leaseExpiresAt: const Value(null),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    await addJobEvent(
      id,
      SyncJobStatus.queued,
      'Subject confirmed: ${subject.name}',
    );
  }

  Future<void> learnClassificationCorrection(
    String jobId,
    AcademicSubject subject,
  ) async {
    final job = await readJob(jobId);
    if (job == null) return;
    final pattern = job.title.trim().toLowerCase();
    if (pattern.isEmpty) return;
    await transaction(() async {
      await (delete(
        classificationCorrections,
      )..where((row) => row.titlePattern.equals(pattern))).go();
      await into(classificationCorrections).insert(
        ClassificationCorrectionsCompanion.insert(
          titlePattern: Value(
            pattern.length <= 120
                ? pattern
                : String.fromCharCodes(pattern.runes.take(120)),
          ),
          subjectId: subject.notionId,
          subjectName: subject.name,
          createdAt: DateTime.now().toUtc(),
        ),
      );
    });
  }

  Future<ClassificationCorrectionRow?> matchingCorrection(String title) =>
      (select(classificationCorrections)
            ..where(
              (row) => row.titlePattern.equals(title.trim().toLowerCase()),
            )
            ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
            ..limit(1))
          .getSingleOrNull();

  Stream<List<ClassificationCorrectionRow>> watchCorrections() => (select(
    classificationCorrections,
  )..orderBy([(row) => OrderingTerm.desc(row.createdAt)])).watch();

  Future<void> deleteCorrection(int id) => (delete(
    classificationCorrections,
  )..where((row) => row.id.equals(id))).go();

  Future<void> saveSummary(String id, LectureSummary summary) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        SyncJobsCompanion(
          summaryTitle: Value(summary.title),
          summaryJson: Value(summary.encode()),
          summaryPartialsJson: const Value(null),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

  Future<List<Map<String, dynamic>>> readSummaryPartials(String id) async {
    final row = await (select(
      syncJobs,
    )..where((item) => item.id.equals(id))).getSingleOrNull();
    final encoded = row?.summaryPartialsJson;
    if (encoded == null) return const [];
    return (jsonDecode(encoded) as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  Future<void> saveSummaryPartials(
    String id,
    List<Map<String, dynamic>> partials,
  ) => (update(syncJobs)..where((row) => row.id.equals(id))).write(
    SyncJobsCompanion(
      summaryPartialsJson: Value(jsonEncode(partials)),
      updatedAt: Value(DateTime.now().toUtc()),
    ),
  );

  Future<void> checkpointPublicationAttempt(String id, String? dataSourceId) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        SyncJobsCompanion(publicationAttemptSource: Value(dataSourceId)),
      );

  Future<void> deferContendedJob(String id, DateTime retryAt) async {
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      SyncJobsCompanion(
        status: Value(SyncJobStatus.queued.wireName),
        nextRetryAt: Value(retryAt),
        leaseOwner: const Value(null),
        leaseExpiresAt: const Value(null),
        lastErrorType: const Value(null),
        lastErrorMessage: const Value(null),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    await addJobEvent(
      id,
      SyncJobStatus.queued,
      'Waiting for another device to finish this lecture',
    );
  }

  Future<void> saveNotionPage(String id, String pageId, String? url) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        SyncJobsCompanion(
          notionPageId: Value(pageId),
          notionUrl: Value(url),
          publicationAttemptSource: const Value(null),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

  Future<void> prepareReprocess(String id, String mode) async {
    final clearClassification = mode == 'reclassify';
    final clearSummary = mode == 'reclassify' || mode == 'regenerate';
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      SyncJobsCompanion(
        status: Value(SyncJobStatus.queued.wireName),
        subjectId: clearClassification
            ? const Value(null)
            : const Value.absent(),
        subjectName: clearClassification
            ? const Value(null)
            : const Value.absent(),
        classificationConfidence: clearClassification
            ? const Value(null)
            : const Value.absent(),
        classificationCandidatesJson: clearClassification
            ? const Value(null)
            : const Value.absent(),
        summaryTitle: clearSummary ? const Value(null) : const Value.absent(),
        summaryJson: clearSummary ? const Value(null) : const Value.absent(),
        summaryPartialsJson: clearSummary
            ? const Value(null)
            : const Value.absent(),
        reprocessMode: const Value('replace'),
        nextRetryAt: const Value(null),
        lastErrorType: const Value(null),
        lastErrorMessage: const Value(null),
        completedAt: const Value(null),
        leaseOwner: const Value(null),
        leaseExpiresAt: const Value(null),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    await addJobEvent(id, SyncJobStatus.queued, switch (mode) {
      'reclassify' => 'Subject reclassification requested',
      'regenerate' => 'Summary regeneration requested',
      _ => 'Notion republish requested',
    });
  }

  /// Moves the old output into a local checkpoint and hides its active link
  /// before any request can reach Notion. Caller owns the prepare transaction.
  Future<void> beginSummaryReplacement(
    SyncJob job,
    String dataSourceId, {
    AcademicSubject? subject,
    bool reclassify = false,
  }) async {
    final priorId = job.notionPageId;
    if (priorId == null || job.summaryReplacement != null) {
      throw StateError('A settled linked summary is required.');
    }
    final journal = SummaryReplacement(
      oldPageId: priorId,
      dataSourceId: dataSourceId,
      oldPageUrl: job.notionUrl,
      oldSubjectId: job.subjectId,
      oldSubjectName: job.subjectName,
      oldSummaryTitle: job.summaryTitle,
      oldSummaryJson: job.summaryJson,
    );
    final override = job.summaryLanguageOverride;
    await (update(syncJobs)..where((row) => row.id.equals(job.id))).write(
      SyncJobsCompanion(
        summaryReplacementJson: Value(jsonEncode(journal.toJson())),
        notionPageId: const Value(null),
        notionUrl: const Value(null),
        subjectId: reclassify
            ? const Value(null)
            : Value(subject?.notionId ?? job.subjectId),
        subjectName: reclassify
            ? const Value(null)
            : Value(subject?.name ?? job.subjectName),
        classificationConfidence: const Value(null),
        classificationCandidatesJson: const Value(null),
        summaryTitle: const Value(null),
        summaryJson: const Value(null),
        summaryPartialsJson: Value(
          override == null
              ? null
              : jsonEncode(summaryPartialsWithLanguage(const [], override)),
        ),
        reprocessMode: const Value('replacement'),
        status: Value(SyncJobStatus.queued.wireName),
        nextRetryAt: const Value(null),
        lastErrorType: const Value(null),
        lastErrorMessage: const Value(null),
        completedAt: const Value(null),
        leaseOwner: const Value(null),
        leaseExpiresAt: const Value(null),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    await addJobEvent(
      job.id,
      SyncJobStatus.queued,
      'Replacing the Notion summary; previous page retained privately',
    );
  }

  Future<void> checkpointSummaryReplacement(
    String id,
    SummaryReplacement replacement, {
    bool createAttempted = true,
    String? newPageId,
    String? newPageUrl,
    bool published = false,
    String? expectedLeaseOwner,
  }) => transaction(() async {
    final job = await readJob(id);
    final persisted = job?.summaryReplacement;
    if (persisted == null ||
        persisted.oldPageId != replacement.oldPageId ||
        (expectedLeaseOwner != null && job?.leaseOwner != expectedLeaseOwner)) {
      throw StateError(
        'This summary replacement no longer owns its checkpoint.',
      );
    }
    // Retention settings may have cleared the private prior summary while a
    // remote request was in flight. Never copy caller-held content back in.
    final checkpoint = <String, dynamic>{
      ...persisted.toJson(),
      'createAttempted': createAttempted,
      'newPageId': newPageId ?? persisted.newPageId,
      'newPageUrl': newPageUrl ?? persisted.newPageUrl,
      'published': published,
    };
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      SyncJobsCompanion(summaryReplacementJson: Value(jsonEncode(checkpoint))),
    );
  });

  Future<void> restorePreviousSummary(
    String id,
    SummaryReplacement replacement,
  ) async {
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      SyncJobsCompanion(
        notionPageId: Value(replacement.oldPageId),
        notionUrl: Value(replacement.oldPageUrl),
        subjectId: Value(replacement.oldSubjectId),
        subjectName: Value(replacement.oldSubjectName),
        summaryJson: Value(replacement.oldSummaryJson),
        summaryTitle: Value(replacement.oldSummaryTitle),
        summaryPartialsJson: const Value(null),
        reprocessMode: const Value(null),
        summaryReplacementJson: const Value(null),
      ),
    );
    await setJobStatus(
      id,
      SyncJobStatus.success,
      'Previous summary restored by request',
      terminal: true,
    );
  }

  static const _retiredNotionPrefix = 'library-retired:';

  Stream<Set<String>> watchRetiredNotionPages() =>
      (select(
        syncCursors,
      )..where((r) => r.source.like('$_retiredNotionPrefix%'))).watch().map(
        (rows) => {
          for (final row in rows)
            row.source.substring(_retiredNotionPrefix.length),
        },
      );

  Future<void> clearSummaryReplacement(
    String id, {
    required String archivedPageId,
  }) async {
    await saveCursor(
      '$_retiredNotionPrefix${notionPageIdentity(archivedPageId)}',
      DateTime.now().toUtc(),
    );
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      const SyncJobsCompanion(summaryReplacementJson: Value(null)),
    );
  }

  Future<void> finishReprocess(String id) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        const SyncJobsCompanion(reprocessMode: Value(null)),
      );

  Future<void> markFailure({
    required String id,
    required String errorType,
    required String message,
    required bool retryable,
    DateTime? nextRetryAt,
  }) async {
    final current = await readJob(id);
    final status = retryable
        ? SyncJobStatus.failedRetryable
        : SyncJobStatus.failedTerminal;
    await (update(syncJobs)..where((row) => row.id.equals(id))).write(
      SyncJobsCompanion(
        status: Value(status.wireName),
        attemptCount: Value((current?.attemptCount ?? 0) + 1),
        nextRetryAt: Value(nextRetryAt),
        lastErrorType: Value(errorType),
        lastErrorMessage: Value(message),
        updatedAt: Value(DateTime.now().toUtc()),
        completedAt: retryable
            ? const Value.absent()
            : Value(DateTime.now().toUtc()),
        leaseOwner: const Value(null),
        leaseExpiresAt: const Value(null),
      ),
    );
    await addJobEvent(id, status, message);
  }

  Future<void> clearTranscriptPayload(String id) =>
      (update(syncJobs)..where((row) => row.id.equals(id))).write(
        const SyncJobsCompanion(transcriptJson: Value(null)),
      );

  Future<int> pruneAbandonedPayloads(Duration retention) =>
      (update(syncJobs)..where(
            (row) =>
                row.updatedAt.isSmallerThanValue(
                  DateTime.now().toUtc().subtract(retention),
                ) &
                row.status.isIn([
                  SyncJobStatus.needsReview.wireName,
                  SyncJobStatus.failedTerminal.wireName,
                  SyncJobStatus.corrupt.wireName,
                ]),
          ))
          .write(
            const SyncJobsCompanion(
              transcriptJson: Value(null),
              summaryPartialsJson: Value(null),
            ),
          );

  Future<int> purgeStoredContent() => transaction(() async {
    final rows = await (select(
      syncJobs,
    )..where((row) => row.summaryReplacementJson.isNotNull())).get();
    for (final row in rows) {
      final replacement = SummaryReplacement.decode(row.summaryReplacementJson);
      if (replacement == null || replacement.oldSummaryJson == null) continue;
      await (update(syncJobs)..where((job) => job.id.equals(row.id))).write(
        SyncJobsCompanion(
          summaryReplacementJson: Value(
            jsonEncode({...replacement.toJson(), 'oldSummaryJson': null}),
          ),
        ),
      );
    }
    return update(syncJobs).write(
      const SyncJobsCompanion(
        transcriptJson: Value(null),
        summaryJson: Value(null),
        summaryPartialsJson: Value(null),
      ),
    );
  });

  Future<void> addJobEvent(
    String jobId,
    SyncJobStatus status,
    String message,
  ) => into(jobEvents).insert(
    JobEventsCompanion.insert(
      jobId: jobId,
      stage: status.wireName,
      message: message,
      createdAt: DateTime.now().toUtc(),
    ),
  );

  Stream<List<JobTimelineEvent>> watchJobEvents(String jobId) =>
      (select(jobEvents)
            ..where((row) => row.jobId.equals(jobId))
            ..orderBy([(row) => OrderingTerm.asc(row.createdAt)]))
          .watch()
          .map(
            (rows) => rows
                .map(
                  (row) => JobTimelineEvent(
                    id: row.id,
                    jobId: row.jobId,
                    stage: row.stage,
                    message: row.message,
                    createdAt: row.createdAt,
                  ),
                )
                .toList(),
          );

  Future<int> pruneDiagnostics(Duration retention) =>
      (delete(jobEvents)..where(
            (row) => row.createdAt.isSmallerThanValue(
              DateTime.now().toUtc().subtract(retention),
            ),
          ))
          .go();

  Future<DateTime?> readCursor(String source) async => (await (select(
    syncCursors,
  )..where((row) => row.source.equals(source))).getSingleOrNull())?.cursorAt;

  Future<void> saveCursor(String source, DateTime cursorAt) async {
    Future<void> save() async {
      await into(syncCursors).insertOnConflictUpdate(
        SyncCursorsCompanion.insert(source: source, cursorAt: cursorAt),
      );
    }

    if (Zone.current[_academicEpochScope] == null) return save();
    await transaction(() async {
      await _ensureAcademicEpoch();
      await save();
    });
  }

  AcademicSubject _subjectFromRow(CachedSubjectRow row) => AcademicSubject(
    notionId: row.notionId,
    name: row.name,
    year: row.year,
    semester: row.semester,
    status: row.status,
    notionUrl: row.notionUrl,
    aliases: _decodeStringList(row.aliasesJson),
    professors: _decodeStringList(row.professorsJson),
    scheduleHints: _decodeStringList(row.scheduleHintsJson),
    lastSyncedAt: row.lastSyncedAt,
  );

  SyncJob _jobFromRow(SyncJobRow row) => SyncJob(
    id: row.id,
    firefliesId: row.firefliesId,
    title: row.meetingTitle,
    meetingDate: row.meetingDate,
    firefliesUrl: row.firefliesUrl,
    status: SyncJobStatus.fromWire(row.status),
    sourceType: row.sourceType,
    subjectId: row.subjectId,
    subjectName: row.subjectName,
    classificationConfidence: row.classificationConfidence,
    classificationCandidatesJson: row.classificationCandidatesJson,
    transcriptJson: row.transcriptJson,
    summaryTitle: row.summaryTitle,
    summaryJson: row.summaryJson,
    notionPageId: row.notionPageId,
    notionUrl: row.notionUrl,
    reprocessMode: row.reprocessMode,
    attemptCount: row.attemptCount,
    nextRetryAt: row.nextRetryAt,
    lastErrorType: row.lastErrorType,
    lastErrorMessage: row.lastErrorMessage,
    discoveredAt: row.discoveredAt,
    startedAt: row.startedAt,
    updatedAt: row.updatedAt,
    completedAt: row.completedAt,
    leaseOwner: row.leaseOwner,
    leaseExpiresAt: row.leaseExpiresAt,
    summaryPartialsJson: row.summaryPartialsJson,
    summaryReplacementJson: row.summaryReplacementJson,
    publicationAttemptSource: row.publicationAttemptSource,
  );

  AcademicRecord _academicRecordFromRow(AcademicCacheRow row) => AcademicRecord(
    key: row.recordKey,
    source: AcademicSource.values.firstWhere(
      (item) => item.name == row.source,
      orElse: () => AcademicSource.manual,
    ),
    kind: AcademicRecordKind.values.firstWhere(
      (item) => item.name == row.kind,
      orElse: () => AcademicRecordKind.evaluation,
    ),
    externalId: row.externalId,
    title: row.title,
    subjectId: row.subjectId,
    startsAt: row.startsAt,
    endsAt: row.endsAt,
    payload: jsonDecode(row.payloadJson) as Map<String, dynamic>,
    changedFields: _decodeStringList(row.changedFieldsJson),
    lastChangedAt: row.lastChangedAt,
    syncedAt: row.syncedAt,
  );

  AppSettings _settingsFromRow(SettingsRow row) => AppSettings(
    displayName: row.displayName,
    setupComplete: row.setupComplete,
    automaticSync: row.automaticSync,
    launchWithWindows: row.launchWithWindows,
    startMinimized: row.startMinimized,
    syncOnLaunch: row.syncOnLaunch,
    backgroundMobileSync: row.backgroundMobileSync,
    notificationsEnabled: row.notificationsEnabled,
    pollingMinutes: row.pollingMinutes,
    overlapHours: row.overlapHours,
    workerCount: row.workerCount,
    keepTranscripts: row.keepTranscripts,
    cleanCompletedPayloads: row.cleanCompletedPayloads,
    diagnosticsRetentionDays: row.diagnosticsRetentionDays,
    useAiClassification: row.useAiClassification,
    academicIntegrationsEnabled: row.academicIntegrationsEnabled,
    classificationModel: row.classificationModel,
    summaryModel: row.summaryModel,
    autoClassifyThreshold: row.autoClassifyThreshold,
    reviewThreshold: row.reviewThreshold,
    summaryLanguage: row.summaryLanguage,
    summaryDetail: SummaryDetail.values.firstWhere(
      (detail) => detail.name == row.summaryDetail,
      orElse: () => SummaryDetail.detailed,
    ),
    notionMetadataEnabled: row.notionMetadataEnabled,
    notionSubjectsDataSourceId: row.notionSubjectsDataSourceId,
    notionSummariesDataSourceId: row.notionSummariesDataSourceId,
    relayBaseUrl: row.relayBaseUrl,
  );
}

String _remoteStatusLabel(SyncJobStatus status) => switch (status) {
  SyncJobStatus.success => 'published to Notion',
  SyncJobStatus.duplicate => 'already published',
  SyncJobStatus.needsReview => 'class confirmation needed',
  SyncJobStatus.failedRetryable => 'retry scheduled',
  SyncJobStatus.failedTerminal => 'failed',
  SyncJobStatus.ignored => 'ignored',
  _ => status.wireName.replaceAll('_', ' '),
};

extension _LetExtension<T> on T {
  R let<R>(R Function(T value) callback) => callback(this);
}

List<String> _decodeStringList(String source) =>
    (jsonDecode(source) as List<dynamic>)
        .map((item) => item.toString())
        .toList();

Map<String, dynamic> _preserveLocalAcademicFields(
  Map<String, dynamic>? old,
  Map<String, dynamic> incoming,
) {
  final result = <String, dynamic>{...incoming};
  if (old?['reminderMinutes'] != null && result['reminderMinutes'] == null) {
    result['reminderMinutes'] = old!['reminderMinutes'];
  }
  if (old?['overdueReminderConfigured'] == true) {
    result['overdueReminder'] = old!['overdueReminder'];
    result['overdueReminderConfigured'] = true;
  }
  if (old?['status'] != null && incoming.containsKey('sourceLectureId')) {
    result['status'] = old!['status'];
    if (old['statusUpdatedAt'] != null) {
      result['statusUpdatedAt'] = old['statusUpdatedAt'];
    }
  }
  if (old?['userEdited'] == true && incoming.containsKey('sourceLectureId')) {
    for (final key in const ['title', 'description', 'dueAt']) {
      result[key] = old![key];
    }
    result['userEdited'] = true;
  }
  if (old?['read'] == true && incoming.containsKey('read')) {
    result['read'] = true;
  }
  return result;
}

List<String> _changedAcademicFields(
  Map<String, dynamic> old,
  Map<String, dynamic> current,
) {
  const ignored = {
    'reminderMinutes',
    'overdueReminder',
    'overdueReminderConfigured',
    'provenance',
    'status',
    'statusUpdatedAt',
    'userEdited',
    'read',
  };
  final keys = {...old.keys, ...current.keys}..removeAll(ignored);
  return keys
      .where(
        (key) =>
            jsonEncode(_canonicalJson(old[key])) !=
            jsonEncode(_canonicalJson(current[key])),
      )
      .toList()
    ..sort();
}

dynamic _canonicalJson(dynamic value) {
  if (value is Map<String, dynamic>) {
    final keys = value.keys.toList()..sort();
    return <String, dynamic>{
      for (final key in keys) key: _canonicalJson(value[key]),
    };
  }
  if (value is List) return value.map(_canonicalJson).toList();
  return value;
}
