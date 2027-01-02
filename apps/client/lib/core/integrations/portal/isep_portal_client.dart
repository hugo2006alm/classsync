import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart' show DeepCollectionEquality;
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:intl/intl.dart';

import '../../../domain/academic/academic_hub_models.dart';
import '../../../domain/academic/academic_user_intent.dart';
import '../bounded_response.dart';
import '../integration_exception.dart';
import 'portal_course_page.dart';
import 'portal_edition_exam_calendar.dart';

const portalQaEnabled = bool.fromEnvironment('CLASSSYNC_PORTAL_QA');
bool portalQaTraceActive = false;

void portalQaTrace(String stage, Map<String, Object?> evidence) {
  if (!portalQaEnabled || !portalQaTraceActive) return;
  try {
    File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}classsync-portal-qa.jsonl',
    ).writeAsStringSync(
      '${jsonEncode({'stage': stage, ...evidence})}\n',
      mode: FileMode.append,
    );
  } on FileSystemException {
    // An optional local QA diagnostic must never break synchronization.
  }
}

class PortalCredentials {
  const PortalCredentials({required this.username, required this.password});
  final String username;
  final String password;
}

class PortalProfile {
  const PortalProfile({required this.displayName, this.studentNumber});
  final String displayName;
  final String? studentNumber;
}

/// Narrow in-memory proof for individually verified, directly enrolled edition
/// calendar events. It excludes general timetable/title matches and any guessed
/// student number from display text. A cached receipt alone is not enrollment.
class PortalVerifiedExamFeed {
  PortalVerifiedExamFeed._({
    required String credentialFingerprint,
    required String owner,
    required Iterable<EvaluationEvent> events,
  }) : _credentialFingerprint = credentialFingerprint,
       _owner = owner,
       _events = List.unmodifiable(events);
  final String _credentialFingerprint, _owner;
  final List<EvaluationEvent> _events;
  bool _valid = true;
  void _invalidate() => _valid = false;

  static String _fingerprint(PortalCredentials credentials) => sha256
      .convert(
        utf8.encode(jsonEncode([credentials.username, credentials.password])),
      )
      .toString();
  bool matchesCredentials(PortalCredentials credentials) =>
      _valid &&
      credentials.username.isNotEmpty &&
      credentials.password.isNotEmpty &&
      _fingerprint(credentials) == _credentialFingerprint;

  static String? _season(String source) => switch (_normalize(source)) {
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
    'exame epoca especial' => 'especial',
    'fora de epoca' || 'exame fora de epoca' => 'fora-de-epoca',
    _ => null,
  };

  AcademicScopedTarget? targetFor({
    required AcademicOverlayIdentity account,
    required PortalCredentials credentials,
    required EvaluationEvent event,
  }) {
    if (!matchesCredentials(credentials)) return null;
    final season = _season(event.type);
    if (season == null || event.portalEditionId == null) return null;
    final candidates = _events
        .where(
          (verified) =>
              verified.portalEditionId == event.portalEditionId &&
              _season(verified.type) == season &&
              verified.start.isAtSameMomentAs(event.start) &&
              event.provenance.any(
                (receipt) =>
                    receipt.source == AcademicSource.portal &&
                    receipt.externalId == verified.externalId &&
                    receipt.url == verified.provenance.single.url,
              ),
        )
        .toList();
    if (candidates.length != 1) return null;
    final exact = candidates.single;
    return account.portalEvaluation(
      site: Uri.https('portal.isep.ipp.pt'),
      verifiedUserId: _owner,
      edition: exact.portalEditionId!,
      season: season,
      externalId: exact.externalId,
    );
  }
}

class PortalDocument {
  const PortalDocument({required this.url, required this.html});
  final String url;
  final String html;
}

class ExamRegistration {
  const ExamRegistration({
    required this.externalId,
    required this.subjectCode,
    required this.subjectName,
    required this.examType,
    required this.state,
    required this.sourceUrl,
    this.registrationOpensAt,
    this.registrationClosesAt,
    this.examAt,
    this.fee,
  });

  final String externalId;
  final String subjectCode;
  final String subjectName;
  final String examType;
  final ExamRegistrationState state;
  final String sourceUrl;
  final DateTime? registrationOpensAt;
  final DateTime? registrationClosesAt;
  final DateTime? examAt;
  final String? fee;

  Map<String, dynamic> toJson() => {
    'externalId': externalId,
    'subjectCode': subjectCode,
    'subjectName': subjectName,
    'examType': examType,
    'state': state.name,
    'sourceUrl': sourceUrl,
    'registrationOpensAt': registrationOpensAt?.toIso8601String(),
    'registrationClosesAt': registrationClosesAt?.toIso8601String(),
    'examAt': examAt?.toIso8601String(),
    'fee': fee,
  };
}

/// Some season views loaded, but the verified rows are not a complete list.
class PartialExamRegistrationRead extends IntegrationException {
  PartialExamRegistrationRead(
    Iterable<ExamRegistration> verified, {
    IntegrationException? cause,
  }) : registrations = List.unmodifiable(verified),
       super(
         integration: 'ISEP Portal',
         code: 'exam_registration_partial',
         userMessage:
             'Portal confirmed only some exam registration seasons. Previously verified registrations were kept.',
         retryable: false,
         statusCode: cause?.statusCode,
         retryAfter: cause?.retryAfter,
       );

  final List<ExamRegistration> registrations;
}

abstract interface class PortalAdapter {
  Future<PortalProfile> authenticate(PortalCredentials credentials);
  Future<bool> validateSession();
  Future<List<EnrollmentSubject>> getEnrollment();
  Future<List<GradeComponent>> getAcademicHistory();
  Future<List<TimetableSlot>> getTimetable({DateTime? from, int weeks = 1});
  Future<List<EvaluationEvent>> getExams();
  Future<List<ExamRegistration>> getExamRegistrations();
  Future<List<GradeComponent>> getGrades();
  Future<List<AssessmentFormula>> getFucFormulas();
  Future<List<FucProfile>> getFucProfiles();
  Future<List<PortalNotification>> getNotifications();
  Future<List<OfficialLessonSummary>> getLessonSummaries();
  Future<List<TuitionCharge>> getTuitionCharges();
  Future<List<AbsenceSummary>> getAbsences({bool estimateTotals = false});
  Future<List<SchoolCalendarEntry>> getSchoolCalendar();
}

class IsepPortalClient implements PortalAdapter {
  IsepPortalClient({Dio? dio, IsepPortalParser? parser})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://portal.isep.ipp.pt/intranet/',
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 45),
              sendTimeout: const Duration(seconds: 30),
              responseType: ResponseType.plain,
              headers: const {
                'accept': 'text/html,application/xhtml+xml',
                'accept-language': 'pt-PT,pt;q=0.9,en;q=0.7',
                'user-agent':
                    'Mozilla/5.0 ClassSync/0.3 (ISEP Portal read-only client)',
              },
            ),
          ),
      _parser = parser ?? const IsepPortalParser();

  final Dio _dio;
  final IsepPortalParser _parser;
  final Map<String, String> _cookies = {};
  Document? _dashboard;
  Uri? _dashboardUrl;
  final Map<String, PortalDocument> _pageCache = {};
  String? _credentialFingerprint, _verifiedEnrollmentOwner;
  PortalVerifiedExamFeed? _verifiedExamFeed;
  PortalVerifiedExamFeed? get verifiedExamFeed => _verifiedExamFeed;
  void invalidateExamProof() {
    _verifiedExamFeed?._invalidate();
    _verifiedExamFeed = null;
  }

  void _clearExamEvidence() {
    invalidateExamProof();
    _verifiedEnrollmentOwner = null;
  }

  @override
  Future<PortalProfile> authenticate(PortalCredentials credentials) async {
    // A connection test must authenticate the supplied account, never reuse a
    // previous account's dashboard or cookies after a failed attempt.
    _clearExamEvidence();
    _credentialFingerprint = null;
    _cookies.clear();
    _pageCache.clear();
    _dashboard = null;
    _dashboardUrl = null;
    try {
      // `/` resolves to host root and loses WebForms fields when redirected.
      // `./` targets the real form action at `/intranet/`.
      // This operation only reads the blank form and contains no credentials.
      // Permit one short transient retry of the GET, never of the login POST.
      late final _PortalResponse login;
      try {
        login = await _request('./');
      } on DioException catch (error) {
        final failure = IntegrationException.fromDio('ISEP Portal', error);
        final wait = failure.retryAfter ?? const Duration(milliseconds: 450);
        if (!failure.retryable || wait > const Duration(seconds: 2)) rethrow;
        await Future<void>.delayed(wait);
        login = await _request('./');
      }
      final state = _hiddenFields(login.document);
      final action = login.document.querySelector('form')?.attributes['action'];
      final response = await _request(
        login.url.resolve(action ?? '').toString(),
        method: 'POST',
        data: {
          ...state,
          'ctl00\$ContentPlaceHolderMain\$txtLoginISEP': credentials.username,
          'ctl00\$ContentPlaceHolderMain\$txtPasswordISEP':
              credentials.password,
          'ctl00\$ContentPlaceHolderMain\$btLoginISEP.x': '1',
          'ctl00\$ContentPlaceHolderMain\$btLoginISEP.y': '1',
        },
      );
      if (_isLoginPage(response.document)) {
        throw const IntegrationException(
          integration: 'ISEP Portal',
          code: 'portal_login_incomplete',
          userMessage:
              'ISEP Portal returned its sign-in page without completing login. '
              'If these credentials work in your browser, ClassSync may not '
              'support that sign-in flow yet.',
          retryable: false,
        );
      }
      if (response.url.path.toLowerCase().endsWith('/guest.aspx')) {
        throw const IntegrationException(
          integration: 'ISEP Portal',
          code: 'portal_guest_session',
          userMessage:
              'ISEP Portal opened a guest session instead of your account. '
              'Sign in to Portal in your browser, then reconnect.',
          retryable: false,
        );
      }
      _dashboard = response.document;
      _dashboardUrl = response.url;
      _credentialFingerprint = PortalVerifiedExamFeed._fingerprint(credentials);
      return _parser.parseProfile(response.document);
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ISEP Portal', error);
    }
  }

  @override
  Future<bool> validateSession() async {
    _clearExamEvidence();
    if (_cookies.isEmpty || _dashboardUrl == null) return false;
    try {
      final response = await _request(_dashboardUrl.toString());
      if (_isLoginPage(response.document) ||
          response.url.path.toLowerCase().endsWith('/guest.aspx')) {
        return false;
      }
      // Reuse authentication, not the previous refresh's data pages.
      _pageCache.clear();
      _dashboard = response.document;
      _dashboardUrl = response.url;
      return true;
    } on DioException catch (error) {
      final failure = IntegrationException.fromDio('ISEP Portal', error);
      throw failure;
    }
  }

  @override
  Future<List<EnrollmentSubject>> getEnrollment() async {
    if (_hasStudentPage) {
      final page = await _studentData('getDisciplinesEvent');
      return _parser.parseEnrollment(page.html, sourceUrl: page.url);
    }
    final page = await _featurePage(const [
      'unidades curriculares',
      'disciplinas inscritas',
      'inscrições',
    ]);
    return _parser.parseEnrollment(page.html, sourceUrl: page.url);
  }

  @override
  Future<List<TimetableSlot>> getTimetable({
    DateTime? from,
    int weeks = 1,
  }) async {
    if (weeks < 1 || weeks > 5) throw ArgumentError.value(weeks, 'weeks');
    final page = await _personalTimetablePage();
    if (from != null) {
      final start = DateTime(
        from.year,
        from.month,
        from.day - (from.weekday - DateTime.monday),
      );
      final values = <String, TimetableSlot>{};
      for (var index = 0; index < weeks; index++) {
        final week = await _timetableWeek(
          page,
          DateTime(start.year, start.month, start.day + index * 7),
        );
        for (final slot in week) {
          values[slot.externalId] = slot;
        }
      }
      return values.values.toList()..sort((a, b) => a.start.compareTo(b.start));
    }
    return _parser.parseTimetable(page.html, sourceUrl: page.url);
  }

  @override
  Future<List<EvaluationEvent>> getExams() async {
    invalidateExamProof();
    try {
      return await _readExams();
    } catch (_) {
      invalidateExamProof();
      rethrow;
    }
  }

  Future<List<EvaluationEvent>> _readExams() async {
    try {
      final page = await _featurePage(const [
        'calendário de exames',
        'horário de exames',
        'mapa de exames',
        'calendario das provas de avaliacao',
        'calendario de provas de avaliacao',
        'calendario de exames do aluno',
        'mapa de exames do aluno',
        'horario de exames do aluno',
      ], exactOnly: true);
      return _parser.parseExams(page.html, sourceUrl: page.url);
    } on IntegrationException catch (error) {
      // A changed official layout is not an empty calendar. Dated personal
      // timetable entries remain independent evidence, but are never treated
      // as a complete replacement for previously verified calendar entries.
      if (!const {
            'portal_route_missing',
            'portal_layout_changed',
          }.contains(error.code) ||
          !_hasStudentPage) {
        rethrow;
      }
    }
    {
      final editionExams = await _editionExamCalendarFallback();
      List<TimetableSlot> initial;
      try {
        initial = await getTimetable();
      } on IntegrationException catch (error) {
        if (editionExams.isEmpty ||
            !const {
              'portal_layout_changed',
              'portal_route_missing',
            }.contains(error.code)) {
          rethrow;
        }
        initial = const [];
      }
      final slots = <TimetableSlot>[...initial];
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      // A stale event or a cancelled/non-exam exception in the initial
      // timetable must not prevent a read of the official upcoming season.
      bool isExam(TimetableSlot entry) =>
          entry.exceptional &&
          !entry.cancelled &&
          RegExp(
            r'^exames?(?:\s|$)',
          ).hasMatch(_normalize(entry.lessonType ?? ''));
      if (!slots.any(
        (entry) => isExam(entry) && !entry.start.isBefore(today),
      )) {
        // The dashboard lands on the current week, often outside exams. Use
        // the official school calendar to anchor a bounded next-season read.
        try {
          final seasons =
              (await getSchoolCalendar())
                  .where(
                    (entry) =>
                        !entry.end.isBefore(today) &&
                        entry.start.isBefore(
                          now.add(const Duration(days: 85)),
                        ) &&
                        RegExp(r'\b(exames|exam)\b').hasMatch(
                          _normalize('${entry.title} ${entry.category ?? ''}'),
                        ),
                  )
                  .toList()
                ..sort((a, b) => a.start.compareTo(b.start));
          if (seasons.firstOrNull case final window?) {
            final first = window.start.isBefore(today) ? today : window.start;
            final days = window.end.difference(first).inDays;
            slots.addAll(
              await getTimetable(
                from: first,
                weeks: (days ~/ 7 + 2).clamp(1, 5),
              ),
            );
          }
        } on IntegrationException {
          // No invented exam, enrolment or absence when the timetable fails.
        }
      }
      final exams = {for (final slot in slots) slot.externalId: slot}.values
          .where(isExam)
          .map(
            (slot) => EvaluationEvent(
              externalId: slot.externalId,
              portalEditionId: slot.portalSubjectId,
              title: '${slot.lessonType} · ${slot.subjectName}',
              type: slot.lessonType ?? 'Exam',
              subjectCode: slot.subjectCode,
              subjectName: slot.subjectName,
              start: slot.start,
              end: slot.end,
              location: slot.room,
              registrationState: ExamRegistrationState.unknown,
              provenance: [
                AcademicProvenance(
                  source: AcademicSource.portal,
                  externalId: slot.externalId,
                  url: slot.sourceUrl,
                ),
              ],
            ),
          )
          .toList();
      // The personal timetable can supply a UC abbreviation, while a
      // linked enrolment row may expose only the real name. Bind that alias
      // through the exact edition ID before comparing potential duplicates.
      final codesByEdition = <String, Set<String>>{};
      for (final slot in slots) {
        final editionId = slot.portalSubjectId;
        if (editionId != null && slot.subjectCode.trim().isNotEmpty) {
          (codesByEdition[editionId] ??= {}).add(slot.subjectCode.trim());
        }
      }
      exams.addAll(
        editionExams.map((event) {
          final edition = Uri.tryParse(event.provenance.single.url ?? '');
          final codes = codesByEdition[edition?.queryParameters['id']];
          if ((event.subjectCode ?? '').isNotEmpty || codes?.length != 1) {
            return event;
          }
          return EvaluationEvent(
            externalId: event.externalId,
            portalEditionId: event.portalEditionId,
            title: event.title,
            type: event.type,
            subjectCode: codes!.single,
            subjectName: event.subjectName,
            start: event.start,
            end: event.end,
            location: event.location,
            provenance: event.provenance,
          );
        }),
      );
      if (exams.isEmpty) {
        throw const IntegrationException(
          integration: 'ISEP Portal',
          code: 'exam_calendar_not_exposed',
          userMessage:
              'Portal did not expose a full exam calendar. No exam was found in the fallback timetable; the saved schedule was kept.',
          retryable: false,
        );
      }
      return exams;
    }
  }

  // The edition tabs are a useful independent fallback, but do not describe
  // every possible exam for the student. The sync layer retains that boundary.
  Future<List<EvaluationEvent>> _editionExamCalendarFallback() async {
    final activeYear = _academicYear(
      _dashboard?.querySelector('#UcYearEdition1_lnkYearEdition')?.text,
    );
    if (activeYear == null) return const [];
    List<EnrollmentSubject> enrollment;
    try {
      enrollment = await getEnrollment();
    } on IntegrationException catch (error) {
      if (const {
        'session_expired',
        'invalid_credentials',
      }.contains(error.code)) {
        rethrow;
      }
      return const [];
    }
    final editions = <Uri, EnrollmentSubject>{};
    final ambiguous = <Uri>{};
    for (final entry in enrollment) {
      if (_academicYear(entry.academicYear) != activeYear) continue;
      final edition = portalCoursePage(
        Uri.https('portal.isep.ipp.pt'),
        entry.editionUrl,
      );
      if (edition == null ||
          edition.queryParameters['id'] != entry.externalId) {
        continue;
      }
      if (editions.containsKey(edition)) ambiguous.add(edition);
      editions[edition] = entry;
    }
    final directEditions = editions.keys.toSet();
    final named = <String, List<EnrollmentSubject>>{};
    for (final entry in enrollment) {
      final name = _normalize(entry.name);
      if (name.isNotEmpty && _academicYear(entry.academicYear) == activeYear) {
        (named[name] ??= []).add(entry);
      }
    }
    // Some official enrolment views omit edition links. A personal timetable
    // link can fill that gap only for one exact known name and edition.
    if (named.values.any(
      (rows) => rows.length == 1 && rows.single.editionUrl == null,
    )) {
      try {
        final timetable = await _personalTimetablePage();
        final timetableUri = Uri.parse(timetable.url);
        if (timetableUri.path.toLowerCase() ==
                '/intranet/ver_horario/ver_horario.aspx' &&
            timetableUri.queryParametersAll.length == 1 &&
            timetableUri.queryParametersAll['user']?.length == 1 &&
            RegExp(
              r'^\d{1,12}$',
            ).hasMatch(timetableUri.queryParameters['user'] ?? '')) {
          final linked = <String, Set<Uri>>{};
          for (final anchor
              in html_parser
                  .parse(timetable.html)
                  .querySelectorAll('a[href][title]')) {
            if (_normalize(anchor.attributes['title'] ?? '') != 'disciplina') {
              continue;
            }
            final name = _normalize(anchor.text);
            final rows = named[name];
            if (rows == null ||
                rows.length != 1 ||
                rows.single.editionUrl != null) {
              continue;
            }
            final edition = _timetableEdition(
              timetableUri,
              anchor.attributes['href'],
            );
            if (edition == null) continue;
            final knownId = rows.single.externalId;
            if (RegExp(r'^\d{1,12}$').hasMatch(knownId) &&
                knownId != edition.queryParameters['id']) {
              continue;
            }
            (linked[name] ??= {}).add(edition);
          }
          for (final entry in linked.entries) {
            if (entry.value.length != 1) continue;
            final edition = entry.value.single;
            if (editions.containsKey(edition)) {
              ambiguous.add(edition);
            } else {
              editions[edition] = named[entry.key]!.single;
            }
          }
        }
      } on IntegrationException catch (error) {
        if (const {
          'session_expired',
          'invalid_credentials',
        }.contains(error.code)) {
          rethrow;
        }
      }
    }
    final candidates = editions.entries
        .where((e) => !ambiguous.contains(e.key))
        .take(12)
        .toList();
    final events = <EvaluationEvent>[];
    final verifiedEvents = <EvaluationEvent>[];
    for (var index = 0; index < candidates.length; index += 3) {
      final batch = await Future.wait(
        candidates.skip(index).take(3).map((entry) async {
          try {
            final page = await _samePortalPage(entry.key.toString());
            if (portalCoursePage(entry.key, page.url) != entry.key) {
              return const <EvaluationEvent>[];
            }
            final document = html_parser.parse(page.html);
            final pageYear = _academicYear(
              document.querySelector('#UcYearEdition1_lnkYearEdition')?.text,
            );
            final editionId = entry.key.queryParameters['id']!;
            final hidden = document.querySelectorAll(
              'input#ContentPlaceHolderMain_hidden.hidden[type="hidden"]',
            );
            if (pageYear != activeYear ||
                hidden.length != 1 ||
                hidden.single.attributes['value']?.trim() != editionId ||
                document.querySelector('#tab4 #div_exame') == null ||
                document.querySelector(
                      '#ContentPlaceHolderMain_a4[href="#tab4"]',
                    ) ==
                    null) {
              return const <EvaluationEvent>[];
            }
            final fragment = await _portalServicePayload(
              page,
              'ver_edicoes_disciplina.aspx/showDivExame',
              {'id_discipline': editionId},
            );
            final parsed =
                parsePortalEditionExamCalendar(
                  fragment,
                  editionUrl: entry.key,
                  subjectName: entry.value.name,
                  subjectCode: entry.value.code,
                  academicYear: activeYear,
                ) ??
                const <EvaluationEvent>[];
            if (directEditions.contains(entry.key)) {
              verifiedEvents.addAll(parsed);
            }
            return parsed;
          } on IntegrationException catch (error) {
            if (const {
              'session_expired',
              'invalid_credentials',
            }.contains(error.code)) {
              rethrow;
            }
            return const <EvaluationEvent>[];
          } on FormatException {
            return const <EvaluationEvent>[];
          }
        }),
      );
      events.addAll(batch.expand((rows) => rows));
    }
    final owner = _verifiedEnrollmentOwner;
    final fingerprint = _credentialFingerprint;
    if (owner != null && fingerprint != null && verifiedEvents.isNotEmpty) {
      _verifiedExamFeed = PortalVerifiedExamFeed._(
        credentialFingerprint: fingerprint,
        owner: owner,
        events: verifiedEvents,
      );
    }
    return events;
  }

  @override
  Future<List<ExamRegistration>> getExamRegistrations() async {
    const path = '/intranet/exames/inscricao.aspx';
    final cacheKey = _portalUri(path).toString();
    // Never use an earlier snapshot as the initial viewstate for postbacks.
    _pageCache.remove(cacheKey);
    final page = await _samePortalPage(path);
    portalQaTrace('exam_registration_get', {
      'page_matches': Uri.parse(page.url).path.toLowerCase() == path,
    });
    if (Uri.parse(page.url).path.toLowerCase() != path) {
      throw _examRegistrationUnverified;
    }
    const yearName = r'ctl00$ContentPlaceHolderMain$ddAnoLectivo';
    const seasonName = r'ctl00$ContentPlaceHolderMain$ddTipoCalendario';
    final doc = html_parser.parse(page.html);
    final yearSelector = 'select[name="$yearName"]';
    final seasonSelector = 'select[name="$seasonName"]';
    final yearField = doc.querySelector(yearSelector);
    final seasonField = doc.querySelector(seasonSelector);
    portalQaTrace('exam_registration_form', {
      'year_field': yearField != null,
      'season_field': seasonField != null,
    });
    if (yearField == null && seasonField == null) {
      final parsed = _parser.parseExamRegistrations(
        page.html,
        sourceUrl: page.url,
      );
      final (unique, conflicted) = _uniqueExamRegistrations(parsed);
      if (conflicted) throw PartialExamRegistrationRead(unique);
      return unique;
    }

    (Element, Uri) verifiedForm(Document state, Uri pageUri) {
      final years = state.querySelectorAll(yearSelector);
      final seasons = state.querySelectorAll(seasonSelector);
      if (years.length != 1 || seasons.length != 1) {
        throw _examRegistrationUnverified;
      }
      Element? form = seasons.single.parent;
      while (form != null && form.localName != 'form') {
        form = form.parent;
      }
      final action = Uri.tryParse(form?.attributes['action'] ?? '');
      final target = action == null || action.toString().isEmpty
          ? null
          : pageUri.resolveUri(action);
      if (form == null ||
          form.attributes['method']?.toLowerCase() != 'post' ||
          !identical(form.querySelector(yearSelector), years.single) ||
          target == null ||
          target.scheme != 'https' ||
          target.host != 'portal.isep.ipp.pt' ||
          target.hasPort ||
          target.userInfo.isNotEmpty ||
          target.path.toLowerCase() != path ||
          target.hasQuery ||
          target.hasFragment) {
        throw _examRegistrationUnverified;
      }
      return (form, target);
    }

    Map<String, String> formState(Element form) {
      final fields = <String, String>{};
      for (final input in form.querySelectorAll('input[type="hidden"][name]')) {
        if (input.attributes.containsKey('disabled')) continue;
        final name = input.attributes['name']!;
        final value = input.attributes['value'] ?? '';
        final allowed =
            RegExp(
              r'^__(VIEWSTATE\d*|VIEWSTATEFIELDCOUNT|VIEWSTATEGENERATOR|EVENTVALIDATION|VIEWSTATEENCRYPTED)$',
            ).hasMatch(name) ||
            (name == '__LASTFOCUS' && value.isEmpty) ||
            (const {'__SCROLLPOSITIONX', '__SCROLLPOSITIONY'}.contains(name) &&
                RegExp(r'^\d{1,6}$').hasMatch(value));
        if (!allowed) continue;
        if (fields.containsKey(name)) throw _examRegistrationUnverified;
        fields[name] = value;
      }
      return fields;
    }

    Map<String, String> readContext(Element form) {
      // The native Portal dropdown submits these exact page-global hidden
      // controls. Keep the current authenticated form's opaque values, never
      // any row, account mutation, or payment control.
      const prefix = r'ctl00$ContentPlaceHolderMain$';
      const optional = 'hdddEstatuto';
      const controls = [
        'hdCodeUser',
        'isStudent',
        'hdTipoCalendario',
        'hdCYE',
        'hdCodeCourse',
        optional,
      ];
      final fields = <String, String>{};
      for (final control in controls) {
        final name = '$prefix$control';
        final matching = form.querySelectorAll('[name="$name"]');
        if (matching.isEmpty && control == optional) continue;
        if (matching.length != 1) throw _examRegistrationUnverified;
        final field = matching.single;
        final value = field.attributes['value'] ?? '';
        if (field.localName != 'input' ||
            field.attributes['type']?.toLowerCase() != 'hidden' ||
            field.attributes.containsKey('disabled') ||
            value.length > 1024 ||
            (control != optional && value.isEmpty)) {
          throw _examRegistrationUnverified;
        }
        fields[name] = value;
      }
      return fields;
    }

    bool isSeasonPostback(Element select) {
      if (select.attributes.containsKey('disabled')) return false;
      final change = (select.attributes['onchange'] ?? '')
          .trim()
          .replaceFirst(RegExp(r';$'), '')
          .trimRight();
      const direct = "__doPostBack('$seasonName','')";
      const exactWebForms =
          "javascript:setTimeout('__doPostBack(\\'$seasonName\\',\\'\\')', 0)";
      return change == direct || change == exactWebForms;
    }

    String? selectedValue(Element select, {bool requireExplicit = false}) {
      final options = select.querySelectorAll('option');
      final explicit = options.where(
        (option) => option.attributes.containsKey('selected'),
      );
      if (explicit.length > 1 || (requireExplicit && explicit.isEmpty)) {
        return null;
      }
      final selected = explicit.firstOrNull ?? options.firstOrNull;
      return selected == null || selected.attributes.containsKey('disabled')
          ? null
          : selected.attributes['value'];
    }

    bool isNormal(String value) => _normalize(value) == 'epoca normal';
    bool isManual(String value) => RegExp(
      r'^epoca ((?:de )?recurso|especial(?: de setembro)?)$',
    ).hasMatch(_normalize(value));

    final pageUri = Uri.parse(page.url);
    final (initialForm, initialAction) = verifiedForm(doc, pageUri);
    final yearFieldInForm = initialForm.querySelector(yearSelector)!;
    final seasonFieldInForm = initialForm.querySelector(seasonSelector)!;
    final yearValue = selectedValue(yearFieldInForm) ?? '';
    final seasons = <String, String>{};
    for (final option in seasonFieldInForm.querySelectorAll('option')) {
      final label = option.text.trim();
      final value = option.attributes['value'] ?? '';
      if (!option.attributes.containsKey('disabled') &&
          (isNormal(label) || isManual(label)) &&
          RegExp(r'^[-a-zA-Z0-9_]{1,24}$').hasMatch(value)) {
        if (seasons.containsKey(value)) throw _examRegistrationUnverified;
        seasons[value] = label;
      }
    }
    // Only the two confirmed menu filters are posted. No write buttons,
    // command controls, other inputs or arbitrary form destinations are sent.
    if (!RegExp(r'^[-a-zA-Z0-9_]{1,24}$').hasMatch(yearValue) ||
        seasons.isEmpty ||
        seasons.length > 3 ||
        !isSeasonPostback(seasonFieldInForm)) {
      throw _examRegistrationUnverified;
    }
    portalQaTrace('exam_registration_filters', {
      'count': seasons.length,
      'form_state': formState(
        initialForm,
      ).keys.any((key) => key.startsWith('__VIEWSTATE')),
    });
    if (portalQaEnabled && portalQaTraceActive) {
      portalQaTrace('exam_registration_form_details', {
        'method_post': true,
        'action_present': true,
        'action_matches': initialAction.path.toLowerCase() == path,
        'action_query': initialAction.hasQuery,
        'page_query': pageUri.hasQuery,
        'last_focus_control':
            initialForm.querySelector('input[name="__LASTFOCUS"]') != null,
        'event_validation_control':
            initialForm.querySelector('input[name="__EVENTVALIDATION"]') !=
            null,
        'script_manager_control':
            initialForm.querySelector('input[name*="ScriptManager"]') != null,
      });
    }
    var form = initialForm;
    var action = initialAction;
    var state = doc;
    var needsFreshForm = false;
    final found = <ExamRegistration>[];
    var verifiedSeasons = 0;
    var failedSeasons = 0;
    final initiallySelected = selectedValue(seasonFieldInForm);
    String seasonKind(String? label) {
      if (label == null) return 'unselected';
      if (isNormal(label)) return 'normal';
      if (_normalize(label).endsWith('recurso')) return 'recurso';
      return 'especial';
    }

    portalQaTrace('exam_registration_initial_selection', {
      'season': seasonKind(seasons[initiallySelected]),
    });
    // All three authenticated dropdown views are read-only, including
    // Normal. An omitted or empty Normal grid does not establish a student's
    // enrollment or eligibility.
    final inspect = [
      ...seasons.entries.where((entry) => entry.key == initiallySelected),
      ...seasons.entries.where((entry) => entry.key != initiallySelected),
    ];
    for (final season in inspect) {
      final kind = seasonKind(season.value);
      try {
        if (needsFreshForm) {
          // A failed postback may have consumed the old viewstate. Reopen
          // this verified read page, not the error target or previous POST.
          _pageCache.remove(cacheKey);
          final fresh = await _samePortalPage(path);
          final freshUrl = Uri.parse(fresh.url);
          if (freshUrl.path.toLowerCase() != path) {
            throw _examRegistrationUnverified;
          }
          state = html_parser.parse(fresh.html);
          (form, action) = verifiedForm(state, freshUrl);
          needsFreshForm = false;
        }
        final currentYear = form.querySelector(yearSelector)!;
        final currentSeason = form.querySelector(seasonSelector)!;
        final matchingOptions = currentSeason
            .querySelectorAll('option')
            .where(
              (option) =>
                  !option.attributes.containsKey('disabled') &&
                  option.attributes['value'] == season.key &&
                  _normalize(option.text) == _normalize(season.value),
            );
        if (selectedValue(currentYear) != yearValue ||
            matchingOptions.length != 1) {
          throw _examRegistrationUnverified;
        }
        final needsPost = selectedValue(currentSeason) != season.key;
        portalQaTrace('exam_registration_attempt', {
          'season': kind,
          'post_filter': needsPost,
        });
        if (needsPost) {
          if (currentYear.attributes.containsKey('disabled') ||
              !isSeasonPostback(currentSeason)) {
            throw _examRegistrationUnverified;
          }
          final stateFields = formState(form);
          if (stateFields['__VIEWSTATE']?.isNotEmpty != true) {
            throw _examRegistrationUnverified;
          }
          final context = readContext(form);
          portalQaTrace('exam_registration_context', {
            'season': kind,
            'allowed_control_count': context.length,
          });
          final response = await _request(
            action.toString(),
            method: 'POST',
            data: {
              ...stateFields,
              ...context,
              '__EVENTTARGET': seasonName,
              '__EVENTARGUMENT': '',
              yearName: yearValue,
              seasonName: season.key,
            },
          );
          if (_isLoginPage(response.document)) {
            throw const IntegrationException(
              integration: 'ISEP Portal',
              code: 'session_expired',
              userMessage: 'ISEP Portal session expired. Reconnect it.',
              retryable: false,
            );
          }
          if (response.url.path.toLowerCase() != path) {
            throw _examRegistrationUnverified;
          }
          state = response.document;
          (form, action) = verifiedForm(state, response.url);
          final selected = selectedValue(
            form.querySelector(seasonSelector)!,
            requireExplicit: true,
          );
          final selectedYear = selectedValue(form.querySelector(yearSelector)!);
          portalQaTrace('exam_registration_post', {
            'season': kind,
            'selection_matches': selected == season.key,
            'year_matches': selectedYear == yearValue,
          });
          if (selected != season.key || selectedYear != yearValue) {
            throw _examRegistrationUnverified;
          }
        }
        final registrations = _parser.parseExamRegistrations(
          state.outerHtml,
          sourceUrl: page.url,
          verifiedSeason: season.value,
        );
        // A selected filter does not authenticate a contradictory row.
        // Decline the entire inconsistent season instead of deleting its
        // previous cache or using its rows to infer registration.
        if (registrations.any(
          (item) => _registrationSeason(item.examType) != kind,
        )) {
          throw _examRegistrationUnverified;
        }
        verifiedSeasons++;
        portalQaTrace('exam_registration_parsed', {
          'season': kind,
          'count': registrations.length,
        });
        found.addAll(registrations);
      } on DioException catch (error) {
        portalQaTrace('exam_registration_transport', {
          'season': kind,
          'status': error.response?.statusCode,
        });
        final failure = IntegrationException.fromDio('ISEP Portal', error);
        // Keep verified rows, but never replay another filter after a
        // transport or rate-limit failure. Auth errors must still propagate
        // so the service stops further authenticated requests.
        if (verifiedSeasons > 0 && failure.retryable) {
          throw PartialExamRegistrationRead(
            _uniqueExamRegistrations(found).$1,
            cause: failure,
          );
        }
        throw failure;
      } on IntegrationException catch (error) {
        portalQaTrace('exam_registration_rejected', {
          'season': kind,
          'code': error.code,
        });
        if (!const {
          'exam_registration_unverified',
          'portal_layout_changed',
        }.contains(error.code)) {
          if (verifiedSeasons > 0 &&
              error.retryable &&
              error.statusCode != 401 &&
              error.statusCode != 403) {
            throw PartialExamRegistrationRead(
              _uniqueExamRegistrations(found).$1,
              cause: error,
            );
          }
          rethrow;
        }
        failedSeasons++;
        needsFreshForm = true;
      }
    }
    if (verifiedSeasons == 0) throw _examRegistrationUnverified;
    final (unique, conflicted) = _uniqueExamRegistrations(found);
    if (failedSeasons != 0 || conflicted) {
      throw PartialExamRegistrationRead(unique);
    }
    return unique;
  }

  /// The cache key is the provider's registration ID. Never silently replace
  /// conflicting rows with the last result from a different season.
  static (List<ExamRegistration>, bool) _uniqueExamRegistrations(
    Iterable<ExamRegistration> rows,
  ) {
    final unique = <String, ExamRegistration>{};
    final conflicts = <String>{};
    for (final row in rows) {
      final id = row.externalId;
      if (id.isEmpty || conflicts.contains(id)) {
        conflicts.add(id);
        continue;
      }
      final previous = unique[id];
      if (previous != null &&
          jsonEncode(previous.toJson()) != jsonEncode(row.toJson())) {
        unique.remove(id);
        conflicts.add(id);
      } else {
        unique[id] = row;
      }
    }
    return (unique.values.toList(), conflicts.isNotEmpty);
  }

  static String _registrationSeason(String raw) {
    final season = SubjectMapper.normalize(raw)
        .replaceFirst(RegExp(r'^exames?\s+'), '')
        .replaceFirst(RegExp(r'^epoca\s+(de\s+)?'), '');
    return season == 'especial de setembro' ? 'especial' : season;
  }

  static const _examRegistrationUnverified = IntegrationException(
    integration: 'ISEP Portal',
    code: 'exam_registration_unverified',
    userMessage:
        'Portal did not confirm the registration list for this academic year and exam season. Previously verified registrations were kept.',
    retryable: false,
  );

  @override
  Future<List<GradeComponent>> getGrades() async {
    if (_hasStudentPage) {
      final page = await _studentData('getPartialGradesEvent');
      return _parser.parseGrades(page.html, sourceUrl: page.url);
    }
    final page = await _featurePage(const [
      'classificações parciais',
      'classificações',
      'notas',
    ]);
    return _parser.parseGrades(page.html, sourceUrl: page.url);
  }

  @override
  Future<List<GradeComponent>> getAcademicHistory() async {
    if (_hasStudentPage) {
      final page = await _studentData('getStudentFileEvent');
      return _parser.parseGrades(
        page.html,
        sourceUrl: page.url,
        forceHistorical: true,
      );
    }
    final page = await _featurePage(const [
      'histórico académico',
      'registo académico',
      'histórico',
    ]);
    return _parser.parseGrades(
      page.html,
      sourceUrl: page.url,
      forceHistorical: true,
    );
  }

  @override
  Future<List<AssessmentFormula>> getFucFormulas() async {
    final courses = await _fucEditions();
    if (courses.isEmpty) {
      final page = await _featurePage(const [
        'ficha de unidade curricular',
        'fuc',
        'método de avaliação',
      ], exactOnly: true);
      return _parser.parseFucFormulas(page.html, sourceUrl: page.url);
    }
    final formulas = <AssessmentFormula>[];
    for (final (course, page) in courses) {
      formulas.addAll(
        _parser.parseEditionFormulas(
          page.html,
          sourceUrl: page.url,
          course: course,
        ),
      );
    }
    portalQaTrace('fuc_formulas_parsed', {'count': formulas.length});
    if (formulas.isEmpty) {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'fuc_formula_not_structured',
        userMessage:
            'The current course fiches do not expose a complete, unambiguous set of weights. The official text is available in course details where published.',
        retryable: false,
      );
    }
    return formulas;
  }

  @override
  Future<List<FucProfile>> getFucProfiles() async {
    final courses = await _fucEditions();
    if (courses.isEmpty) {
      final page = await _featurePage(const [
        'ficha de unidade curricular',
        'fuc',
      ], exactOnly: true);
      return _parser.parseFucProfiles(page.html, sourceUrl: page.url);
    }
    final profiles = <FucProfile>[];
    for (final (course, page) in courses) {
      final profile = _parser.parseEditionProfile(
        page.html,
        sourceUrl: page.url,
        course: course,
      );
      if (profile != null) profiles.add(profile);
    }
    portalQaTrace('fuc_profiles_parsed', {'count': profiles.length});
    if (profiles.isEmpty) {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'fuc_not_published',
        userMessage:
            'ISEP did not confirm the fiche for the current enrolled edition.',
        retryable: false,
      );
    }
    return profiles;
  }

  Future<List<(EnrollmentSubject, PortalDocument)>> _fucEditions() async {
    if (!_hasStudentPage) {
      portalQaTrace('fuc_no_student_page', const {});
      return const [];
    }
    List<EnrollmentSubject> enrolled;
    try {
      enrolled = await getEnrollment();
    } on IntegrationException catch (error) {
      if (!const {
        'portal_layout_changed',
        'portal_route_missing',
      }.contains(error.code)) {
        rethrow;
      }
      enrolled = const [];
    }
    final explicitYear = _academicYear(
      _dashboard?.querySelector('#UcYearEdition1_lnkYearEdition')?.text,
    );
    final years =
        enrolled
            .map((item) => _academicYear(item.academicYear))
            .whereType<int>()
            .toList()
          ..sort();
    final activeYear = explicitYear ?? years.lastOrNull;
    final seen = <String>{};
    final courses = enrolled
        .where(
          (item) =>
              item.editionUrl != null &&
              _academicYear(item.academicYear) == activeYear &&
              seen.add(item.externalId),
        )
        .take(20)
        .toList();
    portalQaTrace('fuc_enrolment', {
      'enrolled': enrolled.length,
      'selected_editions': courses.length,
      'banner_has_year': explicitYear != null,
      'banner_agrees_with_enrolment': explicitYear == years.lastOrNull,
    });
    // A personal timetable can supply the other currently taught editions
    // even when a partial enrolment page contains one or two valid links.
    PortalDocument? timetable;
    try {
      timetable = await _personalTimetablePage();
    } on IntegrationException catch (error) {
      // The timetable is supplementary when enrolment already succeeded.
      if (error.code == 'session_expired' ||
          error.code == 'invalid_credentials' ||
          (courses.isEmpty && error.code != 'portal_route_missing')) {
        rethrow;
      }
    }
    if (timetable != null) {
      final uri = Uri.parse(timetable.url);
      if (uri.path.toLowerCase() == '/intranet/ver_horario/ver_horario.aspx' &&
          uri.queryParametersAll.length == 1 &&
          uri.queryParametersAll['user']?.length == 1 &&
          RegExp(r'^\d{1,12}$').hasMatch(uri.queryParameters['user'] ?? '')) {
        final doc = html_parser.parse(timetable.html);
        final pageYear = _academicYear(
          doc.querySelector('#UcYearEdition1_lnkYearEdition')?.text,
        );
        final observed = <Uri, String>{};
        List<TimetableSlot> slots = const [];
        try {
          slots = _parser.parseTimetable(
            timetable.html,
            sourceUrl: timetable.url,
            onEdition: (name, edition) => observed[edition] = name,
          );
        } on IntegrationException catch (error) {
          if (error.code != 'portal_layout_changed') rethrow;
          observed.clear();
        }
        // Some authenticated personal pages have dates on their classes but
        // no year selector. Only use such evidence for the current school year.
        final now = DateTime.now();
        final current = now.month >= 9 ? now.year : now.year - 1;
        final datedYears = slots
            .map(
              (slot) =>
                  slot.start.month >= 9 ? slot.start.year : slot.start.year - 1,
            )
            .toSet();
        final year =
            activeYear ??
            pageYear ??
            (datedYears.length == 1 && datedYears.single == current
                ? current
                : null);
        if (year != null &&
            (pageYear == null || pageYear == year) &&
            (datedYears.isEmpty ||
                (datedYears.length == 1 && datedYears.single == year))) {
          void collect(String name, Uri edition) {
            final id = edition.queryParameters['id']!;
            if (courses.length >= 20 || !seen.add(id)) return;
            courses.add(
              EnrollmentSubject(
                externalId: id,
                code: '',
                name: name,
                academicYear: '$year/${year + 1}',
                semester: '',
                editionUrl: edition.toString(),
              ),
            );
          }

          for (final link in doc.querySelectorAll('a[title][href]')) {
            if (_normalize(link.attributes['title'] ?? '') != 'disciplina') {
              continue;
            }
            final edition = _timetableEdition(uri, link.attributes['href']);
            final name = link.text.trim();
            if (name.isNotEmpty && edition != null) collect(name, edition);
          }
          for (final entry in observed.entries) {
            collect(entry.value, entry.key);
          }
        }
      }
    }
    portalQaTrace('fuc_candidates', {'count': courses.length});
    final results = <(EnrollmentSubject, PortalDocument)>[];
    IntegrationException? firstFailure;
    for (final course in courses) {
      var phase = 'edition';
      try {
        final page = await _samePortalPage(course.editionUrl!);
        final requested = Uri.parse(course.editionUrl!);
        final finalUrl = Uri.parse(page.url);
        if (portalCoursePage(requested, page.url) != requested) {
          portalQaTrace('fuc_edition_other_page', {
            'same_path':
                requested.path.toLowerCase() == finalUrl.path.toLowerCase(),
            'has_id': finalUrl.queryParameters.containsKey('id'),
          });
          continue;
        }
        // A ficha link may be localized or icon-only. Bind it to the
        // exact authenticated edition, host, read-only path and query ID,
        // not to one Portuguese caption.
        final editionDoc = html_parser.parse(page.html);
        final ficheLinks = editionDoc.querySelectorAll('a[href]');
        final candidates = <Uri>{};
        for (final link in ficheLinks) {
          final uri = portalCoursePage(
            finalUrl,
            link.attributes['href'],
            fiche: true,
          );
          if (uri != null && uri.queryParameters['cde'] == course.externalId) {
            candidates.add(uri);
          }
        }
        if (portalQaEnabled && portalQaTraceActive) {
          final linkCandidates = ficheLinks.where((link) {
            final text = link.attributes['href']!.toLowerCase();
            return text.contains('ficha_uc') || text.contains('fichauc');
          });
          final scripts = editionDoc
              .querySelectorAll('[onclick]')
              .where(
                (node) =>
                    _normalize(node.attributes['onclick']!).contains('ficha'),
              );
          final byCde = linkCandidates.where(
            (link) =>
                Uri.tryParse(
                  link.attributes['href']!,
                )?.queryParameters['cde'] ==
                course.externalId,
          );
          portalQaTrace('fuc_edition_shape', {
            'href_candidates': linkCandidates.length,
            'href_matching_cde': byCde.length,
            'onclick_candidates': scripts.length,
            'accepted': candidates.length,
            'edition_has_grid':
                editionDoc.querySelector(
                  '#ContentPlaceHolderMain_tbComponentesAvaliacao',
                ) !=
                null,
          });
        }
        if (candidates.length > 1) continue;
        // The edition page can omit the fiche link entirely (including when
        // opened from the student's authenticated current-year enrolment).
        // FUC v10 takes the same edition identifier under the read-only cde
        // parameter. Only construct this URL after the exact edition page was
        // returned; never derive it from a course code, title, or another link.
        final direct = candidates.isEmpty;
        final editionId = requested.queryParameters['id'];
        if (editionId != course.externalId) continue;
        final ficheUrl = direct
            ? Uri.https(
                requested.host,
                '/intranet/education/visualiza_ficha_uc_v10.aspx',
                {'cde': editionId!},
              )
            : candidates.single;
        phase = direct ? 'direct_fiche' : 'fiche';
        final fiche = await _samePortalPage(ficheUrl.toString());
        if (portalCoursePage(ficheUrl, fiche.url, fiche: true) != ficheUrl) {
          final actual = Uri.parse(fiche.url);
          portalQaTrace('fuc_fiche_other_page', {
            'same_path':
                ficheUrl.path.toLowerCase() == actual.path.toLowerCase(),
            'has_cde': actual.queryParameters.containsKey('cde'),
          });
          continue;
        }
        final doc = direct || (portalQaEnabled && portalQaTraceActive)
            ? html_parser.parse(fiche.html)
            : null;
        final grids = doc?.querySelectorAll(
          '#ContentPlaceHolderMain_tbComponentesAvaliacao',
        );
        final grid = grids?.length == 1 ? grids!.single : null;
        final ficheYear = _academicYear(
          doc?.querySelector('#UcYearEdition1_lnkYearEdition')?.text,
        );
        final courseYear = _academicYear(course.academicYear);
        if (portalQaEnabled && portalQaTraceActive) {
          portalQaTrace('fuc_fiche_shape', {
            'direct': direct,
            'known_grid': grid != null,
            'weight_fields': grid?.querySelectorAll('input.tbPeso').length ?? 0,
            'minimum_fields':
                grid?.querySelectorAll('input.tbmin2').length ?? 0,
            'fiche_has_year': ficheYear != null,
            'year_matches': ficheYear == courseYear,
          });
        }
        // Unlike a fiche linked by the edition itself, this route has no
        // linkage proof from page markup. Require the exact official weight
        // grid and an explicit matching year before accepting the response.
        if (direct &&
            (grid == null || ficheYear == null || ficheYear != courseYear)) {
          continue;
        }
        results.add((course, fiche));
      } on IntegrationException catch (error) {
        portalQaTrace('fuc_course_read_error', {
          'phase': phase,
          'code': error.code,
          'status': error.statusCode,
        });
        if (error.code == 'session_expired' ||
            error.code == 'invalid_credentials') {
          rethrow;
        }
        firstFailure ??= error;
      }
    }
    // A failed edition read is not evidence that the earlier weights for it
    // vanished. Leave the last successful batch intact and let sync retry.
    portalQaTrace('fuc_pages', {'count': results.length});
    if (firstFailure != null) throw firstFailure;
    return results;
  }

  @override
  Future<List<PortalNotification>> getNotifications() async {
    final page = await _featurePage(const [
      'notificações eletrónicas',
      'notificacoes eletronicas',
      'notificações',
    ]);
    return _parser.parseNotifications(page.html, sourceUrl: page.url);
  }

  @override
  Future<List<OfficialLessonSummary>> getLessonSummaries() async {
    final page = await _featurePage(const ['sumários', 'sumarios']);
    return _parser.parseLessonSummaries(page.html, sourceUrl: page.url);
  }

  @override
  Future<List<TuitionCharge>> getTuitionCharges() async {
    final page = await _featurePage(const [
      'situação financeira',
      'situacao financeira',
      'propinas',
      'pagamentos',
      'emolumentos',
    ], preferredPath: 'propinas/pedidorefmb.aspx');
    return _parser.parseTuitionCharges(page.html, sourceUrl: page.url);
  }

  @override
  Future<List<AbsenceSummary>> getAbsences({
    bool estimateTotals = false,
  }) async {
    final page = await _featurePage(const [
      'ficha aluno',
      'dados do aluno',
    ], preferredPath: 'areapessoal/estudante.aspx');
    final studentMatch = RegExp(
      r'''["']?cst["']?\s*:\s*(\d+)''',
      caseSensitive: false,
    ).firstMatch(page.html);
    if (studentMatch == null) {
      return _parser.parseAbsences(page.html, sourceUrl: page.url);
    }
    final student = int.parse(studentMatch.group(1)!);
    final yearsResponse = await _portalServiceJson(
      page,
      '../escolas/isep/seraa/wsSERAAhelper.asmx/GetStudentYearEditions',
      {'cst': student},
    );
    final years = _jsonMaps(yearsResponse['years']);
    if (yearsResponse['ok'] != true || yearsResponse['years'] is! List) {
      throw _unverifiedAttendance;
    }
    if (years.isEmpty) {
      if ((yearsResponse['years'] as List).isNotEmpty) {
        throw _unverifiedAttendance;
      }
      return const [];
    }
    // Endpoints are not ordered by contract. Select the verified Portal year,
    // or the latest explicitly dated edition when no year banner is published.
    final activeYear = _academicYear(
      _dashboard?.querySelector('#UcYearEdition1_lnkYearEdition')?.text,
    );
    final datedYears =
        years
            .where((year) => _academicYear(year['name']?.toString()) != null)
            .toList()
          ..sort(
            (left, right) => _academicYear(
              right['name']?.toString(),
            )!.compareTo(_academicYear(left['name']?.toString())!),
          );
    final year =
        activeYear ??
        _academicYear(datedYears.firstOrNull?['name']?.toString());
    final editions = datedYears
        .where(
          (candidate) => _academicYear(candidate['name']?.toString()) == year,
        )
        .toList();
    if (editions.length != 1) throw _unverifiedAttendance;
    final currentYear = editions.single;
    final yearCode = currentYear['code'];
    if (yearCode is! String && yearCode is! num) {
      throw const FormatException();
    }
    final attendanceResponse = await _portalServiceJson(
      page,
      '../escolas/isep/seraa/wsSERAAhelper.asmx/GetStudentAttendance',
      {'cst': student, 'cye': yearCode},
    );
    if (attendanceResponse['ok'] != true ||
        attendanceResponse['faltas'] is! Map ||
        (attendanceResponse['faltas'] as Map)['PeriodosLetivos'] is! List) {
      throw _unverifiedAttendance;
    }
    if (portalQaEnabled && portalQaTraceActive) {
      final keys = <String>{};
      var typeRows = 0;
      final decoded = <String, Map<String, int>>{};
      for (final term in _jsonMaps(
        (attendanceResponse['faltas'] as Map)['PeriodosLetivos'],
      )) {
        for (final course in _jsonMaps(term['UCs'])) {
          for (final type in _jsonMaps(course['TiposAula'])) {
            typeRows++;
            for (final key in const ['CDET', 'Id']) {
              final field = type[key];
              final normalized = field is String
                  ? field.trim().toUpperCase()
                  : '';
              final tag =
                  const [
                    'T',
                    'TP',
                    'PL',
                    'TC',
                    'OT',
                    'S',
                    'E',
                    'O',
                  ].contains(normalized)
                  ? normalized
                  : field is num
                  ? 'number'
                  : field == null
                  ? 'null'
                  : field is String
                  ? 'other_string'
                  : 'other_type';
              final entry = decoded.putIfAbsent(key, () => <String, int>{});
              entry.update(tag, (value) => value + 1, ifAbsent: () => 1);
            }
            keys.addAll(
              type.keys.where(
                (key) => RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,40}$').hasMatch(key),
              ),
            );
          }
        }
      }
      portalQaTrace('attendance_schema', {
        'type_rows': typeRows,
        'keys': (keys.toList()..sort()),
        'category_tokens': decoded,
      });
    }
    var values = _parser.parseAttendanceData(
      attendanceResponse['faltas'],
      academicYear: currentYear['name']?.toString(),
      sourceUrl: page.url,
    );
    if (!estimateTotals || !values.any(_needsAttendancePlan)) {
      return values;
    }
    try {
      values = await _withFullTermClassTotals(values, student);
    } on IntegrationException {
      // Recorded absences remain useful. The UI explicitly marks a missing
      // full-term denominator instead of showing a misleading percentage.
    }
    return values;
  }

  @override
  Future<List<SchoolCalendarEntry>> getSchoolCalendar() async {
    final page = await _featurePage(const [
      'calendário escolar',
      'calendario escolar',
    ], preferredPath: 'educacao/ver_calendario_escolar.aspx');
    return _parser.parseSchoolCalendar(page.html, sourceUrl: page.url);
  }

  static const _unverifiedAttendance = IntegrationException(
    integration: 'ISEP Portal',
    code: 'attendance_unverified',
    userMessage:
        'Portal did not confirm an attendance response. The previous figures have been kept.',
    retryable: false,
  );

  static bool _needsAttendancePlan(AbsenceSummary item) =>
      item.byType.isEmpty ||
      item.byType.any((row) => row.plannedClasses == null);

  Future<List<AbsenceSummary>> _withFullTermClassTotals(
    List<AbsenceSummary> values,
    int student,
  ) async {
    final calendar = await getSchoolCalendar();
    final pending = values.where(_needsAttendancePlan);
    final periods = <String, (DateTime, DateTime)>{};
    for (final item in pending) {
      final year = _academicYear(item.academicYear);
      final term = _teachingTerm(item.teachingPeriod);
      if (year == null || term == null) continue;
      if (periods.containsKey('$year:$term')) continue;
      int yearOf(SchoolCalendarEntry entry) =>
          _academicYear(entry.academicYear) ??
          (entry.start.month >= 8 ? entry.start.year : entry.start.year - 1);
      bool inYear(SchoolCalendarEntry entry) {
        final days = entry.end.difference(entry.start).inDays;
        return yearOf(entry) == year && days >= 14 && days <= 180;
      }

      // The live year grid has dated "1.º Semestre" and "2.º Semestre"
      // envelope rows. Its "Atividades Letivas I/II" children are sibling
      // rows with no semester or category. Requiring both labels on one row
      // skips the entire term, even when every personal week is available.
      final envelopes = {
        for (final entry in calendar.where(inYear))
          if (_semesterEnvelope(entry.title) == term) (entry.start, entry.end),
      };
      if (envelopes.length == 1) {
        // Scan actual personal lessons (also make-ups outside normal blocks);
        // a calendar span is not itself a count. Distinct cohort ranges
        // without an identified cohort do not establish this student's term.
        periods['$year:$term'] = envelopes.single;
        continue;
      }
      if (envelopes.length > 1) continue;

      // Some editions put the semester only in a header above "Aulas".
      final matches = calendar.where((entry) {
        final label = _normalize('${entry.title} ${entry.category ?? ''}');
        return inYear(entry) &&
            _teachingTerm(label) == term &&
            RegExp(
              r'\b(aulas|classes|teaching period|periodo letivo|periodo lectivo|atividades letivas|actividades lectivas)\b',
            ).hasMatch(label) &&
            !RegExp(
              r'\b(exames|ferias|festivo|interrupcao|extra|reposicao|preparacao|avaliacao)\b',
            ).hasMatch(label);
      }).toList();
      // This remains only a search window; the count always comes from
      // dated, subject-matched lessons, not by multiplying a weekly pattern.
      if (matches.isNotEmpty) {
        final starts = matches.map((row) => row.start).toList()..sort();
        final ends = matches.map((row) => row.end).toList()..sort();
        if (ends.last.difference(starts.first).inDays <= 180) {
          periods['$year:$term'] = (starts.first, ends.last);
        }
      }
    }
    if (periods.isEmpty) return values;
    final timetablePage = await _personalTimetablePage();
    final timetableUri = Uri.parse(timetablePage.url);
    // This is the account's own "Horário" route. Room, teacher, course,
    // group and guest timetables are not valid personal denominators.
    final explicitUser =
        timetableUri.queryParametersAll.length == 1 &&
        (timetableUri.queryParametersAll['user']?.length == 1) &&
        RegExp(
          r'^\d{1,12}$',
        ).hasMatch(timetableUri.queryParameters['user'] ?? '');
    final fields = html_parser.parse(timetablePage.html);
    String hidden(String name) =>
        fields
            .querySelector('#ContentPlaceHolderMain_hf_$name')
            ?.attributes['value']
            ?.trim() ??
        '';
    // Some dashboards link the default timetable without ?user. Only use
    // it when the hidden student identity agrees with the authenticated
    // attendance sheet; a lecturer, class, room or unrelated user is not proof.
    final verifiedDefault =
        timetableUri.query.isEmpty &&
        timetableUri.path.toLowerCase() ==
            '/intranet/ver_horario/ver_horario.aspx' &&
        const {
          'aluno',
          'estudante',
          'student',
        }.contains(_normalize(hidden('tipo_user'))) &&
        [hidden('code_user'), hidden('code_user_code')].contains('$student');
    if (!explicitUser && !verifiedDefault) return values;
    final slots = <String, List<TimetableSlot>>{};
    final weekReads = <DateTime, List<TimetableSlot>>{};
    final scan = Stopwatch()..start();
    for (final entry in periods.entries.take(2)) {
      final (start, end) = entry.value;
      final dayStart = DateTime(start.year, start.month, start.day);
      final endExclusive = DateTime(end.year, end.month, end.day + 1);
      var week = DateTime(
        start.year,
        start.month,
        start.day - start.weekday + 1,
      );
      final weeks = <DateTime>[];
      while (week.isBefore(endExclusive) && weeks.length < 27) {
        weeks.add(week);
        week = DateTime(week.year, week.month, week.day + 7);
      }
      if (week.isBefore(endExclusive)) return values;
      final matches = <TimetableSlot>[];
      for (var i = 0; i < weeks.length; i += 3) {
        if (scan.elapsed > const Duration(seconds: 45)) return values;
        // The ASMX calls name a specific week; they do not page a shared
        // cursor. Bound concurrency and require *every* week to validate.
        final batch = await Future.wait(
          weeks.skip(i).take(3).map((w) async {
            final rows =
                weekReads[w] ??
                await _timetableWeek(
                  timetablePage,
                  w,
                  timeout: const Duration(seconds: 8),
                );
            weekReads[w] = rows;
            return rows;
          }),
        );
        matches.addAll(
          batch
              .expand((rows) => rows)
              .where(
                (slot) =>
                    !slot.exceptional &&
                    !slot.start.isBefore(dayStart) &&
                    slot.start.isBefore(endExclusive),
              ),
        );
      }
      slots[entry.key] = matches;
    }
    return values.map((item) {
      final key =
          '${_academicYear(item.academicYear)}:${_teachingTerm(item.teachingPeriod)}';
      final possible = slots[key];
      if (possible == null) return item;
      final id = _normalize(item.subjectCode ?? '');
      final title = _normalize(item.subjectName);
      final sameTitleIsAmbiguous =
          values
              .where(
                (other) =>
                    '${_academicYear(other.academicYear)}:${_teachingTerm(other.teachingPeriod)}' ==
                        key &&
                    _normalize(other.subjectName) == title,
              )
              .length >
          1;
      final intervals = <AttendanceLessonType, Set<(DateTime, DateTime)>>{};
      final cancellations = <AttendanceLessonType, Set<DateTime>>{};
      final uncertainTypes = <AttendanceLessonType>{};
      for (final slot in possible) {
        final type = _attendanceType(slot.lessonType);
        final editionId = _normalize(slot.portalSubjectId ?? '');
        if (RegExp(r'^\d+$').hasMatch(id) &&
            RegExp(r'^\d+$').hasMatch(editionId) &&
            id != editionId) {
          continue; // An explicit different edition overrides aliases.
        }
        final identifiers = [
          slot.portalSubjectId ?? '',
          slot.subjectCode,
        ].map(_normalize).where((value) => value.isNotEmpty);
        final exact = id.isNotEmpty && identifiers.contains(id);
        final distinctId =
            id.isNotEmpty &&
            identifiers.any(
              (candidate) =>
                  RegExp(r'^\d+$').hasMatch(id) ==
                  RegExp(r'^\d+$').hasMatch(candidate),
            );
        if (!exact &&
            (distinctId ||
                title.isEmpty ||
                title != _normalize(slot.subjectName))) {
          continue;
        }
        if (type == null) {
          if (!_knownNonAttendanceType(slot.lessonType) && !slot.cancelled) {
            // An unrecognized matching session could be any capped type.
            // Its duration or weekday cannot prove which one.
            uncertainTypes.addAll(AttendanceLessonType.values);
          }
          continue;
        }
        if (!exact && sameTitleIsAmbiguous) {
          uncertainTypes.add(type);
          continue;
        }
        if (slot.cancelled) {
          cancellations.putIfAbsent(type, () => <DateTime>{}).add(slot.start);
        } else {
          intervals.putIfAbsent(type, () => <(DateTime, DateTime)>{}).add((
            slot.start,
            slot.end,
          ));
        }
      }
      final portions = {for (final row in item.byType) row.type: row};
      for (final entry in intervals.entries) {
        if (uncertainTypes.contains(entry.key)) continue;
        final active =
            entry.value
                .where(
                  (interval) =>
                      !(cancellations[entry.key]?.contains(interval.$1) ??
                          false),
                )
                .toList()
              ..sort((a, b) => a.$1.compareTo(b.$1));
        // Exact duplicates were deduplicated. A remaining overlap is not
        // evidence of two distinct sessions for this personal class/type.
        // Keep the official numerator but do not claim a denominator.
        var overlap = false;
        for (var i = 1; i < active.length; i++) {
          if (active[i].$1.isBefore(active[i - 1].$2)) overlap = true;
        }
        if (overlap) continue;
        final planned = active.length;
        final row = portions[entry.key] ?? AttendanceByType(type: entry.key);
        if (row.plannedClasses == null &&
            planned > 0 &&
            planned >= (row.missedClasses ?? 0)) {
          // A complete personal timetable proves the denominator even if SERAA
          // only gave an aggregate absence count. Never distribute that count.
          portions[entry.key] = row.withPlan(
            planned,
            estimated: false,
            fromTimetable: true,
          );
        }
      }
      final byType = portions.values.toList();
      return item.copyWith(byType: byType);
    }).toList();
  }

  Future<Map<String, dynamic>> _portalServiceJson(
    PortalDocument page,
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final payload = jsonDecode(await _portalServicePayload(page, path, body));
      if (payload is! Map) throw const FormatException();
      return payload.map((key, value) => MapEntry(key.toString(), value));
    } on FormatException {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'portal_layout_changed',
        userMessage:
            'ISEP Portal returned an invalid student attendance response.',
        retryable: false,
      );
    }
  }

  Future<String> _portalServicePayload(
    PortalDocument page,
    String path,
    Map<String, dynamic> body,
  ) async {
    final url = _portalUri(Uri.parse(page.url).resolve(path).toString());
    try {
      final response = await _dio.post<dynamic>(
        url.toString(),
        data: jsonEncode(body),
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.stream,
          followRedirects: false,
          headers: {
            'cookie': _cookies.entries
                .map((entry) => '${entry.key}=${entry.value}')
                .join('; '),
            'referer': page.url,
          },
        ),
      );
      final bytes = await readBoundedResponse(response.data, response.headers);
      late final String bodyText;
      try {
        bodyText = utf8.decode(bytes);
      } on FormatException {
        // Legacy SERAA methods return JSON bytes as Latin-1 when names contain
        // Portuguese characters, despite using an application/json response.
        bodyText = latin1.decode(bytes);
      }
      final decoded = jsonDecode(bodyText);
      if (decoded is! Map || decoded['d'] is! String) {
        throw const FormatException();
      }
      return decoded['d'] as String;
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ISEP Portal', error);
    }
  }

  String? _verifiedStudentRecordOwner(Uri page, String html) {
    // The own-student link must be unambiguous in the authenticated dashboard.
    // Do not infer this ID from a username, a name, or any unrelated numbers.
    final dashboard = _dashboard, base = _dashboardUrl;
    if (dashboard == null ||
        base == null ||
        _credentialFingerprint == null ||
        page.scheme != 'https' ||
        page.host != 'portal.isep.ipp.pt' ||
        page.hasPort ||
        page.userInfo.isNotEmpty ||
        page.hasQuery ||
        page.hasFragment ||
        !const {
          '/intranet/areapessoal/estudante.aspx',
          '/intranet/areapessoal/ficha_do_aluno.aspx',
        }.contains(page.path.toLowerCase())) {
      return null;
    }
    final links = <Uri>{};
    for (final link in dashboard.querySelectorAll('a[href]')) {
      if (!const {
        'ficha aluno',
        'ficha do aluno',
        'dados do aluno',
      }.contains(_normalize(link.text))) {
        continue;
      }
      final url = Uri.tryParse(link.attributes['href'] ?? '');
      if (url != null) links.add(base.resolveUri(url));
    }
    if (links.length != 1 || links.single != page) return null;
    final matches = RegExp(
      r"""\bcuser:\s*["']([1-9]\d{0,11})["']""",
    ).allMatches(html).map((m) => m.group(1)!).toSet();
    // Any other cuser literal, including a malformed one, contradicts proof.
    final all = RegExp(
      r"""\bcuser:\s*["']([^"']*)["']""",
    ).allMatches(html).map((m) => m.group(1)!).toSet();
    return matches.length == 1 && all.length == 1 ? matches.single : null;
  }

  static List<Map<String, dynamic>> _jsonMaps(dynamic value) =>
      (value as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map(
            (item) => item.map((key, value) => MapEntry(key.toString(), value)),
          )
          .toList();

  bool get _hasStudentPage =>
      _dashboard?.querySelectorAll('a[href]').any((link) {
        final path =
            Uri.tryParse(link.attributes['href'] ?? '')?.path.toLowerCase() ??
            '';
        return path.endsWith('/areapessoal/estudante.aspx') ||
            path.endsWith('/areapessoal/ficha_do_aluno.aspx') ||
            path == 'areapessoal/estudante.aspx' ||
            path == 'areapessoal/ficha_do_aluno.aspx';
      }) ??
      false;

  Future<PortalDocument> _studentData(String method) async {
    const allowed = {
      'getDividas',
      'getStudentFileEvent',
      'getPartialGradesEvent',
      'getDisciplinesEvent',
    };
    if (!allowed.contains(method)) throw ArgumentError.value(method);
    final cached = _pageCache[method];
    if (cached != null) return cached;
    final page = await _featurePage(const [
      'ficha aluno',
      'ficha do aluno',
      'ficha notas parciais aluno',
      'dados do aluno',
      'notas parciais',
    ]);
    final match = RegExp(r'''cuser:\s*["'](\d+)["']''').firstMatch(page.html);
    if (match == null) {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'portal_layout_changed',
        userMessage:
            'Portal student record did not expose its read-only data identity.',
        retryable: false,
      );
    }
    final pageUri = Uri.parse(page.url);
    final url = _portalUri('${pageUri.origin}${pageUri.path}/$method');
    try {
      final response = await _dio.post<dynamic>(
        url.toString(),
        data: jsonEncode({'cuser': match.group(1)}),
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.stream,
          followRedirects: false,
          headers: {
            'cookie': _cookies.entries
                .map((e) => '${e.key}=${e.value}')
                .join('; '),
            'referer': page.url,
          },
        ),
      );
      final bytes = await readBoundedResponse(response.data, response.headers);
      late final String body;
      try {
        body = utf8.decode(bytes);
      } on FormatException {
        // The legacy student methods return JSON framed as Latin-1 whenever
        // academic names contain bytes that are invalid UTF-8.
        body = latin1.decode(bytes);
      }
      final data = jsonDecode(body);
      if (data is! Map || data['d'] is! String) throw const FormatException();
      if (method == 'getDisciplinesEvent') {
        _verifiedEnrollmentOwner = _verifiedStudentRecordOwner(
          pageUri,
          page.html,
        );
      }
      return _pageCache[method] = PortalDocument(
        url: page.url,
        html: data['d'] as String,
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ISEP Portal', error);
    } on FormatException {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'portal_layout_changed',
        userMessage: 'Portal returned an invalid student record response.',
        retryable: false,
      );
    }
  }

  Future<List<TimetableSlot>> _timetableWeek(
    PortalDocument page,
    DateTime weekStart, {
    Duration? timeout,
  }) async {
    final document = html_parser.parse(page.html);
    String hidden(String id) =>
        document.querySelector('#$id')?.attributes['value'] ?? '';
    final codeUser = hidden('ContentPlaceHolderMain_hf_code_user');
    final entity = hidden('ContentPlaceHolderMain_hf_tipo_user');
    final codeUserCode = hidden('ContentPlaceHolderMain_hf_code_user_code');
    if (codeUser.isEmpty || entity.isEmpty || codeUserCode.isEmpty) {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'portal_layout_changed',
        userMessage:
            'Portal timetable did not expose its read-only week controls.',
        retryable: false,
      );
    }
    final codeWeek = await _portalJsonMethod(page, 'getCodeWeekByData', {
      'data': _javascriptDateString(weekStart),
    }, timeout: timeout);
    if ((codeWeek is! String && codeWeek is! int) ||
        !RegExp(r'^[-a-zA-Z0-9_]{1,48}$').hasMatch('$codeWeek')) {
      throw _unverifiedTimetableWeek;
    }
    final payload = await _portalJsonMethod(page, 'mudar_semana', {
      'code_week': '$codeWeek',
      'code_user': codeUser,
      'entidade': entity,
      'code_user_code': codeUserCode,
    }, timeout: timeout);
    if (payload is! String) throw _unverifiedTimetableWeek;
    final slots = _parser.parseTimetable(payload, sourceUrl: page.url);
    final first = DateTime(weekStart.year, weekStart.month, weekStart.day);
    final next = DateTime(first.year, first.month, first.day + 7);
    if (slots.any(
      (slot) => slot.start.isBefore(first) || !slot.start.isBefore(next),
    )) {
      // A server can repeat the previous week after accepting a week change.
      // Counting it twice would silently understate the full attendance limit.
      throw _unverifiedTimetableWeek;
    }
    return slots;
  }

  static const _unverifiedTimetableWeek = IntegrationException(
    integration: 'ISEP Portal',
    code: 'timetable_week_unverified',
    userMessage: 'Portal did not confirm the requested timetable week.',
    retryable: false,
  );

  Future<dynamic> _portalJsonMethod(
    PortalDocument page,
    String method,
    Map<String, String> body, {
    Duration? timeout,
  }) async {
    const allowed = {'getCodeWeekByData', 'mudar_semana'};
    if (!allowed.contains(method)) throw ArgumentError.value(method);
    final pageUri = Uri.parse(page.url);
    final url = _portalUri('${pageUri.origin}${pageUri.path}/$method');
    try {
      final response = await _dio.post<dynamic>(
        url.toString(),
        data: jsonEncode(body),
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.stream,
          receiveTimeout: timeout,
          followRedirects: false,
          headers: {
            'cookie': _cookies.entries
                .map((entry) => '${entry.key}=${entry.value}')
                .join('; '),
            'referer': page.url,
          },
        ),
      );
      final bytes = await readBoundedResponse(response.data, response.headers);
      late final String responseBody;
      try {
        responseBody = utf8.decode(bytes);
      } on FormatException {
        responseBody = latin1.decode(bytes);
      }
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map || !decoded.containsKey('d')) {
        throw const FormatException();
      }
      return decoded['d'];
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ISEP Portal', error);
    } on FormatException {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'portal_layout_changed',
        userMessage: 'Portal returned an invalid timetable week response.',
        retryable: false,
      );
    }
  }

  static String _javascriptDateString(DateTime date) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${weekdays[date.weekday - 1]} ${months[date.month - 1]} '
        '${date.day.toString().padLeft(2, '0')} ${date.year}';
  }

  Future<PortalDocument> _personalTimetablePage() async {
    final dashboard = _dashboard;
    final base = _dashboardUrl;
    if (dashboard != null && base != null) {
      final candidates = <Uri>{};
      Uri? defaultPage;
      var scopedTimetableSeen = false;
      for (final link in dashboard.querySelectorAll('a[href]')) {
        final href = Uri.tryParse(link.attributes['href'] ?? '');
        if (href == null) continue;
        final uri = base.resolveUri(href);
        if (uri.scheme != 'https' ||
            uri.host != 'portal.isep.ipp.pt' ||
            uri.userInfo.isNotEmpty ||
            uri.hasPort ||
            uri.path.toLowerCase() !=
                '/intranet/ver_horario/ver_horario.aspx') {
          continue;
        }
        if (uri.query.isEmpty) {
          defaultPage = uri.removeFragment();
        } else if (uri.queryParametersAll.length == 1 &&
            RegExp(r'^\d{1,12}$').hasMatch(uri.queryParameters['user'] ?? '') &&
            uri.queryParametersAll['user']?.length == 1) {
          candidates.add(uri.removeFragment());
        } else {
          scopedTimetableSeen = true;
        }
      }
      if (candidates.length == 1) {
        return _samePortalPage(candidates.single.toString());
      }
      if (defaultPage != null) return _samePortalPage(defaultPage.toString());
      if (scopedTimetableSeen || candidates.length > 1) {
        throw _unverifiedTimetableWeek;
      }
    }
    return _featurePage(const [
      'horario',
      'ver horario',
    ], preferredHrefContains: 'ver_horario/ver_horario.aspx');
  }

  Future<PortalDocument> _featurePage(
    List<String> labels, {
    String? preferredPath,
    String? preferredHrefContains,
    bool exactOnly = false,
  }) async {
    final dashboard = _dashboard;
    if (dashboard == null) {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'session_missing',
        userMessage: 'Connect ISEP Portal before synchronizing academic data.',
        retryable: false,
      );
    }
    final normalizedLabels = labels.map(_normalize).toList();
    final links = dashboard.querySelectorAll('a[href]').where((element) {
      final href = element.attributes['href']!.trim();
      return href.isNotEmpty &&
          !href.startsWith('#') &&
          !href.toLowerCase().startsWith('javascript:');
    });
    Element? chosen;
    if (preferredHrefContains != null) {
      chosen = links.firstWhere(
        (element) => (element.attributes['href'] ?? '').toLowerCase().contains(
          preferredHrefContains.toLowerCase(),
        ),
        orElse: () => Element.tag('a'),
      );
      if (chosen.attributes['href'] == null) chosen = null;
    }
    for (final label in normalizedLabels) {
      if (chosen != null) break;
      for (final element in links) {
        final names = [
          element.text,
          element.attributes['title'] ?? '',
          element.attributes['aria-label'] ?? '',
          element.querySelector('img')?.attributes['alt'] ?? '',
        ].map(_normalize);
        if (names.contains(label)) {
          chosen = element;
          break;
        }
      }
      if (chosen != null) break;
    }
    // Only human-readable labels may provide a fallback. Matching URL fragments
    // selected declarations and unrelated payment menus before the real page.
    final link =
        chosen ??
        (exactOnly
            ? null
            : links.firstWhere(
                (element) => normalizedLabels.any(
                  (label) =>
                      label.length > 5 &&
                      _normalize(element.text).contains(label),
                ),
                orElse: () => Element.tag('a'),
              ));
    final href = preferredPath ?? link?.attributes['href'];
    if (href == null || href.isEmpty) {
      throw IntegrationException(
        integration: 'ISEP Portal',
        code: 'portal_route_missing',
        userMessage:
            'ISEP Portal did not expose the ${labels.first} page for this account.',
        retryable: false,
      );
    }
    return _samePortalPage(
      preferredPath != null
          ? href
          : (_dashboardUrl ?? Uri.parse(_dio.options.baseUrl))
                .resolve(href)
                .toString(),
    );
  }

  Future<PortalDocument> _samePortalPage(String path) async {
    if (_dashboard == null) {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'session_missing',
        userMessage: 'Connect ISEP Portal before synchronizing academic data.',
        retryable: false,
      );
    }
    final resolved = _portalUri(path);
    try {
      if (_pageCache[resolved.toString()] case final cached?) return cached;
      final response = await _request(resolved.toString());
      if (_isLoginPage(response.document) ||
          response.url.path.toLowerCase().endsWith('/guest.aspx')) {
        throw const IntegrationException(
          integration: 'ISEP Portal',
          code: 'session_expired',
          userMessage: 'ISEP Portal session expired. Reconnect it.',
          retryable: false,
        );
      }
      return _pageCache[resolved.toString()] = PortalDocument(
        url: response.url.toString(),
        html: response.document.outerHtml,
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('ISEP Portal', error);
    }
  }

  Future<_PortalResponse> _request(
    String path, {
    String method = 'GET',
    Map<String, String>? data,
  }) async {
    // Retries are owned by the explicit read operation above transport.
    // In particular, never replay a login, unsafe response or a write.
    return _requestOnce(path, method: method, data: data);
  }

  Future<_PortalResponse> _requestOnce(
    String path, {
    required String method,
    Map<String, String>? data,
  }) async {
    var url = _portalUri(path);
    final examFilterPost =
        method == 'POST' &&
        url.path.toLowerCase() == '/intranet/exames/inscricao.aspx';
    final traceExamPost =
        portalQaEnabled && portalQaTraceActive && examFilterPost;
    var requestMethod = method;
    Map<String, String>? requestData = data;
    for (var redirect = 0; redirect <= 5; redirect++) {
      final response = await _dio.request<dynamic>(
        url.toString(),
        data: requestData == null ? null : _encodeLegacyForm(requestData),
        options: Options(
          method: requestMethod,
          responseType: ResponseType.stream,
          contentType: requestData == null
              ? null
              : '${Headers.formUrlEncodedContentType}; charset=ISO-8859-1',
          headers: _cookies.isEmpty
              ? {
                  if (requestData != null) ...{
                    'origin': '${url.scheme}://${url.host}',
                    'referer': url.toString(),
                  },
                }
              : {
                  'cookie': _cookies.entries
                      .map((item) => '${item.key}=${item.value}')
                      .join('; '),
                  if (requestData != null) ...{
                    'origin': '${url.scheme}://${url.host}',
                    'referer': url.toString(),
                  },
                },
          followRedirects: false,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
        ),
      );
      _captureCookies(response.headers.map['set-cookie'] ?? const []);
      final status = response.statusCode ?? 0;
      if (status >= 300) {
        final location = response.headers.value('location');
        if (location == null || redirect == 5) {
          throw const IntegrationException(
            integration: 'ISEP Portal',
            code: 'invalid_redirect',
            userMessage: 'ISEP Portal returned an unsafe or invalid redirect.',
            retryable: false,
          );
        }
        if (examFilterPost &&
            requestMethod == 'POST' &&
            status != 301 &&
            status != 302 &&
            status != 303) {
          // A method-preserving redirect must never replay this filter body
          // to an unexpected operation.
          throw _examRegistrationUnverified;
        }
        url = _portalUri(url.resolve(location).toString());
        if (traceExamPost) {
          final destination = url.path.toLowerCase();
          portalQaTrace('exam_registration_redirect', {
            'status': status,
            'same_screen': destination == '/intranet/exames/inscricao.aspx',
            'default_page': destination.endsWith('/default.aspx'),
            'exam_section': destination.startsWith('/intranet/exames/'),
            'error_page':
                destination.contains('erro') || destination.contains('error'),
            'login_page': destination.contains('login'),
            'has_query': url.hasQuery,
          });
        }
        if (status == 301 || status == 302 || status == 303) {
          requestMethod = 'GET';
          requestData = null;
        }
        continue;
      }
      try {
        final bytes = await readBoundedResponse(
          response.data,
          response.headers,
        );
        final contentType = response.headers
            .value(Headers.contentTypeHeader)
            ?.toLowerCase();
        final body = contentType?.contains('iso-8859-1') == true
            ? latin1.decode(bytes, allowInvalid: true)
            : utf8.decode(bytes, allowMalformed: true);
        return _PortalResponse(url: url, document: html_parser.parse(body));
      } on IntegrationPayloadTooLarge {
        throw const IntegrationException(
          integration: 'ISEP Portal',
          code: 'response_too_large',
          userMessage:
              'ISEP Portal returned more data than ClassSync can safely process.',
          retryable: false,
        );
      }
    }
    throw StateError('Portal redirect loop completed unexpectedly.');
  }

  Uri _portalUri(String path) {
    final base = Uri.parse(_dio.options.baseUrl);
    final uri = base.resolve(path);
    if (uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'portal.isep.ipp.pt' ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443)) {
      throw const IntegrationException(
        integration: 'ISEP Portal',
        code: 'unsafe_portal_url',
        userMessage:
            'ISEP Portal exposed a link outside its trusted HTTPS host.',
        retryable: false,
      );
    }
    return uri;
  }

  void _captureCookies(List<String> headers) {
    for (final header in headers) {
      final pair = header.split(';').first;
      final separator = pair.indexOf('=');
      if (separator <= 0) continue;
      final name = pair.substring(0, separator).trim();
      final value = pair.substring(separator + 1).trim();
      if (value.isEmpty) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }

  static String _encodeLegacyForm(Map<String, String> fields) => fields.entries
      .map(
        (entry) =>
            '${_encodeLegacyComponent(entry.key)}=${_encodeLegacyComponent(entry.value)}',
      )
      .join('&');

  static String _encodeLegacyComponent(String value) {
    final result = StringBuffer();
    for (final byte in latin1.encode(value)) {
      final unreserved =
          (byte >= 0x41 && byte <= 0x5a) ||
          (byte >= 0x61 && byte <= 0x7a) ||
          (byte >= 0x30 && byte <= 0x39) ||
          byte == 0x2a ||
          byte == 0x2d ||
          byte == 0x2e ||
          byte == 0x5f;
      if (unreserved) {
        result.writeCharCode(byte);
      } else if (byte == 0x20) {
        result.write('+');
      } else {
        result.write(
          '%${byte.toRadixString(16).padLeft(2, '0').toUpperCase()}',
        );
      }
    }
    return result.toString();
  }

  static Map<String, String> _hiddenFields(Document document) => {
    for (final input in document.querySelectorAll('input[type="hidden"][name]'))
      input.attributes['name']!: input.attributes['value'] ?? '',
  };

  // The authenticated account dashboard also has password controls. Only the
  // actual sign-in controls identify an unauthenticated response.
  static bool _isLoginPage(Document document) =>
      document.querySelector('#ContentPlaceHolderMain_txtLoginISEP') != null ||
      document.querySelector(
            'input[name="ctl00\$ContentPlaceHolderMain\$txtLoginISEP"], '
            'input[name="ctl00\$ContentPlaceHolderMain\$txtPasswordISEP"]',
          ) !=
          null;
}

class _PortalResponse {
  const _PortalResponse({required this.url, required this.document});
  final Uri url;
  final Document document;
}

class IsepPortalParser {
  const IsepPortalParser();

  PortalProfile parseProfile(Document document) {
    Element? candidate;
    for (final element in document.querySelectorAll('[id], [class]')) {
      final marker = _normalize(
        '${element.attributes['id'] ?? ''} ${element.attributes['class'] ?? ''}',
      );
      if (marker.contains('user') || marker.contains('utilizador')) {
        candidate = element;
        break;
      }
    }
    final name = candidate?.text.trim();
    final body = document.body?.text ?? '';
    final number = RegExp(r'\b(?:1\d|2\d)\d{5,8}\b').firstMatch(body)?.group(0);
    return PortalProfile(
      displayName: name == null || name.isEmpty ? 'ISEP student' : name,
      studentNumber: number,
    );
  }

  List<EnrollmentSubject> parseEnrollment(
    String html, {
    required String sourceUrl,
  }) {
    final rows = _tableRows(html);
    final result = <EnrollmentSubject>[];
    for (final row in rows) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
        'nome',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'cod']);
      if (name.isEmpty || _looksLikeHeader(name)) continue;
      final year = _value(row, const ['ano letivo', 'ano', 'academic year']);
      final semester = _value(row, const ['semestre', 'periodo']);
      final id = _value(row, const [
        'id',
        'codigo uc',
      ]).ifEmpty(code).ifEmpty(name);
      result.add(
        EnrollmentSubject(
          externalId: id,
          code: code,
          name: name,
          academicYear: year,
          semester: semester,
          sourceUrl: sourceUrl,
          status: _value(row, const ['estado', 'situacao']).ifEmpty('current'),
          ects: _number(_value(row, const ['ects', 'creditos'])),
          courseContext: _nullable(
            _value(row, const ['curso', 'plano estudos', 'ramo']),
          ),
        ),
      );
    }
    return _requireParsed(result, 'enrolment');
  }

  List<TimetableSlot> parseTimetable(
    String html, {
    required String sourceUrl,
    void Function(String, Uri)? onEdition,
  }) {
    final document = html_parser.parse(html);
    final result = <TimetableSlot>[];
    var confirmedEmptyWeek = false;
    // Portal serializes calendar records as JS literals. Parse the bounded
    // data grammar only; never evaluate code supplied by the remote page.
    for (final script in document.querySelectorAll('script')) {
      final source = script.text;
      if (RegExp(
        r'^\s*return\s*\{\s*events\s*:\s*\[\s*\]\s*\}\s*;?\s*$',
      ).hasMatch(source)) {
        confirmedEmptyWeek = true;
      }
      if (!source.contains('function getEventData()')) continue;
      final events = RegExp(r'\bevents\s*:\s*\[').firstMatch(source);
      if (events == null) return _requireParsed([], 'timetable');
      final entries = _calendarEventObjects(source, events.end);
      if (entries == null) return _requireParsed([], 'timetable');
      if (entries.isEmpty) confirmedEmptyWeek = true;
      for (final value in entries) {
        DateTime? date(String key) {
          final match = RegExp(
            "['\"]$key['\"]\\s*:\\s*new Date\\((\\d{4}),\\s*(\\d{1,2}),\\s*(\\d{1,2}),\\s*(\\d{1,2}),\\s*(\\d{1,2})\\)",
          ).firstMatch(value);
          if (match == null) return null;
          final parts = [
            for (var i = 1; i <= 5; i++) int.parse(match.group(i)!),
          ];
          // The Portal builds a whole week by adding to the day argument of a
          // JavaScript Date. At month boundaries this legitimately produces
          // values such as September 32, which JavaScript normalizes to
          // October 2. Mirror that bounded behavior without evaluating JS.
          if (parts[0] < 2000 ||
              parts[0] > 2100 ||
              parts[1] < 0 ||
              parts[1] > 11 ||
              parts[2] < 1 ||
              parts[2] > 37 ||
              parts[3] < 0 ||
              parts[3] > 23 ||
              parts[4] < 0 ||
              parts[4] > 59) {
            return null;
          }
          final parsed = DateTime(
            parts[0],
            parts[1] + 1,
            parts[2],
            parts[3],
            parts[4],
          );
          return parsed;
        }

        String literal(String key) {
          final match = RegExp(
            "['\"]$key['\"]\\s*:\\s*'((?:\\\\.|[^'\\\\])*)'",
          ).firstMatch(value);
          return (match?.group(1) ?? '')
              .replaceAll(r"\'", "'")
              .replaceAll(r'\n', ' ')
              .replaceAll(r'\\', r'\');
        }

        final start = date('start');
        final end = date('end');
        final title = html_parser.parseFragment(literal('title'));
        final body = html_parser.parseFragment(literal('body'));
        final footer = html_parser.parseFragment(literal('footer'));
        final fragments = [title, body, footer];
        final subjectLink = _firstTitledLink(fragments, const [
          'disciplina',
          'unidade curricular',
        ]);
        final fallbackSubject = title
            .querySelectorAll('td')
            .where((cell) => cell.querySelector('label') == null)
            .map((cell) => _compactText(cell.text))
            .firstWhere((text) => text.isNotEmpty, orElse: () => '');
        final subject = _compactText(
          subjectLink?.text ?? fallbackSubject.ifEmpty(title.text ?? ''),
        );
        final portalSubjectId = Uri.tryParse(
          subjectLink?.attributes['href'] ?? '',
        )?.queryParameters['id'];
        if (start == null ||
            end == null ||
            !end.isAfter(start) ||
            subject.isEmpty) {
          return _requireParsed([], 'timetable');
        }
        if (onEdition != null) {
          final edition = _timetableEdition(
            Uri.parse(sourceUrl),
            subjectLink?.attributes['href'],
          );
          if (edition != null) onEdition(subject, edition);
        }
        final titleText = _compactText(title.text ?? '');
        final type = _nullable(
          titleText.startsWith(subject)
              ? titleText.substring(subject.length).trim()
              : title.querySelector('label')?.text.trim() ?? '',
        );
        final season = body.querySelector('label')?.text.trim();
        final links = fragments
            .expand((fragment) => fragment.querySelectorAll('a[href]'))
            .toList();
        final rooms = links
            .where(
              (a) =>
                  _normalize(a.attributes['title'] ?? '').contains('sala') ||
                  Uri.tryParse(
                        a.attributes['href']!,
                      )?.queryParameters.containsKey('room') ==
                      true,
            )
            .map((a) => a.text.trim())
            .where((text) => text.isNotEmpty)
            .toSet();
        final classLinks = links
            .where(
              (link) =>
                  Uri.tryParse(
                    link.attributes['href']!,
                  )?.queryParameters.containsKey('class') ==
                  true,
            )
            .toList();
        final classLink = classLinks.isEmpty ? null : classLinks.first;
        final lecturerLink = _firstTitledLink(fragments, const [
          'docente',
          'professor',
        ]);
        final lecturer = _compactText(
          lecturerLink?.text ??
              _labeledText(body.text ?? '', const ['docente', 'professor']) ??
              _firstUnclassifiedBold(body, classLink)?.text ??
              '',
        );
        result.add(
          TimetableSlot(
            externalId:
                '${type == 'Exame' ? subject : portalSubjectId ?? subject}:${start.toIso8601String()}:${type ?? ''}',
            subjectCode: subject,
            subjectName: subject,
            portalSubjectId: portalSubjectId,
            start: start,
            end: end,
            lessonType: type == 'Exame' ? [?type, ?season].join(' · ') : type,
            cancelled:
                value.contains(
                  RegExp(r'''(?:['"])?cancelled(?:['"])?\s*:\s*true\b'''),
                ) ||
                [type, season].whereType<String>().any(_cancelledLesson),
            className: _nullable(_compactText(classLink?.text ?? '')),
            room: rooms.isEmpty ? null : rooms.join(' · '),
            lecturer: _nullable(lecturer),
            sourceUrl: sourceUrl,
            exceptional: type == 'Exame',
          ),
        );
      }
    }
    for (final element in document.querySelectorAll(
      '[data-start], [data-end]',
    )) {
      final attributes = element.attributes;
      if (!(attributes.containsKey('data-start') &&
              attributes.containsKey('data-end')) &&
          !attributes.containsKey('data-subject') &&
          !attributes.containsKey('data-subject-code')) {
        continue; // Unrelated page metadata, not a lesson row.
      }
      final start = DateTime.tryParse(attributes['data-start'] ?? '');
      final end = DateTime.tryParse(attributes['data-end'] ?? '');
      final code = attributes['data-subject-code']?.trim() ?? '';
      final name = (attributes['data-subject'] ?? element.text).trim();
      if (start == null ||
          end == null ||
          !end.isAfter(start) ||
          (code.isEmpty && name.isEmpty)) {
        return _requireParsed([], 'timetable');
      }
      result.add(
        TimetableSlot(
          externalId:
              attributes['data-exceptional'] == 'true' &&
                  attributes['data-id'] != null
              ? attributes['data-id']!
              : '${attributes['data-id'] ?? code.ifEmpty(name)}:${start.toIso8601String()}:${attributes['data-type'] ?? ''}',
          subjectCode: code,
          subjectName: name.ifEmpty(code),
          start: start,
          end: end,
          className: element.attributes['data-class'],
          lessonType: element.attributes['data-type'],
          room: element.attributes['data-room'],
          lecturer: element.attributes['data-lecturer'],
          sourceUrl: sourceUrl,
          exceptional: element.attributes['data-exceptional'] == 'true',
          cancelled:
              attributes['data-cancelled'] == 'true' ||
              _cancelledLesson(attributes['data-type'] ?? ''),
        ),
      );
    }
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'codigo uc']);
      final date = _value(row, const ['data', 'dia']);
      final start = _dateTime(
        date,
        _value(row, const ['inicio', 'hora inicio', 'das']),
      );
      final end = _dateTime(
        date,
        _value(row, const ['fim', 'hora fim', 'ate']),
      );
      if ((name.isEmpty && code.isEmpty) ||
          start == null ||
          end == null ||
          !end.isAfter(start)) {
        final timetableSchema =
            const ['data', 'dia'].any(row.containsKey) &&
            const ['inicio', 'hora inicio', 'das'].any(row.containsKey) &&
            const ['fim', 'hora fim', 'ate'].any(row.containsKey) &&
            const [
              'unidade curricular',
              'disciplina',
              'uc',
              'codigo',
              'sigla',
              'codigo uc',
            ].any(row.containsKey);
        if (timetableSchema && row.values.any((value) => value.isNotEmpty)) {
          return _requireParsed([], 'timetable');
        }
        continue;
      }
      result.add(
        TimetableSlot(
          externalId:
              _normalize(_value(row, const ['excecional', 'excepcional'])) ==
                      'sim' &&
                  _value(row, const ['id']).isNotEmpty
              ? _value(row, const ['id'])
              : '${_value(row, const ['id']).ifEmpty(code.ifEmpty(name))}:${start.toIso8601String()}:${_value(row, const ['tipo', 'tipo aula'])}',
          subjectCode: code,
          subjectName: name.ifEmpty(code),
          start: start,
          end: end,
          className: _nullable(_value(row, const ['turma', 'classe'])),
          lessonType: _nullable(_value(row, const ['tipo', 'tipo aula'])),
          room: _nullable(_value(row, const ['sala', 'local'])),
          lecturer: _nullable(_value(row, const ['docente', 'professor'])),
          sourceUrl: sourceUrl,
          exceptional:
              _normalize(_value(row, const ['excecional', 'excepcional'])) ==
              'sim',
          cancelled:
              _cancelledLesson(_value(row, const ['tipo', 'tipo aula'])) ||
              _cancelledLesson(_value(row, const ['estado', 'situacao'])),
        ),
      );
    }
    if (confirmedEmptyWeek) {
      if (result.isEmpty) return const [];
      return _requireParsed(
        [],
        'timetable',
      ); // Contradictory empty and populated response.
    }
    final distinct = <String, TimetableSlot>{};
    for (final item in result) {
      final original = distinct[item.externalId];
      if (original != null &&
          (original.start != item.start ||
              original.end != item.end ||
              original.subjectCode != item.subjectCode ||
              original.portalSubjectId != item.portalSubjectId ||
              original.lessonType != item.lessonType ||
              original.exceptional != item.exceptional)) {
        return _requireParsed([], 'timetable');
      }
      if (original == null || (!original.cancelled && item.cancelled)) {
        distinct[item.externalId] = item;
      }
    }
    return _requireParsed(distinct.values.toList(), 'timetable');
  }

  /// Read every object in the known event array, accounting for braces and
  /// brackets inside quoted HTML. Reject missing separators, non-object entries
  /// and truncated arrays instead of silently accepting the valid subset.
  static List<String>? _calendarEventObjects(String source, int index) {
    final entries = <String>[];
    int skipSpace(int offset) {
      while (offset < source.length && source[offset].trim().isEmpty) {
        offset++;
      }
      return offset;
    }

    index = skipSpace(index);
    while (index < source.length) {
      if (source[index] == ']') {
        index = skipSpace(index + 1);
        return index < source.length &&
                (source[index] == ',' || source[index] == '}')
            ? entries
            : null;
      }
      if (entries.length >= 500 || source[index] != '{') return null;
      final start = ++index;
      var depth = 1;
      String? quote;
      while (index < source.length && depth > 0) {
        final char = source[index];
        if (quote != null) {
          if (char == r'\') {
            index += 2;
            continue;
          }
          if (char == quote) quote = null;
        } else if (char == "'" || char == '"') {
          quote = char;
        } else if (char == '{') {
          depth++;
        } else if (char == '}') {
          depth--;
        }
        index++;
      }
      if (depth != 0 || quote != null) return null;
      entries.add(source.substring(start, index - 1));
      index = skipSpace(index);
      if (index >= source.length) return null;
      if (source[index] == ',') {
        index = skipSpace(index + 1);
      } else if (source[index] != ']') {
        return null;
      }
    }
    return null;
  }

  static Element? _firstTitledLink(
    Iterable<DocumentFragment> fragments,
    List<String> titles,
  ) {
    for (final fragment in fragments) {
      for (final link in fragment.querySelectorAll('a')) {
        final title = _normalize(link.attributes['title'] ?? '');
        if (titles.any((candidate) => title.contains(candidate))) return link;
      }
    }
    return null;
  }

  static String? _labeledText(String value, List<String> labels) {
    for (final label in labels) {
      final match = RegExp(
        '$label\\s*:?\\s*([^|·,\\r\\n]+)',
        caseSensitive: false,
      ).firstMatch(value);
      final candidate = match?.group(1)?.trim();
      if (candidate != null && candidate.isNotEmpty) return candidate;
    }
    return null;
  }

  static Element? _firstUnclassifiedBold(
    DocumentFragment fragment,
    Element? classLink,
  ) {
    for (final element in fragment.querySelectorAll('b,strong')) {
      if (classLink == null || !_isInside(element, classLink)) return element;
    }
    return null;
  }

  static bool _isInside(Element element, Element ancestor) {
    Element? current = element;
    while (current != null) {
      if (identical(current, ancestor)) return true;
      current = current.parent;
    }
    return false;
  }

  static String _compactText(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  List<EvaluationEvent> parseExams(String html, {required String sourceUrl}) {
    final result = <EvaluationEvent>[];
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'codigo uc']);
      final date = _value(row, const ['data', 'dia']);
      final start = _dateTime(
        date,
        _value(row, const ['inicio', 'hora inicio', 'hora']),
      );
      if ((name.isEmpty && code.isEmpty) || start == null) continue;
      final type = _value(row, const [
        'epoca',
        'tipo',
        'avaliacao',
      ]).ifEmpty('Exam');
      final id = _examIdentity(row, code: code, name: name, type: type);
      result.add(
        EvaluationEvent(
          externalId: id,
          title: '$type · ${name.ifEmpty(code)}',
          type: type,
          subjectCode: code,
          subjectName: name,
          start: start,
          end: _dateTime(date, _value(row, const ['fim', 'hora fim'])),
          location: _nullable(_value(row, const ['sala', 'local'])),
          // A schedule row is never proof that the connected student is
          // registered. Registration is joined from its authenticated flow.
          registrationState: ExamRegistrationState.unknown,
          provenance: [
            AcademicProvenance(
              source: AcademicSource.portal,
              externalId: id,
              url: sourceUrl,
            ),
          ],
        ),
      );
    }
    return _requireParsed(result, 'exam calendar');
  }

  List<ExamRegistration> parseExamRegistrations(
    String html, {
    required String sourceUrl,
    String? verifiedSeason,
  }) {
    final result = <ExamRegistration>[];
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
        'nome uc',
        'designacao uc',
        'cadeira',
      ]);
      final code = _value(row, const [
        'codigo',
        'sigla',
        'codigo uc',
        'codigo da uc',
        'cod uc',
      ]);
      if (name.isEmpty && code.isEmpty) continue;
      final type = _value(row, const [
        'epoca',
        'epoca de exame',
        'epoca exame',
        'epoca de avaliacao',
        'tipo',
        'tipo de exame',
        'avaliacao',
      ]).ifEmpty(verifiedSeason ?? 'Exam');
      final stateText = _value(row, const [
        'estado inscricao',
        'estado da inscricao',
        'situacao inscricao',
        'situacao da inscricao',
        'estado pedido',
        'situacao pedido',
        'estado',
        'situacao',
        'inscricao',
      ]).ifEmpty(_value(row, const ['acao', 'opcoes', 'inscrever']));
      final state = _registrationState(stateText);
      result.add(
        ExamRegistration(
          externalId: _examIdentity(row, code: code, name: name, type: type),
          subjectCode: code,
          subjectName: name,
          examType: type,
          state: state,
          sourceUrl: sourceUrl,
          registrationOpensAt: _dateTime(
            _value(row, const [
              'inicio inscricao',
              'inicio da inscricao',
              'data inicio inscricao',
              'abertura',
              'abertura inscricao',
            ]),
            _value(row, const ['hora abertura']),
          ),
          registrationClosesAt: _dateTime(
            _value(row, const [
              'fim inscricao',
              'fim da inscricao',
              'fecho',
              'fecho inscricao',
              'limite inscricao',
              'data limite inscricao',
              'data limite de inscricao',
              'prazo inscricao',
              'prazo de inscricao',
            ]),
            _value(row, const ['hora fecho']),
          ),
          examAt: _dateTime(
            _value(row, const [
              'data exame',
              'data do exame',
              'data de exame',
              'data',
            ]),
            _value(row, const ['hora exame', 'hora']),
          ),
          fee: _nullable(
            _value(row, const ['taxa', 'valor', 'emolumento', 'emolumentos']),
          ),
        ),
      );
    }
    if (result.isEmpty) {
      final normalized = _normalize(html);
      if (normalized.contains('nao existem inscricoes em exames') ||
          normalized.contains('nao existem exames para inscricao') ||
          normalized.contains('nenhum exame disponivel para inscricao') ||
          normalized.contains('nenhum periodo de inscricao em exames') ||
          normalized.contains('fora do periodo de inscricoes')) {
        return const [];
      }
    }
    return _requireParsed(result, 'exam registration');
  }

  static String _examIdentity(
    Map<String, String> row, {
    required String code,
    required String name,
    required String type,
  }) {
    final explicit = _value(row, const ['id', 'id exame', 'codigo exame']);
    if (explicit.isNotEmpty) return explicit;
    final academicYear = _value(row, const ['ano letivo', 'ano']);
    return '${_normalize(code.ifEmpty(name))}:${_normalize(type)}:${_normalize(academicYear)}';
  }

  List<GradeComponent> parseGrades(
    String html, {
    required String sourceUrl,
    bool forceHistorical = false,
  }) {
    if (!forceHistorical) {
      final partial = _partialGrades(html, sourceUrl: sourceUrl);
      if (partial.isNotEmpty) return partial;
    } else {
      final historical = _historicalGrades(html, sourceUrl: sourceUrl);
      if (historical.isNotEmpty) return historical;
    }
    final result = <GradeComponent>[];
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'codigo uc']);
      final component = _value(row, const [
        'elemento avaliacao',
        'componente',
        'avaliacao',
        'tipo',
      ]).ifEmpty('Published grade');
      final value = _number(
        _value(row, const ['classificacao', 'nota', 'resultado', 'valor']),
      );
      final rawStatus = _value(row, const [
        'estado',
        'resultado final',
        'situacao',
      ]);
      final parsedEcts = _number(_value(row, const ['ects', 'creditos']));
      if ((name.isEmpty && code.isEmpty) ||
          (value == null &&
              (!forceHistorical ||
                  (rawStatus.isEmpty && parsedEcts == null)))) {
        continue;
      }
      final academicYear = _nullable(_value(row, const ['ano letivo', 'ano']));
      final status = _normalize(rawStatus);
      final isHistorical =
          forceHistorical ||
          row.keys.any((key) => key.contains('ects')) ||
          status.contains('aprov');
      final isFinal =
          isHistorical ||
          _normalize(component).contains('final') ||
          status.contains('definitiv');
      final id = _value(row, const ['id']).ifEmpty(
        '${code.ifEmpty(_normalize(name))}:${academicYear ?? ''}:${_normalize(component)}',
      );
      result.add(
        GradeComponent(
          externalId: id,
          subjectCode: code,
          subjectName: name.ifEmpty(code),
          name: component,
          value: value,
          weight: _percent(
            _value(row, const ['peso', 'ponderacao', 'percentagem']),
          ),
          minimum: _number(_value(row, const ['minimo', 'nota minima'])),
          academicYear: academicYear,
          isFinal: isFinal,
          isHistorical: isHistorical,
          ects: parsedEcts,
          academicStatus: _nullable(rawStatus),
          courseContext: _nullable(
            _value(row, const ['curso', 'plano estudos', 'ramo']),
          ),
          source: GradeValueSource.officialPortal,
          sourceUrl: sourceUrl,
        ),
      );
    }
    return _requireParsed(
      result,
      forceHistorical ? 'academic history' : 'grades',
    );
  }

  static List<GradeComponent> _partialGrades(
    String html, {
    required String sourceUrl,
  }) {
    final document = html_parser.parse(html);
    final links = document.querySelectorAll('a[href]').where((link) {
      final href = link.attributes['href'] ?? '';
      return RegExp(
        r'^\s*javascript:\s*detailsDialog\s*\(\s*\{',
        caseSensitive: false,
      ).hasMatch(href);
    }).toList();
    if (links.isEmpty || links.length > 500) return const [];

    final result = <GradeComponent>[];
    for (final link in links) {
      final source = link.attributes['href'] ?? '';
      if (source.length > 20000) return const [];
      final subject = _jsString(source, 'uc');
      final plan = _jsString(source, 'pl');
      final evaluation = _jsString(source, 'te');
      final components = RegExp(
        r'\btrs\s*:\s*\[([\s\S]*?)\]\s*,',
      ).firstMatch(source)?.group(1);
      if (subject.isEmpty || components == null) continue;
      final row = _ancestor(link, 'tr');
      final rowCells = row?.children
          .where((cell) => cell.localName == 'td')
          .toList();
      final code = rowCells == null || rowCells.isEmpty
          ? ''
          : rowCells.first.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final safeCode = code.length <= 32 && !code.contains(RegExp(r'\s{2,}'))
          ? code
          : '';
      final academicYear = RegExp(
        r'\b\d{4}\s*[/\-]\s*\d{4}\b',
      ).firstMatch(plan)?.group(0)?.replaceAll(RegExp(r'\s+'), '');
      for (final match in RegExp(r'\{([^{}]*)\}').allMatches(components)) {
        final object = match.group(1)!;
        final name = _jsString(object, 'nct').ifEmpty(evaluation);
        final value = _number(_jsString(object, 'g'));
        if (name.isEmpty || value == null) continue;
        final identity = [
          _normalize(safeCode.ifEmpty(subject)),
          academicYear ?? _normalize(plan),
          _normalize(evaluation),
          _normalize(name),
        ].join(':');
        result.add(
          GradeComponent(
            externalId: identity,
            subjectCode: safeCode,
            subjectName: subject,
            name: name,
            value: value,
            academicYear: academicYear,
            isFinal: _normalize(name).contains('final'),
            isHistorical: false,
            source: GradeValueSource.officialPortal,
            sourceUrl: sourceUrl,
          ),
        );
      }
    }
    return _dedupe(result, (item) => item.externalId);
  }

  static List<GradeComponent> _historicalGrades(
    String html, {
    required String sourceUrl,
  }) {
    final document = html_parser.parse(html);
    final result = <GradeComponent>[];
    var tableIndex = 0;
    for (final table in document.querySelectorAll('table')) {
      if (table.querySelector('table') != null) continue;
      final rows = _directRows(table);
      if (rows.length < 2) continue;
      var headerIndex = -1;
      var subjectIndex = -1;
      var gradeIndex = -1;
      var ectsIndex = -1;
      var dateIndex = -1;
      for (var index = 0; index < rows.length && index < 4; index++) {
        final headers = _directCells(
          rows[index],
        ).map((cell) => _normalize(cell.text)).toList();
        final subject = headers.indexWhere(
          (header) => header == 'unidade curricular' || header == 'disciplina',
        );
        final grade = headers.indexWhere(
          (header) => header == 'nota' || header == 'classificacao',
        );
        final ects = headers.indexWhere((header) => header.contains('ects'));
        if (subject >= 0 && grade >= 0 && ects >= 0) {
          headerIndex = index;
          subjectIndex = subject;
          gradeIndex = grade;
          ectsIndex = ects;
          dateIndex = headers.indexWhere((header) => header == 'data');
          break;
        }
      }
      if (headerIndex < 0) continue;
      tableIndex++;
      for (final row in rows.skip(headerIndex + 1)) {
        final cells = _directCells(row).toList();
        final requiredIndex = [
          subjectIndex,
          gradeIndex,
          ectsIndex,
        ].reduce((left, right) => left > right ? left : right);
        if (cells.every((cell) => cell.text.trim().isEmpty)) continue;
        if (cells.length <= requiredIndex) {
          throw _unverifiedSecondary('academic history');
        }
        final subject = cells[subjectIndex].text
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (const {'total', 'subtotal'}.contains(_normalize(subject))) continue;
        if (subject.isEmpty || _looksLikeHeader(subject)) {
          throw _unverifiedSecondary('academic history');
        }
        final rawGrade = cells[gradeIndex].text.trim();
        final rawEcts = cells[ectsIndex].text.trim();
        final value = _number(rawGrade);
        final ects = _number(rawEcts);
        if ((value != null && (!value.isFinite || value < 0 || value > 20)) ||
            (rawEcts.isNotEmpty &&
                (ects == null || !ects.isFinite || ects < 0)) ||
            (value == null && ects == null)) {
          throw _unverifiedSecondary('academic history');
        }
        final published = dateIndex >= 0 && cells.length > dateIndex
            ? cells[dateIndex].text.trim()
            : '';
        final publishedAt = _secondaryDateTime(published, '');
        if (published.isNotEmpty && publishedAt == null) {
          throw _unverifiedSecondary('academic history');
        }
        final historyStatus =
            value == null &&
                const {
                  'aprovado',
                  'aprovada',
                  'creditado',
                  'creditada',
                  'creditacao',
                  'equivalencia',
                }.contains(_normalize(rawGrade))
            ? rawGrade
            : null;
        final academicYear = publishedAt == null
            ? null
            : publishedAt.month >= DateTime.september
            ? '${publishedAt.year}/${publishedAt.year + 1}'
            : '${publishedAt.year - 1}/${publishedAt.year}';
        result.add(
          GradeComponent(
            externalId: [
              _normalize(subject),
              published.ifEmpty('table$tableIndex'),
            ].join(':'),
            subjectCode: '',
            subjectName: subject,
            name: 'Final grade',
            value: value,
            academicYear: academicYear,
            isFinal: true,
            isHistorical: true,
            ects: ects,
            academicStatus: historyStatus,
            source: GradeValueSource.officialPortal,
            sourceUrl: sourceUrl,
          ),
        );
      }
    }
    return _consistentSecondaryRows(
      result,
      (item) => item.externalId,
      (item) => item.toJson(),
      'academic history',
    );
  }

  static List<Element> _directRows(Element table) {
    return table.querySelectorAll('tr').where((row) {
      Element? parent = row.parent;
      while (parent != null && parent.localName != 'table') {
        parent = parent.parent;
      }
      return parent == table;
    }).toList();
  }

  static Iterable<Element> _directCells(Element row) => row.children.where(
    (item) => item.localName == 'th' || item.localName == 'td',
  );

  static Element? _ancestor(Element element, String tag) {
    Element? candidate = element.parent;
    while (candidate != null) {
      if (candidate.localName == tag) return candidate;
      candidate = candidate.parent;
    }
    return null;
  }

  static String _jsString(String source, String key) {
    for (final quote in const ['"', "'"]) {
      final escapedQuote = RegExp.escape(quote);
      final match = RegExp(
        '(?:^|[,\\{])\\s*${RegExp.escape(key)}\\s*:\\s*'
        '$escapedQuote((?:\\\\.|[^$escapedQuote\\\\])*)$escapedQuote',
      ).firstMatch(source);
      if (match == null) continue;
      final value = match.group(1)!;
      if (quote == '"') {
        try {
          return jsonDecode('"$value"') as String;
        } on FormatException {
          return '';
        }
      }
      return value
          .replaceAll(r"\'", "'")
          .replaceAll(r'\n', ' ')
          .replaceAll(r'\\', r'\');
    }
    return '';
  }

  List<AssessmentFormula> parseFucFormulas(
    String html, {
    required String sourceUrl,
  }) {
    final grouped = <String, List<GradeComponent>>{};
    final metadata = <String, Map<String, Object?>>{};
    final finalMinima = <String, double>{};
    final invalid = <String>{};
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'codigo uc']);
      final component = _value(row, const [
        'elemento avaliacao',
        'componente',
        'avaliacao',
      ]);
      final weight = _percent(
        _value(row, const ['peso', 'ponderacao', 'percentagem']),
      );
      if ((name.isEmpty && code.isEmpty) ||
          component.isEmpty ||
          const {
            'total',
            'classificacao final',
          }.contains(_normalize(component))) {
        continue;
      }
      final formulaLabel = _value(row, const [
        'formula',
        'alternativa',
        'regime',
      ]).ifEmpty('FUC evaluation method');
      final formulaKey = _value(row, const [
        'id formula',
        'formula id',
      ]).ifEmpty(formulaLabel);
      final id = '${_normalize(code.ifEmpty(name))}:${_normalize(formulaKey)}';
      final minimumText = _value(row, const [
        'minimo',
        'nota minima',
        'minimo componente',
      ]);
      final minimum = _number(minimumText);
      final finalText = _value(row, const [
        'nota minima final',
        'minimo final',
      ]);
      final finalMinimum = _number(finalText);
      bool invalidMinimum(String raw, double? value) =>
          raw.isNotEmpty &&
          (value == null || !value.isFinite || value < 0 || value > 20);
      if ((weight != null && (!weight.isFinite || weight <= 0 || weight > 1)) ||
          invalidMinimum(minimumText, minimum) ||
          invalidMinimum(finalText, finalMinimum)) {
        invalid.add(id);
        continue;
      }
      if (finalMinimum != null) {
        final previous = finalMinima[id];
        if (previous != null && previous != finalMinimum) invalid.add(id);
        finalMinima[id] = finalMinimum;
      }
      (grouped[id] ??= []).add(
        GradeComponent(
          externalId: '$id:${_normalize(component)}',
          subjectCode: code,
          subjectName: name.ifEmpty(code),
          name: component,
          weight: weight,
          minimum: minimum,
          source: GradeValueSource.fuc,
          confirmed: false,
          sourceUrl: sourceUrl,
        ),
      );
      metadata[id] = {
        'label': formulaLabel,
        'subjectCode': code,
        'subjectName': name.ifEmpty(code),
      };
    }
    final result = grouped.entries
        .where((entry) => !invalid.contains(entry.key))
        .map((entry) {
          final values = metadata[entry.key]!;
          return AssessmentFormula(
            id: entry.key,
            label: values['label']! as String,
            subjectCode: values['subjectCode']! as String,
            subjectName: values['subjectName']! as String,
            components: entry.value,
            minimumFinalGrade: finalMinima[entry.key] ?? 9.5,
            confirmed: false,
            source: GradeValueSource.fuc,
          );
        })
        .toList();
    return _requireParsed(result, 'FUC evaluation formula');
  }

  /// Parses the evaluated section of one specifically enrolled edition, not
  /// unrelated percentages in its syllabus, ECTS, or marketing description.
  List<AssessmentFormula> parseEditionFormulas(
    String html, {
    required String sourceUrl,
    required EnrollmentSubject course,
  }) {
    final document = html_parser.parse(html);
    final section = _editionEvaluation(document, course);
    if (section == null) return const [];
    final liveTable =
        section.querySelector(
          '#ContentPlaceHolderMain_tbComponentesAvaliacao',
        ) ??
        (section.id == 'ContentPlaceHolderMain_tbComponentesAvaliacao'
            ? section
            : null);
    final formulas = document.querySelectorAll(
      '#ContentPlaceHolderMain_spanFormula',
    );
    final rows = liveTable == null
        ? _tableRows(section.outerHtml)
        : _readFucWeightGrid(
            liveTable,
            formulas.length == 1 ? formulas.single.text : null,
          );
    final grouped = <String, List<GradeComponent>>{};
    final invalid = <String>{};
    final minimumFinal = <String, double>{};
    final labelsByIdentity = <String, Set<String>>{};
    for (final row in rows) {
      final label = _value(row, const [
        'formula',
        'alternativa',
        'regime',
        'epoca',
      ]).ifEmpty('Official FUC weights');
      final title = _value(row, const [
        'elemento avaliacao',
        'elemento de avaliacao',
        'componente',
        'momento de avaliacao',
        'avaliacao',
        'elemento',
      ]);
      final raw = _value(row, const [
        'peso',
        'ponderacao',
        'percentagem',
        'peso final',
      ]);
      if (title.isEmpty ||
          const {'total', 'classificacao final'}.contains(_normalize(title))) {
        continue;
      }
      // Alternative labels become normalized persisted IDs. Distinct labels
      // that collide must not silently overwrite each other in the cache,
      // even when one of the alternatives has invalid or incomplete weights.
      final identity = _normalize(label);
      labelsByIdentity.putIfAbsent(identity, () => {}).add(label);
      // A component row with an absent weight cannot complete an official
      // formula even if the remaining rows happen to add up to 100%.
      if (raw.isEmpty) {
        invalid.add(label);
        continue;
      }
      final weight = _percent(raw);
      final minText = _value(row, const ['minimo', 'nota minima']);
      final minimum = _number(minText);
      if (weight == null ||
          weight <= 0 ||
          weight > 1 ||
          (minText.isNotEmpty &&
              (minimum == null ||
                  !minimum.isFinite ||
                  minimum < 0 ||
                  minimum > 20))) {
        invalid.add(label);
        continue;
      }
      final overallText = _value(row, const [
        'minimo final',
        'nota minima final',
      ]);
      final overall = _number(overallText);
      if (overallText.isNotEmpty) {
        if (overall == null ||
            !overall.isFinite ||
            overall < 0 ||
            overall > 20) {
          invalid.add(label);
        } else {
          final previous = minimumFinal[label];
          if (previous != null && previous != overall) invalid.add(label);
          minimumFinal[label] = overall;
        }
      }
      final description = _value(row, const [
        'descricao',
        'description',
        'nome da avaliacao',
        'assessment name',
      ]).trim();
      (grouped[label] ??= []).add(
        GradeComponent(
          externalId:
              'edition:${course.externalId}:${_normalize(label)}:${_normalize(title)}',
          subjectCode: course.code.isEmpty ? course.externalId : course.code,
          subjectName: course.name,
          name: title,
          assessmentLabel:
              description.isNotEmpty &&
                  description.length <= 160 &&
                  _normalize(description) != _normalize(title)
              ? description
              : null,
          weight: weight,
          minimum: minimum,
          academicYear: course.academicYear,
          source: GradeValueSource.fuc,
          sourceUrl: sourceUrl,
          confirmed: true,
        ),
      );
    }
    return [
      for (final entry in grouped.entries)
        if (!invalid.contains(entry.key) &&
            _normalize(entry.key).isNotEmpty &&
            labelsByIdentity[_normalize(entry.key)]?.length == 1 &&
            entry.value.length <= 20 &&
            entry.value.map((grade) => _normalize(grade.name)).toSet().length ==
                entry.value.length &&
            (entry.value.fold<double>(0, (sum, grade) => sum + grade.weight!) -
                        1)
                    .abs() <
                0.0001)
          AssessmentFormula(
            id: 'edition:${course.externalId}:${_normalize(entry.key)}',
            label: entry.key,
            subjectCode: course.code.isEmpty ? course.externalId : course.code,
            subjectName: course.name,
            components: entry.value,
            minimumFinalGrade: minimumFinal[entry.key] ?? 9.5,
            confirmed: true,
            source: GradeValueSource.fuc,
          ),
    ];
  }

  FucProfile? parseEditionProfile(
    String html, {
    required String sourceUrl,
    required EnrollmentSubject course,
  }) {
    final section = _editionEvaluation(html_parser.parse(html), course);
    if (section == null) return null;
    final rules = _compactText(section.text);
    if (rules.isEmpty || rules.length > 20000) return null;
    return FucProfile(
      id: 'edition:${course.externalId}',
      subjectCode: course.code.isEmpty ? course.externalId : course.code,
      subjectName: course.name,
      academicYear: course.academicYear,
      sourceUrl: sourceUrl,
      evaluationRules: [rules],
    );
  }

  List<Map<String, String>> _readFucWeightGrid(Element table, String? formula) {
    final result = <Map<String, String>>[];
    final seen = <String>{};
    final headers = _directRows(table)
        .take(4)
        .map(
          (row) =>
              _directCells(row).map((cell) => _normalize(cell.text)).toList(),
        );
    final header = headers
        .where(
          (labels) =>
              labels.any(
                (cell) =>
                    cell.contains('componentes') || cell.contains('components'),
              ) &&
              labels.any(
                (cell) => cell.contains('peso') || cell.contains('weight'),
              ),
        )
        .firstOrNull;
    if (header == null) return const [];
    final titleIndex = header.indexWhere(
      (cell) => cell.contains('componentes') || cell.contains('components'),
    );
    final descriptionIndex = header.indexWhere(
      (v) => const {
        'descricao',
        'description',
        'descricao description',
        'nome da avaliacao',
        'assessment name',
      }.contains(v),
    );
    final typeIndex = header.indexWhere(
      (cell) => cell == 'tipo' || cell == 'type' || cell == 'tipo type',
    );
    final weightIndex = header.indexWhere(
      (cell) => cell.contains('peso') || cell.contains('weight'),
    );
    double? weight(String raw) =>
        RegExp(r'^\d{1,3}([.,]\d{1,4})?$').hasMatch(raw)
        ? double.tryParse(raw.replaceAll(',', '.'))
        : null;
    Map<String, String> component(Element row, String title, double value) {
      final minima = row.querySelectorAll('input.tbmin2, span.tbmin2');
      final minimum = minima.length > 1
          ? 'ambiguous'
          : minima.firstOrNull?.attributes['value'] ??
                minima.firstOrNull?.text ??
                '';
      return {
        if (descriptionIndex >= 0 &&
            descriptionIndex < _directCells(row).length)
          'descricao': _compactText(
            _directCells(row).elementAt(descriptionIndex).text,
          ),
        'componente': title,
        'peso': '${value.toString()}%',
        if (minimum.trim().isNotEmpty) 'minimo': minimum.trim(),
        'formula': 'Official FUC weights',
      };
    }

    var courseworkWeight = 0.0;
    var allNonRepeatable = true;
    final courseworkTerms = <String, double>{};
    final globalRows = <(String, double, Element)?>[];
    for (final row in _directRows(table).take(50)) {
      final cells = _directCells(row).toList();
      final fields = row.querySelectorAll('input.tbPeso');
      final global = row.querySelectorAll('span.lbPesoExameGlobal');
      if (global.isNotEmpty) {
        // The published table renders EG in a span, not a component input.
        // Match the explicit type and weight columns, not just percentages
        // in free text or the non-repeatable/repeatable subtotal rows.
        final indicesValid = [
          titleIndex,
          typeIndex,
          weightIndex,
        ].every((index) => index >= 0 && index < cells.length);
        if (global.length != 1 || fields.isNotEmpty || !indicesValid) {
          globalRows.add(null);
          continue;
        }
        final title = _compactText(cells[titleIndex].text);
        final titleKey = _normalize(title);
        final exam = global.single;
        final value = weight(exam.text.trim());
        if (!const {
              'exame global',
              'global exam',
              'exame global global exam',
            }.contains(titleKey) ||
            _normalize(cells[typeIndex].text) != 'eg' ||
            cells[weightIndex].querySelector('span.lbPesoExameGlobal') !=
                exam ||
            value == null ||
            value <= 0 ||
            value > 100) {
          globalRows.add(null);
          continue;
        }
        globalRows.add((title, value, row));
        continue;
      }

      if (fields.isEmpty || titleIndex >= cells.length) continue;
      if (fields.length != 1) {
        return const []; // More than one scheme in this row.
      }
      if (row.querySelector(r'[id$="lbPesoExameGlobal"]') != null) continue;
      final field = fields.single;
      final cell = cells[titleIndex];
      final title = _compactText(cell.querySelector('span')?.text ?? cell.text);
      final value = weight(field.attributes['value']?.trim() ?? '');
      if (title.isEmpty || value == null || value < 0 || value > 100) {
        return const [];
      }
      if (value == 0) continue;
      final key = _normalize(title);
      if (key.isEmpty || !seen.add(key)) return const [];
      courseworkWeight += value;
      allNonRepeatable =
          allNonRepeatable && field.classes.contains('tbPesoNaoRep');
      final term = RegExp(r'^(m[1-9]\d?) nr$').firstMatch(key)?.group(1);
      if (term != null) courseworkTerms[term] = value;
      result.add(component(row, title, value));
    }

    // Keep an already complete coursework scheme. An exam can complete a
    // partial scheme only alongside non-repeatable coursework; if there are
    // repeatable components, EG may replace rather than add to them.
    if (result.isNotEmpty && allNonRepeatable && globalRows.length == 1) {
      final candidate = globalRows.single;
      if (candidate case (final title, final value, final row)) {
        if (courseworkWeight < 99.99 &&
            (courseworkWeight + value - 100).abs() < 0.01 &&
            !seen.contains(_normalize(title)) &&
            courseworkTerms.length == result.length &&
            _matchesFucExamFormula(formula, {
              ...courseworkTerms,
              'eg': value,
            })) {
          result.add(component(row, title, value));
        }
      }
    }
    return result;
  }

  static bool _matchesFucExamFormula(
    String? formula,
    Map<String, double> weights,
  ) {
    // Match the exact additive coefficients on the official fiche. The
    // existence of a separate EG weight does not establish how it is used.
    final text = formula?.trim().toLowerCase() ?? '';
    if (text.isEmpty || text.length > 400) return false;
    final expression = RegExp(r'^cf\s*=\s*(.+)$').firstMatch(text)?.group(1);
    if (expression == null) return false;
    final seen = <String>{};
    final termPattern = RegExp(r'^(m[1-9]\d?|eg)\s*\*\s*(\d(?:[.,]\d{1,6})?)$');
    for (final term in expression.split('+')) {
      final match = termPattern.firstMatch(term.trim());
      if (match == null) return false;
      final name = match.group(1)!;
      final weight = weights[name];
      final factor = double.tryParse(match.group(2)!.replaceAll(',', '.'));
      if (weight == null ||
          factor == null ||
          !seen.add(name) ||
          (factor * 100 - weight).abs() > 0.0001) {
        return false;
      }
    }
    return seen.length == weights.length;
  }

  Element? _editionEvaluation(Document document, EnrollmentSubject course) {
    // Edition identity comes from the authenticated enrolment link; an
    // explicitly different year in the fiche is grounds to refuse the result.
    final requiredYear = _academicYear(course.academicYear);
    if (requiredYear == null) return null;
    final localYear = _academicYear(
      document.querySelector('#UcYearEdition1_lnkYearEdition')?.text,
    );
    if (localYear != null && localYear != requiredYear) return null;
    const labels = {
      'avaliacao',
      'metodo de avaliacao',
      'metodos de avaliacao',
      'tecnicas de avaliacao',
      'metodologia de avaliacao',
      'criterios de avaliacao',
      'elementos de avaliacao',
      'avaliacao da unidade curricular',
    };
    final table = document.querySelector(
      '#ContentPlaceHolderMain_tbComponentesAvaliacao',
    );
    if (table != null && _directRows(table).length <= 50) {
      // The exact authenticated fiche's versioned table identity is stronger
      // than localized heading text or unrelated percentages elsewhere.
      return table;
    }
    final panels = <Element>{};
    for (final section in document.querySelectorAll(
      'h2, h3, h4, h5, legend, th, dt, strong, a[href^="#"]',
    )) {
      if (!labels.contains(_normalize(section.text))) continue;
      final href = section.attributes['href'] ?? '';
      if (RegExp(r'^#[a-zA-Z0-9_-]+$').hasMatch(href)) {
        final target = document.querySelector(href);
        if (target != null) panels.add(target);
        continue;
      }
      // Only a named local section, sibling body, or its own table row
      // belongs to the evaluated section. Never use document.body fallback.
      final parent = section.parent;
      if (parent == null) continue;
      if (const {'section', 'fieldset', 'details'}.contains(parent.localName)) {
        panels.add(parent);
      } else if (section.localName == 'th' && parent.localName == 'tr') {
        panels.add(parent);
      } else if (section.nextElementSibling case final next?) {
        if (const {
          'div',
          'p',
          'table',
          'ul',
          'ol',
          'dd',
        }.contains(next.localName)) {
          panels.add(next);
        }
      }
    }
    if (panels.length != 1) return null;
    return panels.single;
  }

  List<FucProfile> parseFucProfiles(String html, {required String sourceUrl}) {
    final result = <FucProfile>[];
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'codigo uc']);
      if (name.isEmpty && code.isEmpty) continue;
      final year = _value(row, const ['ano letivo', 'ano', 'versao']);
      final id = _value(row, const [
        'id',
        'codigo uc',
      ]).ifEmpty('${_normalize(code.ifEmpty(name))}:${_normalize(year)}');
      result.add(
        FucProfile(
          id: id,
          subjectCode: code,
          subjectName: name.ifEmpty(code),
          academicYear: year,
          responsibleLecturer: _nullable(
            _value(row, const ['docente responsavel', 'responsavel']),
          ),
          lecturers: _splitList(
            _value(row, const ['outros docentes', 'docentes']),
          ),
          workload: _nullable(
            _value(row, const ['carga horaria', 'horas contacto', 'horas']),
          ),
          objectives: _splitList(
            _value(row, const [
              'objetivos',
              'resultados aprendizagem',
              'competencias',
            ]),
          ),
          syllabus: _splitList(
            _value(row, const ['programa', 'conteudos', 'syllabus']),
          ),
          bibliography: _splitList(_value(row, const ['bibliografia'])),
          methodologies: _splitList(
            _value(row, const ['metodologias', 'metodos ensino']),
          ),
          evaluationRules: _splitList(
            _value(row, const [
              'metodo avaliacao',
              'avaliacao',
              'regras avaliacao',
            ]),
          ),
          sourceUrl: sourceUrl,
        ),
      );
    }
    return _requireParsed(_dedupe(result, (item) => item.id), 'FUC details');
  }

  List<PortalNotification> parseNotifications(
    String html, {
    required String sourceUrl,
  }) {
    final result = <PortalNotification>[];
    for (final row in _tableRows(html)) {
      final title = _value(row, const ['assunto', 'titulo', 'notificacao']);
      final message = _value(row, const ['mensagem', 'conteudo', 'texto']);
      if (row.values.every((value) => value.trim().isEmpty)) continue;
      final created = _secondaryDateTime(
        _value(row, const ['data', 'enviado em']),
        _value(row, const ['hora']),
      );
      if ((title.isEmpty && message.isEmpty) || created == null) {
        throw _unverifiedSecondary('notifications');
      }
      final sender = _value(row, const ['remetente', 'emissor', 'de']);
      final id = _value(row, const ['id']).ifEmpty(
        '${created.toIso8601String()}:${_normalize(title.ifEmpty(message))}',
      );
      result.add(
        PortalNotification(
          id: id,
          title: title.ifEmpty('Portal notification'),
          sender: sender,
          createdAt: created,
          message: message,
          attachments: _splitList(_value(row, const ['anexos', 'ficheiros'])),
          sourceUrl: sourceUrl,
        ),
      );
    }
    return _requireParsed(
      _consistentSecondaryRows(
        result,
        (item) => item.id,
        (item) => item.toJson(),
        'notifications',
      ),
      'notifications',
    );
  }

  List<AbsenceSummary> parseAttendanceData(
    dynamic data, {
    required String sourceUrl,
    String? academicYear,
  }) {
    Map<String, dynamic> object(dynamic value) => value is Map
        ? value.map((key, value) => MapEntry(key.toString(), value))
        : <String, dynamic>{};
    const unknownAttendance = IntegrationException(
      integration: 'ISEP Portal',
      code: 'attendance_unverified',
      userMessage:
          'Portal returned incomplete attendance figures. The saved figures were kept.',
      retryable: false,
    );
    List<Map<String, dynamic>> objects(dynamic value) {
      if (value is! List ||
          value.length > 2000 ||
          value.any((item) => item is! Map)) {
        throw unknownAttendance;
      }
      return value.map(object).toList();
    }

    double? numeric(Map<String, dynamic> value, List<String> keys) {
      for (final key in keys) {
        final item = value[key];
        final parsed = item is num
            ? item.toDouble()
            : double.tryParse('${item ?? ''}'.replaceAll(',', '.'));
        if (parsed != null && parsed.isFinite && parsed >= 0) return parsed;
      }
      return null;
    }

    final root = object(data);
    final result = <AbsenceSummary>[];
    final subjectIds = <String>{};
    for (final period in objects(root['PeriodosLetivos'])) {
      final periodName = period['Name']?.toString() ?? '';
      for (final subject in objects(period['UCs'])) {
        final name = subject['Name']?.toString().trim() ?? '';
        if (name.isEmpty || subject['FaltasEmHoras'] is! bool) {
          throw unknownAttendance;
        }
        final measuredInHours = subject['FaltasEmHoras'] == true;
        final lessonTypes = objects(
          subject['TiposAula'] ?? (measuredInHours ? const [] : null),
        );
        if (!measuredInHours && lessonTypes.isEmpty) throw unknownAttendance;
        // CDET is the official group identity. A repeated row is an
        // incomplete/contradictory source, not a second attendance count.
        final groups = <String>{};
        // Legacy rows may omit CDET. Compare their complete payloads without
        // depending on JSON object key order, including nested summaries.
        const equality = DeepCollectionEquality();
        final payloadHasGroup = HashMap<Map<String, dynamic>, bool>(
          equals: equality.equals,
          hashCode: equality.hash,
        );
        for (final type in lessonTypes) {
          final group = '${type['CDET'] ?? ''}'.trim();
          if (group.isNotEmpty && !groups.add(group)) throw unknownAttendance;
          final payload = {...type}..remove('CDET');
          final previousHasGroup = payloadHasGroup[payload];
          // Identical counts are legitimate only when two distinct group
          // identifiers prove these are separate rows.
          if (previousHasGroup != null &&
              (!previousHasGroup || group.isEmpty)) {
            throw unknownAttendance;
          }
          payloadHasGroup[payload] = group.isNotEmpty;
        }
        final edition = '${subject['CDE'] ?? ''}'.trim();
        final subjectId = [
          _normalize(name),
          _normalize(academicYear ?? ''),
          _normalize(periodName),
          if (edition.isNotEmpty) edition,
        ].join(':');
        final editionKey = edition.isNotEmpty
            ? '${_normalize(periodName)}:$edition'
            : subjectId;
        if (!subjectIds.add(editionKey)) throw unknownAttendance;
        double absences;
        double? total;
        if (measuredInHours) {
          absences =
              numeric(object(subject['ResumoFaltas']), const ['Horas']) ??
              (throw unknownAttendance);
          total = numeric(subject, const [
            'HorasPrevistas',
            'TotalHoras',
            'CargaHoraria',
          ]);
        } else {
          absences = 0;
          var planned = 0.0;
          var hasPlanned = true;
          for (final type in lessonTypes) {
            absences +=
                numeric(object(type['ResumoFaltas']), const ['Numero']) ??
                (throw unknownAttendance);
            final typeTotal = numeric(type, const [
              'AulasPrevistas',
              'TotalAulas',
              'NumeroAulasPrevistas',
            ]);
            if (typeTotal != null) {
              planned += typeTotal;
            } else {
              hasPlanned = false;
            }
          }
          total = hasPlanned
              ? planned
              : numeric(subject, const [
                  'AulasPrevistas',
                  'TotalAulas',
                  'NumeroAulasPrevistas',
                ]);
        }
        if (total != null && total < absences) total = null;
        final portions = <AttendanceLessonType, AttendanceByType>{};
        final duplicates = <AttendanceLessonType>{};
        for (final type in lessonTypes) {
          final labels = <AttendanceLessonType>{};
          // The official Ficha do Aluno renders TiposAula[].Id as the
          // column label. CDET identifies the class, not its lesson type.
          final id = type['Id'];
          final identifiedType = switch (id is String
              ? id.trim().toUpperCase()
              : '') {
            'TP' => AttendanceLessonType.theoreticalPractical,
            'PL' => AttendanceLessonType.laboratory,
            'TC' => AttendanceLessonType.field,
            _ => null,
          };
          if (identifiedType != null) labels.add(identifiedType);
          if (id is String &&
              const {
                'T',
                'OT',
                'S',
                'E',
                'O',
              }.contains(id.trim().toUpperCase())) {
            continue; // Known non-capped type cannot be relabelled by an alias.
          }
          for (final field in const [
            'Sigla',
            'Tipo',
            'TipoAula',
            'Name',
            'Descricao',
            'Designacao',
            'Abreviatura',
            'Nome',
            'SiglaTipoAula',
            'TipoAulaSigla',
          ]) {
            final value = type[field];
            final texts = value is Map
                ? [
                    for (final key in const [
                      'Sigla',
                      'Name',
                      'Nome',
                      'Descricao',
                      'Abreviatura',
                    ])
                      value[key],
                  ]
                : [value];
            labels.addAll(
              texts
                  .whereType<String>()
                  .map(_attendanceType)
                  .whereType<AttendanceLessonType>(),
            );
          }
          if (labels.length != 1) continue;
          final lessonType = labels.single;
          if (portions.containsKey(lessonType)) {
            // Different or duplicate Portal rows must not accidentally add
            // two counts or use a denominator from another class group.
            duplicates.add(lessonType);
            continue;
          }
          final summary = object(type['ResumoFaltas']);
          final missed = numeric(summary, const ['Numero']);
          final planned = numeric(type, const [
            'AulasPrevistas',
            'NumeroAulasPrevistas',
          ]);
          portions[lessonType] = AttendanceByType(
            type: lessonType,
            missedClasses: missed != null && missed == missed.roundToDouble()
                ? missed.toInt()
                : null,
            plannedClasses:
                planned != null &&
                    planned > 0 &&
                    planned == planned.roundToDouble() &&
                    (missed == null || planned >= missed)
                ? planned.toInt()
                : null,
            missedHours: numeric(summary, const ['Horas']),
          );
        }
        for (final duplicate in duplicates) {
          portions.remove(duplicate);
        }
        result.add(
          AbsenceSummary(
            id: subjectId,
            subjectName: name,
            subjectCode: subject['CDE']?.toString(),
            absences: absences,
            totalPlannedClasses: total,
            academicYear: academicYear,
            teachingPeriod: periodName,
            byType: [
              for (final type in AttendanceLessonType.values) ?portions[type],
            ],
            measuredInHours: measuredInHours,
            sourceUrl: sourceUrl,
          ),
        );
      }
    }
    return _dedupe(result, (item) => item.id);
  }

  List<AbsenceSummary> parseAbsences(String html, {required String sourceUrl}) {
    final result = <AbsenceSummary>[];
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'codigo uc']);
      final absences = _number(
        _value(row, const [
          'faltas',
          'numero de faltas',
          'n faltas',
          'total faltas',
          'faltas registadas',
          'injustificadas',
        ]),
      );
      final total = _number(
        _value(row, const [
          'aulas previstas',
          'total de aulas',
          'aulas totais',
          'numero de aulas',
          'total aulas',
          'horas previstas',
          'carga horaria',
        ]),
      );
      if ((name.isEmpty && code.isEmpty) || absences == null) continue;
      final academicYear = _nullable(
        _value(row, const ['ano letivo', 'ano academico', 'ano']),
      );
      final identity = [
        _normalize(code.ifEmpty(name)),
        _normalize(academicYear ?? ''),
      ].join(':');
      result.add(
        AbsenceSummary(
          id: identity,
          subjectName: name.ifEmpty(code),
          subjectCode: _nullable(code),
          absences: absences,
          totalPlannedClasses: total,
          excusedAbsences: _number(
            _value(row, const ['faltas justificadas', 'justificadas']),
          ),
          academicYear: academicYear,
          sourceUrl: sourceUrl,
        ),
      );
    }
    final normalized = _normalize(html);
    if (result.isEmpty &&
        (normalized.contains('nao existem faltas') ||
            normalized.contains('sem faltas registadas'))) {
      return const [];
    }
    return _requireParsed(
      _dedupe(result, (item) => item.id),
      'student absences',
    );
  }

  List<SchoolCalendarEntry> parseSchoolCalendar(
    String html, {
    required String sourceUrl,
  }) {
    final result = _schoolCalendarGrid(html, sourceUrl: sourceUrl);
    if (result.isNotEmpty) {
      return _consistentSecondaryRows(
        result,
        (item) => item.id,
        (item) => item.toJson(),
        'school calendar',
      );
    }
    for (final row in _tableRows(html)) {
      final title = _value(row, const [
        'atividade',
        'tipo de atividade',
        'descricao',
        'designacao',
        'evento',
        'periodo letivo',
        'periodo',
      ]);
      final dateRange = _value(row, const ['datas', 'data', 'periodo']);
      final rawStart = _value(row, const ['inicio', 'data inicio', 'de']);
      final rawEnd = _value(row, const ['fim', 'data fim', 'ate', 'termino']);
      final dates = _datesIn(dateRange);
      final start = rawStart.isNotEmpty
          ? _secondaryDateTime(rawStart, '')
          : dates.firstOrNull;
      final end = rawEnd.isNotEmpty
          ? _secondaryDateTime(rawEnd, '')
          : dates.length > 1
          ? dates.last
          : start;
      if (row.values.every((value) => value.trim().isEmpty)) continue;
      if (title.isEmpty ||
          start == null ||
          end == null ||
          end.isBefore(start)) {
        throw _unverifiedSecondary('school calendar');
      }
      final category = _nullable(
        _value(row, const ['tipo', 'categoria', 'fase']),
      );
      final academicYear = _nullable(
        _value(row, const ['ano letivo', 'ano academico']),
      );
      final id = [
        _normalize(title),
        start.toIso8601String(),
        end.toIso8601String(),
      ].join(':');
      result.add(
        SchoolCalendarEntry(
          id: id,
          title: title,
          start: start,
          end: end,
          sourceUrl: sourceUrl,
          category: category,
          academicYear: academicYear,
        ),
      );
    }
    return _requireParsed(
      _consistentSecondaryRows(
        result,
        (item) => item.id,
        (item) => item.toJson(),
        'school calendar',
      ),
      'school calendar',
    );
  }

  static List<SchoolCalendarEntry> _schoolCalendarGrid(
    String html, {
    required String sourceUrl,
  }) {
    final document = html_parser.parse(html);
    final result = <SchoolCalendarEntry>[];
    for (final table in document.querySelectorAll('table')) {
      final rows = _directRows(table);
      var headerIndex = -1;
      for (var index = 0; index < rows.length && index < 6; index++) {
        final headers = _directCells(
          rows[index],
        ).map((cell) => _normalize(cell.text)).toList();
        if (headers.length >= 3 &&
            headers[1] == 'data inicio' &&
            headers[2] == 'data fim') {
          headerIndex = index;
          break;
        }
      }
      if (headerIndex < 0) continue;
      if (rows.length - headerIndex > 200) {
        throw _unverifiedSecondary('school calendar');
      }
      final previous = table.previousElementSibling;
      final heading =
          previous != null &&
              const {
                'h1',
                'h2',
                'h3',
                'h4',
                'h5',
                'h6',
              }.contains(previous.localName)
          ? previous.text
          : '';
      final caption = table.children
          .where((child) => child.localName == 'caption')
          .firstOrNull
          ?.text;
      final tableTerms = [
        heading,
        caption ?? '',
        table.attributes['aria-label'] ?? '',
        for (final row in rows.take(headerIndex))
          if (_directCells(row).length == 1) row.text,
      ].map(_teachingTerm).whereType<int>().toSet();
      int? sectionTerm = tableTerms.length == 1 ? tableTerms.single : null;
      String? currentTitle;
      var continuations = 0;
      for (final row in rows.skip(headerIndex + 1)) {
        final cells = _directCells(row).toList();
        if (cells.every((cell) => cell.text.trim().isEmpty)) continue;
        if (cells.length == 1) {
          if (continuations != 0) throw _unverifiedSecondary('school calendar');
          sectionTerm = _teachingTerm(cells.single.text);
          currentTitle = null;
          continue;
        }
        if (cells.length < 2 || cells.length > 3) {
          throw _unverifiedSecondary('school calendar');
        }
        late final String startText;
        late final String endText;
        if (cells.length == 3) {
          if (continuations != 0) throw _unverifiedSecondary('school calendar');
          final span = cells[0].attributes['rowspan'];
          final count = span == null ? 1 : int.tryParse(span);
          if (count == null || count < 1 || count > 200) {
            throw _unverifiedSecondary('school calendar');
          }
          continuations = count - 1;
          currentTitle = _compactText(cells[0].text);
          startText = _compactText(cells[1].text);
          endText = _compactText(cells[2].text);
        } else {
          if (continuations <= 0) throw _unverifiedSecondary('school calendar');
          continuations--;
          startText = _compactText(cells[0].text);
          endText = _compactText(cells[1].text);
        }
        final start = _secondaryDateTime(startText, '');
        final end = _secondaryDateTime(endText, '');
        if (currentTitle == null ||
            currentTitle.isEmpty ||
            start == null ||
            end == null ||
            end.isBefore(start)) {
          throw _unverifiedSecondary('school calendar');
        }
        final id = [
          _normalize(currentTitle),
          start.toIso8601String(),
          end.toIso8601String(),
        ].join(':');
        result.add(
          SchoolCalendarEntry(
            id: id,
            title: currentTitle,
            category: sectionTerm == null || _teachingTerm(currentTitle) != null
                ? null
                : 'Semestre $sectionTerm',
            start: start,
            end: end,
            sourceUrl: sourceUrl,
          ),
        );
      }
      if (continuations != 0) throw _unverifiedSecondary('school calendar');
    }
    return result;
  }

  List<OfficialLessonSummary> parseLessonSummaries(
    String html, {
    required String sourceUrl,
  }) {
    final result = <OfficialLessonSummary>[];
    for (final row in _tableRows(html)) {
      final name = _value(row, const [
        'unidade curricular',
        'disciplina',
        'uc',
      ]);
      final code = _value(row, const ['codigo', 'sigla', 'codigo uc']);
      final text = _value(row, const ['sumario', 'conteudo', 'descricao']);
      if (row.values.every((value) => value.trim().isEmpty)) continue;
      final date = _secondaryDateTime(
        _value(row, const ['data', 'dia']),
        _value(row, const ['hora', 'inicio']),
      );
      if ((name.isEmpty && code.isEmpty) || text.isEmpty || date == null) {
        throw _unverifiedSecondary('lesson summaries');
      }
      final id = _value(row, const [
        'id',
      ]).ifEmpty('${_normalize(code.ifEmpty(name))}:${date.toIso8601String()}');
      result.add(
        OfficialLessonSummary(
          id: id,
          subjectCode: code,
          subjectName: name.ifEmpty(code),
          date: date,
          text: text,
          className: _nullable(_value(row, const ['turma', 'classe'])),
          lessonType: _nullable(_value(row, const ['tipo', 'tipo aula'])),
          lecturer: _nullable(_value(row, const ['docente', 'professor'])),
          sourceUrl: sourceUrl,
        ),
      );
    }
    return _requireParsed(
      _consistentSecondaryRows(
        result,
        (item) => item.id,
        (item) => item.toJson(),
        'lesson summaries',
      ),
      'lesson summaries',
    );
  }

  List<TuitionCharge> parseTuitionCharges(
    String html, {
    required String sourceUrl,
  }) {
    final document = html_parser.parse(html);
    final result = _paymentPlanCharges(document, sourceUrl: sourceUrl);
    for (final table in document.querySelectorAll('#tbPlanoPagamentosTotal')) {
      table.remove();
    }
    for (final row in _tableRows(document.outerHtml)) {
      final title = _value(row, const [
        'artigo(s)',
        'tipo',
        'descricao',
        'designacao',
        'rubrica',
        'servico',
        'encargo',
      ]);
      final academicYear = _nullable(
        _value(row, const ['ano letivo', 'ano academico', 'ano']),
      );
      final installment = _nullable(
        _value(row, const [
          'prestacao',
          'parcela',
          'numero prestacao',
          'n prestacao',
        ]),
      );
      final rawDue = _value(row, const [
        'data limite',
        'data vencimento',
        'vencimento',
        'prazo pagamento',
        'limite pagamento',
      ]);
      final dueAt = _secondaryDateTime(
        rawDue,
        _value(row, const ['hora limite', 'hora vencimento']),
      );
      final status = _paymentState(
        _value(row, const ['estado', 'situacao', 'status']),
      );
      final amount = _money(
        _value(row, const [
          'valor doc.',
          'valor a pagar',
          'montante',
          'valor',
          'total',
        ]),
      );
      final rawOutstanding = _value(row, const [
        'valor pendente',
        'em divida',
        'valor em divida',
        'por pagar',
        'saldo',
        'restante',
      ]);
      final outstanding = _money(rawOutstanding);
      final rawReference = _value(row, const [
        'referencia multibanco',
        'referencia pagamento',
        'referencia',
      ]);
      final lateInterest = _value(row, const [
        'juros mora',
        'juros',
        'mora',
        'em atraso',
      ]);
      final rawPaidDate = _value(row, const [
        'data pagamento',
        'pago em',
        'data liquidacao',
        'liquidado em',
      ]);
      final rawPaidTime = _value(row, const [
        'hora pagamento',
        'hora liquidacao',
      ]);
      final paidAt = _secondaryDateTime(rawPaidDate, rawPaidTime);
      if (row.values.every((value) => value.trim().isEmpty)) continue;
      if (title.isEmpty ||
          (rawDue.isNotEmpty && dueAt == null) ||
          (rawOutstanding.isNotEmpty &&
              (outstanding == null || !outstanding.isFinite)) ||
          ((rawPaidDate.isNotEmpty || rawPaidTime.isNotEmpty) &&
              paidAt == null) ||
          (status == TuitionPaymentState.paid &&
              outstanding != null &&
              outstanding > 0)) {
        throw _unverifiedSecondary('tuition and payments');
      }
      final explicitId = _value(row, const [
        'nº documento',
        'id pagamento',
        'id cobranca',
        'id',
        'numero documento',
        'documento',
      ]);
      final compactRef = rawReference.replaceAll(RegExp(r'\s+'), '');
      final containsReference =
          compactRef.length > 4 &&
          [title, academicYear ?? '', installment ?? ''].any(
            (value) =>
                value.replaceAll(RegExp(r'\s+'), '').contains(compactRef),
          );
      if (containsReference) throw _unverifiedSecondary('tuition and payments');
      final compactId = explicitId.replaceAll(RegExp(r'\s+'), '');
      final safeExplicitId =
          compactRef.isNotEmpty &&
              (compactId == compactRef ||
                  (compactRef.length > 4 && compactId.contains(compactRef)))
          ? ''
          : explicitId;
      final id = safeExplicitId.ifEmpty(
        _financialIdentity(
          title: title,
          academicYear: academicYear,
          installment: installment,
        ),
      );
      result.add(
        TuitionCharge(
          id: id,
          title: title.ifEmpty('Portal charge'),
          state: status,
          sourceUrl: sourceUrl,
          academicYear: academicYear,
          installment: installment,
          amount: amount,
          outstandingAmount: outstanding,
          dueAt: dueAt,
          paidAt: paidAt,
          hasLateInterest:
              (_money(lateInterest) ?? 0) > 0 ||
              const {
                'sim',
                'em atraso',
                'atraso',
              }.contains(_normalize(lateInterest)),
          paymentReferenceAvailable: rawReference.isNotEmpty,
          paymentReferenceHint: _maskedReference(rawReference),
        ),
      );
    }
    final deduped = _consistentSecondaryRows(
      result,
      (item) => item.id,
      (item) => item.toJson(),
      'tuition and payments',
    );
    final values = <TuitionCharge>[];
    final mergedDocuments = <String>{};
    for (final plan in deduped.where((item) => item.id.startsWith('plan:'))) {
      final matches = deduped
          .where(
            (doc) =>
                !doc.id.startsWith('plan:') &&
                doc.dueAt != null &&
                plan.dueAt != null &&
                _sameCalendarDay(doc.dueAt!, plan.dueAt!) &&
                doc.amount != null &&
                plan.amount != null &&
                (doc.amount! - plan.amount!).abs() < 0.01,
          )
          .toList();
      final explicit = deduped
          .where(
            (doc) =>
                !doc.id.startsWith('plan:') &&
                doc.installment != null &&
                plan.installment != null &&
                _normalize(doc.installment!) == _normalize(plan.installment!) &&
                _normalize(doc.title).contains('propina'),
          )
          .toList();
      if (explicit.length > 1 ||
          (explicit.isNotEmpty && !matches.contains(explicit.single)) ||
          (matches.isNotEmpty && explicit.isEmpty)) {
        // Equal dates and amounts alone do not prove identity. Conversely,
        // matching tuition/instalment labels with disagreeing date or amount
        // could be an edited charge, or a different academic year. Without
        // unambiguous evidence, keep the saved cache rather than count both.
        throw _unverifiedSecondary('tuition and payments');
      }
      if (explicit.isEmpty) {
        values.add(plan);
        continue;
      }
      final doc = explicit.single;
      if (!mergedDocuments.add(doc.id) ||
          (doc.outstandingAmount != null &&
              plan.outstandingAmount != null &&
              (doc.outstandingAmount! - plan.outstandingAmount!).abs() >=
                  0.01) ||
          (doc.state != TuitionPaymentState.unknown &&
              plan.state != TuitionPaymentState.unknown &&
              doc.state != plan.state)) {
        throw _unverifiedSecondary('tuition and payments');
      }
      values.add(
        TuitionCharge(
          id: plan.id,
          title: plan.title,
          installment: plan.installment,
          sourceUrl: plan.sourceUrl,
          academicYear: doc.academicYear,
          amount: plan.amount,
          dueAt: plan.dueAt,
          state: doc.state == TuitionPaymentState.unknown
              ? plan.state
              : doc.state,
          outstandingAmount: doc.outstandingAmount ?? plan.outstandingAmount,
          paidAt: doc.paidAt ?? plan.paidAt,
          hasLateInterest: doc.hasLateInterest || plan.hasLateInterest,
          paymentReferenceAvailable: doc.paymentReferenceAvailable,
          paymentReferenceHint: doc.paymentReferenceHint,
        ),
      );
    }
    values.addAll(
      deduped.where(
        (item) =>
            !item.id.startsWith('plan:') && !mergedDocuments.contains(item.id),
      ),
    );
    if (values.isNotEmpty) return values;
    // A message about currently outstanding debt does not prove that the
    // installment plan or paid history is empty. Require a verified grid.
    return _requireParsed(values, 'tuition and payments');
  }

  static List<TuitionCharge> _paymentPlanCharges(
    Document document, {
    required String sourceUrl,
  }) {
    final table = document.querySelector('#tbPlanoPagamentosTotal');
    if (table == null) return <TuitionCharge>[];
    final rows = _directRows(table);
    if (rows.length < 2 || rows.length > 100) {
      throw _unverifiedSecondary('tuition and payments');
    }
    final headers = _directCells(
      rows.first,
    ).map((cell) => _normalize(cell.text)).toList();
    if (headers.length < 8 ||
        headers[1] != 'prestacao' ||
        headers[2] != 'acumulado' ||
        headers[3] != 'data limite' ||
        headers[4] != 'data pagamento' ||
        headers[5] != 'propina paga' ||
        headers[6] != 'juros de mora pago' ||
        headers[7] != 'em divida') {
      throw _unverifiedSecondary('tuition and payments');
    }
    final result = <TuitionCharge>[];
    for (final row in rows.skip(1)) {
      final cells = _directCells(row).toList();
      if (cells.every((cell) => cell.text.trim().isEmpty)) continue;
      if (cells.length < 8) throw _unverifiedSecondary('tuition and payments');
      String cell(int index) =>
          cells[index].text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final installment = cell(0);
      final amount = _money(cell(1));
      final dueAt = _secondaryDateTime(cell(3), '');
      final paidAt = _secondaryDateTime(cell(4), '');
      final paidAmount = _money(cell(5));
      final outstanding = _money(cell(7));
      if (installment.isEmpty ||
          amount == null ||
          amount < 0 ||
          dueAt == null ||
          (cell(4).isNotEmpty && paidAt == null) ||
          (cell(5).isNotEmpty && (paidAmount == null || paidAmount < 0)) ||
          (cell(7).isNotEmpty && (outstanding == null || outstanding < 0))) {
        throw const IntegrationException(
          integration: 'ISEP Portal',
          code: 'portal_layout_changed',
          userMessage:
              'ISEP Portal payment-plan format was not recognized. No partial data was saved.',
          retryable: false,
        );
      }
      final paid = paidAmount != null && paidAmount + 0.001 >= amount;
      if (paid && outstanding != null && outstanding > 0) {
        throw _unverifiedSecondary('tuition and payments');
      }
      final state = paid
          ? TuitionPaymentState.paid
          : paidAmount != null && paidAmount > 0
          ? TuitionPaymentState.partial
          : paidAt != null
          ? TuitionPaymentState.unknown
          : TuitionPaymentState.pending;
      result.add(
        TuitionCharge(
          // Installment labels are unique within the Portal payment plan. Keep
          // the identity stable if ISEP changes a due date after publication.
          id: 'plan:${_normalize(installment)}',
          title: installment,
          state: state,
          sourceUrl: sourceUrl,
          installment: installment,
          amount: amount,
          outstandingAmount: outstanding != null && outstanding > 0
              ? outstanding
              : state == TuitionPaymentState.partial && paidAmount != null
              ? amount - paidAmount
              : null,
          dueAt: dueAt,
          paidAt: paidAt,
        ),
      );
    }
    if (result.isEmpty) throw _unverifiedSecondary('tuition and payments');
    return _consistentSecondaryRows(
      result,
      (item) => item.id,
      (item) => item.toJson(),
      'tuition and payments',
    );
  }

  static bool _sameCalendarDay(DateTime left, DateTime right) =>
      left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;

  static List<Map<String, String>> _tableRows(String html) {
    final document = html_parser.parse(html);
    for (final node in document.querySelectorAll(
      'script,style,noscript,template',
    )) {
      node.remove();
    }
    final result = <Map<String, String>>[];
    for (final table in document.querySelectorAll('table')) {
      final rows = table.querySelectorAll('tr').where((row) {
        Element? parent = row.parent;
        while (parent != null && parent.localName != 'table') {
          parent = parent.parent;
        }
        return parent == table;
      }).toList();
      if (rows.length < 2) continue;
      final headerIndex = _headerRowIndex(rows);
      var headers = rows[headerIndex].children
          .where((cell) => cell.localName == 'th' || cell.localName == 'td')
          .map((cell) => _normalize(cell.text))
          .toList();
      if (headers.every((value) => value.isEmpty)) continue;
      for (final row in rows.skip(headerIndex + 1)) {
        final cells = row.children
            .where((cell) => cell.localName == 'td')
            .toList();
        if (cells.any((cell) => cell.querySelector('table') != null)) continue;
        if (cells.isEmpty) continue;
        if (cells.length > headers.length) {
          headers = [
            ...headers,
            for (var i = headers.length; i < cells.length; i++) 'column$i',
          ];
        }
        result.add({
          for (var i = 0; i < cells.length; i++)
            headers[i]: cells[i].text.replaceAll(RegExp(r'\s+'), ' ').trim(),
        });
      }
    }
    return result;
  }

  static int _headerRowIndex(List<Element> rows) {
    const headerWords = [
      'unidade curricular',
      'disciplina',
      'codigo',
      'sigla',
      'classificacao',
      'nota',
      'resultado',
      'ects',
      'creditos',
      'ano letivo',
      'estado',
      'situacao',
      'data',
      'hora',
      'inicio',
      'fim',
      'sala',
      'docente',
      'valor',
      'montante',
      'vencimento',
      'pagamento',
      'descricao',
      'faltas',
      'aulas previstas',
      'atividade',
      'periodo',
    ];
    var bestIndex = 0;
    var bestScore = -1;
    for (var index = 0; index < rows.length && index < 8; index++) {
      final cells = rows[index].children
          .where((cell) => cell.localName == 'th' || cell.localName == 'td')
          .toList();
      if (cells.isEmpty) continue;
      final score = cells.fold<int>(
        0,
        (sum, cell) =>
            sum +
            (headerWords.any(_normalize(cell.text).contains) ? 1 : 0) +
            (cell.localName == 'th' ? 1 : 0),
      );
      if (score > bestScore) {
        bestScore = score;
        bestIndex = index;
      }
    }
    return bestIndex;
  }

  static String _value(Map<String, String> row, List<String> aliases) {
    for (final alias in aliases.map(_normalize)) {
      for (final entry in row.entries) {
        if (entry.key == alias) {
          return entry.value.trim();
        }
      }
    }
    return '';
  }

  static DateTime? _dateTime(String date, String time) {
    var normalizedDate = date.trim();
    var normalizedTime = time.trim();
    if (normalizedTime.isEmpty) {
      final combined = RegExp(
        r'^([0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{2}/[0-9]{2}/[0-9]{4})[ T]([0-9]{2}:[0-9]{2})$',
      ).firstMatch(normalizedDate);
      if (combined != null) {
        normalizedDate = combined.group(1)!;
        normalizedTime = combined.group(2)!;
      }
    }
    if (normalizedTime.isEmpty) normalizedTime = '00:00';
    for (final pattern in const [
      'dd/MM/yyyy HH:mm',
      'dd-MM-yyyy HH:mm',
      'yyyy-MM-dd HH:mm',
    ]) {
      try {
        return DateFormat(
          pattern,
        ).parseStrict('$normalizedDate $normalizedTime');
      } on FormatException {
        // Try next known portal representation.
      }
    }
    return DateTime.tryParse(
      '$normalizedDate ${normalizedTime.isEmpty ? '00:00' : normalizedTime}',
    );
  }

  static IntegrationException _unverifiedSecondary(
    String feature,
  ) => IntegrationException(
    integration: 'ISEP Portal',
    code: 'portal_layout_changed',
    userMessage:
        'ISEP Portal could not confirm $feature. No partial data was saved.',
    retryable: false,
  );

  static DateTime? _secondaryDateTime(String date, String time) {
    final value = [
      date.trim(),
      time.trim(),
    ].where((v) => v.isNotEmpty).join(' ');
    final normalized = value.replaceFirst('T', ' ');
    for (final datePattern in const [
      'dd/MM/yyyy',
      'dd-MM-yyyy',
      'yyyy-MM-dd',
    ]) {
      for (final suffix in const ['', ' HH:mm', ' HH:mm:ss']) {
        try {
          return DateFormat('$datePattern$suffix').parseStrict(normalized);
        } on FormatException {
          // A DateTime.tryParse fallback would roll invalid dates into next
          // month, silently inventing a deadline.
        }
      }
    }
    return null;
  }

  static List<T> _consistentSecondaryRows<T>(
    Iterable<T> rows,
    String Function(T) key,
    Map<String, dynamic> Function(T) payload,
    String feature,
  ) {
    final values = <String, T>{};
    for (final row in rows) {
      final id = key(row);
      final previous = values[id];
      if (previous != null &&
          jsonEncode(payload(previous)) != jsonEncode(payload(row))) {
        throw _unverifiedSecondary(feature);
      }
      values[id] = row;
    }
    return values.values.toList();
  }

  static List<DateTime> _datesIn(String value) {
    final result = <DateTime>[];
    for (final match in RegExp(
      r'\b(\d{1,2})[/-](\d{1,2})[/-](\d{4})\b',
    ).allMatches(value)) {
      final day = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      final year = int.parse(match.group(3)!);
      final parsed = _secondaryDateTime(
        '$year-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
        '',
      );
      if (parsed == null) throw _unverifiedSecondary('school calendar');
      result.add(parsed);
    }
    return result;
  }

  static double? _number(String value) =>
      double.tryParse(value.replaceAll('%', '').replaceAll(',', '.').trim());

  static double? _money(String value) {
    var compact = value
        .replaceAll(RegExp(r'€|\bEUR\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), '');
    if (RegExp(r'^-?\d{1,3}(?:\.\d{3})+(?:,\d{1,2})?$').hasMatch(compact)) {
      compact = compact.replaceAll('.', '').replaceAll(',', '.');
    } else if (RegExp(r'^-?\d+(?:,\d{1,2})?$').hasMatch(compact)) {
      compact = compact.replaceAll(',', '.');
    } else if (!RegExp(r'^-?\d+\.\d{1,2}$').hasMatch(compact)) {
      return null;
    }
    return double.tryParse(compact);
  }

  static TuitionPaymentState _paymentState(String value) {
    final normalized = _normalize(value);
    if (const {
      'anulado',
      'anulada',
      'cancelado',
      'cancelada',
    }.contains(normalized)) {
      return TuitionPaymentState.cancelled;
    }
    if (const {
      'em atraso',
      'atrasado',
      'atrasada',
      'vencido',
      'vencida',
      'pagamento em atraso',
      'pagamento vencido',
    }.contains(normalized)) {
      return TuitionPaymentState.overdue;
    }
    if (const {
      'parcial',
      'pagamento parcial',
      'parcialmente pago',
      'parcialmente paga',
      'pago parcialmente',
      'paga parcialmente',
      'parcialmente liquidado',
      'parcialmente liquidada',
    }.contains(normalized)) {
      return TuitionPaymentState.partial;
    }
    if (const {
      'pendente',
      'pagamento pendente',
      'aberto',
      'aberta',
      'por pagar',
      'nao pago',
      'nao paga',
      'nao liquidado',
      'nao liquidada',
      'nao regularizado',
      'nao regularizada',
      'por liquidar',
    }.contains(normalized)) {
      return TuitionPaymentState.pending;
    }
    if (const {
      'pago',
      'paga',
      'liquidado',
      'liquidada',
      'regularizado',
      'regularizada',
      'pagamento efetuado',
      'pagamento confirmado',
    }.contains(normalized)) {
      return TuitionPaymentState.paid;
    }
    return TuitionPaymentState.unknown;
  }

  static String _financialIdentity({
    required String title,
    required String? academicYear,
    required String? installment,
  }) => [
    _normalize(title),
    _normalize(academicYear ?? ''),
    _normalize(installment ?? 'single'),
  ].join(':');

  static String? _maskedReference(String value) {
    final compact = value.replaceAll(RegExp(r'\s+'), '');
    // Never expose the entire value when a malformed short reference arrives.
    if (!RegExp(r'^\d{5,}$').hasMatch(compact)) return null;
    return '•••• ${compact.substring(compact.length - 4)}';
  }

  static List<String> _splitList(String value) => value
      .split(RegExp(r'(?:\r?\n|;|\s[•·]\s)'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();

  static double? _percent(String value) {
    final parsed = _number(value);
    if (parsed == null) return null;
    return value.contains('%') || parsed > 1 ? parsed / 100 : parsed;
  }

  static ExamRegistrationState _registrationState(String value) {
    final normalized = _normalize(value);
    // Only explicit status phrases, never statements such as "não validada",
    // "inscrição bloqueada" or "inscrito?" as positive proof of registration.
    // Question marks in the original text are meaningful uncertainty.
    if (value.contains('?')) return ExamRegistrationState.unknown;
    if (RegExp(
      r'^(?:inscricao )?(?:nao inscrit[oa]|nao efetuad[oa]|por efetuar)$',
    ).hasMatch(normalized)) {
      return ExamRegistrationState.notRegistered;
    }
    if (RegExp(
      r'^(?:inscricao )?(?:inscrit[oa]|efetuad[oa]|validad[oa]|confirmad[oa])$',
    ).hasMatch(normalized)) {
      return ExamRegistrationState.registered;
    }
    if (RegExp(r'^(?:inscricoes? )?encerrad[oa]s?$').hasMatch(normalized)) {
      return ExamRegistrationState.registrationClosed;
    }
    if (RegExp(
      r'^(?:inscricoes? )?(?:abert[oa]s?|disponive[li]s?|inscrever)$',
    ).hasMatch(normalized)) {
      return ExamRegistrationState.registrationAvailable;
    }
    if (RegExp(
      r'^(?:exame )?(?:agendad[oa]|marcad[oa])$',
    ).hasMatch(normalized)) {
      return ExamRegistrationState.scheduled;
    }
    return ExamRegistrationState.unknown;
  }

  static List<T> _requireParsed<T>(List<T> values, String feature) {
    if (values.isNotEmpty) return values;
    throw IntegrationException(
      integration: 'ISEP Portal',
      code: 'portal_layout_changed',
      userMessage:
          'ISEP Portal $feature page format was not recognized. No partial data was saved.',
      retryable: false,
    );
  }

  static List<T> _dedupe<T>(Iterable<T> values, String Function(T) keyOf) {
    final seen = <String>{};
    return values.where((value) => seen.add(keyOf(value))).toList();
  }

  static bool _looksLikeHeader(String value) {
    final normalized = _normalize(value);
    return normalized == 'unidade curricular' || normalized == 'disciplina';
  }
}

String _normalize(String value) => SubjectMapper.normalize(value);
String? _nullable(String value) => value.trim().isEmpty ? null : value.trim();

AttendanceLessonType? _attendanceType(String? value) {
  final text = _normalize(value ?? '')
      .replaceAll(
        RegExp(
          r'\b(cancelada|cancelado|cancelled|anulada|anulado|reposicao|makeup)\b',
        ),
        '',
      )
      .trim();
  return switch (text) {
    'tp' ||
    'teorico pratica' ||
    'teorico praticas' ||
    'teorica pratica' ||
    'teoricas praticas' => AttendanceLessonType.theoreticalPractical,
    'pl' ||
    'pratica laboratorial' ||
    'praticas laboratoriais' ||
    'laboratorial' ||
    'laboratoriais' => AttendanceLessonType.laboratory,
    'tc' ||
    'campo' ||
    'aula de campo' ||
    'aulas de campo' ||
    'trabalho de campo' => AttendanceLessonType.field,
    _ => null,
  };
}

bool _knownNonAttendanceType(String? value) => const {
  't',
  'teorica',
  'teoricas',
  'teorico',
  'teoricos',
  'ot',
  'orientacao tutorial',
  's',
  'seminario',
  'seminarios',
  'e',
  'estagio',
  'o',
  'outra',
  'outras',
  'outro',
  'outros',
}.contains(_normalize(value ?? ''));

bool _cancelledLesson(String label) => RegExp(
  r'\b(cancelada|cancelado|cancelled|anulada|anulado)\b',
).hasMatch(_normalize(label));

Uri? _timetableEdition(Uri base, String? raw) => portalCoursePage(base, raw);

int? _academicYear(String? value) {
  final match = RegExp(
    r'\b(20\d{2})\s*[/–-]\s*(20\d{2}|\d{2})\b',
  ).firstMatch(value ?? '');
  if (match == null) return null;
  final first = int.parse(match.group(1)!);
  final last = int.parse(match.group(2)!);
  return last == first + 1 || last == (first + 1) % 100 ? first : null;
}

int? _semesterEnvelope(String value) {
  final label = _normalize(value);
  // Match a complete semester label, never "exames do 1.º semestre".
  if (!RegExp(
    r'^(?:[12]\s*(?:o\s*)?semestre|semestre\s*[12]|(?:primeiro|segundo) semestre|(?:first|second) semester)$',
  ).hasMatch(label)) {
    return null;
  }
  return _teachingTerm(label);
}

int? _teachingTerm(String? value) {
  final text = _normalize(value ?? '');
  final forward = RegExp(r'\b([12])\s*(?:o\s*)?semestre\b').firstMatch(text);
  final reverse = RegExp(r'\bsemestre\s*([12])\b').firstMatch(text);
  final first = RegExp(
    r'\b(primeiro semestre|first semester)\b',
  ).hasMatch(text);
  final second = RegExp(
    r'\b(segundo semestre|second semester)\b',
  ).hasMatch(text);
  if (first != second) return first ? 1 : 2;
  final ordinal = forward?.group(1) ?? reverse?.group(1);
  if (ordinal != null) return int.tryParse(ordinal);
  return switch (text) {
    'first semester' || 'primeiro semestre' || '1' => 1,
    'second semester' || 'segundo semestre' || '2' => 2,
    _ => null,
  };
}

extension on String {
  String ifEmpty(String fallback) => trim().isEmpty ? fallback : trim();
}
