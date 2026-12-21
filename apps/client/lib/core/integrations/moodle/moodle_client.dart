import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

import '../../../domain/academic/academic_hub_models.dart';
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

class MoodleSyncBundle {
  const MoodleSyncBundle({
    required this.courses,
    required this.assignments,
    required this.announcements,
    this.announcementsVerified = true,
    this.assignmentsVerified = true,
  });

  final List<MoodleCourse> courses;
  final List<MoodleAssignment> assignments;
  final List<MoodleAnnouncement> announcements;
  final bool announcementsVerified;
  final bool assignmentsVerified;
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
    return site['fullname']?.toString() ?? 'Moodle ISEP';
  }

  Future<MoodleSyncBundle> synchronize(
    String token, {
    DateTime? since,
    Future<void> Function(List<MoodleCourse>)? onCourses,
  }) async {
    final site = await _call(token, 'core_webservice_get_site_info');
    final userId = site['userid'];
    if (userId is! num) {
      throw const IntegrationException(
        integration: 'Moodle',
        code: 'invalid_response',
        userMessage: 'Moodle did not return the connected user identity.',
        retryable: false,
      );
    }
    final coursesJson = await _call(
      token,
      'core_enrol_get_users_courses',
      parameters: {'userid': userId.toInt()},
    );
    final courses = decodeCourses(
      coursesJson,
      baseUrl: _dio.options.baseUrl,
    ).take(100).toList();
    await onCourses?.call(courses);
    if (courses.isEmpty) {
      return const MoodleSyncBundle(
        courses: [],
        assignments: [],
        announcements: [],
      );
    }
    final ids = courses
        .map((course) => int.tryParse(course.externalId))
        .whereType<int>()
        .toList();
    final byId = <String, MoodleAssignment>{};
    IntegrationException? firstAssignmentError;
    var assignmentReadSucceeded = false;
    var assignmentsVerified = true;
    final batches = [
      for (var start = 0; start < ids.length; start += 10)
        ids.skip(start).take(10).toList(),
    ];
    for (final batch in batches) {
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
        final warnings = response['warnings'];
        if (returnedIds.length != batch.length ||
            !_onlyModuleVisibilityWarnings(warnings, courseRows)) {
          assignmentsVerified = false;
        }
        for (final item in decodeAssignments(
          response,
          baseUrl: _dio.options.baseUrl,
          // Grade release does not change the assignment's own modified timestamp.
        )) {
          byId[item.externalId] = item;
        }
        assignmentReadSucceeded = true;
      } on IntegrationException catch (error) {
        if (error.code == 'invalidtoken' ||
            error.code == 'invalid_credentials' ||
            error.code == 'invaliduser' ||
            error.code == 'accessexception' ||
            error.code == 'rate_limited') {
          if (!assignmentReadSucceeded) rethrow;
          firstAssignmentError ??= error;
          assignmentsVerified = false;
          break;
        }
        firstAssignmentError ??= error;
        assignmentsVerified = false;
      }
    }
    if (!assignmentReadSucceeded) {
      throw firstAssignmentError ?? _invalidAssignmentSnapshot;
    }
    // Keep nearest deadlines when Moodle has more than the local cache budget.
    // Taking the first rows across arbitrary course order hid current tasks.
    final now = DateTime.now();
    final ordered = byId.values.toList()
      ..sort((a, b) {
        final aPast = a.dueAt.isBefore(now);
        final bPast = b.dueAt.isBefore(now);
        if (aPast != bPast) return aPast ? 1 : -1;
        return aPast ? b.dueAt.compareTo(a.dueAt) : a.dueAt.compareTo(b.dueAt);
      });
    final assignments = ordered.take(300).toList();
    // A due date is primary; optional per-assignment reads must not spend
    // minutes hydrating every deadline from past semesters.
    final close =
        assignments
            .where(
              (entry) =>
                  entry.dueAt.isAfter(now.subtract(const Duration(days: 1))) &&
                  entry.dueAt.isBefore(now.add(const Duration(days: 21))),
            )
            .toList()
          ..sort((a, b) => a.dueAt.compareTo(b.dueAt));
    final statusEntries = close.take(12).toList();
    final statuses = <String, MoodleAssignment>{};
    var stopOptionalReads = false;
    Future<void> readStatus(MoodleAssignment assignment) async {
      try {
        final status = await _call(
          token,
          'mod_assign_get_submission_status',
          parameters: {'assignid': int.parse(assignment.externalId)},
          maxAttempts: 1,
          timeout: const Duration(seconds: 5),
        );
        statuses[assignment.externalId] = assignment.copyWith(
          submissionState: decodeSubmissionState(status),
        );
      } on IntegrationException catch (error) {
        if (const {
          'invalidtoken',
          'invaliduser',
          'invalid_credentials',
        }.contains(error.code)) {
          stopOptionalReads = true;
        }
      }
    }

    for (
      var start = 0;
      start < statusEntries.length && !stopOptionalReads;
      start += 3
    ) {
      await Future.wait(statusEntries.skip(start).take(3).map(readStatus));
    }
    var assignmentsWithStatus = [
      for (final entry in assignments)
        if (statuses[entry.externalId] case final updated?) updated else entry,
    ];
    if (!stopOptionalReads && _hasGradeReport(site)) {
      assignmentsWithStatus = await _attachAssignmentMarks(
        token,
        userId.toInt(),
        assignmentsWithStatus,
        now: now,
      );
    }
    // When optional evidence isn't accessible, an unchanged deadline can keep
    // its prior cache entry. A verified grade read is itself a cache update.
    assignmentsWithStatus = assignmentsWithStatus
        .where(
          (entry) =>
              since == null ||
              entry.markChecked ||
              statuses.containsKey(entry.externalId) ||
              entry.modifiedAt == null ||
              entry.modifiedAt!.isAfter(since),
        )
        .toList();
    if (stopOptionalReads) {
      return MoodleSyncBundle(
        courses: courses,
        assignments: assignmentsWithStatus,
        announcements: const [],
        announcementsVerified: false,
        assignmentsVerified: assignmentsVerified,
      );
    }
    dynamic forumsJson;
    try {
      forumsJson = await _call(
        token,
        'mod_forum_get_forums_by_courses',
        parameters: {
          for (var index = 0; index < ids.length; index++)
            'courseids[$index]': ids[index],
        },
        maxAttempts: 1,
        timeout: const Duration(seconds: 8),
      );
    } on IntegrationException {
      return MoodleSyncBundle(
        courses: courses,
        assignments: assignmentsWithStatus,
        announcements: const [],
        announcementsVerified: false,
        assignmentsVerified: assignmentsVerified,
      );
    }
    final newsForums = _asList(
      forumsJson,
    ).where((item) => item['type'] == 'news').take(100).toList();
    final announcements = <MoodleAnnouncement>[];
    var announcementsVerified = true;
    for (final forum in newsForums) {
      final forumId = forum['id'];
      if (forumId is! num) continue;
      dynamic discussions;
      try {
        discussions = await _call(
          token,
          'mod_forum_get_forum_discussions_paginated',
          parameters: {
            'forumid': forumId.toInt(),
            'sortdirection': 'DESC',
            'perpage': 20,
          },
        );
      } on IntegrationException catch (error) {
        announcementsVerified = false;
        if (const {
          'invalidtoken',
          'invaliduser',
          'invalid_credentials',
        }.contains(error.code)) {
          break;
        }
        // A deleted or inaccessible news forum must not invalidate courses and
        // assignment deadlines that were already fetched successfully.
        continue;
      }
      announcements.addAll(
        decodeAnnouncements(
          discussions,
          courseId: forum['course']?.toString() ?? '',
          baseUrl: _dio.options.baseUrl,
          since: since,
        ),
      );
    }
    return MoodleSyncBundle(
      courses: courses,
      assignments: assignmentsWithStatus,
      announcements: announcements.take(300).toList(),
      announcementsVerified: announcementsVerified,
      assignmentsVerified: assignmentsVerified,
    );
  }

  static bool _hasGradeReport(Map site) => _asList(
    site['functions'],
  ).any((item) => item['name'] == _gradeItemsFunction);

  Future<List<MoodleAssignment>> _attachAssignmentMarks(
    String token,
    int userId,
    List<MoodleAssignment> assignments, {
    required DateTime now,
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
    final checked = <String, Map<String, MoodleAssignmentMark>>{};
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
            final marks = decodeAssignmentMarks(
              response,
              courseId: courseId,
              userId: userId,
              assignments: assignments.where((a) => a.courseId == id),
            );
            if (marks != null) checked[id] = marks;
          } on IntegrationException catch (e) {
            stop |= const {
              'invalidtoken',
              'invaliduser',
              'accessexception',
              'rate_limited',
            }.contains(e.code);
          }
        }),
      );
    }
    return [
      for (final a in assignments)
        if (checked[a.courseId] case final marks?)
          a.copyWith(mark: marks[a.externalId], markChecked: true)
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
  }) {
    if (json is! Map ||
        json['usergrades'] is! List ||
        (json['warnings'] != null &&
            (json['warnings'] is! List ||
                (json['warnings'] as List).isNotEmpty))) {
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
    for (final i in items.cast<Map>()) {
      if (i['itemtype'] != 'mod' ||
          i['itemmodule'] != 'assign' ||
          i['itemnumber'] != 0) {
        continue;
      }
      final id = i['iteminstance']?.toString();
      if (id == null || !byId.containsKey(id)) continue;
      (identified[id] ??= []).add(i);
    }
    final result = <String, MoodleAssignmentMark>{};
    bool flagged(Map item, String key) =>
        item[key] != null && item[key] != false && item[key] != 0;
    for (final entry in identified.entries) {
      if (entry.value.length != 1) {
        continue; // Ambiguous primary item; never guess.
      }
      final item = entry.value.single;
      final module = byId[entry.key]!.moduleId;
      if (module != null &&
          item['cmid'] != null &&
          item['cmid'].toString() != module) {
        continue;
      }
      if (flagged(item, 'gradeishidden') ||
          flagged(item, 'gradehiddenbydate') ||
          flagged(item, 'gradeneedsupdate') ||
          flagged(item, 'scaleid')) {
        continue;
      }
      final minimum = item['grademin'];
      if (minimum is num &&
          item['graderaw'] is num &&
          (item['graderaw'] as num) < minimum) {
        continue;
      }
      if (MoodleAssignmentMark.fromJson({
            'value': item['graderaw'],
            'maximum': item['grademax'],
          })
          case final mark?) {
        result[entry.key] = mark;
      }
    }
    return result;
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
      if (warning is! Map ||
          warning['item'] != 'module' ||
          warning['warningcode'] != '1') {
        return false;
      }
      final id = warning['itemid'];
      return id is int && id > 0 && !visibleModuleIds.contains(id);
    });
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
      .where((item) => item['id'] != null)
      .map(
        (item) => MoodleCourse(
          externalId: item['id'].toString(),
          name:
              item['fullname']?.toString() ??
              item['shortname']?.toString() ??
              'Course',
          shortName: item['shortname']?.toString() ?? '',
          url: '$baseUrl/course/view.php?id=${item['id']}',
        ),
      )
      .toList();

  static List<MoodleAssignment> decodeAssignments(
    dynamic json, {
    required String baseUrl,
    DateTime? since,
  }) {
    if (json is! Map) return const [];
    final result = <MoodleAssignment>[];
    for (final course in _asList(json['courses'])) {
      final courseId = course['id']?.toString() ?? '';
      for (final item in _asList(course['assignments'])) {
        final due = item['duedate'];
        final assignmentId = item['id'];
        if (assignmentId is! int ||
            assignmentId <= 0 ||
            due is! num ||
            due <= 0) {
          continue;
        }
        final modifiedSeconds = item['timemodified'] as num?;
        final modifiedAt = modifiedSeconds == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                modifiedSeconds.toInt() * 1000,
                isUtc: true,
              );
        if (since != null && modifiedAt != null && !modifiedAt.isAfter(since)) {
          continue;
        }
        final cmid = item['cmid'];
        final moduleId = cmid is int && cmid > 0 ? cmid.toString() : null;
        result.add(
          MoodleAssignment(
            externalId: item['id'].toString(),
            courseId: courseId,
            name: item['name']?.toString() ?? 'Assignment',
            dueAt: DateTime.fromMillisecondsSinceEpoch(
              due.toInt() * 1000,
              isUtc: true,
            ),
            url: '$baseUrl/mod/assign/view.php?id=${moduleId ?? assignmentId}',
            moduleId: moduleId,
            submissionState: item['submissionstatus']?.toString(),
            modifiedAt: modifiedAt,
          ),
        );
      }
    }
    return result;
  }

  static List<MoodleAnnouncement> decodeAnnouncements(
    dynamic json, {
    required String courseId,
    required String baseUrl,
    DateTime? since,
  }) {
    if (json is! Map) return const [];
    return _asList(json['discussions'])
        .where((item) => item['discussion'] != null || item['id'] != null)
        .where((item) {
          if (since == null) return true;
          final modified = item['timemodified'] ?? item['created'];
          if (modified is! num) return true;
          return DateTime.fromMillisecondsSinceEpoch(
            modified.toInt() * 1000,
            isUtc: true,
          ).isAfter(since);
        })
        .map((item) {
          final id = (item['discussion'] ?? item['id']).toString();
          final timestamp = (item['created'] as num?)?.toInt() ?? 0;
          final message = item['message']?.toString() ?? '';
          return MoodleAnnouncement(
            externalId: id,
            courseId: courseId,
            title:
                item['name']?.toString() ??
                item['subject']?.toString() ??
                'Announcement',
            preview: (html_parser.parseFragment(message).text ?? '')
                .trim()
                .replaceAll(RegExp(r'\s+'), ' '),
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              timestamp * 1000,
              isUtc: true,
            ),
            url: '$baseUrl/mod/forum/discuss.php?d=$id',
          );
        })
        .toList();
  }

  static String? decodeSubmissionState(dynamic json) {
    if (json is! Map) return null;
    final attempt = json['lastattempt'];
    if (attempt is! Map) return null;
    final submission = attempt['submission'];
    if (submission is Map && submission['status'] != null) {
      return submission['status'].toString();
    }
    return attempt['submissionsenabled'] == false ? 'closed' : null;
  }
}

List<Map<String, dynamic>> _asList(dynamic value) =>
    (value as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map(
          (item) => item.map((key, value) => MapEntry(key.toString(), value)),
        )
        .toList();
