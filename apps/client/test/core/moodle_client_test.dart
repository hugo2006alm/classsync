import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'joins a differently named Moodle grade on its assignment ID, including on incremental refresh',
    () async {
      const assignmentId = 23, moduleId = 83, courseId = 42, userId = 11;
      const function = 'gradereport_user_get_grade_items';
      final due =
          DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch ~/
          1000;
      final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
      var hideGrade = false;
      var gradeReads = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final params = request.data as Map;
            final data = switch (params['wsfunction']) {
              'core_webservice_get_site_info' => {
                'userid': userId,
                'functions': [
                  {'name': function},
                ],
              },
              'core_enrol_get_users_courses' => [
                {'id': courseId, 'fullname': 'Networks'},
              ],
              'mod_assign_get_assignments' => {
                'courses': [
                  {
                    'id': courseId,
                    'assignments': [
                      {
                        'id': assignmentId,
                        'cmid': moduleId,
                        'name': 'Due: Project delivery',
                        'duedate': due,
                        'timemodified': due - 864000,
                      },
                    ],
                  },
                ],
              },
              'mod_assign_get_submission_status' => {},
              function => {
                'usergrades': [
                  {
                    'userid': userId,
                    'courseid': courseId,
                    'gradeitems': [
                      {
                        'itemtype': 'mod',
                        'itemmodule': 'assign',
                        'iteminstance': assignmentId,
                        'itemnumber': 0,
                        'cmid': moduleId,
                        'itemname': 'Final project assessment',
                        'graderaw': 17.5,
                        'grademax': 20,
                        'gradeishidden': hideGrade,
                      },
                      {
                        'itemtype': 'manual',
                        'itemname': 'Due: Project delivery',
                        'graderaw': 5,
                        'grademax': 20,
                      },
                      {
                        'itemtype': 'mod',
                        'itemmodule': 'quiz',
                        'iteminstance': assignmentId,
                        'itemnumber': 0,
                        'graderaw': 2,
                        'grademax': 20,
                      },
                    ],
                  },
                ],
                'warnings': [],
              },
              'mod_forum_get_forums_by_courses' => [],
              _ => throw StateError('Unexpected fixture function'),
            };
            if (params['wsfunction'] == function) {
              gradeReads++;
              expect(params['courseid'], courseId);
              expect(params['userid'], userId);
            }
            handler.resolve(
              Response<dynamic>(
                requestOptions: request,
                statusCode: 200,
                data: data,
              ),
            );
          },
        ),
      );
      final client = MoodleClient(dio: dio);
      final synced = await client.synchronize('fixture', since: DateTime.now());
      final assignment = synced.assignments.single;
      expect(assignment.name, 'Due: Project delivery');
      expect(assignment.moduleId, '83');
      expect(assignment.markChecked, isTrue);
      expect(assignment.mark?.value, 17.5);
      expect(assignment.mark?.maximum, 20);
      hideGrade = true;
      final next = (await client.synchronize(
        'fixture',
        since: DateTime.now(),
      )).assignments.single;
      expect(next.markChecked, isTrue);
      expect(next.mark, isNull);
      expect(gradeReads, 2);
    },
  );

  test(
    'Moodle grade identity rejects another account, course, module, or ambiguous item',
    () {
      final a = MoodleAssignment(
        externalId: '23',
        moduleId: '83',
        courseId: '42',
        name: 'Assessment',
        dueAt: DateTime.now(),
        url: 'https://moodle.isep.ipp.pt',
      );
      final primary = {
        'itemtype': 'mod',
        'itemmodule': 'assign',
        'iteminstance': 23,
        'itemnumber': 0,
        'cmid': 83,
        'graderaw': 0,
        'grademax': 20,
      };
      List<Map<String, Object>> rows(
        List<Object> entries, {
        int user = 11,
        int course = 42,
      }) => [
        {'userid': user, 'courseid': course, 'gradeitems': entries},
      ];
      Map<String, MoodleAssignmentMark>? decode(List<Object> rows) =>
          MoodleClient.decodeAssignmentMarks(
            {'usergrades': rows},
            courseId: 42,
            userId: 11,
            assignments: [a],
          );
      expect(decode(rows([primary]))?['23']?.value, 0);
      expect(decode(rows([primary], user: 12)), isNull);
      expect(decode(rows([primary], course: 43)), isNull);
      expect(decode(rows([primary, primary])), isEmpty);
      for (final diff in <Map<String, Object>>[
        {'cmid': 84},
        {'gradehiddenbydate': true},
        {'gradeishidden': 1},
        {'itemnumber': 1},
        {'gradeneedsupdate': true},
        {'scaleid': 2},
        {'graderaw': -1},
      ]) {
        expect(
          decode(
            rows([
              {...primary, ...diff},
            ]),
          ),
          isEmpty,
          reason: diff.keys.single,
        );
      }
    },
  );

  test('exchanges credentials for a Moodle mobile token using POST', () async {
    late RequestOptions request;
    final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          request = options;
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {'token': 'mobile-token'},
            ),
          );
        },
      ),
    );

    final token = await MoodleClient(
      dio: dio,
    ).authenticate(username: ' student ', password: 'secret');

    expect(token, 'mobile-token');
    expect(request.method, 'POST');
    expect(request.uri.path, '/login/token.php');
    expect(request.queryParameters, isEmpty);
    expect(request.contentType, Headers.formUrlEncodedContentType);
    expect(request.data, {
      'username': 'student',
      'password': 'secret',
      'service': MoodleClient.mobileService,
    });
  });

  test('maps rejected Moodle credentials to an actionable error', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: {
              'error': 'Invalid login, please try again',
              'errorcode': 'invalidlogin',
            },
          ),
        ),
      ),
    );

    await expectLater(
      MoodleClient(
        dio: dio,
      ).authenticate(username: 'student', password: 'wrong'),
      throwsA(
        isA<IntegrationException>()
            .having((error) => error.code, 'code', 'invalidlogin')
            .having(
              (error) => error.userMessage,
              'message',
              'The Moodle username or password is incorrect.',
            ),
      ),
    );
  });

  test('decodes stable Moodle course IDs', () {
    final values = MoodleClient.decodeCourses([
      {'id': 42, 'fullname': 'Bases de Dados', 'shortname': 'BDAD'},
    ], baseUrl: 'https://moodle.isep.ipp.pt');
    expect(values.single.externalId, '42');
    expect(values.single.url, endsWith('course/view.php?id=42'));
  });

  test(
    'decodes assignment due dates without duplicates by generated identity',
    () {
      final values = MoodleClient.decodeAssignments({
        'courses': [
          {
            'id': 42,
            'assignments': [
              {'id': 7, 'cmid': 70, 'name': 'Project', 'duedate': 1800000000},
            ],
          },
        ],
      }, baseUrl: 'https://moodle.isep.ipp.pt');
      expect(values.single.externalId, '7');
      expect(values.single.courseId, '42');
      expect(values.single.dueAt.isUtc, isTrue);
    },
  );

  test('decodes relevant news discussions with source link', () {
    final values = MoodleClient.decodeAnnouncements(
      {
        'discussions': [
          {
            'discussion': 9,
            'name': 'Assessment update',
            'message': '<p>Room changed to <strong>B301</strong>.</p>',
            'created': 1800000000,
          },
        ],
      },
      courseId: '42',
      baseUrl: 'https://moodle.isep.ipp.pt',
    );
    expect(values.single.preview, 'Room changed to B301.');
    expect(values.single.url, endsWith('mod/forum/discuss.php?d=9'));
  });

  test('decodes connected student submission state without inferring it', () {
    expect(
      MoodleClient.decodeSubmissionState({
        'lastattempt': {
          'submission': {'status': 'submitted'},
        },
      }),
      'submitted',
    );
    expect(MoodleClient.decodeSubmissionState({'lastattempt': {}}), isNull);
  });

  test('incremental assignment decode keeps only changed records', () {
    final values = MoodleClient.decodeAssignments(
      {
        'courses': [
          {
            'id': 42,
            'assignments': [
              {
                'id': 7,
                'name': 'Old',
                'duedate': 1800000000,
                'timemodified': 1700000000,
              },
              {
                'id': 8,
                'name': 'Changed',
                'duedate': 1800000000,
                'timemodified': 1800000000,
              },
            ],
          },
        ],
      },
      baseUrl: 'https://moodle.isep.ipp.pt',
      since: DateTime.fromMillisecondsSinceEpoch(
        1750000000 * 1000,
        isUtc: true,
      ),
    );
    expect(values.map((item) => item.externalId), ['8']);
  });

  test(
    'missing news discussions do not discard courses and assignments',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final function = (options.data as Map)['wsfunction'];
            expect(options.method, 'POST');
            expect(options.queryParameters, isEmpty);
            final data = switch (function) {
              'core_webservice_get_site_info' => {'userid': 1},
              'core_enrol_get_users_courses' => [
                {'id': 42, 'fullname': 'Bases de Dados', 'shortname': 'BDAD'},
              ],
              'mod_assign_get_assignments' => {
                'courses': [
                  {'id': 42, 'assignments': <Object>[]},
                ],
              },
              'mod_forum_get_forums_by_courses' => [
                {'id': 7, 'type': 'news', 'course': 42},
              ],
              'mod_forum_get_forum_discussions_paginated' => {
                'exception': 'dml_missing_record_exception',
                'errorcode': 'invalidrecord',
                'message': 'Record not found',
              },
              _ => throw StateError('Unexpected Moodle call: $function'),
            };
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: data,
              ),
            );
          },
        ),
      );

      final bundle = await MoodleClient(dio: dio).synchronize('token');

      expect(bundle.courses, hasLength(1));
      expect(bundle.announcements, isEmpty);
    },
  );

  test('restricted forum listing never blocks valid assignments', () async {
    final calls = <String>[];
    final near =
        DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch ~/
        1000;
    final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final function = (request.data as Map)['wsfunction'] as String;
          calls.add(function);
          final data = switch (function) {
            'core_webservice_get_site_info' => {'userid': 1},
            'core_enrol_get_users_courses' => [
              {'id': 42, 'fullname': 'Structures', 'shortname': 'EDAD'},
            ],
            'mod_assign_get_assignments' => {
              'courses': [
                {
                  'id': 42,
                  'assignments': [
                    for (var i = 0; i < 16; i++)
                      {'id': i + 1, 'name': 'Exercise $i', 'duedate': near + i},
                  ],
                },
              ],
            },
            'mod_assign_get_submission_status' => {
              'lastattempt': {
                'submission': {'status': 'submitted'},
              },
            },
            'mod_forum_get_forums_by_courses' => {
              'exception': 'required_capability_exception',
              'errorcode': 'nopermissions',
            },
            _ => throw StateError('Unexpected Moodle call: $function'),
          };
          handler.resolve(
            Response<dynamic>(
              requestOptions: request,
              statusCode: 200,
              data: data,
            ),
          );
        },
      ),
    );
    final bundle = await MoodleClient(dio: dio).synchronize('fixture');
    expect(bundle.assignments, hasLength(16));
    expect(bundle.announcementsVerified, isFalse);
    expect(
      calls.where((call) => call == 'mod_assign_get_submission_status'),
      hasLength(12),
    );
  });

  test(
    'Moodle reads verified course batches and distinguishes missing courses',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
      final requested = <List<int>>[];
      final deadline =
          DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch ~/
          1000;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.uri.query, isEmpty);
            expect(options.followRedirects, isFalse);
            final params = options.data as Map;
            final function = params['wsfunction'];
            final Object data;
            switch (function) {
              case 'core_webservice_get_site_info':
                data = {'userid': 1};
              case 'core_enrol_get_users_courses':
                data = [
                  for (var index = 1; index <= 11; index++)
                    {'id': index, 'fullname': 'Course $index'},
                ];
              case 'mod_assign_get_assignments':
                requested.add(
                  params.entries
                      .where(
                        (entry) =>
                            (entry.key as String).startsWith('courseids'),
                      )
                      .map((entry) => entry.value as int)
                      .toList(),
                );
                if (requested.length == 1) {
                  data = {
                    'courses': [
                      for (var index = 1; index <= 10; index++)
                        {
                          'id': index,
                          'assignments': index == 1
                              ? [
                                  {
                                    'id': 42,
                                    'name': 'Project',
                                    'duedate': deadline,
                                  },
                                ]
                              : <Object>[],
                        },
                    ],
                  };
                } else {
                  data = {
                    'courses': <Object>[],
                    'warnings': [
                      {'warningcode': '2', 'message': 'Untrusted diagnostic'},
                    ],
                  };
                }
              case 'mod_assign_get_submission_status':
                data = {};
              case 'mod_forum_get_forums_by_courses':
                data = [];
              default:
                throw StateError('Unexpected fixture function: $function');
            }
            handler.resolve(
              Response(requestOptions: options, statusCode: 200, data: data),
            );
          },
        ),
      );
      final bundle = await MoodleClient(dio: dio).synchronize('synthetic');
      expect(requested.map((items) => items.length), [10, 1]);
      expect(bundle.assignments.single.externalId, '42');
      expect(bundle.assignmentsVerified, isFalse);
      expect(bundle.announcementsVerified, isTrue);
    },
  );

  test(
    'only official visibility exclusions leave complete Moodle assignments verified',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
      var warnings = <Object>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final function = (options.data as Map)['wsfunction'];
            final response = switch (function) {
              'core_webservice_get_site_info' => {'userid': 1},
              'core_enrol_get_users_courses' => [
                {'id': 42, 'fullname': 'Course'},
              ],
              'mod_assign_get_assignments' => {
                'courses': [
                  {
                    'id': 42,
                    'assignments': [
                      {
                        'id': 7,
                        'cmid': 84,
                        'name': 'Published project',
                        'duedate': 1700000000,
                      },
                    ],
                  },
                ],
                'warnings': warnings,
              },
              'mod_forum_get_forums_by_courses' => [],
              _ => throw StateError('Unexpected fixture function: $function'),
            };
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: response,
              ),
            );
          },
        ),
      );
      final client = MoodleClient(dio: dio);
      for (final (item, code, id, verified) in [
        ('module', '1', 85, true),
        ('module', '1', 84, false), // Contradicts a visible assignment.
        ('module', '2', 85, false),
        ('module', '1', 0, false),
        ('course', '1', 42, false),
        ('course', '2', 42, false),
      ]) {
        warnings = [
          {'item': item, 'warningcode': code, 'itemid': id},
        ];
        final result = await client.synchronize('fixture');
        expect(result.assignments.single.externalId, '7');
        expect(result.assignmentsVerified, verified, reason: '$item/$code/$id');
      }
    },
  );

  test('bounds Moodle response bodies', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://moodle.isep.ipp.pt'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: {'userid': 1},
            headers: Headers.fromMap({
              'content-length': ['2097153'],
            }),
          ),
        ),
      ),
    );
    await expectLater(
      MoodleClient(dio: dio).testConnection('token'),
      throwsA(
        isA<IntegrationException>().having(
          (error) => error.code,
          'code',
          'response_too_large',
        ),
      ),
    );
  });
}
