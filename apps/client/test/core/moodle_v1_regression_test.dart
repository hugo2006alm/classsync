import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Handler =
    Object Function(String function, Map<dynamic, dynamic> params);

MoodleClient _client(_Handler handler) {
  final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, controller) {
        final params = request.data as Map;
        expect(request.method, 'POST');
        expect(request.queryParameters, isEmpty);
        expect(request.followRedirects, isFalse);
        controller.resolve(
          Response<dynamic>(
            requestOptions: request,
            statusCode: 200,
            data: handler(params['wsfunction'] as String, params),
          ),
        );
      },
    ),
  );
  return MoodleClient(dio: dio);
}

final _now = DateTime.now().toUtc();
int _epoch(DateTime date) => date.millisecondsSinceEpoch ~/ 1000;
final _far = _epoch(_now.add(const Duration(days: 35)));
final _old = _epoch(_now.subtract(const Duration(days: 90)));
Map<String, Object> _course(int id) => {'id': id, 'fullname': 'Course $id'};
Map<String, Object> _assignment(int id, {int? due, int? course, int? module}) =>
    {
      'id': id,
      'name': 'Project',
      'duedate': due ?? _far,
      'timemodified': _old,
      'course': ?course,
      'cmid': ?module,
    };
Map<String, Object> _courseAssignments(int id, List<Object> items) => {
  'id': id,
  'assignments': items,
};
Map<String, Object> _discussion(int id) => {
  'discussion': id,
  'id': id + 100,
  'name': 'News $id',
  'created': _old,
  'timemodified': _old,
  'message': '<p>Exam room changed</p>',
};

void main() {
  for (final errorCode in <String?>[
    null,
    'invalidresponse',
    'invalidtoken',
    'accessexception',
  ]) {
    test('bounded forum discovery (second batch error: $errorCode)', () async {
      final batches = <List<int>>[];
      final news = <int>[];
      final client = _client((function, params) {
        final ids = params.entries
            .where((e) => e.key.toString().startsWith('courseids['))
            .map((e) => e.value as int)
            .toList();
        switch (function) {
          case 'core_webservice_get_site_info':
            return {'userid': 1};
          case 'core_enrol_get_users_courses':
            return [for (var i = 1; i <= 27; i++) _course(i)];
          case 'mod_assign_get_assignments':
            return {
              'courses': [for (final id in ids) _courseAssignments(id, [])],
            };
          case 'mod_forum_get_forums_by_courses':
            batches.add(ids);
            if (ids.length > 10 || (errorCode != null && ids.contains(11))) {
              return {
                'exception': 'moodle_exception',
                'errorcode': errorCode ?? 'invalidresponse',
              };
            }
            return [
              for (final id in ids)
                {'id': id + 100, 'course': id, 'type': 'news'},
            ];
          case 'mod_forum_get_forum_discussions_paginated':
            final id = params['forumid'] as int;
            news.add(id);
            return {
              'discussions': [_discussion(id)],
              'warnings': [],
            };
          default:
            throw StateError(function);
        }
      });
      final result = await client.synchronize('fixture');
      final stop =
          errorCode == 'invalidtoken' || errorCode == 'accessexception';
      expect(batches.map((ids) => ids.length), stop ? [10, 10] : [10, 10, 7]);
      expect(result.assignmentsVerified, isTrue);
      expect(result.announcementsVerified, errorCode == null);
      expect(
        result.authenticationFailure?.code,
        errorCode == 'invalidtoken' ? 'invalidtoken' : null,
      );
      expect(news, hasLength(stop ? 0 : (errorCode == null ? 27 : 17)));
      expect(result.announcements.map((a) => a.courseId).toSet(), {
        if (!stop)
          for (var i = 1; i <= 27; i++)
            if (errorCode == null || i <= 10 || i >= 21) '$i',
      });
    });
  }

  for (final warningFirst in <bool?>[true, false, null]) {
    test(
      'visibility contradiction across assignment batches (warning first: $warningFirst)',
      () async {
        final client = _client(
          (function, params) => switch (function) {
            'core_webservice_get_site_info' => {'userid': 1, 'functions': []},
            'core_enrol_get_users_courses' => [
              for (var id = 1; id <= 11; id++) _course(id),
            ],
            'mod_assign_get_assignments' => {
              'courses': [
                for (final id
                    in params.entries
                        .where((e) => e.key.toString().startsWith('courseids['))
                        .map((e) => e.value as int))
                  _courseAssignments(id, [
                    if (id == (warningFirst == true ? 11 : 1))
                      _assignment(1, module: 81),
                    if (id == 11) _assignment(2, module: 82),
                  ]),
              ],
              'warnings': [
                if (warningFirst != null &&
                    (params['courseids[0]'] == 1) == warningFirst)
                  {'item': 'module', 'itemid': 81, 'warningcode': '1'},
                {'item': 'module', 'itemid': 83, 'warningcode': '1'},
              ],
            },
            _ => throw StateError(function),
          },
        );
        final result = await client.synchronize('fixture', since: _now);
        expect(result.assignmentsVerified, warningFirst == null);
        expect(result.assignmentSnapshotComplete, warningFirst == null);
        expect(result.assignments.map((a) => a.externalId).toSet(), {
          if (warningFirst == null) '1',
          '2',
        });
      },
    );
  }

  test('unscoped assignment metadata cannot mark a task submitted', () async {
    final client = _client(
      (function, _) => switch (function) {
        'core_webservice_get_site_info' => {'userid': 1, 'functions': []},
        'core_enrol_get_users_courses' => [_course(42)],
        'mod_assign_get_assignments' => {
          'courses': [
            _courseAssignments(42, [
              {..._assignment(11), 'submissionstatus': 'submitted'},
            ]),
          ],
        },
        _ => throw StateError(function),
      },
    );
    final bundle = await client.synchronize('fixture');
    expect(bundle.assignments.single.submissionState, isNull);
  });

  test(
    'same-title assignments only hydrate status for the requested student and instance',
    () async {
      final near = _epoch(_now.add(const Duration(days: 2)));
      final responses = <int, Map<String, Object?>>{
        11: {'userid': 1, 'assignment': 11, 'latest': 1},
        12: {'userid': 1, 'assignment': 11},
        13: {'userid': 2, 'assignment': 13},
        14: {'assignment': 14},
        15: {'userid': 1},
        16: {'userid': 1, 'assignment': 16, 'latest': 0},
        17: {'userid': 1, 'assignment': null},
        18: {'userid': 1, 'assignment': '18'},
        19: {'userid': 1, 'assignment': 19, 'latest': '1'},
      };
      final client = _client(
        (function, params) => switch (function) {
          'core_webservice_get_site_info' => {
            'userid': 1,
            'functions': [
              {'name': 'mod_assign_get_submission_status'},
            ],
          },
          'core_enrol_get_users_courses' => [_course(42)],
          'mod_assign_get_assignments' => {
            'courses': [
              _courseAssignments(42, [
                for (final id in responses.keys) _assignment(id, due: near),
              ]),
            ],
          },
          'mod_assign_get_submission_status' => {
            'lastattempt': {
              'submission': {
                ...responses[params['assignid']]!,
                'status': 'submitted',
              },
            },
          },
          _ => throw StateError(function),
        },
      );

      final bundle = await client.synchronize('fixture');
      expect(bundle.assignmentSnapshotComplete, isTrue);
      expect(bundle.assignments, hasLength(responses.length));
      for (final item in bundle.assignments) {
        expect(
          item.submissionState,
          const {'11', '15'}.contains(item.externalId) ? 'submitted' : null,
          reason: 'assignment ${item.externalId}',
        );
      }
    },
  );

  test(
    'malformed or over-budget enrolled list cannot be committed as complete',
    () async {
      for (final broken in <Object>[
        {'courses': []},
        [_course(42), 'invalid'],
        [_course(42), _course(42)],
        [
          {'id': '42?bad', 'fullname': 'Untrusted'},
        ],
        [for (var i = 1; i <= 101; i++) _course(i)],
      ]) {
        var committed = false;
        final client = _client(
          (function, _) => switch (function) {
            'core_webservice_get_site_info' => {'userid': 1},
            'core_enrol_get_users_courses' => broken,
            _ => throw StateError(
              'Must not make downstream calls for unverified courses',
            ),
          },
        );
        await expectLater(
          client.synchronize(
            'fixture',
            onCourses: (_) async {
              committed = true;
            },
          ),
          throwsA(isA<IntegrationException>()),
        );
        expect(committed, isFalse, reason: '$broken');
      }
    },
  );

  test(
    'complete assignment response retains old timestamps, stable IDs and edited due dates',
    () async {
      var due = _far;
      final client = _client(
        (function, _) => switch (function) {
          'core_webservice_get_site_info' => {'userid': 1},
          'core_enrol_get_users_courses' => [_course(42)],
          'mod_assign_get_assignments' => {
            'courses': [
              _courseAssignments(42, [
                _assignment(1, due: due),
                _assignment(2),
                _assignment(3, due: 0),
              ]),
            ],
          },
          'mod_forum_get_forums_by_courses' => [],
          _ => throw StateError(function),
        },
      );
      final since = _now.subtract(const Duration(hours: 1));
      final first = await client.synchronize('fixture', since: since);
      expect(first.assignments.map((a) => a.externalId).toSet(), {'1', '2'});
      expect(first.assignmentsVerified, isTrue);
      due += 86400;
      final second = await client.synchronize('fixture', since: _now);
      expect(
        second.assignments.singleWhere((a) => a.externalId == '1').dueAt,
        DateTime.fromMillisecondsSinceEpoch(due * 1000, isUtc: true),
      );
    },
  );

  test(
    'conflicting identities and malformed assignment rows do not certify omission',
    () async {
      final client = _client(
        (function, _) => switch (function) {
          'core_webservice_get_site_info' => {'userid': 1},
          'core_enrol_get_users_courses' => [_course(42), _course(43)],
          'mod_assign_get_assignments' => {
            'courses': [
              _courseAssignments(42, [
                _assignment(1),
                _assignment(3),
                {'id': 8, 'duedate': 'invalid'},
              ]),
              _courseAssignments(43, [
                _assignment(1),
                _assignment(4, course: 42),
              ]),
            ],
          },
          'mod_forum_get_forums_by_courses' => [],
          _ => throw StateError(function),
        },
      );
      final bundle = await client.synchronize('fixture');
      expect(bundle.assignmentsVerified, isFalse);
      expect(bundle.assignments.map((a) => a.externalId), ['3']);
    },
  );

  test(
    'modern advertised forum reads recover recent announcements older than assignment cursor',
    () async {
      var called = false;
      final client = _client((function, params) {
        switch (function) {
          case 'core_webservice_get_site_info':
            return {
              'userid': 1,
              'functions': [
                {'name': 'mod_forum_get_forums_by_courses'},
                {'name': 'mod_forum_get_forum_discussions'},
              ],
            };
          case 'core_enrol_get_users_courses':
            return [_course(42)];
          case 'mod_assign_get_assignments':
            return {
              'courses': [_courseAssignments(42, [])],
            };
          case 'mod_forum_get_forums_by_courses':
            return [
              {'id': 7, 'course': 42, 'type': 'news'},
            ];
          case 'mod_forum_get_forum_discussions':
            called = true;
            expect(params['forumid'], 7);
            expect(params['page'], 0);
            expect(params['sortorder'], 1);
            expect(params['perpage'], 20);
            return {
              'discussions': [_discussion(9)],
              'warnings': [],
            };
          default:
            throw StateError(function);
        }
      });
      final bundle = await client.synchronize('fixture', since: _now);
      expect(called, isTrue);
      expect(bundle.announcementsVerified, isTrue);
      expect(bundle.announcements.single.externalId, '9');
      expect(bundle.announcements.single.url, endsWith('discuss.php?d=9'));
    },
  );

  for (final reversed in [false, true]) {
    test(
      'conflicting news post identities preserve cache (reversed: $reversed)',
      () async {
        final rows = [
          {..._discussion(9), 'id': 109, 'parent': 0},
          {..._discussion(10), 'id': 109, 'parent': 0},
        ];
        final client = _client(
          (function, params) => switch (function) {
            'core_webservice_get_site_info' => {'userid': 1},
            'core_enrol_get_users_courses' => [_course(42), _course(43)],
            'mod_assign_get_assignments' => {
              'courses': [
                _courseAssignments(42, []),
                _courseAssignments(43, []),
              ],
            },
            'mod_forum_get_forums_by_courses' => [
              {'id': 7, 'course': 42, 'type': 'news'},
              {'id': 8, 'course': 43, 'type': 'news'},
            ],
            'mod_forum_get_forum_discussions_paginated' => {
              'discussions': [
                if (params['forumid'] == 7) rows[reversed ? 1 : 0],
                if (params['forumid'] == 8) ...[
                  rows[reversed ? 0 : 1],
                  {..._discussion(11), 'parent': 0},
                  {..._discussion(12), 'parent': 101},
                ],
              ],
              'warnings': [],
            },
            _ => throw StateError(function),
          },
        );
        final bundle = await client.synchronize('fixture');
        expect(bundle.announcementsVerified, isFalse);
        expect(bundle.announcements.map((a) => a.externalId), ['11']);
        expect(bundle.announcements.single.courseId, '43');
      },
    );
  }

  test(
    'malformed or partial news response is not a verified empty list',
    () async {
      for (final invalid in <Object>[
        {'notdiscussions': []},
        {
          'discussions': [
            {'id': 109, 'created': _old},
          ],
        },
        {
          'discussions': [],
          'warnings': [
            {'warningcode': 'nopermissions'},
          ],
        },
      ]) {
        final client = _client(
          (function, _) => switch (function) {
            'core_webservice_get_site_info' => {'userid': 1},
            'core_enrol_get_users_courses' => [_course(42)],
            'mod_assign_get_assignments' => {
              'courses': [_courseAssignments(42, [])],
            },
            'mod_forum_get_forums_by_courses' => [
              {'id': 7, 'course': 42, 'type': 'news'},
            ],
            'mod_forum_get_forum_discussions_paginated' => invalid,
            _ => throw StateError(function),
          },
        );
        final bundle = await client.synchronize('fixture');
        expect(bundle.announcementsVerified, isFalse, reason: '$invalid');
        expect(bundle.announcements, isEmpty);
      }
    },
  );

  test(
    'ambiguous grade identity retains previous evidence; hidden withdrawal and valid sibling verified',
    () async {
      Map<String, Object> mark(
        int id, {
        int module = 83,
        bool hidden = false,
      }) => {
        'itemtype': 'mod',
        'itemmodule': 'assign',
        'iteminstance': id,
        'itemnumber': 0,
        'cmid': module,
        'graderaw': 17.5,
        'grademax': 25,
        'gradeishidden': hidden,
      };
      final client = _client(
        (function, _) => switch (function) {
          'core_webservice_get_site_info' => {
            'userid': 1,
            'functions': [
              {'name': 'gradereport_user_get_grade_items'},
            ],
          },
          'core_enrol_get_users_courses' => [_course(42)],
          'mod_assign_get_assignments' => {
            'courses': [
              _courseAssignments(42, [
                _assignment(1, module: 81),
                _assignment(2, module: 82),
                _assignment(3, module: 83),
                _assignment(4, module: 84),
                _assignment(5, module: 85),
                _assignment(6, module: 86),
              ]),
            ],
          },
          'gradereport_user_get_grade_items' => {
            'usergrades': [
              {
                'userid': 1,
                'courseid': 42,
                'gradeitems': [
                  mark(1, module: 81),
                  mark(1, module: 81),
                  mark(2, module: 82, hidden: true),
                  mark(3),
                  mark(99, module: 84),
                  mark(5, module: 85),
                  mark(100, module: 85),
                ],
              },
            ],
            'warnings': [],
          },
          'mod_forum_get_forums_by_courses' => [],
          _ => throw StateError(function),
        },
      );
      final values = (await client.synchronize('fixture')).assignments;
      MoodleAssignment by(String id) =>
          values.singleWhere((a) => a.externalId == id);
      expect(by('1').markChecked, isFalse);
      expect(by('2').markChecked, isTrue);
      expect(by('2').mark, isNull);
      expect(by('3').markChecked, isTrue);
      expect(by('3').mark?.maximum, 25);
      // A foreign primary item claiming a known module can neither withdraw
      // nor certify its mark. A genuinely absent sibling remains verified.
      expect(by('4').markChecked, isFalse);
      expect(by('5').markChecked, isFalse);
      expect(by('6').markChecked, isTrue);
      expect(by('6').mark, isNull);
    },
  );

  test('unknown submission value is not a verified state', () {
    expect(
      MoodleClient.decodeSubmissionState({
        'lastattempt': {
          'submission': {'status': 'unexpected'},
        },
      }),
      isNull,
    );
    expect(
      MoodleClient.decodeSubmissionState({
        'lastattempt': {
          'submission': {'status': 'reopened'},
        },
      }),
      'reopened',
    );
  });
  test(
    'optional token expiry keeps a verified primary list and stops further optional reads',
    () async {
      final calls = <String>[];
      final client = _client((function, _) {
        calls.add(function);
        return switch (function) {
          'core_webservice_get_site_info' => {'userid': 1},
          'core_enrol_get_users_courses' => [_course(42)],
          'mod_assign_get_assignments' => {
            'courses': [
              _courseAssignments(42, [
                _assignment(1, due: _epoch(_now.add(const Duration(days: 3)))),
              ]),
            ],
          },
          'mod_assign_get_submission_status' => {
            'exception': 'webservice_access_exception',
            'errorcode': 'invalidtoken',
          },
          _ => throw StateError(function),
        };
      });
      final result = await client.synchronize('fixture');
      expect(result.assignmentSnapshotComplete, isTrue);
      expect(result.assignments.single.externalId, '1');
      expect(result.authenticationFailure?.code, 'invalidtoken');
      expect(result.announcementsVerified, isFalse);
      expect(calls.last, 'mod_assign_get_submission_status');
    },
  );

  test(
    'malformed token validation response cannot confirm account identity',
    () async {
      final client = _client((function, _) => {'fullname': 'Moodle'});
      await expectLater(
        client.testConnection('fixture'),
        throwsA(isA<IntegrationException>()),
      );
    },
  );

  test(
    'legacy news sort contract uses modification order, not a post id or unsupported sort',
    () async {
      final client = _client((function, params) {
        switch (function) {
          case 'core_webservice_get_site_info':
            return {'userid': 1};
          case 'core_enrol_get_users_courses':
            return [_course(42)];
          case 'mod_assign_get_assignments':
            return {
              'courses': [_courseAssignments(42, [])],
            };
          case 'mod_forum_get_forums_by_courses':
            return [
              {'id': 7, 'course': 42, 'type': 'news'},
            ];
          case 'mod_forum_get_forum_discussions_paginated':
            expect(params['sortby'], 'timemodified');
            expect(params['page'], 0);
            return {
              'discussions': [_discussion(9)],
              'warnings': [],
            };
          default:
            throw StateError(function);
        }
      });
      final result = await client.synchronize('fixture', since: _now);
      expect(result.announcementsVerified, isTrue);
      expect(result.announcements.single.externalId, '9');
    },
  );

  test(
    'grade report containing malformed item metadata cannot prove withdrawal',
    () {
      final assignment = MoodleAssignment(
        externalId: '23',
        courseId: '42',
        name: 'Project',
        dueAt: _now,
        url: 'https://moodle.isep.ipp.pt',
      );
      final result = MoodleClient.decodeAssignmentMarks(
        {
          'usergrades': [
            {
              'courseid': 42,
              'userid': 1,
              'gradeitems': [{}],
            },
          ],
        },
        courseId: 42,
        userId: 1,
        assignments: [assignment],
      );
      expect(result, isNull);
    },
  );
  for (final duplicateFirst in [true, false]) {
    test('a repeated instance cannot hide a cross-batch module conflict '
        '(duplicate first: $duplicateFirst)', () async {
      final duplicate = _assignment(1, module: 82);
      final conflicting = _assignment(2, module: 82);
      final client = _client(
        (function, params) => switch (function) {
          'core_webservice_get_site_info' => {'userid': 1, 'functions': []},
          'core_enrol_get_users_courses' => [
            for (var id = 1; id <= 11; id++) _course(id),
          ],
          'mod_assign_get_assignments' => {
            'courses': [
              for (final id
                  in params.entries
                      .where((e) => e.key.toString().startsWith('courseids['))
                      .map((e) => e.value as int))
                _courseAssignments(id, [
                  if (id == 1) _assignment(1, module: 81),
                  if (id == 10) duplicateFirst ? duplicate : conflicting,
                  if (id == 11) duplicateFirst ? conflicting : duplicate,
                  if (id == 11) _assignment(3, module: 83),
                ]),
            ],
          },
          _ => throw StateError(function),
        },
      );
      final result = await client.synchronize('fixture', since: _now);
      expect(result.assignmentSnapshotComplete, isFalse);
      expect(result.assignments.map((a) => a.externalId), ['3']);
    });
  }
  test(
    'duplicate course-module identity across assignment instances remains ambiguous',
    () async {
      final client = _client(
        (function, _) => switch (function) {
          'core_webservice_get_site_info' => {'userid': 1},
          'core_enrol_get_users_courses' => [_course(42)],
          'mod_assign_get_assignments' => {
            'courses': [
              _courseAssignments(42, [
                _assignment(1, module: 81),
                _assignment(2, module: 81),
                _assignment(3, module: 83),
              ]),
            ],
          },
          'mod_forum_get_forums_by_courses' => [],
          _ => throw StateError(function),
        },
      );
      final result = await client.synchronize('fixture');
      expect(result.assignmentsVerified, isFalse);
      expect(result.assignments.single.externalId, '3');
    },
  );
}
