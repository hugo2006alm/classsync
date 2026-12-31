import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../core/database/classsync_database.dart';
import '../../core/integrations/fireflies/fireflies_client.dart';
import '../../core/integrations/gemini/gemini_client.dart';
import '../../core/integrations/integration_exception.dart';
import '../../core/integrations/notion/notion_client.dart';
import '../../core/integrations/relay/relay_client.dart';
import '../../core/logging/redactor.dart';
import '../../core/security/secure_credential_store.dart';
import '../academic/academic_models.dart';
import '../academic/academic_hub_models.dart';
import '../settings/app_settings.dart';
import '../settings/fireflies_connection.dart';
import 'retry_policy.dart';
import 'classification_policy.dart';
import 'sync_models.dart';
import 'sync_notifier.dart';

class SyncRunResult {
  const SyncRunResult({
    required this.discovered,
    required this.processed,
    required this.failed,
    required this.relayAvailable,
  });

  final int discovered;
  final int processed;
  final int failed;
  final bool relayAvailable;
}

class SyncCoordinator {
  SyncCoordinator({
    required ClassSyncDatabase database,
    required SecureCredentialStore credentials,
    required FirefliesClient fireflies,
    required GeminiClient gemini,
    required NotionClient notion,
    required RelayClient relay,
    RetryPolicy retryPolicy = const RetryPolicy(),
    Uuid uuid = const Uuid(),
    SyncNotifier notifier = const NoopSyncNotifier(),
    void Function(ModelRetryPrompt prompt)? onModelRetrySuggested,
  }) : _database = database,
       _credentials = credentials,
       _fireflies = fireflies,
       _gemini = gemini,
       _notion = notion,
       _relay = relay,
       _retryPolicy = retryPolicy,
       _uuid = uuid,
       _notifier = notifier,
       _onModelRetrySuggested = onModelRetrySuggested;

  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;
  final FirefliesClient _fireflies;
  final GeminiClient _gemini;
  final NotionClient _notion;
  final RelayClient _relay;
  final RetryPolicy _retryPolicy;
  final Uuid _uuid;
  final SyncNotifier _notifier;
  final void Function(ModelRetryPrompt prompt)? _onModelRetrySuggested;

  static const _lectureNotConfigured = IntegrationException(
    integration: 'ClassSync',
    code: 'lecture_not_configured',
    userMessage: 'Lecture automation is not configured in this workspace.',
    retryable: false,
  );

  Future<void> requireLectureWorkspace() async {
    if ((await _database.readSettings()).isLocalAcademicOnly) {
      throw _lectureNotConfigured;
    }
  }

  Future<SyncRunResult> run(
    SyncReason reason, {
    Future<void> Function()? onQueueCheckpoint,
  }) async {
    final settings = await _database.readSettings();
    if (settings.isLocalAcademicOnly) throw _lectureNotConfigured;
    await _database.saveCursor('sync_run_started', DateTime.now().toUtc());
    if (!settings.setupComplete) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'setup_incomplete',
        userMessage: 'Finish setup before syncing.',
        retryable: false,
      );
    }
    var discovered = 0;
    var relayAvailable = true;

    final relayEvents = <RelayEvent>[];
    String? relayToken;
    try {
      relayToken = await _relaySession(settings);
    } on IntegrationException {
      relayAvailable = false;
    }
    if (settings.relayBaseUrl != null && relayToken?.isNotEmpty == true) {
      try {
        relayEvents.addAll(
          await _relay.pendingEvents(
            baseUrl: settings.relayBaseUrl!,
            token: relayToken!,
          ),
        );
      } on IntegrationException {
        relayAvailable = false;
      }
    }

    for (final event in relayEvents) {
      final inserted = await _database.discoverJob(
        id: _uuid.v5(
          Namespace.url.value,
          'fireflies:${event.firefliesTranscriptId}',
        ),
        firefliesId: event.firefliesTranscriptId,
        title: 'Pending Fireflies transcript',
        meetingDate: event.receivedAt,
      );
      if (inserted) discovered += 1;
      try {
        await _relay.acknowledge(
          baseUrl: settings.relayBaseUrl!,
          token: relayToken!,
          eventId: event.id,
        );
      } on IntegrationException {
        relayAvailable = false;
      }
    }

    final firefliesConnections = await _credentials.readFirefliesConnections();
    for (final connection in firefliesConnections) {
      try {
        final cursorKey = 'fireflies:${connection.id}';
        final cursor =
            await _database.readCursor(cursorKey) ??
            (connection.id == FirefliesConnection.legacyId
                ? await _database.readCursor('fireflies')
                : null);
        final from = (cursor ?? DateTime.now().toUtc()).subtract(
          Duration(hours: settings.overlapHours),
        );
        final transcriptRefs = await _fireflies.listTranscripts(
          apiKey: connection.apiKey,
          from: from,
        );
        for (final transcript in transcriptRefs) {
          final inserted = await _database.discoverJob(
            id: _uuid.v5(Namespace.url.value, 'fireflies:${transcript.id}'),
            firefliesId: transcript.id,
            title: transcript.title,
            meetingDate: transcript.date,
            firefliesUrl: transcript.url,
            sourceType: 'fireflies:${connection.id}',
          );
          if (inserted) discovered += 1;
        }
        await _database.saveCursor(cursorKey, DateTime.now().toUtc());
      } on IntegrationException {
        // One unavailable account cannot block other sources or durable work.
      }
    }

    if (onQueueCheckpoint != null) {
      await onQueueCheckpoint();
    }

    try {
      await refreshActiveSubjects();
    } on IntegrationException {
      if ((await _database.readActiveSubjects()).isEmpty) rethrow;
    }

    var processed = 0;
    var failed = 0;
    final workerCount = settings.workerCount.clamp(1, 2);
    for (var offset = 0; offset < 50; offset += workerCount) {
      final owner = _uuid.v4();
      final batch = await _database.claimRunnableJobs(
        owner: owner,
        limit: workerCount,
      );
      if (batch.isEmpty) break;
      final results = await Future.wait(
        batch.map((job) => _processJob(job.id, settings, owner)),
      );
      for (final succeeded in results) {
        if (succeeded) {
          processed += 1;
        } else {
          failed += 1;
        }
      }
      if (onQueueCheckpoint != null) {
        await onQueueCheckpoint();
      }
    }
    await _database.pruneDiagnostics(
      Duration(days: settings.diagnosticsRetentionDays),
    );
    await _database.pruneAbandonedPayloads(
      Duration(days: settings.diagnosticsRetentionDays),
    );
    await _database.saveCursor('sync_run_completed', DateTime.now().toUtc());
    return SyncRunResult(
      discovered: discovered,
      processed: processed,
      failed: failed,
      relayAvailable: relayAvailable,
    );
  }

  Future<List<AcademicSubject>> refreshActiveSubjects() async {
    await requireLectureWorkspace();
    final settings = await _database.readSettings();
    final dataSourceId = settings.notionSubjectsDataSourceId;
    if (dataSourceId == null || dataSourceId.isEmpty) {
      throw const IntegrationException(
        integration: 'Notion',
        code: 'subjects_mapping_missing',
        userMessage: 'Select the Lista de Cadeiras data source in Settings.',
        retryable: false,
      );
    }
    final token = await _requiredCredential(CredentialKey.notionToken);
    final subjects = await _notion.querySubjects(
      token: token,
      dataSourceId: dataSourceId,
    );
    await _database.replaceSubjects(subjects);
    return subjects.where((subject) => subject.isActive).toList();
  }

  Future<String> importTranscript({
    required String title,
    required String transcriptText,
    DateTime? lectureDate,
  }) async {
    await requireLectureWorkspace();
    final trimmed = transcriptText.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Transcript cannot be empty.');
    }
    if (trimmed.length > GeminiClient.maxTranscriptCharacters) {
      throw FormatException(
        'Transcript is too large (${trimmed.length} characters). The safe '
        'limit is ${GeminiClient.maxTranscriptCharacters}. Split it first.',
      );
    }
    final id = _uuid.v4();
    final sourceId = 'manual:$id';
    final date = lectureDate ?? DateTime.now();
    await _database.transaction(() async {
      await _database.discoverJob(
        id: id,
        firefliesId: sourceId,
        title: title.trim().isEmpty ? 'Manual lecture import' : title.trim(),
        meetingDate: date,
        sourceType: 'manual',
      );
      final transcript = LectureTranscript(
        firefliesId: sourceId,
        title: title.trim().isEmpty ? 'Manual lecture import' : title.trim(),
        date: date,
        sentences: [TranscriptSentence(text: trimmed)],
      );
      await _database.saveTranscript(id, transcript);
      await _database.setJobStatus(
        id,
        SyncJobStatus.queued,
        'Manual transcript queued',
      );
    });
    await _claimAndProcess(id);
    return id;
  }

  Future<void> confirmSubject(String jobId, AcademicSubject subject) async {
    await requireLectureWorkspace();
    if (!subject.isActive) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'subject_inactive',
        userMessage: 'Choose an active class.',
        retryable: false,
      );
    }
    if (!await _prepareIfIdle(jobId, () async {
      final current = await _database.readJob(jobId);
      if (current == null) return;
      if (current.publicationAttemptSource != null) throw _createUnconfirmed;
      final pending = current.summaryReplacement;
      if (pending != null &&
          (current.status != SyncJobStatus.needsReview ||
              pending.published ||
              pending.createAttempted)) {
        throw _replacementInProgress;
      }
      await _database.learnClassificationCorrection(jobId, subject);
      if (current.notionPageId != null) {
        await _startReplacement(current, subject: subject);
      } else {
        await _database.prepareManualSubject(jobId, subject);
      }
    })) {
      throw _replacementInProgress;
    }
    await _claimAndProcess(jobId, forcePublish: true);
  }

  static const _createUnconfirmed = IntegrationException(
    integration: 'Notion',
    code: 'initial_create_unconfirmed',
    userMessage:
        'Notion has not confirmed the summary page. ClassSync will check again without creating a duplicate. Enable recording metadata if needed and verify the original summaries database.',
    retryable: true,
  );

  static const _replacementInProgress = IntegrationException(
    integration: 'ClassSync',
    code: 'replacement_in_progress',
    userMessage:
        'Finish or recover this recording’s current replacement before starting another.',
    retryable: false,
  );

  Future<void> _startReplacement(
    SyncJob job, {
    AcademicSubject? subject,
    bool reclassify = false,
  }) async {
    final settings = await _database.readSettings();
    final source = settings.notionSummariesDataSourceId;
    if (!settings.notionMetadataEnabled || source == null || source.isEmpty) {
      throw const IntegrationException(
        integration: 'Notion',
        code: 'replacement_metadata_required',
        userMessage:
            'Enable Notion recording metadata and select your summaries database to safely replace a linked page.',
        retryable: false,
      );
    }
    if (job.sourceType == 'manual' && job.transcriptJson == null) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'manual_transcript_removed',
        userMessage:
            'This manual transcript is no longer stored. The previous summary was not changed.',
        retryable: false,
      );
    }
    await _database.beginSummaryReplacement(
      job,
      source,
      subject: subject,
      reclassify: reclassify,
    );
  }

  Future<void> restorePreviousSummary(String jobId) async {
    await requireLectureWorkspace();
    final restored = await _prepareIfIdle(jobId, () async {
      final job = await _database.readJob(jobId);
      final replacement = job?.summaryReplacement;
      if (job == null ||
          replacement == null ||
          replacement.published ||
          replacement.createAttempted ||
          replacement.newPageId != null ||
          (job.status != SyncJobStatus.failedRetryable &&
              job.status != SyncJobStatus.failedTerminal)) {
        throw _replacementInProgress;
      }
      await _database.restorePreviousSummary(jobId, replacement);
    });
    if (!restored) throw _replacementInProgress;
  }

  Future<void> retryPreviousSummaryArchive(String jobId) async {
    await requireLectureWorkspace();
    final job = await _database.readJob(jobId);
    final replacement = job?.summaryReplacement;
    if (job == null || replacement == null || !replacement.published) {
      throw _replacementInProgress;
    }
    final token = await _requiredCredential(CredentialKey.notionToken);
    await _archivePreviousSummary(job, replacement, token);
  }

  Future<void> retryJob(String jobId) async {
    await requireLectureWorkspace();
    if (!await _prepareIfIdle(
      jobId,
      () => _database.setJobStatus(
        jobId,
        SyncJobStatus.queued,
        'Manual retry requested',
      ),
    )) {
      return;
    }
    await _claimAndProcess(jobId);
  }

  Future<void> reclassifyJob(String jobId) => _reprocess(jobId, 'reclassify');

  Future<void> regenerateSummary(String jobId) =>
      _reprocess(jobId, 'regenerate');

  Future<void> republishJob(String jobId) => _reprocess(jobId, 'republish');

  Future<void> setSummaryLanguage(String jobId, String? language) async {
    await requireLectureWorkspace();
    final job = await _database.readJob(jobId);
    if (job == null) return;
    final normalized = language?.trim();
    final override = normalized == null || normalized.isEmpty
        ? null
        : normalized;
    if (job.summaryLanguageOverride == override) return;
    if (job.summaryReplacement != null) throw _replacementInProgress;
    if (job.publicationAttemptSource != null) throw _createUnconfirmed;

    final shouldRegenerate =
        job.summaryJson != null ||
        job.summaryTitle != null ||
        job.notionPageId != null;
    final wasPublished = job.notionPageId != null;
    if (shouldRegenerate &&
        job.sourceType == 'manual' &&
        job.transcriptJson == null) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'manual_transcript_removed',
        userMessage:
            'This manual transcript is no longer stored. Import it again to change its summary language.',
        retryable: false,
      );
    }

    final prepared = await _prepareIfIdle(jobId, () async {
      if (shouldRegenerate) {
        final current = await _database.readJob(jobId);
        if (current == null || current.summaryReplacement != null) {
          throw _replacementInProgress;
        }
        if (current.notionPageId != null) {
          await _startReplacement(current);
        } else {
          await _database.prepareReprocess(jobId, 'regenerate');
        }
      }
      await _database.saveSummaryPartials(
        jobId,
        summaryPartialsWithLanguage(const [], override),
      );
    });
    if (!prepared) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'job_busy',
        userMessage:
            'This transcript is being processed right now. Try changing the language when the current step finishes.',
        retryable: true,
      );
    }
    if (shouldRegenerate) {
      await _claimAndProcess(jobId, forcePublish: wasPublished);
    }
  }

  Future<void> discardJob(String jobId) async {
    await requireLectureWorkspace();
    final job = await _database.readJob(jobId);
    if (job == null) return;
    if (job.publicationAttemptSource != null) throw _createUnconfirmed;
    if (job.notionPageId != null ||
        job.status == SyncJobStatus.success ||
        job.status == SyncJobStatus.duplicate) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'published_job',
        userMessage:
            'This transcript already has a published summary. Open it in Library instead of discarding the sync record.',
        retryable: false,
      );
    }
    final prepared = await _prepareIfIdle(jobId, () async {
      await _database.setJobStatus(
        jobId,
        SyncJobStatus.ignored,
        'Transcript discarded by user',
        terminal: true,
      );
      await _database.clearTranscriptPayload(jobId);
      await _database.saveSummaryPartials(jobId, const []);
    });
    if (!prepared) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'job_busy',
        userMessage:
            'This transcript is being processed right now. Try discarding it when the current step finishes.',
        retryable: true,
      );
    }
  }

  Future<void> _reprocess(String jobId, String mode) async {
    await requireLectureWorkspace();
    final job = await _database.readJob(jobId);
    if (job == null) return;
    if (job.sourceType == 'manual' && job.transcriptJson == null) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'manual_transcript_removed',
        userMessage:
            'This manual transcript is no longer stored. Import it again to reprocess.',
        retryable: false,
      );
    }
    final languageOverride = summaryLanguageOverrideFromPartials(
      await _database.readSummaryPartials(jobId),
    );
    if (!await _prepareIfIdle(jobId, () async {
      final current = await _database.readJob(jobId);
      if (current == null || current.summaryReplacement != null) {
        throw _replacementInProgress;
      }
      if (current.publicationAttemptSource != null) throw _createUnconfirmed;
      if (current.notionPageId != null && mode != 'republish') {
        await _startReplacement(current, reclassify: mode == 'reclassify');
      } else {
        await _database.prepareReprocess(jobId, mode);
      }
      if (languageOverride != null) {
        await _database.saveSummaryPartials(
          jobId,
          summaryPartialsWithLanguage(const [], languageOverride),
        );
      }
    })) {
      return;
    }
    await _claimAndProcess(jobId, forcePublish: mode != 'reclassify');
  }

  String? _reprocessClaimPage(SyncJob job) =>
      job.summaryReplacement?.oldPageId ??
      (job.reprocessMode == 'replace' ? job.notionPageId : null);

  Future<bool> _prepareIfIdle(String jobId, Future<void> Function() prepare) =>
      _database.transaction(() async {
        final job = await _database.readJob(jobId);
        if (job == null ||
            (job.leaseOwner != null &&
                job.leaseExpiresAt?.isAfter(DateTime.now().toUtc()) == true)) {
          return false;
        }
        await prepare();
        return true;
      });

  Future<bool> _claimAndProcess(
    String jobId, {
    bool forcePublish = false,
  }) async {
    final owner = _uuid.v4();
    if (!await _database.claimJob(id: jobId, owner: owner)) return false;
    return _processJob(
      jobId,
      await _database.readSettings(),
      owner,
      forcePublish: forcePublish,
    );
  }

  Future<bool> _processJob(
    String jobId,
    AppSettings settings,
    String owner, {
    bool forcePublish = false,
  }) async {
    try {
      var job = await _database.readJob(jobId);
      if (job == null) return false;
      if (job.leaseOwner != owner) return false;
      final geminiKey = await _requiredCredential(CredentialKey.geminiApiKey);
      final notionToken = await _requiredCredential(CredentialKey.notionToken);
      final replacement = job.summaryReplacement;
      if (replacement != null && replacement.published) {
        throw _replacementInProgress;
      }
      final relaySession = job.sourceType == 'manual'
          ? null
          : await _relaySession(settings);

      if (replacement != null &&
          job.sourceType != 'manual' &&
          settings.relayBaseUrl?.isNotEmpty == true &&
          relaySession == null) {
        throw const IntegrationException(
          integration: 'ClassSync Relay',
          code: 'replacement_waiting_for_relay',
          userMessage:
              'Waiting for the configured relay before replacing the Notion page, to avoid a second device publishing it.',
          retryable: true,
        );
      }

      LectureTranscript transcript;
      if (job.transcriptJson case final stored?) {
        transcript = LectureTranscript.fromStoredJson(stored);
      } else {
        if (job.sourceType == 'manual') {
          throw const IntegrationException(
            integration: 'ClassSync',
            code: 'manual_transcript_removed',
            userMessage:
                'This manual transcript is no longer stored. Import it again to recover it.',
            retryable: false,
          );
        }
        await _renewLease(jobId, owner);
        await _database.setJobStatus(
          jobId,
          SyncJobStatus.fetchingTranscript,
          'Fetching transcript from Fireflies',
        );
        transcript = await _fetchFirefliesTranscript(job, owner);
        await _checkpoint(
          jobId,
          owner,
          () => _database.saveTranscript(jobId, transcript),
        );
      }

      if (transcript.firefliesId != job.firefliesId) {
        throw const IntegrationException(
          integration: 'Fireflies',
          code: 'transcript_identity_mismatch',
          userMessage:
              'Recording identity does not match the queued lecture. No summary was sent.',
          retryable: false,
        );
      }
      var subjects = await _database.readActiveSubjects();
      if (subjects.isEmpty) subjects = await refreshActiveSubjects();

      if (relaySession != null && job.sourceType != 'manual') {
        final claim = await _relay.claim(
          baseUrl: settings.relayBaseUrl!,
          token: relaySession,
          firefliesId: job.firefliesId,
          reprocessPageId: _reprocessClaimPage(job),
        );
        final pageId = claim.notionPageId?.trim();
        if (claim.completed &&
            pageId != null &&
            notionPageIdentity(pageId).trim().isNotEmpty &&
            replacement == null) {
          // A previous attempt can commit on the relay and stop before the
          // local completion checkpoint. The relay only returns a page ID.
          final samePage =
              job.notionPageId != null &&
              notionPageIdentity(job.notionPageId!.trim()) ==
                  notionPageIdentity(pageId);
          final pageUrl = samePage ? job.notionUrl : null;
          await _checkpoint(jobId, owner, () async {
            await _database.saveNotionPage(jobId, pageId, pageUrl);
            await _database.setJobStatus(
              jobId,
              SyncJobStatus.duplicate,
              'Relay confirmed this lecture was already published',
              terminal: true,
            );
            if (settings.cleanCompletedPayloads && !settings.keepTranscripts) {
              await _database.clearTranscriptPayload(jobId);
            }
          });
          return true;
        }
        if ((!claim.acquired || claim.completed) &&
            !(claim.completed &&
                replacement?.newPageId != null &&
                notionPageIdentity(claim.notionPageId ?? '') ==
                    notionPageIdentity(replacement!.newPageId!))) {
          await _checkpoint(
            jobId,
            owner,
            () => _database.deferContendedJob(
              jobId,
              DateTime.now().toUtc().add(const Duration(minutes: 2)),
            ),
          );
          return true;
        }
      }

      ClassificationResult? classification;
      if (job.classificationCandidatesJson case final encoded?) {
        classification = ClassificationResult.fromJson(
          jsonDecode(encoded) as Map<String, dynamic>,
        );
      }
      AcademicSubject? subject;
      if (job.subjectId case final selectedId?) {
        subject = subjects
            .where((item) => item.notionId == selectedId)
            .firstOrNull;
      }
      if (classification == null && subject == null) {
        await _renewLease(jobId, owner);
        await _database.setJobStatus(
          jobId,
          SyncJobStatus.classifying,
          settings.useAiClassification
              ? 'Classifying against active Notion classes'
              : 'Preparing manual class selection',
        );
        final correction = await _database.matchingCorrection(transcript.title);
        final correctedSubject = correction == null
            ? null
            : subjects
                  .where((item) => item.notionId == correction.subjectId)
                  .firstOrNull;
        if (correctedSubject == null) {
          final context = await _timetableContext(
            transcript,
            includeImported: settings.academicIntegrationsEnabled,
          );
          if (settings.useAiClassification) {
            final semantic = await _gemini.classify(
              apiKey: geminiKey,
              model: settings.classificationModel,
              transcript: transcript,
              subjects: subjects,
              timetableContext: context,
            );
            classification = TimetableMatcher.combine(
              semantic,
              context,
              subjects,
            );
          } else {
            classification = _manualClassification(subjects, context);
          }
        } else {
          classification = ClassificationResult(
            decision: ClassificationDecision.match,
            subjectId: correctedSubject.notionId,
            subjectName: correctedSubject.name,
            confidence: 1,
            candidates: [
              ClassificationCandidate(
                subjectId: correctedSubject.notionId,
                subjectName: correctedSubject.name,
                confidence: 1,
              ),
            ],
            reasoningSummary: const ['Local correction matched title'],
          );
        }
        await _checkpoint(
          jobId,
          owner,
          () => _database.saveClassification(jobId, classification!),
        );
        if (classification.decision == ClassificationDecision.notALecture) {
          await _checkpoint(
            jobId,
            owner,
            () => _database.setJobStatus(
              jobId,
              SyncJobStatus.needsReview,
              'Gemini classified recording as not a lecture; confirm or discard it',
            ),
          );
          if (settings.notificationsEnabled) {
            await _quietNotification(() => _notifier.needsReview(jobId));
          }
          return true;
        }
        subject = subjects
            .where((item) => item.notionId == classification!.subjectId)
            .firstOrNull;
      }

      if (subject == null) {
        await _checkpoint(
          jobId,
          owner,
          () => _database.setJobStatus(
            jobId,
            SyncJobStatus.needsReview,
            'No valid class could be selected',
          ),
        );
        if (settings.notificationsEnabled) {
          await _quietNotification(() => _notifier.needsReview(jobId));
        }
        return true;
      }

      job = await _database.readJob(jobId);
      if (job == null) return false;
      final storedSummaryPartials = await _database.readSummaryPartials(jobId);
      final summaryLanguageOverride = summaryLanguageOverrideFromPartials(
        storedSummaryPartials,
      );
      final summarySettings = summaryLanguageOverride == null
          ? settings
          : settings.copyWith(summaryLanguage: summaryLanguageOverride);
      LectureSummary summary;
      if (job.summaryJson case final encoded?) {
        summary = LectureSummary.decode(encoded);
      } else {
        await _renewLease(jobId, owner);
        await _renewRemoteClaim(job, settings, relaySession);
        await _database.setJobStatus(
          jobId,
          SyncJobStatus.summarizing,
          'Generating structured study summary',
        );
        summary = await _gemini.summarizeResumable(
          apiKey: geminiKey,
          model: settings.summaryModel,
          transcript: transcript,
          subject: subject,
          settings: summarySettings,
          courseContext: (await _database.readAcademicRecords())
              .where(
                (record) =>
                    record.subjectId == subject!.notionId &&
                    (settings.academicIntegrationsEnabled ||
                        !isImportedAcademicSource(record.source)) &&
                    (record.kind == AcademicRecordKind.fucProfile ||
                        record.kind == AcademicRecordKind.lessonSummary),
              )
              .take(8)
              .toList(),
          completedPartials: summaryContentPartials(storedSummaryPartials),
          onCheckpoint: (partials) async {
            await _checkpoint(
              jobId,
              owner,
              () => _database.saveSummaryPartials(
                jobId,
                summaryPartialsWithLanguage(partials, summaryLanguageOverride),
              ),
            );
            await _renewRemoteClaim(job!, settings, relaySession);
          },
        );
        await _checkpoint(
          jobId,
          owner,
          () => _database.saveSummary(jobId, summary),
        );
        if (summaryLanguageOverride != null) {
          await _checkpoint(
            jobId,
            owner,
            () => _database.saveSummaryPartials(
              jobId,
              summaryPartialsWithLanguage(const [], summaryLanguageOverride),
            ),
          );
        }
      }

      final confidence =
          classification?.confidence ?? job.classificationConfidence ?? 1.0;
      final policyAction = classification == null
          ? ClassificationAction.autoPublish
          : ClassificationPolicy(
              autoPublishThreshold: settings.autoClassifyThreshold,
              reviewThreshold: settings.reviewThreshold,
            ).evaluate(classification);
      final autoPublish =
          forcePublish ||
          (replacement != null &&
              job.subjectId != null &&
              classification == null) ||
          policyAction == ClassificationAction.autoPublish;
      if (!autoPublish) {
        await _checkpoint(
          jobId,
          owner,
          () => _database.setJobStatus(
            jobId,
            SyncJobStatus.needsReview,
            confidence < settings.reviewThreshold
                ? 'Classification below review threshold'
                : 'Class confirmation required before publishing',
          ),
        );
        if (settings.notificationsEnabled) {
          await _quietNotification(() => _notifier.needsReview(jobId));
        }
        return true;
      }

      if (replacement == null) {
        await _checkpoint(
          jobId,
          owner,
          () => _saveLectureTasks(job!, subject!, summary),
        );
      }

      final summariesId = settings.notionSummariesDataSourceId;
      if (summariesId == null || summariesId.isEmpty) {
        throw const IntegrationException(
          integration: 'Notion',
          code: 'summaries_mapping_missing',
          userMessage:
              'Select the Histórico de Resumos data source in Settings.',
          retryable: false,
        );
      }
      await _checkpoint(
        jobId,
        owner,
        () => _database.setJobStatus(
          jobId,
          SyncJobStatus.publishing,
          'Publishing to Notion',
        ),
      );
      job = await _database.readJob(jobId);
      if (job == null) return false;
      await _renewLease(jobId, owner);
      if (replacement != null) {
        await _publishReplacement(
          job,
          replacement,
          settings,
          relaySession,
          notionToken,
          transcript,
          subject,
          summary,
          owner,
        );
        return true;
      }
      await _publicationLease(job, settings, relaySession, notionToken, owner);
      if (job.publicationAttemptSource != null &&
          notionPageIdentity(job.publicationAttemptSource!) !=
              notionPageIdentity(summariesId)) {
        throw const IntegrationException(
          integration: 'Notion',
          code: 'publication_scope_changed',
          userMessage:
              'Reconnect the original summaries database to recover the pending publication.',
          retryable: false,
        );
      }
      if (job.notionPageId == null && settings.notionMetadataEnabled) {
        final existing = await _notion.findSummaryByFirefliesId(
          token: notionToken,
          dataSourceId: summariesId,
          firefliesId: job.firefliesId,
        );
        if (existing != null) {
          await _checkpoint(
            jobId,
            owner,
            () => _database.saveNotionPage(jobId, existing.id, existing.url),
          );
          await _publicationLease(
            job,
            settings,
            relaySession,
            notionToken,
            owner,
          );
          await _notion.ensureSummaryContent(
            token: notionToken,
            pageId: existing.id,
            summary: summary,
            lectureDate: transcript.date,
            firefliesUrl: transcript.firefliesUrl,
            onCheckpoint: () => _publicationLease(
              job!,
              settings,
              relaySession,
              notionToken,
              owner,
            ),
          );
          await _renewLease(jobId, owner);
          await _publicationLease(
            job,
            settings,
            relaySession,
            notionToken,
            owner,
          );
          await _completeRemoteClaim(job, settings, relaySession, existing.id);
          await _checkpoint(jobId, owner, () async {
            await _database.setJobStatus(
              jobId,
              SyncJobStatus.duplicate,
              'Existing Notion summary linked; duplicate prevented',
              terminal: true,
            );
            if (settings.cleanCompletedPayloads && !settings.keepTranscripts) {
              await _database.clearTranscriptPayload(jobId);
            }
          });
          return true;
        }
      }
      if (job.notionPageId == null) {
        if (job.publicationAttemptSource != null) throw _createUnconfirmed;
        await _renewLease(jobId, owner);
        await _publicationLease(
          job,
          settings,
          relaySession,
          notionToken,
          owner,
        );
        final intent = _uuid.v4();
        if (relaySession != null && job.sourceType != 'manual') {
          final allowed = await _relay.reservePublication(
            baseUrl: settings.relayBaseUrl!,
            token: relaySession,
            firefliesId: job.firefliesId,
            intent: intent,
          );
          if (!allowed) {
            await _checkpoint(
              jobId,
              owner,
              () => _database.checkpointPublicationAttempt(jobId, summariesId),
            );
            throw _createUnconfirmed;
          }
        }
        await _checkpoint(
          jobId,
          owner,
          () => _database.checkpointPublicationAttempt(jobId, summariesId),
        );
        NotionPageRef page;
        try {
          await _publicationLease(
            job,
            settings,
            relaySession,
            notionToken,
            owner,
          );
          page = await _notion.createSummaryPage(
            token: notionToken,
            dataSourceId: summariesId,
            firefliesId: job.firefliesId,
            lectureDate: transcript.date,
            subjectId: subject.notionId,
            summary: summary,
            includeMetadata: settings.notionMetadataEnabled,
          );
        } on IntegrationException catch (error) {
          if (const {400, 401, 403, 404, 429}.contains(error.statusCode)) {
            await _renewLease(jobId, owner);
            if (relaySession != null && job.sourceType != 'manual') {
              await _relay.releasePublication(
                baseUrl: settings.relayBaseUrl!,
                token: relaySession,
                firefliesId: job.firefliesId,
                intent: intent,
              );
            }
            await _checkpoint(
              jobId,
              owner,
              () => _database.checkpointPublicationAttempt(jobId, null),
            );
          }
          rethrow;
        }
        await _checkpoint(
          jobId,
          owner,
          () => _database.saveNotionPage(jobId, page.id, page.url),
        );
        job = await _database.readJob(jobId);
        if (job == null) return false;
      }
      await _renewLease(jobId, owner);
      await _publicationLease(job, settings, relaySession, notionToken, owner);
      if (job.reprocessMode == 'replace') {
        await _notion.replaceSummaryPage(
          token: notionToken,
          pageId: job.notionPageId!,
          firefliesId: job.firefliesId,
          lectureDate: transcript.date,
          subjectId: subject.notionId,
          summary: summary,
          firefliesUrl: transcript.firefliesUrl,
          includeMetadata: settings.notionMetadataEnabled,
          onCheckpoint: () => _publicationLease(
            job!,
            settings,
            relaySession,
            notionToken,
            owner,
          ),
        );
        await _checkpoint(jobId, owner, () => _database.finishReprocess(jobId));
      } else {
        await _notion.ensureSummaryContent(
          token: notionToken,
          pageId: job.notionPageId!,
          summary: summary,
          lectureDate: transcript.date,
          firefliesUrl: transcript.firefliesUrl,
          onCheckpoint: () => _publicationLease(
            job!,
            settings,
            relaySession,
            notionToken,
            owner,
          ),
        );
      }
      await _renewLease(jobId, owner);
      await _publicationLease(job, settings, relaySession, notionToken, owner);
      final pageId = job.notionPageId!;
      await _completeRemoteClaim(job, settings, relaySession, pageId);
      await _checkpoint(jobId, owner, () async {
        await _database.setJobStatus(
          jobId,
          SyncJobStatus.success,
          'Published to Notion',
          terminal: true,
        );
        if (settings.cleanCompletedPayloads && !settings.keepTranscripts) {
          await _database.clearTranscriptPayload(jobId);
        }
      });
      if (settings.notificationsEnabled) {
        await _quietNotification(() => _notifier.success(jobId, subject!.name));
      }
      return true;
    } on IntegrationException catch (error) {
      await _recordFailure(jobId, owner, error);
      return false;
    } catch (_) {
      await _recordFailure(
        jobId,
        owner,
        IntegrationException(
          integration: 'ClassSync',
          code: 'unexpected',
          userMessage:
              'An unexpected sync error occurred. Retry this recording or check its connection settings.',
          retryable: true,
        ),
      );
      return false;
    }
  }

  Future<void> _assertReplacementScope(
    SummaryReplacement replacement,
    String token,
  ) async {
    final current = await _database.readSettings();
    final liveToken = await _credentials.read(CredentialKey.notionToken);
    if (!current.notionMetadataEnabled ||
        current.notionSummariesDataSourceId == null ||
        notionPageIdentity(current.notionSummariesDataSourceId!) !=
            notionPageIdentity(replacement.dataSourceId) ||
        liveToken != token) {
      throw const IntegrationException(
        integration: 'Notion',
        code: 'replacement_scope_changed',
        userMessage:
            'The Notion connection or summaries database changed. Reconnect the original database before retrying.',
        retryable: false,
      );
    }
  }

  Future<void> _publishReplacement(
    SyncJob job,
    SummaryReplacement replacement,
    AppSettings settings,
    String? relaySession,
    String token,
    LectureTranscript transcript,
    AcademicSubject subject,
    LectureSummary summary,
    String owner,
  ) async {
    await _assertReplacementScope(replacement, token);
    await _renewLease(job.id, owner);
    await _renewRemoteClaim(job, settings, relaySession);
    await _notion.validateReplacementSource(
      token: token,
      pageId: replacement.oldPageId,
      dataSourceId: replacement.dataSourceId,
      firefliesId: job.firefliesId,
    );

    var newId = replacement.newPageId;
    var newUrl = replacement.newPageUrl;
    if (newId == null) {
      var candidate = await _notion.findSummaryByFirefliesId(
        token: token,
        dataSourceId: replacement.dataSourceId,
        firefliesId: replacement.marker,
      );
      if (candidate == null) {
        if (replacement.createAttempted) {
          // A timed-out POST can have created a page. Retry lookup only; a
          // second POST is not safe even if Notion's index is briefly behind.
          throw const IntegrationException(
            integration: 'Notion',
            code: 'replacement_create_unconfirmed',
            userMessage:
                'Notion has not confirmed the replacement page. ClassSync will check again without creating another page. The old page was not archived.',
            retryable: true,
          );
        }
        await _assertReplacementScope(replacement, token);
        await _renewLease(job.id, owner);
        await _database.checkpointSummaryReplacement(
          job.id,
          replacement,
          expectedLeaseOwner: owner,
        );
        try {
          candidate = await _notion.createSummaryPage(
            token: token,
            dataSourceId: replacement.dataSourceId,
            firefliesId: replacement.marker,
            lectureDate: transcript.date,
            subjectId: subject.notionId,
            summary: summary,
            includeMetadata: true,
          );
        } on IntegrationException catch (error) {
          // Explicit rejection proves the server did not create the page.
          // Transport timeouts/5xx/409 stay lookup-only.
          if (const {400, 401, 403, 404, 429}.contains(error.statusCode)) {
            await _database.checkpointSummaryReplacement(
              job.id,
              replacement,
              createAttempted: false,
              expectedLeaseOwner: owner,
            );
          }
          rethrow;
        }
      }
      newId = candidate.id;
      newUrl = candidate.url;
      if (notionPageIdentity(newId) ==
          notionPageIdentity(replacement.oldPageId)) {
        throw _replacementInProgress;
      }
      await _database.checkpointSummaryReplacement(
        job.id,
        replacement,
        newPageId: newId,
        newPageUrl: newUrl,
        expectedLeaseOwner: owner,
      );
    }
    if (notionPageIdentity(newId) ==
        notionPageIdentity(replacement.oldPageId)) {
      throw _replacementInProgress;
    }
    await _assertReplacementScope(replacement, token);
    await _notion.validateReplacementCandidate(
      token: token,
      pageId: newId,
      dataSourceId: replacement.dataSourceId,
      marker: replacement.marker,
      firefliesId: job.firefliesId,
      subjectId: subject.notionId,
    );
    await _notion.ensureSummaryContent(
      token: token,
      pageId: newId,
      summary: summary,
      lectureDate: transcript.date,
      firefliesUrl: transcript.firefliesUrl,
      onCheckpoint: () =>
          _publicationLease(job, settings, relaySession, token, owner),
    );
    await _assertReplacementScope(replacement, token);
    await _renewLease(job.id, owner);
    await _renewRemoteClaim(job, settings, relaySession);
    await _notion.promoteReplacementPage(
      token: token,
      pageId: newId,
      dataSourceId: replacement.dataSourceId,
      marker: replacement.marker,
      firefliesId: job.firefliesId,
    );
    await _notion.validateReplacementSource(
      token: token,
      pageId: newId,
      dataSourceId: replacement.dataSourceId,
      firefliesId: job.firefliesId,
    );
    await _completeRemoteClaim(job, settings, relaySession, newId);
    final publishedId = newId;
    await _database.transaction(() async {
      final current = await _database.readJob(job.id);
      if (current?.leaseOwner != owner ||
          current?.summaryReplacement?.oldPageId != replacement.oldPageId) {
        throw _replacementInProgress;
      }
      await _database.checkpointSummaryReplacement(
        job.id,
        replacement,
        newPageId: publishedId,
        newPageUrl: newUrl,
        published: true,
        expectedLeaseOwner: owner,
      );
      await _database.saveNotionPage(job.id, publishedId, newUrl);
      await _database.finishReprocess(job.id);
      await _saveLectureTasks(job, subject, summary);
      await _database.setJobStatus(
        job.id,
        SyncJobStatus.success,
        'Replacement published to Notion',
        terminal: true,
      );
      if (settings.cleanCompletedPayloads && !settings.keepTranscripts) {
        await _database.clearTranscriptPayload(job.id);
      }
    });
    final publishedJob = await _database.readJob(job.id);
    final journal = publishedJob?.summaryReplacement;
    if (publishedJob != null && journal != null) {
      try {
        await _archivePreviousSummary(publishedJob, journal, token);
      } on IntegrationException {
        // This is a separate, explicit recovery action. The newly verified
        // summary stays active and no further page is created.
        await _database.addJobEvent(
          job.id,
          SyncJobStatus.success,
          'New summary published. Previous Notion page still needs archiving.',
        );
      }
    }
    if (settings.notificationsEnabled) {
      await _quietNotification(() => _notifier.success(job.id, subject.name));
    }
  }

  Future<void> _archivePreviousSummary(
    SyncJob job,
    SummaryReplacement replacement,
    String token,
  ) async {
    final current = await _database.readJob(job.id);
    final target = replacement.newPageId;
    if (current == null ||
        target == null ||
        !replacement.published ||
        current.summaryReplacement?.oldPageId != replacement.oldPageId ||
        current.notionPageId == null ||
        notionPageIdentity(current.notionPageId!) !=
            notionPageIdentity(target)) {
      throw _replacementInProgress;
    }
    await _assertReplacementScope(replacement, token);
    await _notion.archiveSupersededSummary(
      token: token,
      oldPageId: replacement.oldPageId,
      publishedPageId: target,
      dataSourceId: replacement.dataSourceId,
      firefliesId: job.firefliesId,
    );
    await _database.transaction(() async {
      final latest = await _database.readJob(job.id);
      if (latest?.summaryReplacement?.oldPageId != replacement.oldPageId ||
          latest?.summaryReplacement?.newPageId != target) {
        return;
      }
      await _database.clearSummaryReplacement(
        job.id,
        archivedPageId: replacement.oldPageId,
      );
      await _database.addJobEvent(
        job.id,
        SyncJobStatus.success,
        'Previous Notion page archived (not moved to Trash)',
      );
    });
  }

  Future<void> _saveLectureTasks(
    SyncJob job,
    AcademicSubject subject,
    LectureSummary summary,
  ) => _database.transaction(() async {
    final current = await _database.readAcademicRecords(
      source: AcademicSource.manual,
      kind: AcademicRecordKind.lectureTask,
    );
    final retained = current
        .where((record) => record.payload['sourceLectureId'] != job.id)
        .toList();
    final protected = <String, AcademicRecord>{
      for (final record in current)
        if (record.payload['sourceLectureId'] == job.id &&
            (record.payload['userEdited'] == true ||
                record.payload['status'] == LectureTaskStatus.completed.name ||
                record.payload['status'] == LectureTaskStatus.dismissed.name))
          record.key: record.copyWith(
            subjectId: subject.notionId,
            payload: {
              ...record.payload,
              'subjectId': subject.notionId,
              'subjectName': subject.name,
            },
          ),
    };
    final generated = <AcademicRecord>[];
    final seen = <String>{};
    for (final candidate in summary.actionItems) {
      final normalized = SubjectMapper.normalize(candidate.title);
      final due = candidate.dueAt?.toUtc().toIso8601String() ?? 'undated';
      if (normalized.isEmpty || !seen.add('$normalized:$due')) continue;
      final id = _uuid.v5(
        Namespace.url.value,
        'classsync:task:${job.firefliesId}:$normalized:$due',
      );
      final task = LectureTask(
        id: id,
        title: candidate.title.trim(),
        description: candidate.description.trim(),
        sourceLectureId: job.id,
        sourceLectureTitle: job.title,
        subjectId: subject.notionId,
        subjectName: subject.name,
        dueAt: candidate.dueAt,
        confidence: candidate.confidence,
        supportingSegment: candidate.supportingSegment,
        timestampSeconds: candidate.timestampSeconds,
        status: LectureTaskStatus.pending,
      );
      generated.add(
        AcademicRecord(
          key: AcademicRecord.keyFor(
            AcademicSource.manual,
            AcademicRecordKind.lectureTask,
            id,
          ),
          source: AcademicSource.manual,
          kind: AcademicRecordKind.lectureTask,
          externalId: id,
          title: task.title,
          subjectId: task.subjectId,
          startsAt: task.dueAt,
          payload: task.toJson(),
          syncedAt: DateTime.now().toUtc(),
        ),
      );
    }
    await _database.replaceAcademicRecords(
      source: AcademicSource.manual,
      kind: AcademicRecordKind.lectureTask,
      records: [
        ...retained,
        ...{
          for (final record in generated) record.key: record,
          ...protected,
        }.values,
      ],
    );
  });

  Future<TimetableContext> _timetableContext(
    LectureTranscript transcript, {
    required bool includeImported,
  }) async {
    final timetableRecords = includeImported
        ? await _database.readAcademicRecords(
            kind: AcademicRecordKind.timetable,
          )
        : <AcademicRecord>[];
    final slots = <TimetableSlot>[];
    for (final record in timetableRecords) {
      try {
        slots.add(TimetableSlot.fromJson(record.payload));
      } on FormatException {
        // A stale malformed cache row cannot block lecture processing.
      }
    }
    final lastSentenceSecond = transcript.sentences
        .map((item) => item.endTimeSeconds ?? item.startTimeSeconds ?? 0)
        .fold<double>(0, (maximum, value) => value > maximum ? value : maximum);
    return TimetableMatcher.match(
      meetingStart: transcript.date,
      meetingEnd: transcript.date.add(
        Duration(
          seconds: lastSentenceSecond > 0 ? lastSentenceSecond.ceil() : 5400,
        ),
      ),
      slots: slots,
    );
  }

  ClassificationResult _manualClassification(
    List<AcademicSubject> subjects,
    TimetableContext context,
  ) {
    final ordered = [...subjects]
      ..sort((left, right) {
        final leftMatches = context.subjectIds.contains(left.notionId);
        final rightMatches = context.subjectIds.contains(right.notionId);
        if (leftMatches != rightMatches) return leftMatches ? -1 : 1;
        return left.name.toLowerCase().compareTo(right.name.toLowerCase());
      });
    return ClassificationResult(
      decision: ClassificationDecision.uncertain,
      confidence: 0,
      candidates: ordered
          .map(
            (subject) => ClassificationCandidate(
              subjectId: subject.notionId,
              subjectName: subject.name,
              confidence: context.subjectIds.contains(subject.notionId)
                  ? 0.65
                  : 0,
            ),
          )
          .toList(),
      reasoningSummary: [
        'AI class identification is disabled; manual selection required',
        context.explanation,
      ],
    );
  }

  Future<T> _checkpoint<T>(
    String jobId,
    String owner,
    Future<T> Function() write,
  ) => _database.transaction(() async {
    await _renewLease(jobId, owner);
    return write();
  });

  Future<void> _publicationLease(
    SyncJob job,
    AppSettings settings,
    String? session,
    String token,
    String owner,
  ) async {
    await _renewLease(job.id, owner);
    final current = await _database.readSettings();
    final liveToken = await _credentials.read(CredentialKey.notionToken);
    final dataSource = settings.notionSummariesDataSourceId;
    if (dataSource == null ||
        current.notionSummariesDataSourceId == null ||
        notionPageIdentity(dataSource) !=
            notionPageIdentity(current.notionSummariesDataSourceId!) ||
        current.notionMetadataEnabled != settings.notionMetadataEnabled ||
        liveToken != token) {
      throw const IntegrationException(
        integration: 'Notion',
        code: 'publication_scope_changed',
        userMessage:
            'The Notion connection or summaries database changed. Reconnect the original database before retrying.',
        retryable: false,
      );
    }
    await _renewRemoteClaim(job, settings, session);
  }

  Future<void> _renewLease(String jobId, String owner) async {
    if (!await _database.renewLease(jobId, owner)) {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'lease_lost',
        userMessage:
            'This sync job was taken over by another ClassSync worker.',
        retryable: true,
      );
    }
  }

  /// Foreground playback only. Never writes a transcript back to storage or
  /// sends its contents to Gemini, Notion or the relay.
  Future<LectureTranscript> readTranscriptForDisplay(String jobId) async {
    await requireLectureWorkspace();
    final job = await _database.readJob(jobId);
    if (job?.transcriptJson case final cached?) {
      return LectureTranscript.fromStoredJson(cached);
    }
    if (job == null || job.sourceType == 'manual') {
      throw const IntegrationException(
        integration: 'ClassSync',
        code: 'transcript_unavailable',
        userMessage: 'No transcript is stored for this recording.',
        retryable: false,
      );
    }
    final connections = await _credentials.readFirefliesConnections();
    final source = job.sourceType;
    final account = source.startsWith('fireflies:')
        ? connections
              .where((item) => 'fireflies:${item.id}' == source)
              .firstOrNull
        : source == 'fireflies' && connections.length == 1
        ? connections.single
        : null;
    if (account == null) {
      throw const IntegrationException(
        integration: 'Fireflies',
        code: 'transcript_reconnect_source',
        userMessage:
            'Reconnect the Fireflies account that owns this recording to read its transcript.',
        retryable: false,
      );
    }
    final transcript = await _fireflies.fetchTranscript(
      apiKey: account.apiKey,
      transcriptId: job.firefliesId,
    );
    final latest = await _database.readJob(jobId);
    final stillConnected = (await _credentials.readFirefliesConnections()).any(
      (item) => item.id == account.id && item.apiKey == account.apiKey,
    );
    if (!stillConnected ||
        latest == null ||
        latest.firefliesId != job.firefliesId ||
        latest.sourceType != source) {
      throw const IntegrationException(
        integration: 'Fireflies',
        code: 'transcript_source_changed',
        userMessage:
            'The recording connection changed. Open the transcript again.',
        retryable: false,
      );
    }
    return transcript;
  }

  Future<LectureTranscript> _fetchFirefliesTranscript(
    SyncJob job,
    String owner,
  ) async {
    final connections = await _credentials.readFirefliesConnections();
    if (connections.isEmpty) {
      throw const IntegrationException(
        integration: 'Fireflies',
        code: 'not_configured',
        userMessage: 'Add at least one Fireflies connection in Settings.',
        retryable: false,
      );
    }
    final sourceId = job.sourceType.startsWith('fireflies:')
        ? job.sourceType.substring('fireflies:'.length)
        : null;
    final exact = connections.where((item) => item.id == sourceId).toList();
    final ordered = exact.isNotEmpty ? exact : connections;
    IntegrationException? lastFailure;
    IntegrationException? retryableFailure;
    for (final connection in ordered) {
      try {
        final transcript = await _fireflies.fetchTranscript(
          apiKey: connection.apiKey,
          transcriptId: job.firefliesId,
        );
        final sourceType = 'fireflies:${connection.id}';
        if (job.sourceType != sourceType) {
          await _checkpoint(
            job.id,
            owner,
            () => _database.setJobSourceType(job.id, sourceType),
          );
        }
        return transcript;
      } on IntegrationException catch (failure) {
        lastFailure = failure;
        if (failure.retryable) retryableFailure ??= failure;
      }
    }
    throw retryableFailure ??
        lastFailure ??
        const IntegrationException(
          integration: 'Fireflies',
          code: 'transcript_unavailable',
          userMessage:
              'No named Fireflies connection can access this transcript.',
          retryable: false,
        );
  }

  Future<String?> _relaySession(AppSettings settings) async {
    final baseUrl = settings.relayBaseUrl;
    final bootstrap = await _credentials.read(CredentialKey.relayDeviceToken);
    final account = await _credentials.read(
      CredentialKey.syncAccountAuthSecret,
    );
    final device = await _credentials.read(CredentialKey.relayDeviceCredential);
    if (baseUrl == null ||
        baseUrl.isEmpty ||
        (bootstrap?.isNotEmpty != true &&
            account?.isNotEmpty != true &&
            device?.isNotEmpty != true)) {
      return null;
    }
    return _relay.ensureDeviceSession(
      baseUrl: baseUrl,
      bootstrapToken: bootstrap ?? '',
      credentials: _credentials,
    );
  }

  Future<void> _renewRemoteClaim(
    SyncJob job,
    AppSettings settings,
    String? session,
  ) async {
    if (session == null || job.sourceType == 'manual') return;
    final claim = await _relay.claim(
      baseUrl: settings.relayBaseUrl!,
      token: session,
      firefliesId: job.firefliesId,
      reprocessPageId: _reprocessClaimPage(job),
    );
    final candidate = job.summaryReplacement?.newPageId;
    final alreadyPublishedByThisOperation =
        claim.completed &&
        candidate != null &&
        notionPageIdentity(claim.notionPageId ?? '') ==
            notionPageIdentity(candidate);
    if (!claim.acquired && !alreadyPublishedByThisOperation) {
      throw const IntegrationException(
        integration: 'ClassSync Relay',
        code: 'claim_lost',
        userMessage: 'Another ClassSync device took over this lecture.',
        retryable: true,
      );
    }
  }

  Future<void> _completeRemoteClaim(
    SyncJob job,
    AppSettings settings,
    String? session,
    String notionPageId,
  ) async {
    if (session == null || job.sourceType == 'manual') return;
    await _relay.completeClaim(
      baseUrl: settings.relayBaseUrl!,
      token: session,
      firefliesId: job.firefliesId,
      notionPageId: notionPageId,
    );
  }

  Future<void> _recordFailure(
    String jobId,
    String owner,
    IntegrationException error,
  ) async {
    ModelRetryPrompt? modelPrompt;
    final recorded = await _database.transaction(() async {
      final current = await _database.readJob(jobId);
      if (current == null || current.leaseOwner != owner) return false;
      if (error.integration == 'ClassSync Relay' &&
          error.code == 'claim_lost') {
        await _database.deferContendedJob(
          jobId,
          DateTime.now().toUtc().add(const Duration(minutes: 2)),
        );
        return false;
      }
      final nextAttempt = current.attemptCount + 1;
      final retryable =
          error.retryable && _retryPolicy.shouldRetry(nextAttempt);
      final delay =
          error.retryAfter ??
          _retryPolicy.delayFor(nextAttempt, jitterSeed: jobId.hashCode);
      await _database.markFailure(
        id: jobId,
        errorType: '${error.integration}.${error.code}',
        message: SecretRedactor.redact(error.userMessage),
        retryable: retryable,
        nextRetryAt: retryable ? DateTime.now().toUtc().add(delay) : null,
      );
      final operation = switch (current.status) {
        SyncJobStatus.classifying => GeminiOperation.classification,
        SyncJobStatus.summarizing => GeminiOperation.summary,
        _ => null,
      };
      if (error.integration == 'Gemini' &&
          operation != null &&
          nextAttempt >= 3 &&
          (nextAttempt == 3 || nextAttempt == 6 || !retryable)) {
        final settings = await _database.readSettings();
        modelPrompt = ModelRetryPrompt(
          jobId: jobId,
          operation: operation,
          currentModel: operation == GeminiOperation.classification
              ? settings.classificationModel
              : settings.summaryModel,
          attemptCount: nextAttempt,
          message: SecretRedactor.redact(error.userMessage),
          retryScheduled: retryable,
        );
      }
      return true;
    });
    if (recorded && modelPrompt != null) {
      _onModelRetrySuggested?.call(modelPrompt!);
    }
    if (recorded && (await _database.readSettings()).notificationsEnabled) {
      await _quietNotification(
        () =>
            _notifier.failure(jobId, SecretRedactor.redact(error.userMessage)),
      );
    }
  }

  Future<void> _quietNotification(Future<void> Function() deliver) async {
    try {
      await deliver();
    } catch (_) {
      // The persisted job/timeline remains authoritative even if the OS
      // denies or fails to deliver a toast.
    }
  }

  Future<String> _requiredCredential(CredentialKey key) async {
    final value = await _credentials.read(key);
    if (value == null || value.isEmpty) {
      throw IntegrationException(
        integration: switch (key) {
          CredentialKey.firefliesApiKey => 'Fireflies',
          CredentialKey.geminiApiKey => 'Gemini',
          CredentialKey.notionToken => 'Notion',
          CredentialKey.relayDeviceToken => 'ClassSync Relay',
          CredentialKey.relayDeviceCredential => 'ClassSync Relay',
          _ => 'ClassSync account',
        },
        code: 'not_configured',
        userMessage: 'Required integration is not configured.',
        retryable: false,
      );
    }
    return value;
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
