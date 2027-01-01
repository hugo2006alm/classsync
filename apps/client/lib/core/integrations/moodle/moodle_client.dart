import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html_parser;

import '../../../domain/academic/academic_hub_models.dart';
import '../../../domain/academic/academic_user_intent.dart';
import '../bounded_response.dart';
import '../integration_exception.dart';

class MoodleAssignment {
  const MoodleAssignment({
    required this.externalId,
    required this.courseId,
    required this.name,
    required this.dueAt,
    required this.url,
    this.submissionState,
    this.moduleId,
    this.mark,
    this.markChecked = false,
    this.modifiedAt,
  });

  final String externalId;
  final String courseId;
  final String name;
  final DateTime dueAt;
  final String url;
  final String? submissionState;
  final String? moduleId;
  final MoodleAssignmentMark? mark;
  final bool markChecked;
  final DateTime? modifiedAt;

  MoodleAssignment copyWith({
    String? submissionState,
    MoodleAssignmentMark? mark,
    bool markChecked = false,
  }) => MoodleAssignment(
    externalId: externalId,
    courseId: courseId,
    name: name,
    dueAt: dueAt,
    url: url,
    submissionState: submissionState ?? this.submissionState,
    moduleId: moduleId,
    mark: markChecked ? mark : this.mark,
    markChecked: markChecked || this.markChecked,
    modifiedAt: modifiedAt,
  );
}

/// The score stays on its assignment; Moodle grade item names are display
/// labels, not identifiers. Numeric marks retain Moodle's actual scale.
class MoodleAssignmentMark {
  const MoodleAssignmentMark({required this.value, required this.maximum});
  final double value;
  final double maximum;
  Map<String, double> toJson() => {'value': value, 'maximum': maximum};
  static MoodleAssignmentMark? fromJson(Object? json) {
    if (json is! Map) return null;
    final value = json['value'], maximum = json['maximum'];
    if (value is! num ||
        maximum is! num ||
        !value.isFinite ||
        !maximum.isFinite ||
        maximum <= 0 ||
        value < 0 ||
        value > maximum) {
      return null;
    }
    return MoodleAssignmentMark(
      value: value.toDouble(),
      maximum: maximum.toDouble(),
    );
  }
}

/// Process-local source evidence obtained from the authenticated site-info
/// and complete enrolled-course response, never from a cached course title,
/// username or display name. No provider identity or token is serialized.
class MoodleVerifiedEnrollment {
  MoodleVerifiedEnrollment._({
    required String token,
    required String userId,
    required Iterable<MoodleCourse> courses,
    required Iterable<MoodleAssignment> assignments,
  }) : _tokenFingerprint = sha256.convert(utf8.encode(token)).toString(),
       _userId = userId,
       _courses = Set.unmodifiable(courses.map((course) => course.externalId)),
       _assignments = Map.unmodifiable({
         for (final assignment in assignments)
           (assignment.courseId, assignment.externalId): assignment.moduleId,
       });
  final String _tokenFingerprint, _userId;
  final Set<String> _courses;
  final Map<(String, String), String?> _assignments;
  static final _site = Uri.parse('https://moodle.isep.ipp.pt');

  bool matchesToken(String? currentToken) =>
      currentToken != null &&
      currentToken.isNotEmpty &&
      sha256.convert(utf8.encode(currentToken)).toString() == _tokenFingerprint;

  AcademicScopedTarget? courseTarget({
    required AcademicOverlayIdentity account,
    required String? currentToken,
    required String courseId,
  }) {
    if (!matchesToken(currentToken) || !_courses.contains(courseId)) {
      return null;
    }
    return account.moodleCourse(
      site: _site,
      verifiedUserId: _userId,
      courseId: courseId,
    );
  }

  AcademicScopedTarget? assignmentTarget({
    required AcademicOverlayIdentity account,
    required String? currentToken,
    required String courseId,
    required String assignmentId,
    String? moduleId,
  }) {
    final pair = (courseId, assignmentId);
    if (!matchesToken(currentToken) ||
        !_courses.contains(courseId) ||
        !_assignments.containsKey(pair)) {
      return null;
    }
    final verifiedModule = _assignments[pair];
    if (verifiedModule != null &&
        moduleId != null &&
        verifiedModule != moduleId) {
      return null;
    }
    return account.moodleAssignment(
      site: _site,
      verifiedUserId: _userId,
      courseId: courseId,
      assignmentId: assignmentId,
    );
  }
}

class MoodleSyncBundle {
  const MoodleSyncBundle({
    required this.courses,
    required this.assignments,
    required this.announcements,
    this.announcementsVerified = true,
    this.assignmentsVerified = true,
    this.assignmentSnapshotComplete = false,
    this.authenticationFailure,
    this.verifiedEnrollment,
  });

  final List<MoodleCourse> courses;
  final List<MoodleAssignment> assignments;
  final List<MoodleAnnouncement> announcements;
  final bool announcementsVerified;
  final bool assignmentsVerified;

  /// True only when the entire bounded primary assignment list was returned.
  /// Optional grade/submission evidence may be unavailable.
  final bool assignmentSnapshotComplete;
  final IntegrationException? authenticationFailure;

  /// Optional in synthetic/legacy adapters. Never accept a cache-only bundle
  /// as evidence of a scoped user choice.
  final MoodleVerifiedEnrollment? verifiedEnrollment;
}

class MoodleClient {
  static const mobileService = 'moodle_mobile_app';
  static const _gradeItemsFunction = 'gradereport_user_get_grade_items';
  static const _invalidAssignmentSnapshot = IntegrationException(
    integration: 'Moodle',
    code: 'invalid_assignments_response',
    userMessage:
        'Moodle did not confirm the assignment list. Your saved deadlines were kept.',
    retryable: false,
  );

  MoodleClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://moodle.isep.ipp.pt',
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
              sendTimeout: const Duration(seconds: 30),
              responseType: ResponseType.json,
              headers: const {'accept': 'application/json'},
            ),
          );

  final Dio _dio;

  Future<String> authenticate({
    required String username,
    required String password,
  }) async {
    final cleanUsername = username.trim();
    if (cleanUsername.isEmpty || password.isEmpty) {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'missing_credentials',
        userMessage: 'Enter your Moodle username and password.',
        retryable: false,
      );
    }
    final endpoint = _trustedEndpoint('/login/token.php');
    try {
      final response = await _dio.post<dynamic>(
        endpoint.toString(),
        data: {
          'username': cleanUsername,
          'password': password,
          'service': mobileService,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.stream,
          followRedirects: false,
        ),
      );
      final bytes = await readBoundedResponse(response.data, response.headers);
      final data = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (data is Map) {
        final token = data['token']?.toString().trim() ?? '';
        if (token.isNotEmpty) return token;
        final code = data['errorcode']?.toString() ?? 'authentication_failed';
        throw IntegrationException(
          integration: 'Moodle',
          code: code,
          userMessage: _authenticationMessage(code),
          retryable: false,
        );
      }
      throw const FormatException('Expected a Moodle authentication object.');
    } on IntegrationPayloadTooLarge {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'response_too_large',
        userMessage:
            'Moodle returned more data than ClassSync can safely process.',
        retryable: false,
      );
    } on DioException catch (error) {
      throw IntegrationException.fromDio('Moodle', error);
    } on FormatException {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'invalid_response',
        userMessage: 'Moodle returned an invalid login response.',
        retryable: false,
      );
    }
  }

  Future<String> testConnection(String token) async {
    final site = await _call(token, 'core_webservice_get_site_info');
    if (site is! Map || !_positiveId(site['userid'])) {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'invalid_response',
        userMessage: 'Moodle did not return the connected user identity.',
        retryable: false,
      );
    }
    return site['fullname'] is String
        ? site['fullname'] as String
        : 'Moodle ISEP';
  }

  Future<MoodleSyncBundle> synchronize(
    String token, {
    DateTime? since,
    Future<void> Function(List<MoodleCourse>)? onCourses,
  }) async {
    final site = await _call(token, 'core_webservice_get_site_info');
    if (site is! Map || !_positiveId(site['userid'])) {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'invalid_response',
        userMessage: 'Moodle did not return the connected user identity.',
        retryable: false,
      );
    }
    final userId = site['userid'] as int;
    final coursesJson = await _call(
      token,
      'core_enrol_get_users_courses',
      parameters: {'userid': userId},
    );
    // A malformed or truncated enrollment list is not proof of withdrawal.
    // Validate before the early-save callback can replace cached courses.
    if (coursesJson is! List ||
        coursesJson.length > 100 ||
        coursesJson.any(
          (item) =>
              item is! Map ||
              !_positiveId(item['id']) ||
              (item['fullname'] != null && item['fullname'] is! String) ||
              (item['shortname'] != null && item['shortname'] is! String) ||
              ![
                item['fullname'],
                item['shortname'],
              ].whereType<String>().any((name) => name.trim().isNotEmpty),
        ) ||
        coursesJson.map((item) => (item as Map)['id']).toSet().length !=
            coursesJson.length) {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'invalid_courses_response',
        userMessage:
            'Moodle did not confirm the complete enrolled-course list. Your saved courses were kept.',
        retryable: false,
      );
    }
    final courses = decodeCourses(coursesJson, baseUrl: _dio.options.baseUrl);
    await onCourses?.call(courses);
    if (courses.isEmpty) {
      return MoodleSyncBundle(
        courses: const [],
        assignments: const [],
        announcements: const [],
        assignmentSnapshotComplete: true,
        verifiedEnrollment: MoodleVerifiedEnrollment._(
          token: token,
          userId: userId.toString(),
          courses: courses,
          assignments: const [],
        ),
      );
    }
    final ids = courses.map((course) => int.parse(course.externalId)).toList();
    final byId = <String, MoodleAssignment>{};
    final seen = <int>{};
    final seenModules = <int, int>{};
    final invisibleModules = <int>{};
    IntegrationException? firstAssignmentError;
    IntegrationException? authenticationFailure;
    var assignmentReadSucceeded = false;
    var assignmentsVerified = true;
    var stopOptionalReads = false;

    void stopOnAuth(IntegrationException error) {
      if (_isAuthenticationFailure(error)) {
        authenticationFailure ??= error;
        stopOptionalReads = true;
      } else if (error.code == 'rate_limited') {
        stopOptionalReads = true;
      }
    }

    for (var start = 0; start < ids.length; start += 10) {
      final batch = ids.skip(start).take(10).toList();
      try {
        final response = await _call(
          token,
          'mod_assign_get_assignments',
          parameters: {
            for (var index = 0; index < batch.length; index++)
              'courseids[$index]': batch[index],
          },
          maxAttempts: 1,
          timeout: const Duration(seconds: 9),
        );
        if (response is! Map || response['courses'] is! List) {
          throw _invalidAssignmentSnapshot;
        }
        final courseRows = response['courses'] as List;
        if (courseRows.length > batch.length ||
            courseRows.any(
              (item) =>
                  item is! Map ||
                  item['id'] is! int ||
                  !batch.contains(item['id']) ||
                  item['assignments'] is! List,
            )) {
          throw _invalidAssignmentSnapshot;
        }
        final returnedIds = courseRows
            .map((course) => (course as Map)['id'])
            .toSet();
        if (returnedIds.length != courseRows.length) {
          throw _invalidAssignmentSnapshot;
        }
        final warnings = response['warnings'];
        if (warnings is List) {
          invisibleModules.addAll(
            warnings.map(_moduleVisibilityWarningId).whereType<int>(),
          );
        }
        if (returnedIds.length != batch.length ||
            !_onlyModuleVisibilityWarnings(response['warnings'], courseRows)) {
          assignmentsVerified = false;
        }
        for (final course in courseRows.cast<Map>()) {
          final courseId = course['id'] as int;
          for (final item in course['assignments'] as List) {
            if (item is! Map || !_positiveId(item['id'])) {
              assignmentsVerified = false;
              continue;
            }
            final id = item['id'] as int;
            // Record both identities before rejecting either. A repeated
            // instance can also claim another assignment's module, even
            // across batches or when its own deadline is malformed.
            final repeated = !seen.add(id);
            final module = item['cmid'];
            final owner = _positiveId(module)
                ? seenModules.putIfAbsent(module as int, () => id)
                : id;
            if (owner != id) byId.remove(owner.toString());
            if (repeated ||
                owner != id ||
                !_validAssignmentRow(item, courseId)) {
              byId.remove(id.toString());
              assignmentsVerified = false;
              continue;
            }
            final assignment = _assignmentFromRow(
              item,
              courseId,
              _dio.options.baseUrl,
            );
            if (assignment != null) byId[assignment.externalId] = assignment;
          }
        }
        assignmentReadSucceeded = true;
      } on IntegrationException catch (error) {
        firstAssignmentError ??= error;
        assignmentsVerified = false;
        stopOnAuth(error);
        if (stopOptionalReads || error.code == 'accessexception') {
          if (!assignmentReadSucceeded) rethrow;
          break;
        }
      }
    }
    if (!assignmentReadSucceeded) {
      throw firstAssignmentError ?? _invalidAssignmentSnapshot;
    }

    // A module warning may originate in a different batch from the visible
    // assignment. Treat conflicting evidence as partial in either order and
    // do not overwrite a saved deadline with that assignment.
    for (final module in invisibleModules) {
      final owner = seenModules[module];
      if (owner == null) continue;
      assignmentsVerified = false;
      byId.remove(owner.toString());
    }

    final now = DateTime.now();
    final ordered = byId.values.toList()
      ..sort((a, b) {
        final aPast = a.dueAt.isBefore(now);
        final bPast = b.dueAt.isBefore(now);
        if (aPast != bPast) return aPast ? 1 : -1;
        final due = aPast
            ? b.dueAt.compareTo(a.dueAt)
            : a.dueAt.compareTo(b.dueAt);
        return due != 0 ? due : a.externalId.compareTo(b.externalId);
      });
    if (ordered.length > 300) assignmentsVerified = false;
    final assignments = ordered.take(300).toList();
    // The request already returned a full primary list. Do not filter by the
    // global timestamp: enrollment and effective due-date overrides can change
    // without modifying the assignment row, and deleted rows have no timestamp.
    final close =
        assignments
            .where(
              (entry) =>
                  entry.dueAt.isAfter(now.subtract(const Duration(days: 1))) &&
                  entry.dueAt.isBefore(now.add(const Duration(days: 21))),
            )
            .toList()
          ..sort((a, b) => a.dueAt.compareTo(b.dueAt));
    final statusEntries = _advertises(site, 'mod_assign_get_submission_status')
        ? close.take(12).toList()
        : const <MoodleAssignment>[];
    final statuses = <String, MoodleAssignment>{};
    var stopStatuses = false;
    Future<void> readStatus(MoodleAssignment assignment) async {
      try {
        final assignmentId = int.parse(assignment.externalId);
        final status = await _call(
          token,
          'mod_assign_get_submission_status',
          parameters: {'assignid': assignmentId},
          maxAttempts: 1,
          timeout: const Duration(seconds: 5),
        );
        final value = decodeSubmissionState(
          status,
          userId: userId,
          assignmentId: assignmentId,
        );
        if (value != null) {
          statuses[assignment.externalId] = assignment.copyWith(
            submissionState: value,
          );
        }
      } on IntegrationException catch (error) {
        stopOnAuth(error);
        if (error.statusCode == 403 ||
            const {
              'accessexception',
              'servicenotavailable',
              'nopermissions',
            }.contains(error.code)) {
          stopStatuses = true;
        }
      }
    }

    for (
      var start = 0;
      start < statusEntries.length && !stopOptionalReads && !stopStatuses;
      start += 3
    ) {
      await Future.wait(statusEntries.skip(start).take(3).map(readStatus));
    }
    var assignmentsWithStatus = [
      for (final entry in assignments)
        if (statuses[entry.externalId] case final updated?) updated else entry,
    ];
    if (!stopOptionalReads &&
        _advertises(site, _gradeItemsFunction, whenUnknown: false)) {
      assignmentsWithStatus = await _attachAssignmentMarks(
        token,
        userId,
        assignmentsWithStatus,
        now: now,
        onFailure: stopOnAuth,
      );
    }

    MoodleSyncBundle bundle(
      List<MoodleAnnouncement> announcements,
      bool verified,
    ) => MoodleSyncBundle(
      courses: courses,
      assignments: assignmentsWithStatus,
      announcements: announcements,
      announcementsVerified: verified,
      assignmentsVerified: assignmentsVerified,
      assignmentSnapshotComplete: assignmentsVerified,
      authenticationFailure: authenticationFailure,
      verifiedEnrollment: authenticationFailure == null
          ? MoodleVerifiedEnrollment._(
              token: token,
              userId: userId.toString(),
              courses: courses,
              assignments: assignmentsVerified
                  ? assignmentsWithStatus
                  : const [],
            )
          : null,
    );

    const modern = 'mod_forum_get_forum_discussions';
    const legacy = 'mod_forum_get_forum_discussions_paginated';
    final modernAvailable = _advertises(site, modern, whenUnknown: false);
    final discussionFunction = modernAvailable
        ? modern
        : _advertises(site, legacy)
        ? legacy
        : null;
    if (stopOptionalReads ||
        !_advertises(site, 'mod_forum_get_forums_by_courses') ||
        discussionFunction == null) {
      return bundle(const [], false);
    }

    final forumById = <int, Map>{};
    final seenForums = <int>{};
    var announcementsVerified = true;
    // The full forum discovery response can contain large descriptions and
    // attachments. Bound each read and let unaffected batches recover news
    // instead of making one failed course batch hide every announcement.
    for (var start = 0; start < ids.length && !stopOptionalReads; start += 10) {
      final batch = ids.skip(start).take(10).toList();
      dynamic forumsJson;
      try {
        forumsJson = await _call(
          token,
          'mod_forum_get_forums_by_courses',
          parameters: {
            for (var index = 0; index < batch.length; index++)
              'courseids[$index]': batch[index],
          },
          maxAttempts: 1,
          timeout: const Duration(seconds: 8),
        );
      } on IntegrationException catch (error) {
        announcementsVerified = false;
        stopOnAuth(error);
        if (error.statusCode == 403 ||
            const {
              'accessexception',
              'servicenotavailable',
              'nopermissions',
            }.contains(error.code)) {
          return bundle(const [], false);
        }
        continue;
      }
      if (forumsJson is! List) {
        announcementsVerified = false;
        continue;
      }
      for (final forum in forumsJson) {
        if (forum is! Map ||
            !_positiveId(forum['id']) ||
            !_positiveId(forum['course']) ||
            !batch.contains(forum['course']) ||
            forum['type'] is! String) {
          announcementsVerified = false;
          continue;
        }
        final id = forum['id'] as int;
        if (!seenForums.add(id)) {
          announcementsVerified = false;
          forumById.remove(id);
        } else if (forum['type'] == 'news') {
          forumById[id] = forum;
        }
      }
    }
    if (stopOptionalReads) return bundle(const [], false);
    if (forumById.length > 100) announcementsVerified = false;
    final byDiscussion = <String, MoodleAnnouncement>{};
    final seenDiscussions = <String>{};
    // The returned root post ID must not belong to two discussions, even
    // across different forum responses. Preserve cached rows on a conflict.
    final postOwners = <int, String>{};
    final conflictingDiscussions = <String>{};
    for (final forum in forumById.values.take(100)) {
      dynamic discussions;
      try {
        discussions = await _call(
          token,
          discussionFunction,
          parameters: {
            'forumid': forum['id'],
            if (modernAvailable) 'sortorder': 1 else 'sortby': 'timemodified',
            if (!modernAvailable) 'sortdirection': 'DESC',
            'page': 0,
            'perpage': 20,
          },
          maxAttempts: 1,
          timeout: const Duration(seconds: 8),
        );
      } on IntegrationException catch (error) {
        announcementsVerified = false;
        stopOnAuth(error);
        if (stopOptionalReads || error.statusCode == 403) break;
        continue;
      }
      if (discussions is! Map || discussions['discussions'] is! List) {
        announcementsVerified = false;
        continue;
      }
      final rows = discussions['discussions'] as List;
      if (rows.length > 20 || !_noWarnings(discussions['warnings'])) {
        announcementsVerified = false;
      }
      // A missed optional forum must not inherit the assignment high-water
      // mark. Read the bounded recent page every time; stable discussion IDs
      // merge recovered/edit records and prevent duplicate announcements.
      for (final row in rows.take(20)) {
        if (row is Map && _positiveId(row['discussion'])) {
          final id = row['discussion'].toString();
          final post = row['id'];
          if (_positiveId(post)) {
            final owner = postOwners.putIfAbsent(post as int, () => id);
            if (owner != id) {
              conflictingDiscussions.addAll([owner, id]);
              byDiscussion.remove(owner);
              byDiscussion.remove(id);
              announcementsVerified = false;
            }
          }
          if (!seenDiscussions.add(id) || conflictingDiscussions.contains(id)) {
            byDiscussion.remove(id);
            announcementsVerified = false;
            continue;
          }
        }
        if (!_validDiscussion(row)) {
          announcementsVerified = false;
          continue;
        }
        final item = _announcementFromRow(
          row as Map,
          forum['course'].toString(),
          _dio.options.baseUrl,
        );
        byDiscussion[item.externalId] = item;
      }
    }
    final announcements = byDiscussion.values.toList()
      ..sort((a, b) {
        final created = b.createdAt.compareTo(a.createdAt);
        return created != 0 ? created : a.externalId.compareTo(b.externalId);
      });
    return bundle(announcements.take(300).toList(), announcementsVerified);
  }

  static bool _advertises(
    Map site,
    String function, {
    bool whenUnknown = true,
  }) {
    final functions = site['functions'];
    if (functions == null) return whenUnknown;
    return functions is List &&
        functions.whereType<Map>().any((item) => item['name'] == function);
  }

  static bool _isAuthenticationFailure(IntegrationException error) =>
      const {'invalidtoken', 'invaliduser'}.contains(error.code) ||
      error.statusCode == 401 ||
      (error.code == 'invalid_credentials' && error.statusCode != 403);

  static bool _positiveId(Object? value) => value is int && value > 0;
  static bool _epochSeconds(Object? value) =>
      value is int && value >= 0 && value <= 8640000000000;
  static bool _noWarnings(Object? warnings) =>
      warnings == null || warnings is List && warnings.isEmpty;

  Future<List<MoodleAssignment>> _attachAssignmentMarks(
    String token,
    int userId,
    List<MoodleAssignment> assignments, {
    required DateTime now,
    required void Function(IntegrationException) onFailure,
  }) async {
    // Limit optional work to recent/upcoming coursework and at most eight
    // gradebooks on each refresh. Moodle deadlines remain usable if it fails.
    final active =
        assignments
            .where(
              (a) =>
                  a.dueAt.isAfter(now.subtract(const Duration(days: 120))) &&
                  a.dueAt.isBefore(now.add(const Duration(days: 60))),
            )
            .toList()
          ..sort(
            (a, b) => a.dueAt
                .difference(now)
                .abs()
                .compareTo(b.dueAt.difference(now).abs()),
          );
    final courseIds = active
        .map((a) => int.tryParse(a.courseId))
        .whereType<int>()
        .toSet()
        .take(8)
        .toList();
    final checked =
        <
          String,
          ({Map<String, MoodleAssignmentMark> marks, Set<String> verified})
        >{};
    bool stop = false;
    for (var i = 0; i < courseIds.length && !stop; i += 3) {
      await Future.wait(
        courseIds.skip(i).take(3).map((courseId) async {
          try {
            final response = await _call(
              token,
              _gradeItemsFunction,
              parameters: {'courseid': courseId, 'userid': userId},
              maxAttempts: 1,
              timeout: const Duration(seconds: 4),
            );
            final id = courseId.toString();
            final marks = _assignmentMarkEvidence(
              response,
              courseId: courseId,
              userId: userId,
              assignments: assignments.where((a) => a.courseId == id),
            );
            if (marks != null) checked[id] = marks;
          } on IntegrationException catch (e) {
            onFailure(e);
            stop |=
                _isAuthenticationFailure(e) ||
                e.statusCode == 403 ||
                const {
                  'invalidtoken',
                  'invaliduser',
                  'accessexception',
                  'servicenotavailable',
                  'nopermissions',
                  'rate_limited',
                }.contains(e.code);
          }
        }),
      );
    }
    return [
      for (final a in assignments)
        if (checked[a.courseId] case final evidence?
            when evidence.verified.contains(a.externalId))
          a.copyWith(mark: evidence.marks[a.externalId], markChecked: true)
        else
          a,
    ];
  }

  /// null = unverified course; empty = verified but no published numeric marks.
  /// Moodle 4.x user grade reports scope items by course and account, and use
  /// (module, instance, item number) for the item identity.
  static Map<String, MoodleAssignmentMark>? decodeAssignmentMarks(
    dynamic json, {
    required int courseId,
    required int userId,
    required Iterable<MoodleAssignment> assignments,
  }) => _assignmentMarkEvidence(
    json,
    courseId: courseId,
    userId: userId,
    assignments: assignments,
  )?.marks;

  static ({Map<String, MoodleAssignmentMark> marks, Set<String> verified})?
  _assignmentMarkEvidence(
    dynamic json, {
    required int courseId,
    required int userId,
    required Iterable<MoodleAssignment> assignments,
  }) {
    if (json is! Map ||
        json['usergrades'] is! List ||
        !_noWarnings(json['warnings'])) {
      return null;
    }
    final rows = json['usergrades'] as List;
    if (rows.length != 1 || rows.single is! Map) return null;
    final row = rows.single as Map;
    if (row['courseid'] != courseId ||
        row['userid'] != userId ||
        row['gradeitems'] is! List) {
      return null;
    }
    final items = row['gradeitems'] as List;
    if (items.length > 3000 || items.any((i) => i is! Map)) return null;
    final identified = <String, List<Map>>{};
    final byId = {
      for (final a in assignments.where(
        (a) => a.courseId == courseId.toString(),
      ))
        a.externalId: a,
    };
    final moduleOwners = {
      for (final assignment in byId.values)
        ?assignment.moduleId: assignment.externalId,
    };
    final conflicts = <String>{};
    final gradeItemIds = <int>{};
    for (final item in items.cast<Map>()) {
      final gradeItemId = item['id'];
      if (gradeItemId != null &&
          (!_positiveId(gradeItemId) ||
              !gradeItemIds.add(gradeItemId as int))) {
        return null;
      }
      if (!const {
            'mod',
            'manual',
            'course',
            'category',
          }.contains(item['itemtype']) ||
          (item['itemtype'] == 'mod' && item['itemmodule'] is! String)) {
        return null;
      }
      if (item['itemtype'] != 'mod' || item['itemmodule'] != 'assign') continue;
      if (!_positiveId(item['iteminstance']) || item['itemnumber'] is! int) {
        return null;
      }
      if (item['itemnumber'] != 0) continue;
      final id = item['iteminstance'].toString();
      // Even an out-of-scope primary item can claim a known course module.
      // Do not mistake contradictory evidence for an absent (withdrawn) mark.
      final module = item['cmid'];
      if (_positiveId(module)) {
        final owner = moduleOwners.putIfAbsent(module.toString(), () => id);
        if (owner != id) conflicts.addAll([owner, id]);
      }
      if (byId.containsKey(id)) (identified[id] ??= []).add(item);
    }
    final marks = <String, MoodleAssignmentMark>{};
    // An absent primary item in a complete scoped report is distinct from an
    // ambiguous/malformed returned one. The latter must not withdraw a cache.
    final verified = byId.keys
        .where((id) => !identified.containsKey(id) && !conflicts.contains(id))
        .toSet();
    bool? flag(Map item, String key) {
      final value = item[key];
      if (value == null || value == false || value == 0) return false;
      if (value == true || value == 1) return true;
      return null;
    }

    for (final entry in identified.entries) {
      if (entry.value.length != 1 || conflicts.contains(entry.key)) continue;
      final item = entry.value.single;
      final module = byId[entry.key]!.moduleId;
      if (item['cmid'] != null &&
          (!_positiveId(item['cmid']) ||
              (module != null && item['cmid'].toString() != module))) {
        continue;
      }

      final hidden = flag(item, 'gradeishidden');
      final hiddenByDate = flag(item, 'gradehiddenbydate');
      final stale = flag(item, 'gradeneedsupdate');
      // An explicit hidden item is a verified withdrawal even without a raw mark.
      if (hidden == true || hiddenByDate == true) {
        verified.add(entry.key);
        continue;
      }
      if (hidden == null || hiddenByDate == null || stale != false) continue;
      final scale = item['scaleid'];
      if (scale is int && scale > 0) {
        verified.add(entry.key);
        continue;
      }
      if (scale != null && scale != 0) continue;
      if (item.containsKey('graderaw') && item['graderaw'] == null) {
        verified.add(entry.key);
        continue;
      }
      final minimum = item['grademin'];
      if (minimum != null &&
          (minimum is! num ||
              !minimum.isFinite ||
              (item['graderaw'] is num &&
                  (item['graderaw'] as num) < minimum))) {
        continue;
      }
      final mark = MoodleAssignmentMark.fromJson({
        'value': item['graderaw'],
        'maximum': item['grademax'],
      });
      if (mark != null) {
        marks[entry.key] = mark;
        verified.add(entry.key);
      }
    }
    return (marks: marks, verified: verified);
  }

  // The official assignment endpoint may include a `module` warning even
  // with a complete course list: it excludes modules the account cannot view.
  // An omitted course, a course warning, an unknown code, or a contradiction
  // remains partial instead of allowing an unconfirmed snapshot replacement.
  static bool _onlyModuleVisibilityWarnings(
    dynamic warnings,
    List<dynamic> courses,
  ) {
    if (warnings == null) return true;
    if (warnings is! List) return false;
    final visibleModuleIds = {
      for (final course in courses.cast<Map>())
        for (final assignment
            in (course['assignments'] as List).whereType<Map>())
          if (assignment['cmid'] is int) assignment['cmid'] as int,
    };
    return warnings.every((warning) {
      final id = _moduleVisibilityWarningId(warning);
      return id != null && !visibleModuleIds.contains(id);
    });
  }

  static int? _moduleVisibilityWarningId(Object? warning) {
    if (warning is! Map ||
        warning['item'] != 'module' ||
        warning['warningcode'] != '1') {
      return null;
    }
    final id = warning['itemid'];
    return id is int && id > 0 ? id : null;
  }

  Future<dynamic> _call(
    String token,
    String function, {
    Map<String, dynamic> parameters = const {},
    int maxAttempts = 3,
    Duration? timeout,
  }) async {
    final endpoint = _trustedEndpoint('/webservice/rest/server.php');
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        // Moodle's official REST implementation supports form parameters on
        // read-only POSTs. Keep the token out of URLs and avoid query length
        // limits on accounts enrolled in many courses. Do not follow redirects
        // that could forward credentials to a different host.
        final response = await _dio.post<dynamic>(
          endpoint.toString(),
          data: {
            'wstoken': token,
            'wsfunction': function,
            'moodlewsrestformat': 'json',
            ...parameters,
          },
          options: Options(
            responseType: ResponseType.stream,
            receiveTimeout: timeout,
            contentType: Headers.formUrlEncodedContentType,
            followRedirects: false,
          ),
        );
        final bytes = await readBoundedResponse(
          response.data,
          response.headers,
        );
        final data = jsonDecode(utf8.decode(bytes, allowMalformed: true));
        if (data is Map && data['exception'] != null) {
          final code = data['errorcode']?.toString() ?? 'moodle_error';
          throw IntegrationException(
            integration: 'Moodle',
            code: code,
            userMessage: switch (code) {
              'invalidtoken' || 'invaliduser' =>
                'Moodle access expired or was revoked. Reconnect in Settings.',
              'accessexception' ||
              'requireloginerror' ||
              'servicenotavailable' =>
                'Moodle does not allow this app to read that feature for this account.',
              _ => 'Moodle could not verify the requested data.',
            },
            retryable: false,
          );
        }
        return data;
      } on IntegrationPayloadTooLarge {
        throw const IntegrationException(
          integration: 'Moodle',
          code: 'response_too_large',
          userMessage:
              'Moodle returned more data than ClassSync can safely process.',
          retryable: false,
        );
      } on DioException catch (error) {
        final failure = IntegrationException.fromDio('Moodle', error);
        final wait =
            failure.retryAfter ?? Duration(milliseconds: 250 * attempt);
        if (!failure.retryable ||
            attempt == maxAttempts ||
            wait > const Duration(seconds: 2)) {
          throw failure;
        }
        await Future<void>.delayed(wait);
      } on FormatException {
        throw const IntegrationException(
          integration: 'Moodle',
          code: 'invalid_response',
          userMessage: 'Moodle returned an invalid response.',
          retryable: false,
        );
      }
    }
    throw StateError('Moodle retry loop completed unexpectedly.');
  }

  Uri _trustedEndpoint(String path) {
    final base = Uri.parse(_dio.options.baseUrl);
    final endpoint = base.resolve(path);
    if (endpoint.scheme != 'https' ||
        endpoint.host.toLowerCase() != 'moodle.isep.ipp.pt' ||
        (endpoint.hasPort && endpoint.port != 443)) {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'unsafe_moodle_url',
        userMessage: 'Moodle must use the trusted ISEP HTTPS host.',
        retryable: false,
      );
    }
    return endpoint;
  }

  static String _authenticationMessage(String code) => switch (code) {
    'invalidlogin' => 'The Moodle username or password is incorrect.',
    'servicenotavailable' =>
      'ISEP has not enabled Moodle app access for this account.',
    _ => 'Moodle could not create an app connection for this account.',
  };

  static List<MoodleCourse> decodeCourses(
    dynamic json, {
    required String baseUrl,
  }) => _asList(json)
      .where((item) => _positiveId(item['id']))
      .map(
        (item) => MoodleCourse(
          externalId: item['id'].toString(),
          name:
              item['fullname'] is String &&
                  (item['fullname'] as String).trim().isNotEmpty
              ? item['fullname'] as String
              : item['shortname'] is String
              ? item['shortname'] as String
              : 'Course',
          shortName: item['shortname'] is String
              ? item['shortname'] as String
              : '',
          url: '$baseUrl/course/view.php?id=${item['id']}',
        ),
      )
      .toList();

  static bool _validAssignmentRow(Map row, int courseId) =>
      _positiveId(row['id']) &&
      _epochSeconds(row['duedate']) &&
      (row['course'] == null || row['course'] == courseId) &&
      (row['cmid'] == null || _positiveId(row['cmid'])) &&
      (row['name'] == null || row['name'] is String) &&
      (row['timemodified'] == null || _epochSeconds(row['timemodified']));

  static MoodleAssignment? _assignmentFromRow(
    Map item,
    int courseId,
    String baseUrl,
  ) {
    final due = item['duedate'] as int;
    // Moodle uses zero for assignments without a deadline. The dated
    // evaluation model must not invent a date or assignment-link module ID.
    if (due == 0) return null;
    final modified = item['timemodified'] as int?;
    final moduleId = item['cmid']?.toString();
    return MoodleAssignment(
      externalId: item['id'].toString(),
      courseId: courseId.toString(),
      name: item['name'] as String? ?? 'Assignment',
      dueAt: DateTime.fromMillisecondsSinceEpoch(due * 1000, isUtc: true),
      url: moduleId == null
          ? '$baseUrl/course/view.php?id=$courseId'
          : '$baseUrl/mod/assign/view.php?id=$moduleId',
      moduleId: moduleId,
      // Assignment list rows have no verified student submission state.
      // Only hydrate from mod_assign_get_submission_status.
      modifiedAt: modified == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(modified * 1000, isUtc: true),
    );
  }

  static List<MoodleAssignment> decodeAssignments(
    dynamic json, {
    required String baseUrl,
    DateTime? since,
  }) {
    if (json is! Map) return const [];
    final result = <MoodleAssignment>[];
    for (final course in _asList(json['courses'])) {
      if (!_positiveId(course['id'])) continue;
      final courseId = course['id'] as int;
      for (final item in _asList(course['assignments'])) {
        if (!_validAssignmentRow(item, courseId)) continue;
        final a = _assignmentFromRow(item, courseId, baseUrl);
        if (a == null ||
            (since != null &&
                a.modifiedAt != null &&
                !a.modifiedAt!.isAfter(since))) {
          continue;
        }
        result.add(a);
      }
    }
    return result;
  }

  static bool _validDiscussion(Object? row) =>
      row is Map &&
      _positiveId(row['discussion']) &&
      (!row.containsKey('id') || _positiveId(row['id'])) &&
      (!row.containsKey('parent') ||
          (row['parent'] is int && row['parent'] == 0)) &&
      _epochSeconds(row['created']) &&
      row['created'] != 0 &&
      (row['timemodified'] == null || _epochSeconds(row['timemodified'])) &&
      (row['name'] == null || row['name'] is String) &&
      (row['subject'] == null || row['subject'] is String) &&
      (row['message'] == null || row['message'] is String);

  static MoodleAnnouncement _announcementFromRow(
    Map item,
    String courseId,
    String baseUrl,
  ) {
    // Official paginated and modern endpoints distinguish post id from
    // discussion id. Only the latter is valid for discuss.php and dedupe.
    final id = item['discussion'].toString();
    final message = item['message'] as String? ?? '';
    return MoodleAnnouncement(
      externalId: id,
      courseId: courseId,
      title:
          item['name'] as String? ??
          item['subject'] as String? ??
          'Announcement',
      preview: String.fromCharCodes(
        (html_parser.parseFragment(message).text ?? '')
            .trim()
            .replaceAll(RegExp(r'\s+'), ' ')
            .runes
            .take(500),
      ),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (item['created'] as int) * 1000,
        isUtc: true,
      ),
      url: '$baseUrl/mod/forum/discuss.php?d=$id',
    );
  }

  static List<MoodleAnnouncement> decodeAnnouncements(
    dynamic json, {
    required String courseId,
    required String baseUrl,
    DateTime? since,
  }) {
    if (json is! Map) return const [];
    return _asList(json['discussions'])
        .where(_validDiscussion)
        .where((item) {
          if (since == null) return true;
          final modified = (item['timemodified'] ?? item['created']) as int;
          return DateTime.fromMillisecondsSinceEpoch(
            modified * 1000,
            isUtc: true,
          ).isAfter(since);
        })
        .map((item) => _announcementFromRow(item, courseId, baseUrl))
        .toList();
  }

  static String? _submissionValue(Object? value) =>
      const {'new', 'draft', 'submitted', 'reopened'}.contains(value)
      ? value as String
      : null;

  static String? decodeSubmissionState(
    dynamic json, {
    int? userId,
    int? assignmentId,
  }) {
    if (json is! Map || !_noWarnings(json['warnings'])) return null;
    final attempt = json['lastattempt'];
    if (attempt is! Map) return null;
    final submission = attempt['submission'];
    if (submission is Map) {
      // The Web Service requires a student ID. Assignment and latest are
      // optional, but when supplied they must confirm this specific attempt.
      if (userId != null &&
          (!_positiveId(submission['userid']) ||
              submission['userid'] != userId)) {
        return null;
      }
      if (assignmentId != null &&
          submission.containsKey('assignment') &&
          (!_positiveId(submission['assignment']) ||
              submission['assignment'] != assignmentId)) {
        return null;
      }
      if (submission.containsKey('latest') &&
          (submission['latest'] is! int || submission['latest'] != 1)) {
        return null;
      }
      return _submissionValue(submission['status']);
    }
    // A disabled submission UI is not a student's submission status.
    return null;
  }
}

List<Map<String, dynamic>> _asList(dynamic value) => value is List
    ? value
          .whereType<Map>()
          .map(
            (item) => item.map((key, value) => MapEntry(key.toString(), value)),
          )
          .toList()
    : const [];
