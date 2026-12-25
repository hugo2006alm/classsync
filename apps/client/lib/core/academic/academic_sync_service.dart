import 'dart:async';

import 'package:collection/collection.dart';
import 'package:uuid/uuid.dart';

import '../../domain/academic/academic_hub_models.dart';
import '../../domain/academic/academic_hub_actions.dart';
import '../../domain/academic/manual_grade_validation.dart';
import '../../domain/academic/academic_models.dart';
import '../../domain/academic/local_academic_backup_payload.dart';
import '../../domain/academic/portal_record_validation.dart';
import '../database/classsync_database.dart';
import 'academic_account_guard.dart';
import 'moodle_intent_scope.dart';
import 'portal_intent_scope.dart';
import '../integrations/integration_exception.dart';
import '../integrations/moodle/moodle_client.dart';
import '../integrations/portal/isep_portal_client.dart';
import '../integrations/portal/portal_edition_exam_calendar.dart';
import '../notifications/classsync_notification_service.dart';
import '../security/secure_credential_store.dart';
import '../security/trusted_url_launcher.dart';

class AcademicSyncResult {
  const AcademicSyncResult({
    required this.saved,
    required this.sources,
    required this.errors,
  });

  final int saved;
  final Set<AcademicSource> sources;
  final List<String> errors;
  bool get configured => sources.isNotEmpty;
}

class AcademicSyncService implements AcademicHubActions {
  AcademicSyncService({
    required ClassSyncDatabase database,
    required SecureCredentialStore credentials,
    required PortalAdapter portal,
    required MoodleClient moodle,
    required ClassSyncNotificationService notifications,
    Future<void> Function()? synchronizeTasks,
    this.onConnectionChanged,
    bool Function()? networkAvailable,
    Future<void> Function(Duration)? delay,
  }) : _database = database,
       _credentials = credentials,
       _portal = portal,
       _moodle = moodle,
       _notifications = notifications,
       _synchronizeTasks = synchronizeTasks,
       _online = networkAvailable ?? (() => true),
       _delay = delay ?? Future<void>.delayed;

  final ClassSyncDatabase _database;
  final SecureCredentialStore _credentials;
  final PortalAdapter _portal;
  final MoodleClient _moodle;
  final ClassSyncNotificationService _notifications;
  final Future<void> Function()? _synchronizeTasks;
  final void Function()? onConnectionChanged;
  final bool Function() _online;
  final Future<void> Function(Duration) _delay;
  // Pending explicit native reminder effects are shared only by services
  // using the same DB instance in this isolate, not across native processes.
  static final _pendingEvaluationReminderActions =
      Expando<Map<String, ({Object owner, Object token})>>();
  final _evaluationReminderOwner = Object();
  bool _evaluationReminderDisposed = false;
  String? _sessionOwner;
  DateTime? _sessionEpoch;
  MoodleIntentScope? _moodleIntentScope;
  PortalIntentScope? _portalIntentScope;
  PortalIntentScope? get portalIntentScope => _portalIntentScope;

  void _invalidatePortalIntentScope() {
    _portalIntentScope?.invalidate();
    _portalIntentScope = null;
    if (_portal case final IsepPortalClient client) {
      client.invalidateExamProof();
    }
  }

  /// The scope is absent until a complete authenticated feed was saved.
  /// Preview code can use it for an exact local source binding; no upload or
  /// provider cache effect is performed by collecting this proof.
  MoodleIntentScope? get moodleIntentScope => _moodleIntentScope;
  void _invalidateMoodleIntentScope() {
    _moodleIntentScope?.invalidate();
    _moodleIntentScope = null;
  }

  bool _portalRefused = false;
  DateTime? _lastRecovery;
  DateTime? focusedWeek;

  // Only retry named read operations. Never replay a login, writes, parsing
  // failures or authorization failures. Each logical read gets one retry.
  Future<T> _read<T>(Future<T> Function() work, {bool portal = true}) async {
    for (var attempt = 0; ; attempt++) {
      if (!_online()) {
        throw const IntegrationException(
          integration: 'Network',
          code: 'offline',
          userMessage: 'No network connection. Your saved copy is available.',
          retryable: false,
        );
      }
      if (portal && _portalRefused) {
        throw const IntegrationException(
          integration: 'Portal',
          code: 'access_denied',
          userMessage: 'Portal access needs attention. Check the connection.',
          retryable: false,
        );
      }
      try {
        return await work();
      } on IntegrationException catch (error) {
        final auth =
            error.statusCode == 401 ||
            error.statusCode == 403 ||
            const {
              'invalid_credentials',
              'session_expired',
              'access_denied',
              'portal_guest_session',
              'portal_login_incomplete',
            }.contains(error.code);
        if (portal && auth) {
          _portalRefused = true;
          _invalidatePortalIntentScope();
        }
        final wait = error.retryAfter ?? const Duration(milliseconds: 450);
        if (auth ||
            !error.retryable ||
            attempt != 0 ||
            !_online() ||
            wait > const Duration(seconds: 2)) {
          rethrow;
        }
        await _delay(wait);
      }
    }
  }

  /// A foreground event is a hint, not a periodic network poll. Normal TTLs
  /// still apply. Only a confirmed reconnection may skip a recent failed
  /// attempt, never the successful-data TTL or credential backoff.
  Future<void> recoverVisible({bool reconnected = false}) async {
    if (!_online()) return;
    final stages = academicStagesForSection(focusedSection);
    if (stages.isEmpty) return;
    final now = DateTime.now();
    final reconnect =
        reconnected &&
        (_lastRecovery == null ||
            now.difference(_lastRecovery!) >= const Duration(seconds: 45));
    if (reconnect) _lastRecovery = now;
    await synchronize(
      force: false,
      onlyStages: stages,
      timetableFrom: focusedSection == 0 ? (focusedWeek ?? now) : null,
      reconnect: reconnect,
    );
  }

  @override
  Future<String> readPortalUsername() async =>
      await _credentials.read(CredentialKey.portalUsername) ?? '';

  @override
  Future<void> connectPortal({required String username, String? password}) =>
      AcademicAccountGuard.exclusive(() async {
        _invalidatePortalIntentScope();
        _sessionOwner = null;
        final cleanUsername = username.trim();
        final previous = await readPortalUsername();
        if (previous != cleanUsername &&
            (password == null || password.isEmpty)) {
          throw const AcademicActionFailure(
            'Enter the password for the new Portal account.',
          );
        }
        final secret = password?.isNotEmpty == true
            ? password!
            : await _credentials.read(CredentialKey.portalPassword);
        if (cleanUsername.isEmpty || secret == null || secret.isEmpty) {
          throw const AcademicActionFailure(
            'Enter a Portal username and password.',
          );
        }
        try {
          await _portal.authenticate(
            PortalCredentials(username: cleanUsername, password: secret),
          );
        } on IntegrationException catch (error) {
          throw AcademicActionFailure(error.userMessage);
        }
        if (previous != cleanUsername) {
          await cancelImportedReminders(portal: true);
          await _database.clearAcademicSourceCache(portal: true);
        }
        await _credentials.write(CredentialKey.portalUsername, cleanUsername);
        await _credentials.write(CredentialKey.portalPassword, secret);
        _sessionOwner = cleanUsername;
        _sessionEpoch = await _database.readCursor('account_epoch_academic');
        await _database.clearCursor('academic_authrefused_portal');
        onConnectionChanged?.call();
      });

  @override
  Future<void> connectMoodle({
    required String username,
    required String password,
  }) => AcademicAccountGuard.exclusive(() async {
    _invalidateMoodleIntentScope();
    if (password.isEmpty && username.trim() != await readPortalUsername()) {
      throw const AcademicActionFailure(
        'Enter the password for this Moodle account.',
      );
    }
    final secret = password.isEmpty
        ? await _credentials.read(CredentialKey.portalPassword) ?? ''
        : password;
    String token;
    try {
      token = await _moodle.authenticate(username: username, password: secret);
      await _moodle.testConnection(token);
    } on IntegrationException catch (error) {
      throw AcademicActionFailure(error.userMessage);
    }
    if (await _credentials.read(CredentialKey.moodleToken) != token) {
      await cancelImportedReminders(portal: false);
      await _database.clearAcademicSourceCache(portal: false);
    }
    await _credentials.write(CredentialKey.moodleToken, token);
    await _database.clearCursor('academic_authrefused_moodle');
    onConnectionChanged?.call();
  });

  @override
  Future<void> openSource(String url) async {
    final opened = await launchTrustedUrl(
      url,
      allowedHosts: const {'portal.isep.ipp.pt', 'moodle.isep.ipp.pt'},
    );
    if (!opened) {
      throw const AcademicActionFailure(
        'This academic source link is not trusted.',
      );
    }
  }

  Future<AcademicSyncResult>? _running;
  String? _requestKey;
  int focusedSection = 0;
  final _updates = StreamController<AcademicRefreshState>.broadcast();
  AcademicRefreshState refreshState = const AcademicRefreshState();
  Stream<AcademicRefreshState> get refreshUpdates => _updates.stream;
  void dispose() {
    _evaluationReminderDisposed = true;
    // Synchronous same-isolate disposal only revokes this service's tickets;
    // it cannot remove another service's newer accepted choice.
    _pendingEvaluationReminderActions[_database]?.removeWhere(
      (_, pending) => identical(pending.owner, _evaluationReminderOwner),
    );
    _invalidatePortalIntentScope();
    _invalidateMoodleIntentScope();
    _updates.close();
  }

  void _report({
    bool running = true,
    String? stage,
    List<String> errors = const [],
  }) {
    refreshState = AcademicRefreshState(
      running: running,
      stage: stage,
      errors: List.unmodifiable(errors),
    );
    if (!_updates.isClosed) _updates.add(refreshState);
  }

  Future<AcademicSyncResult> synchronize({
    bool force = true,
    Set<String>? onlyStages,
    DateTime? timetableFrom,
    bool reconnect = false,
  }) async {
    final key =
        '${reconnect ? 1 : 0}:${force ? 1 : 0}:${(onlyStages?.toList()?..sort())?.join(',') ?? '*'}:${timetableFrom == null ? 'today' : academicWeekKey(timetableFrom)}';
    final active = _running;
    if (active != null) {
      if (_requestKey == key) return active;
      // A focused request does not cover all sources: queue a different scope.
      // Identical requests above already share the same running future.
      await active;
      return synchronize(
        force: force,
        onlyStages: onlyStages,
        timetableFrom: timetableFrom,
        reconnect: reconnect,
      );
    }
    _requestKey = key;
    final operation = AcademicAccountGuard.exclusive(
      () => _database.withAcademicAccountEpoch(
        () => _synchronize(
          force: force,
          onlyStages: onlyStages,
          timetableFrom: timetableFrom,
          reconnect: reconnect,
        ),
      ),
    );
    _running = operation;
    try {
      return await operation;
    } finally {
      if (identical(_running, operation)) _running = null;
      if (refreshState.running) {
        _report(
          running: false,
          errors: const [
            'Academic refresh could not complete. Try Refresh again.',
          ],
        );
      }
    }
  }

  Future<bool> _due(
    String key,
    Duration age,
    bool force,
    bool reconnect,
  ) async {
    if (force) return true;
    final last = await _database.readCursor('academic_success_$key');
    final attempt = await _database.readCursor('academic_attempt_$key');
    final now = DateTime.now().toUtc();
    final problem = await _database.readCursor('academic_problem_$key');
    final unresolved =
        problem != null && (last == null || !problem.isBefore(last));
    if (key == 'absences' && focusedSection == 3 && !unresolved) {
      // A background aggregate-only poll is not a term-plan attempt. Entering
      // Absences must still fetch the plans, including on upgrade from 0.4.3.
      final planAttempt = await _database.readCursor(
        'academic_attempt_attendancePlan_v3',
      );
      final incomplete = await _database.readCursor(
        'academic_incomplete_attendancePlan',
      );
      if (planAttempt == null ||
          now.difference(planAttempt) >=
              (incomplete == null
                  ? const Duration(hours: 24)
                  : const Duration(minutes: 15))) {
        return true;
      }
    }
    if (!(reconnect && unresolved) &&
        attempt != null &&
        now.difference(attempt) < const Duration(minutes: 5)) {
      return false;
    }
    if (key == 'timetable' &&
        await _database.readCursor('academic_timetable_window_v2') == null) {
      return true;
    }
    if (key == 'history' &&
        await _database.readCursor('academic_history_curriculum_v2') == null) {
      return true;
    }
    return unresolved || last == null || now.difference(last) >= age;
  }

  Future<AcademicSyncResult> _synchronize({
    required bool force,
    required Set<String>? onlyStages,
    required DateTime? timetableFrom,
    required bool reconnect,
  }) async {
    if (!(await _database.readSettings()).academicIntegrationsEnabled) {
      _invalidatePortalIntentScope();
      _invalidateMoodleIntentScope();
      await cancelImportedReminders();
      _report(running: false, errors: const []);
      return const AcademicSyncResult(saved: 0, sources: {}, errors: []);
    }
    if (!_repairedDuringSession) {
      // Local repair is useful even if the device has no network connection.
      await repairPortalCache();
    }
    if (!_online()) {
      _report(
        running: false,
        errors: force
            ? const ['Offline. Your saved copy is available.']
            : const [],
      );
      return const AcademicSyncResult(saved: 0, sources: {}, errors: []);
    }
    _report();
    final errors = <String>[];
    final sources = <AcademicSource>{};
    var saved = 0;
    final subjects = await _database.readActiveSubjects();
    final portalUser = await _credentials.read(CredentialKey.portalUsername);
    final portalPassword = await _credentials.read(
      CredentialKey.portalPassword,
    );
    final work = <Future<void>>[];
    final moodleToken = await _credentials.read(CredentialKey.moodleToken);
    if (moodleToken != null &&
        (onlyStages == null || onlyStages.contains('moodle'))) {
      sources.add(AcademicSource.moodle);
      work.add(() async {
        final refusal = await _database.readCursor(
          'academic_authrefused_moodle',
        );
        if (!force &&
            refusal != null &&
            DateTime.now().toUtc().difference(refusal) <
                const Duration(minutes: 5)) {
          return;
        }
        if (!await _due(
          'moodle',
          const Duration(minutes: 30),
          force,
          reconnect,
        )) {
          return;
        }
        await _database.saveCursor(
          'academic_attempt_moodle',
          DateTime.now().toUtc(),
        );
        try {
          final count = await _syncMoodle(moodleToken, subjects);
          saved += count;
          await _database.clearCursor('academic_authrefused_moodle');
          await _database.clearCursor('academic_problem_moodle');
          await _database.clearCursor('academic_partial_moodle');
          await _database.saveCursor(
            'academic_success_moodle',
            DateTime.now().toUtc(),
          );
        } on IntegrationException catch (error) {
          if (error.code == 'invalid_credentials' ||
              error.code == 'invalidtoken' ||
              error.code == 'invaliduser' ||
              error.statusCode == 401 ||
              error.statusCode == 403) {
            await _database.saveCursor(
              'academic_authrefused_moodle',
              DateTime.now().toUtc(),
            );
          }
          await _database.saveCursor(
            'academic_problem_moodle',
            DateTime.now().toUtc(),
          );
          errors.add('Moodle: ${error.userMessage}');
        } catch (_) {
          await _database.saveCursor(
            'academic_problem_moodle',
            DateTime.now().toUtc(),
          );
          errors.add(
            'Moodle could not refresh. Cached data is still available.',
          );
        }
        _report(stage: 'Moodle', errors: errors);
      }());
    }
    final portalStages = onlyStages
        ?.where((stage) => stage != 'moodle')
        .toSet();
    if (portalUser != null &&
        portalPassword != null &&
        (onlyStages == null || portalStages!.isNotEmpty)) {
      sources.add(AcademicSource.portal);
      work.add(() async {
        final portalErrors = <String>[];
        try {
          final count = await _syncPortal(
            subjects,
            portalErrors,
            force: force,
            onlyStages: portalStages,
            timetableFrom: timetableFrom,
            reconnect: reconnect,
            credentials: PortalCredentials(
              username: portalUser,
              password: portalPassword,
            ),
          );
          saved += count;
        } on IntegrationException catch (error) {
          errors.add('Portal: ${error.userMessage}');
        } catch (_) {
          errors.add(
            'Portal could not refresh. Cached data is still available.',
          );
        }
        errors.addAll(portalErrors);
      }());
    }
    await Future.wait(work);
    _report(running: false, errors: errors);
    return AcademicSyncResult(saved: saved, sources: sources, errors: errors);
  }

  Future<void> cancelImportedReminders({bool? portal}) async {
    final records = await _database.readAcademicRecords();
    for (final record in records) {
      if (!isImportedAcademicSource(record.source)) continue;
      if (portal != null &&
          (record.source != AcademicSource.moodle) != portal) {
        continue;
      }
      final ids = switch (record.kind) {
        AcademicRecordKind.evaluation ||
        AcademicRecordKind.examRegistration => [record.key],
        AcademicRecordKind.tuitionCharge => [
          record.key,
          '${record.key}:due',
          '${record.key}:daily',
        ],
        _ => const <String>[],
      };
      for (final id in ids) {
        try {
          await _notifications.cancelAcademicReminder(id);
        } catch (_) {
          if (portal != null) {
            throw const AcademicActionFailure(
              'Could not clear previous academic reminders. Retry the account change.',
            );
          }
          // A later background or foreground run retries cancellation.
        }
      }
    }
  }

  bool _repairedDuringSession = false;
  Future<void> repairPortalCache() async {
    var complete = true;
    final records = await _database.readAcademicRecords();
    // Older versions accepted an empty response and marked enrolment as
    // verified for days. Repair that impossible state without clearing marks.
    if (!records.any(
          (r) =>
              r.source == AcademicSource.portal &&
              r.kind == AcademicRecordKind.enrollment,
        ) &&
        await _database.readCursor('academic_success_enrollment') != null) {
      await _database.clearCursor('academic_success_enrollment');
      if (await _database.readCursor('academic_problem_enrollment') == null) {
        await _database.clearCursor('academic_attempt_enrollment');
      }
    }
    for (final record in records) {
      if (isInvalidPortalRecord(record)) {
        try {
          if (record.kind == AcademicRecordKind.tuitionCharge) {
            await _cancelTuitionReminders(record.key);
          } else {
            await _notifications.cancelAcademicReminder(record.key);
          }
        } catch (_) {
          complete = false;
          // Keep the row for cancellation retry; UI/search exclude it meanwhile.
          continue;
        }
        await _database.transaction(() async {
          await _database.deleteAcademicRecord(record.key);
          await (_database.delete(
            _database.academicChangeRecords,
          )..where((row) => row.recordKey.equals(record.key))).go();
          final stage = switch (record.kind) {
            AcademicRecordKind.tuitionCharge => 'finance',
            AcademicRecordKind.examRegistration => 'exams',
            AcademicRecordKind.enrollment => 'enrollment',
            AcademicRecordKind.academicHistory => 'history',
            _ => null,
          };
          if (stage != null) {
            await (_database.delete(_database.syncCursors)..where(
                  (row) => row.source.isIn([
                    'academic_success_$stage',
                    'academic_attempt_$stage',
                    if (record.kind == AcademicRecordKind.examRegistration) ...[
                      'academic_success_examRegistrations',
                      'academic_partial_examRegistrations',
                    ],
                  ]),
                ))
                .go();
          }
        });
      }
    }
    _repairedDuringSession = complete;
  }

  Future<int> _syncPortal(
    List<AcademicSubject> subjects,
    List<String> errors, {
    required bool force,
    required Set<String>? onlyStages,
    required DateTime? timetableFrom,
    required PortalCredentials credentials,
    required bool reconnect,
  }) async {
    var saved = 0;
    final stages = <String, Future<void> Function()>{
      'enrollment': () async {
        try {
          final enrollment = (await _read(_portal.getEnrollment))
              .map(
                (item) => item.copyWith(
                  subjectId: _mapSubject(item.code, item.name, subjects),
                ),
              )
              .toList();
          if (enrollment.isEmpty) {
            throw const IntegrationException(
              integration: 'ISEP Portal',
              code: 'portal_layout_changed',
              userMessage:
                  'The Portal did not confirm the enrolment list. A saved copy was kept if available.',
              retryable: false,
            );
          }
          final records = enrollment.map(_enrollmentRecord).toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.enrollment,
            records: records,
          );
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'timetable': () async {
        try {
          final windowStart = _academicWeekStart(
            timetableFrom ?? DateTime.now(),
          );
          final weeks = onlyStages?.length == 1 && timetableFrom != null
              ? 1
              : 5;
          final windowEnd = DateTime(
            windowStart.year,
            windowStart.month,
            windowStart.day + 7 * weeks,
          );
          final slots =
              (await _read(
                    () => _portal.getTimetable(from: windowStart, weeks: weeks),
                  ))
                  .map(
                    (item) => item.copyWith(
                      subjectId: _mapSubject(
                        item.subjectCode,
                        item.subjectName,
                        subjects,
                      ),
                    ),
                  )
                  .toList();
          final records = slots.map(_timetableRecord).toList();
          final previous = await _database.readAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.timetable,
          );
          final retained = previous.where((record) {
            final start = record.startsAt;
            return start == null ||
                start.isBefore(windowStart) ||
                !start.isBefore(windowEnd);
          });
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.timetable,
            records: [...retained, ...records],
          );
          for (var i = 0; i < weeks; i++) {
            await _database.saveCursor(
              academicWeekKey(
                DateTime(
                  windowStart.year,
                  windowStart.month,
                  windowStart.day + 7 * i,
                ),
              ),
              DateTime.now().toUtc(),
            );
          }
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'exams': () async {
        _invalidatePortalIntentScope();
        final evalEpoch = await _database.readCursor('account_epoch_academic');
        final evaluations = <EvaluationEvent>[];
        final registrations = <ExamRegistration>[];
        var evaluationsVerified = false;
        var registrationsVerified = false;
        var registrationsPartial = false;
        try {
          evaluations.addAll(await _read(_portal.getExams));
          evaluationsVerified = true;
        } on IntegrationException catch (error) {
          await _database.saveCursor(
            'academic_problem_examSchedule',
            DateTime.now().toUtc(),
          );
          errors.add('Exam schedule: ${error.userMessage}');
        }
        try {
          registrations.addAll(await _read(_portal.getExamRegistrations));
          registrationsVerified = true;
        } on PartialExamRegistrationRead catch (error) {
          registrationsPartial = true;
          registrations.addAll(error.registrations);
          errors.add('Exam registrations: ${error.userMessage}');
        } on IntegrationException catch (error) {
          await _database.saveCursor(
            'academic_problem_examRegistrations',
            DateTime.now().toUtc(),
          );
          errors.add('Exam registrations: ${error.userMessage}');
        }
        if (evaluationsVerified) {
          final enrollment = await _database.readAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.enrollment,
          );
          final mapped = evaluations.map((item) {
            final registration = _matchingRegistration(
              item,
              registrations,
              enrollment,
              evaluations,
            );
            return item.copyWith(
              subjectId: _mapSubject(
                item.subjectCode ?? '',
                item.subjectName ?? '',
                subjects,
              ),
              registrationState: registration?.state,
            );
          }).toList();
          final records = mapped
              .map((item) => _evaluationRecord(item, AcademicSource.portal))
              .toList();
          if (mapped.any(isPartialPortalExam)) {
            final existing = await _database.readAcademicRecords(
              source: AcademicSource.portal,
              kind: AcademicRecordKind.evaluation,
            );
            final context = await _portalExamEvidence();
            await _replaceEvaluations(
              AcademicSource.portal,
              mergePartialPortalExams(existing, records, context),
              portalContext: context,
            );
            await _database.saveCursor(
              'academic_problem_examSchedule',
              DateTime.now().toUtc(),
            );
            await _database.saveCursor(
              'academic_partial_examSchedule',
              DateTime.now().toUtc(),
            );
            errors.add(
              'Only partial exam evidence was available. The saved exam calendar was kept.',
            );
          } else {
            await _replaceEvaluations(AcademicSource.portal, records);
            await _database.clearCursor('academic_partial_examSchedule');
            await _database.clearCursor('academic_problem_examSchedule');
            await _database.saveCursor(
              'academic_success_examSchedule',
              DateTime.now().toUtc(),
            );
          }
          saved += records.length;
          // Individual verified edition receipts are safe even when the
          // overall calendar is partial. All unidentified rows stay local.
          if (!_portalRefused && _portal is IsepPortalClient) {
            final feed = _portal.verifiedExamFeed;
            if (feed != null &&
                feed.matchesCredentials(credentials) &&
                await _credentials.read(CredentialKey.portalUsername) ==
                    credentials.username &&
                await _credentials.read(CredentialKey.portalPassword) ==
                    credentials.password &&
                await _database.readCursor('account_epoch_academic') ==
                    evalEpoch) {
              _portalIntentScope = PortalIntentScope(
                database: _database,
                credentials: _credentials,
                feed: feed,
                accountEpoch: evalEpoch,
              );
            }
          }
        }
        if (registrationsVerified || registrationsPartial) {
          final previousRegistrations = await _database.readAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.examRegistration,
          );
          final records = registrations.map((registration) {
            final subjectId = _mapSubject(
              registration.subjectCode,
              registration.subjectName,
              subjects,
            );
            return AcademicRecord(
              key: AcademicRecord.keyFor(
                AcademicSource.portal,
                AcademicRecordKind.examRegistration,
                registration.externalId,
              ),
              source: AcademicSource.portal,
              kind: AcademicRecordKind.examRegistration,
              externalId: registration.externalId,
              title: '${registration.examType} · ${registration.subjectName}',
              subjectId: subjectId,
              startsAt: registration.examAt ?? registration.registrationOpensAt,
              endsAt: registration.registrationClosesAt,
              payload: {...registration.toJson(), 'subjectId': subjectId},
              syncedAt: DateTime.now().toUtc(),
            );
          }).toList();
          final freshKeys = records.map((record) => record.key).toSet();
          // An empty view is not proof that an automatic Normal registration
          // was withdrawn, and an incomplete list must never delete old rows.
          final preserved = previousRegistrations.where(
            (record) =>
                !freshKeys.contains(record.key) &&
                (registrationsPartial ||
                    _examSeason(record.payload['examType']?.toString() ?? '') ==
                        'normal'),
          );
          final retained = [...preserved, ...records];
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.examRegistration,
            records: retained,
          );
          if (registrationsVerified) {
            await _database.clearCursor('academic_problem_examRegistrations');
            await _database.clearCursor('academic_partial_examRegistrations');
            await _database.saveCursor(
              'academic_success_examRegistrations',
              DateTime.now().toUtc(),
            );
            final retainedKeys = retained.map((record) => record.key).toSet();
            for (final removed in previousRegistrations.where(
              (record) => !retainedKeys.contains(record.key),
            )) {
              await _notifications.cancelAcademicReminder(removed.key);
            }
          } else {
            final now = DateTime.now().toUtc();
            await _database.saveCursor(
              'academic_partial_examRegistrations',
              now,
            );
            await _database.saveCursor(
              'academic_problem_examRegistrations',
              now,
            );
          }
          saved += records.length;
          for (final registration in records) {
            final closes = registration.endsAt;
            final reminderAt = closes?.subtract(const Duration(days: 1));
            if (closes != null &&
                closes.isAfter(DateTime.now()) &&
                reminderAt!.isAfter(DateTime.now()) &&
                registration.payload['state'] !=
                    ExamRegistrationState.registered.name) {
              await _notifications.scheduleAcademicReminder(
                id: registration.key,
                title: 'Exam registration closes: ${registration.title}',
                scheduledAt: reminderAt,
              );
            }
          }
        }
      },
      'grades': () async {
        final grades = <GradeComponent>[];
        var gradesVerified = false;
        try {
          grades.addAll(await _read(_portal.getGrades));
          gradesVerified = true;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
        if (gradesVerified) {
          final records = grades.map((item) {
            final subjectId = _mapSubject(
              item.subjectCode ?? '',
              item.subjectName,
              subjects,
            );
            final payload = {...item.toJson(), 'subjectId': subjectId};
            return AcademicRecord(
              key: AcademicRecord.keyFor(
                AcademicSource.portal,
                AcademicRecordKind.grade,
                item.externalId,
              ),
              source: AcademicSource.portal,
              kind: AcademicRecordKind.grade,
              externalId: item.externalId,
              title: '${item.subjectName} · ${item.name}',
              subjectId: subjectId,
              payload: payload,
              syncedAt: DateTime.now().toUtc(),
            );
          }).toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.grade,
            records: records,
          );
          saved += records.length;
        }
      },
      'history': () async {
        try {
          final history = await _read(_portal.getAcademicHistory);
          final records = history.map((item) {
            final subjectId = _mapSubject(
              item.subjectCode ?? '',
              item.subjectName,
              subjects,
            );
            return AcademicRecord(
              key: AcademicRecord.keyFor(
                AcademicSource.portal,
                AcademicRecordKind.academicHistory,
                item.externalId,
              ),
              source: AcademicSource.portal,
              kind: AcademicRecordKind.academicHistory,
              externalId: item.externalId,
              title: item.subjectName,
              subjectId: subjectId,
              payload: {...item.toJson(), 'subjectId': subjectId},
              syncedAt: DateTime.now().toUtc(),
            );
          }).toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.academicHistory,
            records: records,
          );
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'formulas': () async {
        try {
          final previous = await _database.readAcademicRecords(
            source: AcademicSource.fuc,
            kind: AcademicRecordKind.gradeFormula,
          );
          final previousById = {
            for (final record in previous)
              record.externalId: AssessmentFormula.fromJson(record.payload),
          };
          final formulas = (await _read(_portal.getFucFormulas)).map((formula) {
            final mapped = formula.copyWith(
              subjectId: _mapSubject(
                formula.subjectCode ?? '',
                formula.subjectName ?? '',
                subjects,
              ),
            );
            final old = previousById[mapped.id];
            return old?.confirmed == true &&
                    old?.structureFingerprint == mapped.structureFingerprint
                ? mapped.copyWith(confirmed: true)
                : mapped;
          }).toList();
          final records = formulas.map(_formulaRecord).toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.fuc,
            kind: AcademicRecordKind.gradeFormula,
            records: records,
          );
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'context': () async {
        try {
          final profiles = await _read(_portal.getFucProfiles);
          final records = profiles.map((profile) {
            final subjectId = _mapSubject(
              profile.subjectCode,
              profile.subjectName,
              subjects,
            );
            return AcademicRecord(
              key: AcademicRecord.keyFor(
                AcademicSource.fuc,
                AcademicRecordKind.fucProfile,
                profile.id,
              ),
              source: AcademicSource.fuc,
              kind: AcademicRecordKind.fucProfile,
              externalId: profile.id,
              title: profile.subjectName,
              subjectId: subjectId,
              payload: {...profile.toJson(), 'subjectId': subjectId},
              syncedAt: DateTime.now().toUtc(),
            );
          }).toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.fuc,
            kind: AcademicRecordKind.fucProfile,
            records: records,
          );
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'notices': () async {
        try {
          final previous = await _database.readAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.portalNotification,
          );
          final previousKeys = previous.map((item) => item.key).toSet();
          final notifications = await _read(_portal.getNotifications);
          final records = notifications
              .map(
                (item) => AcademicRecord(
                  key: AcademicRecord.keyFor(
                    AcademicSource.portal,
                    AcademicRecordKind.portalNotification,
                    item.id,
                  ),
                  source: AcademicSource.portal,
                  kind: AcademicRecordKind.portalNotification,
                  externalId: item.id,
                  title: item.title,
                  startsAt: item.createdAt,
                  payload: item.toJson(),
                  syncedAt: DateTime.now().toUtc(),
                ),
              )
              .toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.portalNotification,
            records: records,
          );
          final settings = await _database.readSettings();
          if (previous.isNotEmpty &&
              settings.notificationsEnabled &&
              await _academicNotificationEnabled('portalNotification')) {
            for (final record in records.where(
              (item) => !previousKeys.contains(item.key),
            )) {
              await _notifications.showAcademicUpdate(
                id: record.key,
                title: 'ISEP Portal · ${record.title}',
                body: record.payload['message'] as String? ?? '',
              );
            }
          }
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'finance': () async {
        try {
          final previous = await _database.readAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.tuitionCharge,
          );
          final previousByKey = {for (final item in previous) item.key: item};
          final charges = await _read(_portal.getTuitionCharges);
          final records = charges.map((charge) {
            final title = [
              charge.title,
              if (charge.installment?.isNotEmpty == true) charge.installment!,
            ].join(' · ');
            return AcademicRecord(
              key: AcademicRecord.keyFor(
                AcademicSource.portal,
                AcademicRecordKind.tuitionCharge,
                charge.id,
              ),
              source: AcademicSource.portal,
              kind: AcademicRecordKind.tuitionCharge,
              externalId: charge.id,
              title: title,
              startsAt: charge.dueAt,
              payload: charge.toJson(),
              syncedAt: DateTime.now().toUtc(),
            );
          }).toList();
          await _replaceTuitionCharges(records);
          final savedCharges = await _database.readAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.tuitionCharge,
          );
          final settings = await _database.readSettings();
          final now = DateTime.now();
          for (final record in savedCharges) {
            final charge = TuitionCharge.fromJson(record.payload);
            final previousCharge = previousByKey[record.key] == null
                ? null
                : TuitionCharge.fromJson(previousByKey[record.key]!.payload);
            if (previousCharge != null &&
                !previousCharge.isOverdueAt(now) &&
                charge.isOverdueAt(now) &&
                charge.overdueReminder &&
                settings.notificationsEnabled) {
              await _notifications.showAcademicUpdate(
                id: record.key,
                title: 'Payment overdue · ${record.title}',
                body:
                    'Review this read-only Portal charge. ClassSync cannot make payments.',
                section: 5,
              );
            }
          }
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'absences': () async {
        try {
          final explicitTotals = force && onlyStages?.length == 1;
          final prior = {
            for (final record in await _database.readAcademicRecords(
              source: AcademicSource.portal,
              kind: AcademicRecordKind.absence,
            ))
              record.externalId: record,
          };
          final now = DateTime.now().toUtc();
          final triedPlans = await _database.readCursor(
            'academic_attempt_attendancePlan_v3',
          );
          final planInterval =
              prior.isNotEmpty &&
                  prior.values.every((row) {
                    final portions = AbsenceSummary.fromJson(
                      row.payload,
                    ).byType;
                    return portions.isNotEmpty &&
                        portions.every((type) => type.plannedClasses != null);
                  })
              ? const Duration(hours: 24)
              : const Duration(minutes: 15);
          final refreshPlans =
              explicitTotals ||
              (focusedSection == 3 &&
                  (triedPlans == null ||
                      now.difference(triedPlans) >= planInterval));
          if (refreshPlans) {
            await _database.saveCursor(
              'academic_attempt_attendancePlan_v3',
              now,
            );
          }
          final values =
              (await _read(
                () => _portal.getAbsences(estimateTotals: refreshPlans),
              )).map((item) {
                return item.copyWith(
                  subjectId: _mapSubject(
                    item.subjectCode ?? '',
                    item.subjectName,
                    subjects,
                  ),
                );
              }).toList();
          final records = values.map((item) {
            // v0.4.x keys did not include the edition. Reuse an old plan
            // only if all of its identity fields still agree, including term.
            final legacyMatches = item.subjectCode?.isNotEmpty == true
                ? prior.values.where((record) {
                    final old = AbsenceSummary.fromJson(record.payload);
                    return old.subjectCode == item.subjectCode &&
                        old.academicYear == item.academicYear &&
                        old.teachingPeriod == item.teachingPeriod &&
                        old.sourceUrl == item.sourceUrl;
                  }).toList()
                : const <AcademicRecord>[];
            final old =
                prior[item.id] ??
                (legacyMatches.length == 1 ? legacyMatches.single : null);
            final saved = old == null
                ? null
                : AbsenceSummary.fromJson(old.payload);
            final checked = old == null
                ? null
                : DateTime.tryParse(
                        old.payload['totalCheckedAt'] as String? ?? '',
                      ) ??
                      old.syncedAt;
            final preserve =
                !refreshPlans &&
                item.totalPlannedClasses == null &&
                item.tpPlPlannedClasses == null &&
                saved != null &&
                (saved.totalSource == 'timetable' ||
                    saved.totalSource == 'portal') &&
                (saved.totalPlannedClasses != null ||
                    saved.tpPlPlannedClasses != null) &&
                item.academicYear?.isNotEmpty == true &&
                item.academicYear == saved.academicYear &&
                item.teachingPeriod?.isNotEmpty == true &&
                item.teachingPeriod == saved.teachingPeriod &&
                item.subjectCode?.isNotEmpty == true &&
                item.subjectCode == saved.subjectCode &&
                item.measuredInHours == saved.measuredInHours &&
                item.sourceUrl == saved.sourceUrl &&
                checked != null &&
                now.difference(checked) < const Duration(days: 7);
            final planChecked = old == null
                ? null
                : DateTime.tryParse(
                    old.payload['attendancePlanCheckedAt'] as String? ?? '',
                  );
            final sameEdition =
                saved != null &&
                item.academicYear?.isNotEmpty == true &&
                item.academicYear == saved.academicYear &&
                item.teachingPeriod?.isNotEmpty == true &&
                item.teachingPeriod == saved.teachingPeriod &&
                item.subjectCode?.isNotEmpty == true &&
                item.subjectCode == saved.subjectCode &&
                item.measuredInHours == saved.measuredInHours &&
                item.sourceUrl == saved.sourceUrl;
            final freshPlan =
                !refreshPlans &&
                sameEdition &&
                planChecked != null &&
                now.difference(planChecked) < const Duration(days: 7);
            var retainedPlan = false;
            final byType = item.byType.map((portion) {
              if (!freshPlan || portion.plannedClasses != null) {
                return portion;
              }
              final previous = saved.byType
                  .where((type) => type.type == portion.type)
                  .firstOrNull;
              final planned = previous?.plannedClasses;
              if (planned == null || planned < (portion.missedClasses ?? 0)) {
                return portion;
              }
              retainedPlan = true;
              return portion.withPlan(
                planned,
                estimated: previous!.isEstimate,
                fromTimetable: previous.fromTimetable,
              );
            }).toList();
            if (freshPlan && !item.byType.any((row) => row.fromTimetable)) {
              for (final previous in saved.byType) {
                if (previous.fromTimetable &&
                    previous.plannedClasses != null &&
                    !byType.any((row) => row.type == previous.type)) {
                  // A normal attendance poll need not read all timetable weeks.
                  // Keep only the proven denominator, never an old numerator.
                  byType.add(
                    AttendanceByType(
                      type: previous.type,
                      plannedClasses: previous.plannedClasses,
                      fromTimetable: true,
                      isEstimate: previous.isEstimate,
                    ),
                  );
                  retainedPlan = true;
                }
              }
            }
            final summary = item.copyWith(
              totalPlannedClasses: preserve ? saved.totalPlannedClasses : null,
              tpPlPlannedClasses: preserve ? saved.tpPlPlannedClasses : null,
              totalSource: preserve ? saved.totalSource : null,
              byType: byType,
            );
            return AcademicRecord(
              key: AcademicRecord.keyFor(
                AcademicSource.portal,
                AcademicRecordKind.absence,
                item.id,
              ),
              source: AcademicSource.portal,
              kind: AcademicRecordKind.absence,
              externalId: item.id,
              title: item.subjectName,
              subjectId: item.subjectId,
              payload: {
                ...summary.toJson(),
                if (summary.byType.any((type) => type.plannedClasses != null))
                  'attendancePlanCheckedAt': (retainedPlan ? planChecked! : now)
                      .toIso8601String(),
                if (summary.totalPlannedClasses != null ||
                    summary.tpPlPlannedClasses != null)
                  'totalCheckedAt': (preserve ? checked : now)
                      .toIso8601String(),
              },
              syncedAt: now,
            );
          }).toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.absence,
            records: records,
          );
          if (refreshPlans) {
            if (values.isNotEmpty &&
                values.any(
                  (row) =>
                      row.byType.isEmpty ||
                      row.byType.any((type) => type.plannedClasses == null),
                )) {
              await _database.saveCursor(
                'academic_incomplete_attendancePlan',
                now,
              );
            } else {
              await _database.clearCursor('academic_incomplete_attendancePlan');
            }
          }
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'schoolCalendar': () async {
        try {
          final entries = await _read(_portal.getSchoolCalendar);
          final records = entries
              .map(
                (item) => AcademicRecord(
                  key: AcademicRecord.keyFor(
                    AcademicSource.portal,
                    AcademicRecordKind.schoolCalendar,
                    item.id,
                  ),
                  source: AcademicSource.portal,
                  kind: AcademicRecordKind.schoolCalendar,
                  externalId: item.id,
                  title: item.title,
                  startsAt: item.start,
                  endsAt: item.end,
                  payload: item.toJson(),
                  syncedAt: DateTime.now().toUtc(),
                ),
              )
              .toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.schoolCalendar,
            records: records,
          );
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
      'summaries': () async {
        try {
          final jobs = await _database.readJobs();
          final summaries = await _read(_portal.getLessonSummaries);
          final records = summaries.map((item) {
            final subjectId = _mapSubject(
              item.subjectCode,
              item.subjectName,
              subjects,
            );
            final candidates = jobs.where((job) {
              final sameSubject =
                  subjectId != null && job.subjectId == subjectId;
              final deltaSeconds = job.meetingDate
                  .difference(item.date)
                  .inSeconds
                  .abs();
              // Date-only rows remain official text but cannot establish a lecture match.
              return sameSubject &&
                  (item.date.hour != 0 || item.date.minute != 0) &&
                  deltaSeconds <= const Duration(hours: 2).inSeconds;
            }).toList();
            final match = candidates.length == 1 ? candidates.single : null;
            final matchConfidence = match == null ? 0.0 : 0.95;
            final generatedText = _cachedSummaryText(match?.summaryJson);
            final officialTerms = SubjectMapper.normalize(
              item.text,
            ).split(' ').where((term) => term.isNotEmpty).toSet();
            final generatedTerms = SubjectMapper.normalize(
              generatedText,
            ).split(' ').where((term) => term.isNotEmpty).toSet();
            final overlap = officialTerms.isEmpty
                ? 0.0
                : officialTerms.intersection(generatedTerms).length /
                      officialTerms.length;
            return AcademicRecord(
              key: AcademicRecord.keyFor(
                AcademicSource.portal,
                AcademicRecordKind.lessonSummary,
                item.id,
              ),
              source: AcademicSource.portal,
              kind: AcademicRecordKind.lessonSummary,
              externalId: item.id,
              title: item.subjectName,
              subjectId: subjectId,
              startsAt: item.date,
              payload: {
                ...item.toJson(),
                'subjectId': subjectId,
                'matchedLectureId': match?.id,
                'matchConfidence': matchConfidence,
                'coverage': overlap,
                'coverageNeedsReview':
                    match != null &&
                    generatedTerms.isNotEmpty &&
                    overlap < 0.25,
              },
              syncedAt: DateTime.now().toUtc(),
            );
          }).toList();
          await _database.replaceAcademicRecords(
            source: AcademicSource.portal,
            kind: AcademicRecordKind.lessonSummary,
            records: records,
          );
          saved += records.length;
        } on IntegrationException catch (error) {
          errors.add(error.userMessage);
        }
      },
    };
    final targetWeek = _academicWeekStart(timetableFrom ?? DateTime.now());
    final focusedWeek =
        onlyStages?.length == 1 &&
        onlyStages!.contains('timetable') &&
        timetableFrom != null;
    final weeksInScope = List.generate(
      focusedWeek ? 1 : 5,
      (i) => academicWeekKey(
        DateTime(targetWeek.year, targetWeek.month, targetWeek.day + i * 7),
      ),
    );
    Iterable<String> statusKeys(String key) =>
        key == 'timetable' ? [if (!focusedWeek) key, ...weeksInScope] : [key];
    Future<void> failed(String key) async {
      for (final scope in statusKeys(key)) {
        await _database.saveCursor(
          'academic_problem_$scope',
          DateTime.now().toUtc(),
        );
      }
    }

    if (!force) {
      final refusal = await _database.readCursor('academic_authrefused_portal');
      if (refusal != null &&
          DateTime.now().toUtc().difference(refusal) <
              const Duration(minutes: 5)) {
        return 0;
      }
    }
    final pending = <String>[];
    for (final key in stages.keys) {
      if (onlyStages != null && !onlyStages.contains(key)) continue;
      final windowRequest =
          key == 'timetable' &&
          onlyStages?.length == 1 &&
          timetableFrom != null;
      final cursorKey = windowRequest ? academicWeekKey(timetableFrom) : key;
      if (windowRequest && !force) {
        final success = await _database.readCursor(cursorKey);
        final attempt = await _database.readCursor(
          'academic_attempt_$cursorKey',
        );
        final now = DateTime.now().toUtc();
        final problem = await _database.readCursor(
          'academic_problem_$cursorKey',
        );
        final unresolved =
            problem != null && (success == null || !problem.isBefore(success));
        if ((!unresolved &&
                success != null &&
                now.difference(success) < academicRefreshAge(key)) ||
            (!(reconnect && unresolved) &&
                attempt != null &&
                now.difference(attempt) < const Duration(minutes: 5))) {
          continue;
        }
      } else if (!await _due(key, academicRefreshAge(key), force, reconnect)) {
        continue;
      }
      pending.add(key);
      if (windowRequest) {
        await _database.saveCursor(
          'academic_attempt_$cursorKey',
          DateTime.now().toUtc(),
        );
      }
    }
    if (pending.isEmpty) return 0;
    for (final key in pending) {
      for (final scope in statusKeys(key)) {
        await _database.saveCursor(
          'academic_attempt_$scope',
          DateTime.now().toUtc(),
        );
      }
    }
    _report(stage: 'Connecting to Portal', errors: errors);
    _invalidatePortalIntentScope();
    _portalRefused = false;
    final epoch = await _database.readCursor('account_epoch_academic');
    try {
      final reusable =
          _sessionOwner == credentials.username && _sessionEpoch == epoch;
      if (!reusable || !await _read(_portal.validateSession)) {
        _sessionOwner = null;
        await _portal.authenticate(credentials);
        _sessionOwner = credentials.username;
        _sessionEpoch = epoch;
      }
      await _database.clearCursor('academic_authrefused_portal');
    } catch (error) {
      _sessionOwner = null;
      if (error is IntegrationException && !error.retryable) {
        await _database.saveCursor(
          'academic_authrefused_portal',
          DateTime.now().toUtc(),
        );
      }
      for (final key in pending) {
        await failed(key);
      }
      rethrow;
    }
    while (pending.isNotEmpty) {
      if (_portalRefused || !_online()) {
        for (final skipped in pending) {
          await failed(skipped);
        }
        break;
      }
      // Re-evaluate focus between requests. In-flight requests finish normally.
      final priorities = academicStagePriority(focusedSection);
      pending.sort(
        (a, b) => priorities.indexOf(a).compareTo(priorities.indexOf(b)),
      );
      final key = pending.removeAt(0);
      _report(stage: key, errors: errors);
      final before = errors.length;
      try {
        await stages[key]!();
      } catch (_) {
        errors.add(
          'Portal $key could not refresh. Cached data is still available.',
        );
      }
      if (errors.length == before) {
        for (final scope in statusKeys(key)) {
          await _database.clearCursor('academic_problem_$scope');
        }
        if (key != 'timetable' || !focusedWeek) {
          await _database.saveCursor(
            'academic_success_$key',
            DateTime.now().toUtc(),
          );
        }
        if (key == 'timetable' && !focusedWeek) {
          await _database.saveCursor(
            'academic_timetable_window_v2',
            DateTime.now().toUtc(),
          );
        }
        if (key == 'history') {
          await _database.saveCursor(
            'academic_history_curriculum_v2',
            DateTime.now().toUtc(),
          );
        }
      } else {
        if (_portalRefused) {
          _sessionOwner = null;
          await _database.saveCursor(
            'academic_authrefused_portal',
            DateTime.now().toUtc(),
          );
        }
        await failed(key);
        for (var i = before; i < errors.length; i++) {
          errors[i] = 'Portal $key: ${errors[i]}';
        }
      }
      _report(stage: key, errors: errors);
    }
    return saved;
  }

  Future<int> _syncMoodle(String token, List<AcademicSubject> subjects) async {
    _invalidateMoodleIntentScope();
    final scopeEpoch = await _database.readCursor('account_epoch_academic');
    final syncStarted = DateTime.now().toUtc();
    final since = await _database.readCursor('moodle_academic');
    final lastAnnouncementCheck = await _database.readCursor(
      'academic_success_moodleAnnouncements',
    );
    final courseSubjects = <String, String?>{};
    var courseRecords = <AcademicRecord>[];
    var coursesSaved = false;
    Future<void> saveCourses(List<MoodleCourse> courses) async {
      final previousCourses = await _database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.moodleCourse,
      );
      final previousMappings = {
        for (final record in previousCourses)
          if (record.subjectId != null) record.externalId: record.subjectId!,
      };
      courseRecords = courses.map((course) {
        final match = SubjectMapper.match(
          course.shortName,
          course.name,
          subjects,
        );
        final subjectId =
            previousMappings[course.externalId] ?? match.subject?.notionId;
        courseSubjects[course.externalId] = subjectId;
        final payload = {
          ...course.toJson(),
          'subjectId': subjectId,
          'mappingCandidates': [
            for (final candidate in match.candidates)
              {'id': candidate.notionId, 'name': candidate.name},
          ],
          'mappingNeedsReview': subjectId == null,
        };
        return AcademicRecord(
          key: AcademicRecord.keyFor(
            AcademicSource.moodle,
            AcademicRecordKind.moodleCourse,
            course.externalId,
          ),
          source: AcademicSource.moodle,
          kind: AcademicRecordKind.moodleCourse,
          externalId: course.externalId,
          title: course.name,
          subjectId: subjectId,
          payload: payload,
          syncedAt: DateTime.now().toUtc(),
        );
      }).toList();
      await _database.replaceAcademicRecords(
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.moodleCourse,
        records: courseRecords,
      );

      await _database.saveCursor(
        'academic_success_courses',
        DateTime.now().toUtc(),
      );
      coursesSaved = true;
    }

    final bundle = await _read(
      () => _moodle.synchronize(token, since: since, onCourses: saveCourses),
      portal: false,
    );
    if (!coursesSaved) await saveCourses(bundle.courses);

    final savedAssignments = await _database.readAcademicRecords(
      source: AcademicSource.moodle,
      kind: AcademicRecordKind.evaluation,
    );
    final oldById = {for (final row in savedAssignments) row.externalId: row};
    final evaluationRecords = bundle.assignments.map((assignment) {
      final event = EvaluationEvent(
        externalId: assignment.externalId,
        title: assignment.name,
        type: 'Assignment',
        subjectId: courseSubjects[assignment.courseId],
        start: assignment.dueAt,
        registrationState: ExamRegistrationState.unknown,
        provenance: [
          AcademicProvenance(
            source: AcademicSource.moodle,
            externalId: assignment.externalId,
            url: assignment.url,
          ),
        ],
      );
      final old = oldById[assignment.externalId];
      final sameAssignment =
          old != null &&
          old.payload['courseId'] == assignment.courseId &&
          (assignment.moduleId == null ||
              old.payload['moduleId'] == null ||
              old.payload['moduleId'] == assignment.moduleId);
      final previous = sameAssignment ? old.payload : const <String, dynamic>{};
      final mark = assignment.markChecked
          ? assignment.mark
          : MoodleAssignmentMark.fromJson(previous['moodleMark']);
      final payload = {
        ...event.toJson(),
        'courseId': assignment.courseId,
        'moduleId': ?(assignment.moduleId ?? previous['moduleId']),
        'submissionState':
            assignment.submissionState ?? previous['submissionState'],
        'moodleMark': ?mark?.toJson(),
      };
      return _evaluationRecord(event, AcademicSource.moodle, payload: payload);
    }).toList();
    if (bundle.assignmentsVerified &&
        (since == null || bundle.assignmentSnapshotComplete)) {
      await _replaceEvaluations(AcademicSource.moodle, evaluationRecords);
    } else {
      final merged = {
        for (final record in savedAssignments) record.key: record,
      };
      for (final record in evaluationRecords) {
        merged[record.key] = record;
      }
      await _replaceEvaluations(AcademicSource.moodle, merged.values.toList());
    }

    final oldAnnouncements = await _database.readAcademicRecords(
      source: AcademicSource.moodle,
      kind: AcademicRecordKind.announcement,
    );
    final oldAnnouncementKeys = oldAnnouncements
        .map((item) => item.key)
        .toSet();
    final announcementRecords = bundle.announcements.map((item) {
      final payload = {
        ...item.toJson(),
        'subjectId': courseSubjects[item.courseId],
      };
      return AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.moodle,
          AcademicRecordKind.announcement,
          item.externalId,
        ),
        source: AcademicSource.moodle,
        kind: AcademicRecordKind.announcement,
        externalId: item.externalId,
        title: item.title,
        subjectId: courseSubjects[item.courseId],
        startsAt: item.createdAt,
        payload: payload,
        syncedAt: DateTime.now().toUtc(),
      );
    }).toList();
    // Each forum response is a bounded recent page, not proof that older
    // announcements were deleted. Merge by discussion identity and only apply
    // the local retention budget after a verified bounded refresh.
    final mergedAnnouncements = {
      for (final record in oldAnnouncements) record.key: record,
    };
    for (final record in announcementRecords) {
      mergedAnnouncements[record.key] = record;
    }
    final orderedAnnouncements = mergedAnnouncements.values.toList()
      ..sort((a, b) {
        final time = (b.startsAt ?? b.syncedAt).compareTo(
          a.startsAt ?? a.syncedAt,
        );
        return time != 0 ? time : a.key.compareTo(b.key);
      });
    await _database.replaceAcademicRecords(
      source: AcademicSource.moodle,
      kind: AcademicRecordKind.announcement,
      records: bundle.announcementsVerified
          ? orderedAnnouncements.take(300).toList()
          : orderedAnnouncements,
    );
    final settings = await _database.readSettings();
    if (lastAnnouncementCheck != null &&
        settings.notificationsEnabled &&
        await _academicNotificationEnabled('moodleAnnouncement')) {
      for (final record in announcementRecords.where(
        (item) =>
            !oldAnnouncementKeys.contains(item.key) &&
            item.startsAt != null &&
            !item.startsAt!.isBefore(
              lastAnnouncementCheck.subtract(const Duration(seconds: 1)),
            ),
      )) {
        await _notifications.showAcademicUpdate(
          id: record.key,
          title: 'Moodle · ${record.title}',
          body: record.payload['preview'] as String? ?? '',
        );
      }
    }
    if (bundle.announcementsVerified) {
      await _database.clearCursor('academic_problem_moodleAnnouncements');
      await _database.saveCursor(
        'academic_success_moodleAnnouncements',
        syncStarted,
      );
    } else {
      await _database.saveCursor(
        'academic_problem_moodleAnnouncements',
        DateTime.now().toUtc(),
      );
    }
    if (!bundle.assignmentsVerified) {
      if (evaluationRecords.isNotEmpty) {
        await _database.saveCursor(
          'academic_partial_moodle',
          DateTime.now().toUtc(),
        );
      }
      if (bundle.authenticationFailure case final auth?) throw auth;
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'partial_assignment_snapshot',
        userMessage:
            'Some courses did not confirm their assignment lists. Verified changes were saved and the other deadlines were kept.',
        retryable: false,
      );
    }
    if (bundle.authenticationFailure case final auth?) throw auth;
    await _database.saveCursor('moodle_academic', syncStarted);
    final verified = bundle.verifiedEnrollment;
    if (verified != null &&
        await _database.readCursor('account_epoch_academic') == scopeEpoch &&
        verified.matchesToken(
          await _credentials.read(CredentialKey.moodleToken),
        )) {
      _moodleIntentScope = MoodleIntentScope(
        database: _database,
        credentials: _credentials,
        enrollment: verified,
        accountEpoch: scopeEpoch,
      );
    }
    return courseRecords.length +
        evaluationRecords.length +
        announcementRecords.length;
  }

  @override
  Future<void> addManualEvaluation(EvaluationEvent event) =>
      _database.transaction(() async {
        await _database.guardLegacyManualAcademicWrite();
        await _database.upsertAcademicRecord(
          _evaluationRecord(event, AcademicSource.manual),
        );
      });

  @override
  Future<void> addManualGrade(GradeComponent component) =>
      _database.transaction(() async {
        await _database.guardLegacyManualAcademicWrite();
        if (!ManualGradeNumbers.validStored(
          value: component.value,
          weight: component.weight,
          minimum: component.minimum,
        )) {
          throw const AcademicActionFailure(
            'Check the grade, weight and minimum limits.',
          );
        }
        await _database.upsertAcademicRecord(
          AcademicRecord(
            key: AcademicRecord.keyFor(
              AcademicSource.manual,
              AcademicRecordKind.grade,
              component.externalId,
            ),
            source: AcademicSource.manual,
            kind: AcademicRecordKind.grade,
            externalId: component.externalId,
            title: '${component.subjectName} · ${component.name}',
            subjectId: component.subjectId,
            payload: component.toJson(),
            syncedAt: DateTime.now().toUtc(),
          ),
        );
      });

  @override
  Future<void> addLocalTask({
    required String title,
    String? subjectName,
    String? description,
    DateTime? dueAt,
  }) async {
    final name = title.trim();
    if (name.isEmpty) throw const AcademicActionFailure('Enter a task title.');
    // Local creation does not create an account, Notion subject or lecture
    // identity. Persist directly in the existing manual task collection.
    await _database.transaction(() async {
      if (!(await _database.readSettings()).isLocalAcademicOnly) {
        throw const AcademicActionFailure(
          'Choose a local academic workspace before creating a local task.',
        );
      }
      final label = subjectName?.trim();
      final task = LectureTask(
        id: 'local-task-${const Uuid().v4()}',
        title: name,
        subjectName: label == null || label.isEmpty ? null : label,
        description: description?.trim() ?? '',
        sourceLectureId: '',
        sourceLectureTitle: '',
        confidence: LectureActionConfidence.certain,
        supportingSegment: '',
        status: LectureTaskStatus.pending,
        dueAt: dueAt,
      );
      await _database.upsertAcademicRecord(
        AcademicRecord(
          key: AcademicRecord.keyFor(
            AcademicSource.manual,
            AcademicRecordKind.lectureTask,
            task.id,
          ),
          source: AcademicSource.manual,
          kind: AcademicRecordKind.lectureTask,
          externalId: task.id,
          title: task.title,
          startsAt: task.dueAt,
          payload: {...task.toJson(), 'userEdited': true},
          syncedAt: DateTime.now().toUtc(),
        ),
      );
    });
  }

  @override
  Future<void> confirmFormula(AcademicRecord record) async {
    final formula = AssessmentFormula.fromJson(record.payload);
    final confirmed = formula.copyWith(confirmed: true);
    if (GradeCalculator.validationErrors(confirmed).isNotEmpty) return;
    await _database.upsertAcademicRecord(
      record.copyWith(payload: confirmed.toJson()),
    );
  }

  @override
  Future<void> updateLectureTask(
    AcademicRecord record, {
    String? title,
    String? description,
    DateTime? dueAt,
    bool clearDueAt = false,
    LectureTaskStatus? status,
    bool confirm = false,
  }) async {
    final deadlineRequested = dueAt != null || clearDueAt;
    final contentRequested =
        title != null || description != null || deadlineRequested;
    if (!contentRequested && status == null && !confirm) return;

    final synchronize = await AcademicAccountGuard.exclusive(
      () => _database.transaction(() async {
        final localOnly = _taskEditScope(record);
        AcademicRecord? current;
        try {
          current = await _database.readAcademicRecordWithIdentity(
            record.key,
            source: AcademicSource.manual,
            kind: AcademicRecordKind.lectureTask,
          );
        } on FormatException {
          throw _staleTaskEdit;
        } on TypeError {
          throw _staleTaskEdit;
        }
        if (current == null ||
            current.externalId != record.externalId ||
            _taskEditScope(current) != localOnly ||
            current.payload['sourceLectureId'] !=
                record.payload['sourceLectureId']) {
          throw _staleTaskEdit;
        }

        final shown = record.payload;
        final latest = current.payload;
        bool sameField(String key) =>
            shown.containsKey(key) == latest.containsKey(key) &&
            shown[key] == latest[key];
        final sameIndexedDeadline =
            record.startsAt?.microsecondsSinceEpoch ==
            current.startsAt?.microsecondsSinceEpoch;
        // A displayed suggestion becoming kept is a review of its contents,
        // not permission to accept changed evidence in the meantime.
        final acceptingSuggestion =
            !localOnly &&
            contentRequested &&
            (!_taskWasKept(record) || !_taskWasKept(current));
        if ((confirm || acceptingSuggestion) &&
            (record.fingerprint != current.fingerprint ||
                !sameIndexedDeadline)) {
          throw _staleTaskEdit;
        }
        // Freshness timestamps are second-resolution in Drift. Compare only
        // edited fields (and their actual deadline index / status marker)
        // against the displayed revision, not the timestamp or whole payload.
        if ((title != null && !sameField('title')) ||
            (description != null && !sameField('description')) ||
            (deadlineRequested &&
                (!sameField('dueAt') || !sameIndexedDeadline)) ||
            (status != null &&
                (!sameField('status') || !sameField('statusUpdatedAt')))) {
          throw _staleTaskEdit;
        }

        final payload = <String, dynamic>{...latest};
        var startsAt = current.startsAt;
        var contentChanged = false;
        if (title != null && title != latest['title']) {
          payload['title'] = title;
          contentChanged = true;
        }
        if (description != null && description != latest['description']) {
          payload['description'] = description;
          contentChanged = true;
        }
        if (deadlineRequested) {
          final requested = clearDueAt ? null : dueAt;
          final raw = requested?.toIso8601String();
          if (raw != latest['dueAt']) {
            startsAt = requested;
            payload['dueAt'] = raw;
            contentChanged = true;
          }
        }
        final now = DateTime.now().toUtc();
        final statusChanged = status != null && status.name != latest['status'];
        if (statusChanged) {
          payload['status'] = status.name;
          payload['statusUpdatedAt'] = now.toIso8601String();
        }
        final kept = _taskWasKept(current);
        final accepted =
            (contentChanged || ((confirm || contentRequested) && !kept)) &&
            latest['userEdited'] != true;
        if (accepted) payload['userEdited'] = true;
        if (!contentChanged && !statusChanged && !accepted) return false;

        // Patch the currently stored row. Retain all other fields, including
        // unknown payload extensions, provider evidence and local bookkeeping.
        await _database.upsertAcademicRecord(
          AcademicRecord(
            key: current.key,
            source: current.source,
            kind: current.kind,
            externalId: current.externalId,
            title: payload['title'] as String,
            subjectId: current.subjectId,
            startsAt: startsAt,
            endsAt: current.endsAt,
            payload: payload,
            syncedAt: now,
          ),
        );
        return !localOnly;
      }),
    );
    // The local-only task namespace remains private even after pairing.
    // The existing derived-task callback runs only after a committed edit,
    // outside the SQLite transaction and the in-process admission guard.
    if (synchronize) {
      try {
        await _synchronizeTasks?.call();
      } catch (_) {
        // The local action is durable; normal foreground/background sync retries it.
      }
    }
  }

  static const _staleTaskEdit = AcademicActionFailure(
    'This task has changed. Close and reopen it before editing.',
  );

  bool _taskWasKept(AcademicRecord row) =>
      row.payload['userEdited'] == true ||
      row.payload['confirmedByUser'] == true;

  /// Validate the raw task identity and indexes without normalizing malformed
  /// local or derived scope through LectureTask.fromJson's display fallbacks.
  /// Return whether this is the reserved canonical private task namespace.
  bool _taskEditScope(AcademicRecord row) {
    final payload = row.payload;
    final id = row.externalId;
    final lecture = payload['sourceLectureId'];
    if (row.source != AcademicSource.manual ||
        row.kind != AcademicRecordKind.lectureTask ||
        id.isEmpty ||
        id != id.trim() ||
        row.key != AcademicRecord.keyFor(row.source, row.kind, id) ||
        payload['id'] != id ||
        lecture is! String ||
        payload['title'] != row.title ||
        payload['description'] is! String ||
        payload['subjectId'] != row.subjectId ||
        row.endsAt != null ||
        !LectureTaskStatus.values.any(
          (status) => status.name == payload['status'],
        )) {
      throw _staleTaskEdit;
    }
    final localOnly = id.toLowerCase().startsWith('local-task-');
    if (localOnly) {
      if (!LocalAcademicBackupPayload.isCanonicalLocalTaskIdentity(id) ||
          lecture.isNotEmpty ||
          row.subjectId != null ||
          payload['sourceLectureTitle'] != '' ||
          payload['supportingSegment'] != '' ||
          payload['confidence'] != 'certain' ||
          payload['timestampSeconds'] != null) {
        throw _staleTaskEdit;
      }
    } else if (lecture.isEmpty || lecture != lecture.trim()) {
      throw _staleTaskEdit;
    }

    if (!_legacyDateIndexMatches(payload['dueAt'], row.startsAt)) {
      throw _staleTaskEdit;
    }
    final marker = payload['statusUpdatedAt'];
    if (marker != null) {
      final time = marker is String && marker.length <= 30
          ? DateTime.tryParse(marker)
          : null;
      if (time == null || !time.isUtc || time.toIso8601String() != marker) {
        throw _staleTaskEdit;
      }
    }
    return localOnly;
  }

  /// Legacy pickers serialized a local wall clock without a timezone while
  /// Drift indexed its actual instant. The original zone is not persisted.
  /// Do not reinterpret a historical wall clock using the device's current
  /// timezone or normalize it through a DST gap; validate its canonical
  /// calendar spelling independently and keep the original pair unchanged.
  bool _legacyDateIndexMatches(Object? raw, DateTime? index) {
    if (raw == null) return index == null;
    if (raw is! String || raw.length > 30 || index == null) return false;
    final micros = index.microsecondsSinceEpoch;
    if (micros % Duration.microsecondsPerSecond != 0) return false;
    final indexedSecond = micros ~/ Duration.microsecondsPerSecond;

    final utc = raw.endsWith('Z');
    final wallAsUtc = utc ? raw : '${raw}Z';
    final clock = DateTime.tryParse(wallAsUtc);
    if (clock == null || !clock.isUtc || clock.toIso8601String() != wallAsUtc) {
      return false;
    }
    // Drift stores epoch seconds by truncating integer milliseconds toward 0.
    // UTC has a unique mapping. A floating local wall clock must be consistent
    // with an actual whole-second civil offset of less than one day; historic
    // offsets need not be whole hours/minutes. We do not infer a timezone.
    final millis = clock.millisecondsSinceEpoch;
    final approximateOffset =
        millis ~/ Duration.millisecondsPerSecond - indexedSecond;
    if (utc) return approximateOffset == 0;
    // When the wall clock and instant straddle Unix epoch, truncation can
    // differ by one second for fractional raw timestamps.
    for (final adjustment in const [-1, 0, 1]) {
      final offset = approximateOffset + adjustment;
      if (offset.abs() < Duration.secondsPerDay &&
          (millis - offset * Duration.millisecondsPerSecond) ~/
                  Duration.millisecondsPerSecond ==
              indexedSecond) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<void> markPortalNotificationRead(AcademicRecord record) =>
      _database.upsertAcademicRecord(
        record.copyWith(payload: {...record.payload, 'read': true}),
      );

  @override
  Future<void> setAcademicUpdateNotifications(String source, bool enabled) =>
      _database.transaction(() async {
        await _database.guardLegacyManualAcademicWrite();
        await _database.upsertAcademicRecord(
          AcademicRecord(
            key: AcademicRecord.keyFor(
              AcademicSource.manual,
              AcademicRecordKind.reminderPreference,
              'updates:$source',
            ),
            source: AcademicSource.manual,
            kind: AcademicRecordKind.reminderPreference,
            externalId: 'updates:$source',
            title: '$source update notifications',
            payload: {'source': source, 'enabled': enabled},
            syncedAt: DateTime.now().toUtc(),
          ),
        );
      });

  Future<bool> _academicNotificationEnabled(String source) async {
    final record = await _database.readAcademicRecord(
      AcademicRecord.keyFor(
        AcademicSource.manual,
        AcademicRecordKind.reminderPreference,
        'updates:$source',
      ),
    );
    return record?.payload['enabled'] as bool? ?? true;
  }

  @override
  Future<void> setEvaluationTypeReminder(String type, int? minutes) async {
    final normalized = SubjectMapper.normalize(type);
    final key = AcademicRecord.keyFor(
      AcademicSource.manual,
      AcademicRecordKind.reminderPreference,
      normalized,
    );
    await _database.transaction(() async {
      await _database.guardLegacyManualAcademicWrite();
      if (minutes == null) {
        await _database.deleteAcademicRecord(key);
      } else {
        await _database.upsertAcademicRecord(
          AcademicRecord(
            key: key,
            source: AcademicSource.manual,
            kind: AcademicRecordKind.reminderPreference,
            externalId: normalized,
            title: type,
            payload: {'type': type, 'minutes': minutes},
            syncedAt: DateTime.now().toUtc(),
          ),
        );
      }
    });
    final records = await _database.readAcademicRecords(
      kind: AcademicRecordKind.evaluation,
    );
    for (final record in records) {
      final event = EvaluationEvent.fromJson(record.payload);
      if (SubjectMapper.normalize(event.type) == normalized) {
        await setEvaluationReminder(record, minutes);
      }
    }
  }

  @override
  Future<void> setMoodleCourseSubject(
    AcademicRecord course,
    AcademicSubject subject,
  ) async {
    final payload = {
      ...course.payload,
      'subjectId': subject.notionId,
      'mappingNeedsReview': false,
    };
    await _database.upsertAcademicRecord(
      course.copyWith(subjectId: subject.notionId, payload: payload),
    );
    for (final kind in const [
      AcademicRecordKind.evaluation,
      AcademicRecordKind.announcement,
    ]) {
      final records = await _database.readAcademicRecords(
        source: AcademicSource.moodle,
        kind: kind,
      );
      for (final record in records.where(
        (item) => item.payload['courseId'] == course.externalId,
      )) {
        await _database.upsertAcademicRecord(
          record.copyWith(
            subjectId: subject.notionId,
            payload: {...record.payload, 'subjectId': subject.notionId},
          ),
        );
      }
    }
  }

  static const _staleEvaluationReminder = AcademicActionFailure(
    'This evaluation has changed. Reopen it before setting a reminder.',
  );

  @override
  Future<void> setEvaluationReminder(
    AcademicRecord record,
    int? minutes,
  ) async {
    final admitted = await AcademicAccountGuard.exclusive(() async {
      if (_evaluationReminderDisposed) throw _staleEvaluationReminder;
      final committed = await _database.transaction(() async {
        final current = await _readEvaluationReminderRow(record);
        if (!_validEvaluationReminderRow(record) ||
            current == null ||
            !_sameReminderAppointment(record, current) ||
            !_sameReminderField(record, current)) {
          throw _staleEvaluationReminder;
        }
        if (current.source == AcademicSource.manual) {
          await _database.guardLegacyManualAcademicWrite();
        }
        final epoch = await _database.readCursor('account_epoch_academic');
        final presented = _database.evaluationReminderPresentationEpoch(record);
        if (presented == null ||
            presented != (epoch?.millisecondsSinceEpoch ?? 0)) {
          throw _staleEvaluationReminder;
        }
        // An explicit choice can retry native scheduling without rewriting a
        // row whose persisted reminder intent already has the desired value.
        if (current.payload['reminderMinutes'] == minutes) {
          return (row: current, epoch: epoch);
        }
        final updated = AcademicRecord(
          key: current.key,
          source: current.source,
          kind: current.kind,
          externalId: current.externalId,
          title: current.title,
          subjectId: current.subjectId,
          startsAt: current.startsAt,
          endsAt: current.endsAt,
          payload: {...current.payload, 'reminderMinutes': minutes},
          syncedAt: DateTime.now().toUtc(),
        );
        await _database.upsertAcademicRecord(updated);
        return (row: updated, epoch: epoch);
      });
      if (_evaluationReminderDisposed) throw _staleEvaluationReminder;
      final pending = _pendingEvaluationReminderActions[_database] ??= {};
      final token = Object();
      pending[committed.row.key] = (
        owner: _evaluationReminderOwner,
        token: token,
      );
      return (row: committed.row, epoch: committed.epoch, token: token);
    });

    bool ownsPendingEffect() =>
        !_evaluationReminderDisposed &&
        identical(
          _pendingEvaluationReminderActions[_database]?[admitted.row.key]
              ?.token,
          admitted.token,
        );
    try {
      // An OS prompt can remain open while another reminder choice, refresh or
      // account switch completes. Never hold the account guard across it.
      if (!ownsPendingEffect()) throw _staleEvaluationReminder;
      if (minutes != null) await _notifications.requestPermissions();
      await AcademicAccountGuard.exclusive(() async {
        if (!ownsPendingEffect()) throw _staleEvaluationReminder;
        final current = await _database.transaction(() async {
          if (await _database.readCursor('account_epoch_academic') !=
              admitted.epoch) {
            return null;
          }
          final latest = await _readEvaluationReminderRow(admitted.row);
          if (latest == null ||
              !_sameReminderAppointment(admitted.row, latest) ||
              !_sameReminderField(admitted.row, latest)) {
            return null;
          }
          if (latest.source == AcademicSource.manual) {
            try {
              await _database.guardLegacyManualAcademicWrite();
            } on FormatException {
              return null;
            }
          }
          return latest;
        });
        if (current == null || !ownsPendingEffect()) {
          throw _staleEvaluationReminder;
        }
        // Serialize the short native cancel/schedule sequence with supported
        // foreground account changes, refresh and newer reminder actions. Use
        // the persisted current intent; never replay pre-permission state.
        await _scheduleReminder(
          current.key,
          EvaluationEvent.fromJson(current.payload),
        );
      });
    } finally {
      await AcademicAccountGuard.exclusive(() async {
        final pending = _pendingEvaluationReminderActions[_database];
        if (identical(pending?[admitted.row.key]?.token, admitted.token)) {
          pending!.remove(admitted.row.key);
        }
      });
    }
  }

  Future<AcademicRecord?> _readEvaluationReminderRow(
    AcademicRecord shown,
  ) async {
    try {
      final current = await _database.readAcademicRecordWithIdentity(
        shown.key,
        source: shown.source,
        kind: AcademicRecordKind.evaluation,
      );
      return current != null && _validEvaluationReminderRow(current)
          ? current
          : null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  bool _validEvaluationReminderRow(AcademicRecord row) {
    final payload = row.payload;
    final provenance = payload['provenance'];
    if (row.kind != AcademicRecordKind.evaluation ||
        row.externalId.trim().isEmpty ||
        row.key !=
            AcademicRecord.keyFor(row.source, row.kind, row.externalId) ||
        payload['externalId'] != row.externalId ||
        payload['title'] is! String ||
        payload['type'] is! String ||
        row.startsAt == null ||
        !_legacyDateIndexMatches(payload['start'], row.startsAt) ||
        (payload['reminderMinutes'] != null &&
            payload['reminderMinutes'] is! int) ||
        provenance is! List) {
      return false;
    }
    for (final name in const [
      'subjectId',
      'subjectName',
      'subjectCode',
      'portalEditionId',
      'location',
    ]) {
      if (payload[name] != null && payload[name] is! String) return false;
    }
    for (final name in const ['courseId', 'moduleId']) {
      final value = payload[name];
      if (value != null && value is! String && value is! int) return false;
    }
    var ownsProvenance = false;
    for (final item in provenance) {
      if (item is! Map<String, dynamic> ||
          !AcademicSource.values.any(
            (source) => source.name == item['source'],
          ) ||
          item['externalId'] is! String ||
          (item['externalId'] as String).trim().isEmpty ||
          (item['url'] != null && item['url'] is! String)) {
        return false;
      }
      if (item['source'] == row.source.name &&
          item['externalId'] == row.externalId) {
        ownsProvenance = true;
      }
    }
    if (!ownsProvenance &&
        !(row.source == AcademicSource.manual && provenance.isEmpty)) {
      return false;
    }
    // Coalesced Portal exam aliases intentionally retain the physical primary
    // index while presenting the preferred alias's end/title/subject fields.
    // Validate their end calendar spelling and index independently; compare
    // both representations below rather than inventing a normalized row.
    if (row.source == AcademicSource.portal && provenance.length > 1) {
      final raw = payload['end'];
      if (raw != null) {
        if (raw is! String || raw.length > 30) return false;
        final utc = raw.endsWith('Z') ? raw : '${raw}Z';
        if (DateTime.tryParse(utc)?.toIso8601String() != utc) return false;
      }
      if (row.endsAt != null &&
          row.endsAt!.microsecondsSinceEpoch % Duration.microsecondsPerSecond !=
              0) {
        return false;
      }
    } else if (!_legacyDateIndexMatches(payload['end'], row.endsAt)) {
      return false;
    }
    return true;
  }

  bool _sameReminderAppointment(AcademicRecord a, AcademicRecord b) {
    if (a.key != b.key ||
        a.kind != b.kind ||
        a.source != b.source ||
        a.externalId != b.externalId ||
        a.title != b.title ||
        a.subjectId != b.subjectId ||
        a.startsAt?.microsecondsSinceEpoch !=
            b.startsAt?.microsecondsSinceEpoch ||
        a.endsAt?.microsecondsSinceEpoch != b.endsAt?.microsecondsSinceEpoch) {
      return false;
    }
    const equality = DeepCollectionEquality();
    for (final field in const [
      'externalId',
      'title',
      'type',
      'subjectId',
      'subjectName',
      'subjectCode',
      'portalEditionId',
      'courseId',
      'moduleId',
      'start',
      'end',
      'location',
      'provenance',
    ]) {
      if (a.payload.containsKey(field) != b.payload.containsKey(field) ||
          !equality.equals(a.payload[field], b.payload[field])) {
        return false;
      }
    }
    return true;
  }

  bool _sameReminderField(AcademicRecord a, AcademicRecord b) =>
      a.payload.containsKey('reminderMinutes') ==
          b.payload.containsKey('reminderMinutes') &&
      a.payload['reminderMinutes'] == b.payload['reminderMinutes'];

  @override
  Future<void> setTuitionReminder(
    AcademicRecord record,
    int? minutes, {
    required bool overdueReminder,
  }) => AcademicAccountGuard.exclusive(
    () => _database.withAcademicAccountEpoch(() async {
      final current = await _database.readAcademicRecord(record.key);
      if (current == null ||
          current.source != AcademicSource.portal ||
          current.kind != AcademicRecordKind.tuitionCharge ||
          current.syncedAt != record.syncedAt) {
        throw const AcademicActionFailure(
          'This saved charge has changed. Reopen it before setting a reminder.',
        );
      }
      final charge = TuitionCharge.fromJson(current.payload).copyWith(
        reminderMinutes: minutes,
        clearReminder: minutes == null,
        overdueReminder: overdueReminder,
      );
      final updated = AcademicRecord(
        key: current.key,
        source: current.source,
        kind: current.kind,
        externalId: current.externalId,
        title: current.title,
        startsAt: charge.dueAt,
        payload: {...charge.toJson(), 'overdueReminderConfigured': true},
        syncedAt: current.syncedAt,
      );
      await _database.upsertAcademicRecord(updated);
      if (minutes != null || overdueReminder) {
        await _notifications.requestPermissions();
      }
      await _scheduleTuitionReminder(updated.key, charge);
      final settings = await _database.readSettings();
      if (overdueReminder &&
          charge.isOverdueAt(DateTime.now()) &&
          settings.notificationsEnabled) {
        await _notifications.showAcademicUpdate(
          id: updated.key,
          title: 'Payment overdue · ${updated.title}',
          body:
              'Review this read-only Portal charge. ClassSync cannot make payments.',
          section: 5,
        );
      }
    }),
  );

  static String _cachedSummaryText(String? summaryJson) {
    if (summaryJson == null) return '';
    try {
      return LectureSummary.decode(summaryJson).toJson().toString();
    } catch (_) {
      // Malformed local generated notes must not block importing official text.
      return '';
    }
  }

  Future<void> _replaceTuitionCharges(List<AcademicRecord> records) async {
    final old = await _database.readAcademicRecords(
      source: AcademicSource.portal,
      kind: AcademicRecordKind.tuitionCharge,
    );
    final incomingKeys = records.map((item) => item.key).toSet();
    // Cancel removed reminders while their record still exists. If
    // cancellation fails, keep the previous batch and its retry identity.
    for (final removed in old.where(
      (item) => !incomingKeys.contains(item.key),
    )) {
      await _cancelTuitionReminders(removed.key);
    }
    await _database.replaceAcademicRecords(
      source: AcademicSource.portal,
      kind: AcademicRecordKind.tuitionCharge,
      records: records,
    );
    final saved = await _database.readAcademicRecords(
      source: AcademicSource.portal,
      kind: AcademicRecordKind.tuitionCharge,
    );
    for (final record in saved) {
      await _scheduleTuitionReminder(
        record.key,
        TuitionCharge.fromJson(record.payload),
      );
    }
  }

  Future<void> _scheduleTuitionReminder(
    String key,
    TuitionCharge charge,
  ) async {
    await _cancelTuitionReminders(key);
    final now = DateTime.now();
    if (!(await _database.readSettings()).notificationsEnabled ||
        !charge.isOpenAt(now) ||
        charge.dueAt == null) {
      return;
    }
    if (charge.reminderMinutes != null) {
      final notifyAt = charge.dueAt!.subtract(
        Duration(minutes: charge.reminderMinutes!),
      );
      if (notifyAt.isAfter(now)) {
        await _notifications.scheduleAcademicReminder(
          id: '$key:due',
          title: 'Payment due · ${charge.title}',
          scheduledAt: notifyAt,
          section: 5,
        );
      }
    }
    if (charge.overdueReminder) {
      var dailyAt = DateTime(
        charge.dueAt!.year,
        charge.dueAt!.month,
        charge.dueAt!.day,
        9,
      );
      if (!dailyAt.isAfter(now)) {
        dailyAt = DateTime(now.year, now.month, now.day, 9);
        if (!dailyAt.isAfter(now)) {
          dailyAt = dailyAt.add(const Duration(days: 1));
        }
      }
      await _notifications.scheduleAcademicReminder(
        id: '$key:daily',
        title: 'Payment still due · ${charge.title}',
        scheduledAt: dailyAt,
        section: 5,
        repeatDaily: true,
      );
    }
  }

  Future<void> _cancelTuitionReminders(String key) async {
    await _notifications.cancelAcademicReminder(key);
    await _notifications.cancelAcademicReminder('$key:due');
    await _notifications.cancelAcademicReminder('$key:daily');
  }

  Future<List<AcademicRecord>> _portalExamEvidence() async => [
    for (final kind in [
      AcademicRecordKind.timetable,
      AcademicRecordKind.enrollment,
      AcademicRecordKind.absence,
    ])
      ...await _database.readAcademicRecords(
        source: AcademicSource.portal,
        kind: kind,
      ),
  ];

  Future<void> _replaceEvaluations(
    AcademicSource source,
    List<AcademicRecord> records, {
    List<AcademicRecord>? portalContext,
  }) async {
    final preferences = await _database.readAcademicRecords(
      source: AcademicSource.manual,
      kind: AcademicRecordKind.reminderPreference,
    );
    final defaultMinutes = {
      for (final record in preferences)
        if (record.payload['minutes'] is int)
          record.externalId: record.payload['minutes'] as int,
    };
    final canonical = source == AcademicSource.portal
        ? coalescePortalExamCopies(
            records,
            portalContext ?? await _portalExamEvidence(),
          )
        : records;
    final effectiveRecords = canonical.map((record) {
      final event = EvaluationEvent.fromJson(record.payload);
      if (event.reminderMinutes != null) return record;
      final minutes = defaultMinutes[SubjectMapper.normalize(event.type)];
      if (minutes == null) return record;
      return record.copyWith(
        payload: {
          ...record.payload,
          ...event.copyWith(reminderMinutes: minutes).toJson(),
        },
      );
    }).toList();
    final old = await _database.readAcademicRecords(
      source: source,
      kind: AcademicRecordKind.evaluation,
    );
    final incomingKeys = effectiveRecords.map((item) => item.key).toSet();
    await _database.replaceAcademicRecords(
      source: source,
      kind: AcademicRecordKind.evaluation,
      records: effectiveRecords,
    );
    for (final removed in old.where(
      (item) => !incomingKeys.contains(item.key),
    )) {
      await _notifications.cancelAcademicReminder(removed.key);
    }
    final saved = await _database.readAcademicRecords(
      source: source,
      kind: AcademicRecordKind.evaluation,
    );
    for (final record in saved) {
      final event = EvaluationEvent.fromJson(record.payload);
      if (event.reminderMinutes != null) {
        await _scheduleReminder(record.key, event);
      }
    }
  }

  Future<void> _scheduleReminder(String key, EvaluationEvent event) async {
    await _notifications.cancelAcademicReminder(key);
    final minutes = event.reminderMinutes;
    if (minutes != null) {
      final notifyAt = event.start.subtract(Duration(minutes: minutes));
      if (notifyAt.isAfter(DateTime.now())) {
        await _notifications.scheduleAcademicReminder(
          id: key,
          title: event.title,
          scheduledAt: notifyAt,
        );
      }
    }
  }

  String? _mapSubject(
    String code,
    String name,
    Iterable<AcademicSubject> subjects,
  ) => SubjectMapper.match(code, name, subjects).subject?.notionId;

  ExamRegistration? _matchingRegistration(
    EvaluationEvent event,
    Iterable<ExamRegistration> registrations,
    Iterable<AcademicRecord> enrollment,
    Iterable<EvaluationEvent> evaluations,
  ) {
    // Explicit IDs may be reused across seasons. Even an exact ID must agree
    // with the course identity, season and (if provided) exam date.
    final code = SubjectMapper.normalize(event.subjectCode ?? '');
    final type = _examSeason(event.type);
    final names = {
      SubjectMapper.normalize(event.subjectName ?? ''),
      for (final row in enrollment)
        if (code.isNotEmpty &&
            SubjectMapper.normalize(row.payload['code']?.toString() ?? '') ==
                code)
          SubjectMapper.normalize(row.payload['name']?.toString() ?? ''),
    }..remove('');
    if (type.isEmpty || (code.isEmpty && names.isEmpty)) return null;

    bool sameCourse(String candidateCode, String candidateName) {
      final registrationCode = SubjectMapper.normalize(candidateCode);
      if (registrationCode.isNotEmpty && code.isNotEmpty) {
        return registrationCode == code;
      }
      final registrationName = SubjectMapper.normalize(candidateName);
      if (!names.contains(registrationName)) return false;
      // Homonymous or contradictory enrolments cannot establish a missing UC
      // code. A known code must agree with the sole known alias, if any.
      final otherCodes = enrollment
          .where(
            (row) =>
                SubjectMapper.normalize(
                  row.payload['name']?.toString() ?? '',
                ) ==
                registrationName,
          )
          .map(
            (row) =>
                SubjectMapper.normalize(row.payload['code']?.toString() ?? ''),
          )
          .where((value) => value.isNotEmpty)
          .toSet();
      if (otherCodes.length > 1) return false;
      final knownCode = code.isNotEmpty ? code : registrationCode;
      return knownCode.isEmpty ||
          otherCodes.isEmpty ||
          otherCodes.contains(knownCode);
    }

    bool sameSeasonAndCourse(ExamRegistration r) =>
        _examSeason(r.examType) == type &&
        sameCourse(r.subjectCode, r.subjectName);

    final exact = registrations
        .where(
          (r) =>
              event.externalId.isNotEmpty && r.externalId == event.externalId,
        )
        .toList();
    if (exact.isNotEmpty) {
      final compatible = exact
          .where(
            (r) =>
                sameSeasonAndCourse(r) &&
                (r.examAt == null ||
                    _compatibleExamTime(event.start, r.examAt!)),
          )
          .toList();
      // A conflicting exact ID is not a reason to fall back to a looser join.
      return exact.length == 1 && compatible.length == 1
          ? compatible.single
          : null;
    }

    // Only known seasons and a matching date can establish a non-ID join.
    if (!const {'normal', 'recurso', 'especial'}.contains(type)) return null;
    final matches = registrations.where((r) {
      final at = r.examAt;
      if (at == null ||
          !_compatibleExamTime(event.start, at) ||
          !sameSeasonAndCourse(r)) {
        return false;
      }
      if (!_dateOnly(at)) return true;
      // A date-only roster row cannot distinguish multiple sittings of
      // the same UC and season. Same-time copies can still coalesce.
      final times = evaluations
          .where(
            (other) =>
                _sameExamDate(other.start, at) &&
                _examSeason(other.type) == type &&
                sameCourse(other.subjectCode ?? '', other.subjectName ?? ''),
          )
          .map((other) => other.start.millisecondsSinceEpoch ~/ 60000)
          .toSet();
      return times.length == 1;
    }).toList();
    return matches.length == 1 ? matches.single : null;
  }

  static bool _dateOnly(DateTime value) {
    final local = value.toLocal();
    return local.hour == 0 && local.minute == 0 && local.second == 0;
  }

  static bool _compatibleExamTime(DateTime event, DateTime registration) =>
      _sameExamDate(event, registration) &&
      (_dateOnly(registration) ||
          (event.toLocal().hour == registration.toLocal().hour &&
              event.toLocal().minute == registration.toLocal().minute));

  static bool _sameExamDate(DateTime a, DateTime b) {
    final left = a.toLocal();
    final right = b.toLocal();
    return left.year == right.year &&
        left.month == right.month &&
        left.day == right.day;
  }

  static String _examSeason(String value) {
    final type = SubjectMapper.normalize(value);
    return switch (type) {
      'normal' ||
      'epoca normal' ||
      'exame normal' ||
      'exame epoca normal' => 'normal',
      'recurso' ||
      'epoca recurso' ||
      'epoca de recurso' ||
      'exame recurso' ||
      'exame epoca recurso' ||
      'exame epoca de recurso' => 'recurso',
      'especial' ||
      'epoca especial' ||
      'exame especial' ||
      'exame epoca especial' ||
      'epoca especial de setembro' ||
      'exame epoca especial de setembro' => 'especial',
      _ => type,
    };
  }

  AcademicRecord _enrollmentRecord(EnrollmentSubject item) => AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.portal,
      AcademicRecordKind.enrollment,
      item.externalId,
    ),
    source: AcademicSource.portal,
    kind: AcademicRecordKind.enrollment,
    externalId: item.externalId,
    title: item.name,
    subjectId: item.subjectId,
    payload: item.toJson(),
    syncedAt: DateTime.now().toUtc(),
  );

  AcademicRecord _timetableRecord(TimetableSlot item) => AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.portal,
      AcademicRecordKind.timetable,
      item.externalId,
    ),
    source: AcademicSource.portal,
    kind: AcademicRecordKind.timetable,
    externalId: item.externalId,
    title: item.subjectName,
    subjectId: item.subjectId,
    startsAt: item.start,
    endsAt: item.end,
    payload: item.toJson(),
    syncedAt: DateTime.now().toUtc(),
  );

  AcademicRecord _evaluationRecord(
    EvaluationEvent item,
    AcademicSource source, {
    Map<String, dynamic>? payload,
  }) => AcademicRecord(
    key: AcademicRecord.keyFor(
      source,
      AcademicRecordKind.evaluation,
      item.externalId,
    ),
    source: source,
    kind: AcademicRecordKind.evaluation,
    externalId: item.externalId,
    title: item.title,
    subjectId: item.subjectId,
    startsAt: item.start,
    endsAt: item.end,
    payload: payload ?? item.toJson(),
    syncedAt: DateTime.now().toUtc(),
  );

  AcademicRecord _formulaRecord(AssessmentFormula formula) => AcademicRecord(
    key: AcademicRecord.keyFor(
      AcademicSource.fuc,
      AcademicRecordKind.gradeFormula,
      formula.id,
    ),
    source: AcademicSource.fuc,
    kind: AcademicRecordKind.gradeFormula,
    externalId: formula.id,
    title:
        '${formula.subjectName ?? formula.subjectCode ?? 'Subject'} · ${formula.label}',
    subjectId: formula.subjectId,
    payload: formula.toJson(),
    syncedAt: DateTime.now().toUtc(),
  );
}

class AcademicSectionHealth {
  const AcademicSectionHealth({
    required this.updated,
    required this.failed,
    required this.maxAge,
    this.timetableChecked,
    this.moodlePartial,
    this.registrationPartial,
  });
  final DateTime? timetableChecked;
  final DateTime? moodlePartial;
  final DateTime? registrationPartial;
  DateTime? get evidenceDate {
    var evidence = updated;
    for (final checked in [
      timetableChecked,
      moodlePartial,
      registrationPartial,
    ]) {
      if (checked != null && (evidence == null || checked.isAfter(evidence))) {
        evidence = checked;
      }
    }
    return evidence;
  }

  final DateTime? updated;
  final DateTime? failed;
  final Duration maxAge;

  String at(DateTime now) {
    final partial = timetableChecked;
    if (partial != null && (updated == null || !partial.isBefore(updated!))) {
      if ((failed != null && failed!.isAfter(partial)) ||
          now.difference(partial) >= maxAge) {
        return 'Saved exams · full calendar unconfirmed';
      }
      return 'Some exams checked · full calendar unconfirmed';
    }
    final assignments = moodlePartial;
    if (assignments != null &&
        (updated == null || !assignments.isBefore(updated!))) {
      return now.toUtc().difference(assignments.toUtc()) >= maxAge
          ? 'Partial assignment copy · refresh due'
          : 'Some assignments checked · full list unconfirmed';
    }
    final registrations = registrationPartial;
    if (registrations != null &&
        (updated == null || !registrations.isBefore(updated!))) {
      if ((failed != null && failed!.isAfter(registrations)) ||
          now.difference(registrations) >= maxAge) {
        return 'Saved registrations · full list unconfirmed';
      }
      return 'Some registrations checked · full list unconfirmed';
    }
    if (failed != null && (updated == null || !failed!.isBefore(updated!))) {
      return updated == null
          ? 'Could not verify'
          : 'Saved copy · update failed';
    }
    if (updated == null) return 'Not verified yet';
    return now.toUtc().difference(updated!.toUtc()) >= maxAge
        ? 'Saved copy · refresh due'
        : 'Checked';
  }
}

class AcademicRefreshState {
  const AcademicRefreshState({
    this.running = false,
    this.stage,
    this.errors = const [],
  });
  final bool running;
  final String? stage;
  final List<String> errors;
}

Duration academicRefreshAge(String stage) => switch (stage) {
  'timetable' ||
  'exams' ||
  'examRegistrations' ||
  'examSchedule' ||
  'notices' ||
  'absences' => const Duration(minutes: 30),
  'grades' || 'finance' => const Duration(hours: 6),
  _ => const Duration(hours: 24),
};

List<String> academicStagePriority(int section) {
  const baseline = [
    'timetable',
    'exams',
    'notices',
    'absences',
    'schoolCalendar',
    'enrollment',
    'grades',
    'finance',
    'history',
    'formulas',
    'context',
    'summaries',
  ];
  final focused = switch (section) {
    1 => ['moodle'],
    2 => ['exams'],
    3 => ['absences'],
    4 => ['grades', 'formulas', 'context', 'enrollment', 'history'],
    5 => ['finance'],
    6 => ['schoolCalendar'],
    _ => ['timetable', 'exams'],
  };
  return [...focused, ...baseline.where((key) => !focused.contains(key))];
}

Set<String> academicStagesForSection(int section) => switch (section) {
  0 => {'timetable'},
  1 => {'moodle'},
  2 => {'exams', 'moodle'},
  3 => {'absences'},
  4 => {'grades', 'history', 'enrollment', 'formulas', 'context'},
  5 => {'finance'},
  6 => {'schoolCalendar'},
  _ => <String>{},
};

String academicWeekKey(DateTime value) {
  final date = _academicWeekStart(value);
  return 'academic_week_${date.year}_${date.month}_${date.day}';
}

DateTime _academicWeekStart(DateTime value) {
  final local = DateTime(value.year, value.month, value.day);
  return DateTime(
    local.year,
    local.month,
    local.day - (local.weekday - DateTime.monday),
  );
}
