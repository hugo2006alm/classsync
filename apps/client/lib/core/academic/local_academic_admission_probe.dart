import '../../domain/academic/local_academic_admission.dart';
import '../database/classsync_database.dart';
import '../security/secure_credential_store.dart';
import 'academic_account_guard.dart';

/// Dormant, read-only standalone admission observation, not a restore or
/// export permit. It deliberately avoids AccountSyncClient.readAccount(),
/// which can delete obsolete pairing access, and does not initialize settings,
/// modify credentials, read provider payloads or establish durable ownership.
/// Native containsKey reliability and cross-connection fencing are separate
/// release gates. There is no runtime caller.
final class LocalAcademicAdmissionProbe {
  const LocalAcademicAdmissionProbe(this._database, this._credentials);

  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;

  // Presence only, even when a value is empty. Optional Portal/Moodle access
  // and GitHub release credentials do not belong to this admission query.
  static const _incompatible = [
    CredentialKey.syncLocalOwnerId,
    CredentialKey.syncAccountId,
    CredentialKey.syncAccountAuthSecret,
    CredentialKey.syncEncryptionKey,
    CredentialKey.syncDeviceId,
    CredentialKey.syncConfigRevision,
    CredentialKey.syncJobsRevision,
    CredentialKey.relayDeviceToken,
    CredentialKey.relayDeviceCredential,
    CredentialKey.firefliesApiKey,
    CredentialKey.firefliesConnections,
    CredentialKey.geminiApiKey,
    CredentialKey.notionToken,
  ];

  /// Read twice to detect observable changes, ordered with participating
  /// same-isolate operations. Never retain a SQLite transaction while waiting
  /// for native storage. This cannot prove atomic cross-store or cross-process
  /// admission, and its result is not a write authorization.
  Future<LocalAcademicAdmissionStatus> inspect() =>
      AcademicAccountGuard.exclusive(() async {
        try {
          final firstDb = await _databaseFacts();
          final databaseStatus = _assess(firstDb, (
            incompatible: false,
            generationPresent: false,
            generation: null,
          ));
          if (databaseStatus !=
              LocalAcademicAdmissionStatus.standaloneCandidate) {
            // An ineligible DB needs no secure-storage access at all.
            return databaseStatus;
          }
          final firstCredentials = await _credentialFacts();
          final first = _assess(firstDb, firstCredentials);
          if (first != LocalAcademicAdmissionStatus.standaloneCandidate) {
            return first;
          }
          final secondCredentials = await _credentialFacts();
          final secondDb = await _databaseFacts();
          if (firstDb != secondDb || firstCredentials != secondCredentials) {
            return LocalAcademicAdmissionStatus.changedDuringProbe;
          }
          return _assess(secondDb, secondCredentials);
        } catch (_) {
          // No native errors, SQL details, markers or credential values leave
          // this observation, and unavailable capability is never absence.
          return LocalAcademicAdmissionStatus.unavailable;
        }
      });

  Future<_DatabaseFacts> _databaseFacts() async {
    // All metadata comes from one SELECT snapshot. The bounded count detects
    // missing/extra settings rows; readSettings() would otherwise synthesize
    // defaults. Match AppSettings.isLocalAcademicOnly exactly without reading
    // any mapped IDs/URLs or user settings content into Dart. Require integer
    // SQLite booleans equal to 1 rather than accepting malformed truthy data.
    final row = await _database
        .customSelect(
          '''
      SELECT
        (SELECT count(*) FROM (SELECT id FROM settings_records LIMIT 2))
          AS settings_count,
        EXISTS(SELECT 1 FROM settings_records
          WHERE id = 1
            AND typeof(setup_complete) = 'integer' AND setup_complete = 1
            AND typeof(academic_integrations_enabled) = 'integer'
            AND academic_integrations_enabled = 1
            AND relay_base_url IS NULL
            AND notion_subjects_data_source_id IS NULL
            AND notion_summaries_data_source_id IS NULL)
          AS completed_local,
        EXISTS(SELECT 1 FROM academic_snapshot_checkpoints) AS has_checkpoint,
        EXISTS(SELECT 1 FROM sync_jobs) AS has_jobs
      ''',
          readsFrom: {
            _database.settingsRecords,
            _database.academicSnapshotCheckpoints,
            _database.syncJobs,
          },
        )
        .getSingle();
    final count = row.read<int>('settings_count');
    if (count < 0 || count > 2) throw const FormatException();
    return (
      settingsCount: count,
      completedLocal: _exactFlag(row.read<int>('completed_local')),
      hasCheckpoint: _exactFlag(row.read<int>('has_checkpoint')),
      hasJobs: _exactFlag(row.read<int>('has_jobs')),
    );
  }

  Future<_CredentialFacts> _credentialFacts() async {
    for (final key in _incompatible) {
      if (await _credentials.contains(key)) {
        return (incompatible: true, generationPresent: false, generation: null);
      }
    }

    // Only the nonsecret transition marker may be read, and only if present.
    // Its exact value stays inside this method/probe for observed-change
    // detection, never in the status or diagnostics.
    final present = await _credentials.contains(
      CredentialKey.syncPairingGeneration,
    );
    final generation = present
        ? await _credentials.read(CredentialKey.syncPairingGeneration)
        : null;
    return (
      incompatible: false,
      generationPresent: present,
      generation: generation,
    );
  }

  static bool _exactFlag(int value) => switch (value) {
    0 => false,
    1 => true,
    _ => throw const FormatException(),
  };

  static LocalAcademicAdmissionStatus _assess(
    _DatabaseFacts db,
    _CredentialFacts credentials,
  ) => assessLocalAcademicAdmission(
    persistedSettingsCount: db.settingsCount,
    completedLocalWorkspace: db.completedLocal,
    hasCheckpoint: db.hasCheckpoint,
    hasLectureJobs: db.hasJobs,
    hasIncompatibleCredential: credentials.incompatible,
    validPairingGeneration: validLocalAcademicPairingGeneration(
      present: credentials.generationPresent,
      generation: credentials.generation,
    ),
  );
}

typedef _DatabaseFacts = ({
  int settingsCount,
  bool completedLocal,
  bool hasCheckpoint,
  bool hasJobs,
});

typedef _CredentialFacts = ({
  bool incompatible,
  bool generationPresent,
  String? generation,
});
