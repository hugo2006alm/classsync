import 'dart:convert';

import '../../domain/settings/app_settings.dart';
import '../../domain/sync/sync_models.dart';
import '../database/classsync_database.dart';

/// Builds a bounded, allowlisted support report. This is diagnostic metadata,
/// not a backup or a copy of the user's lecture records.
Future<String> buildDiagnosticsExport({
  required ClassSyncDatabase database,
  required AppSettings settings,
  required List<SyncJob>? jobs,
  required String version,
  required String platform,
  required DateTime generatedAt,
}) async {
  final expectedSchema = database.schemaVersion;
  int? actualSchema;
  try {
    // Read the file's actual SQLite version, not a stale constant or the
    // target version advertised by the generated database class.
    final row = await database.customSelect('PRAGMA user_version').getSingle();
    actualSchema = row.read<int>('user_version');
  } catch (_) {
    // A diagnostic export is most useful when an operation failed. Preserve
    // the ability to export safe metadata without claiming the DB is ready
    // or including arbitrary database exception text.
  }
  final entries = jobs ?? const <SyncJob>[];
  final report = <String, Object?>{
    'application': 'ClassSync',
    'version': version,
    'platform': platform,
    'generatedAt': generatedAt.toUtc().toIso8601String(),
    'diagnosticsFormatVersion': 2,
    'database': {
      'status': actualSchema == null
          ? 'unavailable'
          : actualSchema == expectedSchema
          ? 'ready'
          : 'schema_mismatch',
      'schemaVersion': actualSchema,
      'expectedSchemaVersion': expectedSchema,
    },
    'queueStatus': jobs == null ? 'unavailable' : 'ready',
    'queueEntries': jobs?.length,
    'jobsTruncated': entries.length > 100,
    'pollingMinutes': settings.pollingMinutes,
    'overlapHours': settings.overlapHours,
    'relayConfigured': settings.relayBaseUrl != null,
    'notionSubjectsMapped': settings.notionSubjectsDataSourceId != null,
    'notionSummariesMapped': settings.notionSummariesDataSourceId != null,
    // Source metadata can come from older/local or remote records. Do not
    // serialize free-form strings and try to scrub secrets after encoding:
    // titles, raw IDs, external source identifiers and error messages may
    // contain private content without any recognizable credential prefix.
    'jobs': [
      for (final (index, job) in entries.take(100).indexed)
        {
          'entry': index + 1,
          'status': job.status.wireName,
          'sourceType': _sourceCategory(job.sourceType),
          'attemptCount': job.attemptCount,
          'lastErrorType': _knownErrorType(job.lastErrorType),
          'updatedAt': job.updatedAt.toUtc().toIso8601String(),
        },
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(report);
}

String _sourceCategory(String value) {
  if (value == 'manual') return 'manual';
  if (value == 'fireflies' || value.startsWith('fireflies:')) {
    return 'fireflies';
  }
  return 'other';
}

String? _knownErrorType(String? value) {
  if (value == null) return null;
  final separator = value.indexOf('.');
  if (separator <= 0) return 'unclassified';
  final integration = value.substring(0, separator);
  final code = value.substring(separator + 1);
  if (!_integrations.contains(integration) || !_errorCodes.contains(code)) {
    return 'unclassified';
  }
  // The returned components are members of fixed vocabularies, never raw
  // messages. New unrecognized codes degrade to an honest category.
  return '$integration.$code';
}

const _integrations = {
  'ClassSync',
  'ClassSync Relay',
  'Device sync',
  'Fireflies',
  'Gemini',
  'Notion',
};

const _errorCodes = {
  'account_not_connected',
  'capacity_unavailable',
  'claim_lost',
  'decrypt_failed',
  'device_not_enrolled',
  'identity_unavailable',
  'initial_create_unconfirmed',
  'invalid_academic_citation',
  'invalid_configuration',
  'invalid_credentials',
  'invalid_json',
  'invented_subject',
  'job_busy',
  'lease_lost',
  'manual_transcript_removed',
  'metadata_too_long',
  'model_unavailable',
  'no_active_subjects',
  'not_configured',
  'offline',
  'output_truncated',
  'pagination_invalid',
  'protocol_mismatch',
  'publication_guard_unavailable',
  'publication_scope_changed',
  'published_job',
  'rate_limited',
  'replacement_create_unconfirmed',
  'replacement_in_progress',
  'replacement_metadata_required',
  'replacement_scope_changed',
  'replacement_waiting_for_relay',
  'request_failed',
  'revision_not_visible',
  'schema_mismatch',
  'setup_incomplete',
  'subject_inactive',
  'subjects_mapping_missing',
  'summaries_mapping_missing',
  'summary_identity_ambiguous',
  'summary_lookup_unverified',
  'summary_ownership_unconfirmed',
  'timeout',
  'title_too_long',
  'transcript_identity_mismatch',
  'transcript_not_ready',
  'transcript_reconnect_source',
  'transcript_source_changed',
  'transcript_unavailable',
  'unexpected',
};
