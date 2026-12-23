import 'package:classsync/core/integrations/notion/notion_client.dart';
import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'review: malformed or incomplete Notion lookup never means missing',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.notion.com/v1'));
      Map<String, dynamic> body = {};
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: request,
                statusCode: 200,
                data: body,
              ),
            );
          },
        ),
      );
      final client = NotionClient(dio: dio);
      Future<NotionPageRef?> find() => client.findSummaryByFirefliesId(
        token: 'fixture',
        dataSourceId: 'source',
        firefliesId: 'recording',
      );
      for (final malformed in <Map<String, dynamic>>[
        {},
        {'object': 'list', 'results': []},
        {
          'object': 'list',
          'has_more': true,
          'results': [],
          'next_cursor': 'next',
        },
        {
          'object': 'list',
          'has_more': false,
          'results': [],
          'next_cursor': 'still-more',
        },
        {
          'object': 'list',
          'has_more': false,
          'results': [
            {'object': 'data_source', 'id': 'wrong-object'},
          ],
        },
      ]) {
        body = malformed;
        await expectLater(
          find(),
          throwsA(isA<IntegrationException>()),
          reason: malformed.toString(),
        );
      }
      body = {
        'object': 'list',
        'has_more': false,
        'next_cursor': null,
        'results': [],
      };
      expect(await find(), isNull);
      final page = {
        'object': 'page',
        'id': 'page',
        'in_trash': false,
        'parent': {'type': 'data_source_id', 'data_source_id': 'source'},
        'properties': {
          'Fireflies ID': {
            'rich_text': [
              {'plain_text': 'recording'},
            ],
          },
        },
      };
      body['results'] = [page];
      expect((await find())?.id, 'page');
      for (final override in <Map<String, dynamic>>[
        {'id': ''},
        {'in_trash': true},
        {'is_archived': true},
        {
          'parent': {'type': 'data_source_id', 'data_source_id': 'elsewhere'},
        },
        {
          'properties': {
            'Fireflies ID': {
              'rich_text': [
                {'plain_text': 'unrelated'},
              ],
            },
          },
        },
        {
          'properties': {
            'Fireflies ID': {
              'rich_text': [
                null,
                {'plain_text': 'recording'},
              ],
            },
          },
        },
      ]) {
        body['results'] = [
          {...page, ...override},
        ];
        await expectLater(
          find(),
          throwsA(isA<IntegrationException>()),
          reason: override.toString(),
        );
      }
    },
  );

  test(
    'archival is scoped, recoverable, and does not send a Trash flag',
    () async {
      final writes = <RequestOptions>[];
      var archived = false;
      var wrongParent = true;
      var hasManagedMarker = false;
      final dio = Dio(BaseOptions(baseUrl: 'https://api.notion.com/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.path.startsWith('/blocks/')) {
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'has_more': false,
                    'results': [
                      if (hasManagedMarker)
                        {
                          'type': 'paragraph',
                          'paragraph': {
                            'rich_text': [
                              {
                                'href':
                                    'https://classsync.invalid/generated/a123000000000000/1/1',
                              },
                            ],
                          },
                        },
                    ],
                  },
                ),
              );
              return;
            }
            final id = request.path.split('/').last;
            if (request.method == 'PATCH') {
              writes.add(request);
              expect(id, 'old');
              expect(request.headers['notion-version'], '2026-12-01');
              expect(request.data, {'is_archived': true});
              archived = true;
            }
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: request,
                statusCode: 200,
                data: {
                  'object': 'page',
                  'id': id,
                  'in_trash': false,
                  'is_archived': id == 'old' && archived,
                  'parent': {
                    'type': 'data_source_id',
                    'data_source_id': id == 'old' && wrongParent
                        ? 'wrong-source'
                        : 'right-source',
                  },
                  'properties': {
                    'Fireflies ID': {
                      'rich_text': [
                        {'plain_text': 'recording'},
                      ],
                    },
                  },
                },
              ),
            );
          },
        ),
      );
      final notion = NotionClient(dio: dio);
      Future<void> run(String old, String newlyWritten) =>
          notion.archiveSupersededSummary(
            token: 'fixture',
            oldPageId: old,
            publishedPageId: newlyWritten,
            dataSourceId: 'right-source',
            firefliesId: 'recording',
          );
      await expectLater(
        run('old', 'old'),
        throwsA(isA<IntegrationException>()),
      );
      await expectLater(
        run('old', 'new'),
        throwsA(isA<IntegrationException>()),
      );
      expect(writes, isEmpty);
      wrongParent = false;
      await expectLater(
        run('old', 'new'),
        throwsA(isA<IntegrationException>()),
      );
      expect(writes, isEmpty);
      hasManagedMarker = true;
      await run('old', 'new');
      await run('old', 'new');
      expect(writes, hasLength(1));
    },
  );

  test('summary append retries a transient first-page conflict', () async {
    var patchCalls = 0;
    final visible = <Map<String, dynamic>>[];
    final dio = Dio(BaseOptions(baseUrl: 'https://api.notion.com/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'PATCH') {
            patchCalls += 1;
            if (patchCalls == 1) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response<void>(
                    requestOptions: options,
                    statusCode: 409,
                  ),
                ),
              );
              return;
            }
            visible.add({
              ...Map<String, dynamic>.from(options.data['children'][0] as Map),
              'id': 'new-wrapper',
              'has_children': true,
            });
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 200),
            );
            return;
          }
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: {'has_more': false, 'results': visible},
            ),
          );
        },
      ),
    );

    await NotionClient(dio: dio).ensureSummaryContent(
      token: 'secret',
      pageId: 'new-page',
      summary: const LectureSummary(
        title: 'Lecture',
        context: 'Context',
        objectives: [],
        sections: [],
        conclusions: [],
      ),
      lectureDate: DateTime.utc(2026, 9, 21),
      firefliesUrl: null,
    );

    expect(patchCalls, 2);
  });

  test(
    'read-only summary reader never deletes a prior or partial generated revision',
    () async {
      final writes = <RequestOptions>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://api.notion.com/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method != 'GET') writes.add(options);
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'has_more': false,
                  'results': [
                    {
                      'id': 'old',
                      'type': 'paragraph',
                      'has_children': false,
                      'paragraph': {
                        'rich_text': [
                          {
                            'href':
                                'https://classsync.invalid/generated/a123000000000000/1/1',
                          },
                        ],
                      },
                    },
                    {
                      'id': 'partial',
                      'type': 'paragraph',
                      'has_children': false,
                      'paragraph': {
                        'rich_text': [
                          {
                            'href':
                                'https://classsync.invalid/generated/b123000000000000/1/2',
                          },
                        ],
                      },
                    },
                    {
                      'id': 'note',
                      'type': 'paragraph',
                      'has_children': false,
                      'paragraph': {
                        'rich_text': [
                          {'plain_text': 'User note'},
                        ],
                      },
                    },
                  ],
                },
              ),
            );
          },
        ),
      );
      final content = await NotionClient(
        dio: dio,
      ).readPageContent(token: 'fixture', pageId: 'page');
      expect(writes, isEmpty);
      expect(content.map((block) => block.text), contains('User note'));
    },
  );

  test(
    'publication waits for revision visibility and never deletes unmarked user blocks',
    () async {
      final visible = <Map<String, dynamic>>[
        {
          'id': 'old-wrapper',
          'type': 'paragraph',
          'has_children': true,
          'paragraph': {
            'rich_text': [
              {
                'href':
                    'https://classsync.invalid/generated/a123000000000000/1/1',
              },
            ],
          },
        },
        {
          'id': 'user-note',
          'type': 'paragraph',
          'has_children': false,
          'paragraph': {
            'rich_text': [
              {'plain_text': 'User note'},
            ],
          },
        },
      ];
      Map<String, dynamic>? pending;
      final deletes = <String>[];
      var patches = 0;
      var checkpoints = 0;
      final dio = Dio(BaseOptions(baseUrl: 'https://api.notion.com/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method == 'PATCH') {
              patches++;
              pending = {
                ...Map<String, dynamic>.from(
                  options.data['children'][0] as Map,
                ),
                'id': 'new-wrapper',
                'has_children': true,
              };
              handler.resolve(
                Response<void>(requestOptions: options, statusCode: 200),
              );
              return;
            }
            if (options.method == 'DELETE') {
              final id = options.path.split('/').last;
              deletes.add(id);
              visible.removeWhere((block) => block['id'] == id);
              handler.resolve(
                Response<void>(requestOptions: options, statusCode: 200),
              );
              return;
            }
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: {'has_more': false, 'results': visible},
              ),
            );
          },
        ),
      );
      final notion = NotionClient(dio: dio);
      Future<void> publish() => notion.ensureSummaryContent(
        token: 'fixture',
        pageId: 'page',
        summary: const LectureSummary(
          title: 'Lecture',
          context: 'Summary',
          sections: [],
        ),
        lectureDate: DateTime.utc(2026),
        firefliesUrl: null,
        onCheckpoint: () async {
          checkpoints++;
        },
      );
      await expectLater(
        publish(),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'revision_not_visible',
          ),
        ),
      );
      expect(patches, 1);
      expect(deletes, isEmpty);
      expect(
        visible.map((block) => block['id']),
        containsAll(['old-wrapper', 'user-note']),
      );
      // Notion makes the accepted write visible later. Retry must not append again.
      visible.add(pending!);
      await publish();
      expect(patches, 1);
      expect(deletes, ['old-wrapper']);
      expect(
        visible.map((block) => block['id']),
        containsAll(['new-wrapper', 'user-note']),
      );
      expect(checkpoints, 2);
    },
  );

  test(
    'ambiguous Fireflies marker fails closed instead of guessing a page',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.notion.com/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.data['page_size'], 2);
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'object': 'list',
                  'next_cursor': null,
                  'results': [
                    {'id': 'one'},
                    {'id': 'two'},
                  ],
                  'has_more': false,
                },
              ),
            );
          },
        ),
      );
      await expectLater(
        NotionClient(dio: dio).findSummaryByFirefliesId(
          token: 'fixture',
          dataSourceId: 'source',
          firefliesId: 'recording',
        ),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            'summary_identity_ambiguous',
          ),
        ),
      );
    },
  );

  test('readPageContent preserves rich Notion formatting metadata', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.notion.com/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'has_more': false,
                'results': [
                  {
                    'id': 'paragraph',
                    'type': 'paragraph',
                    'has_children': false,
                    'paragraph': {
                      'color': 'blue_background',
                      'rich_text': [
                        {
                          'plain_text': 'Important ',
                          'annotations': {'bold': true},
                        },
                        {
                          'plain_text': 'source',
                          'href': 'https://app.fireflies.ai/view/example',
                          'annotations': {'italic': true, 'underline': true},
                        },
                      ],
                    },
                  },
                  {
                    'id': 'callout',
                    'type': 'callout',
                    'has_children': false,
                    'callout': {
                      'color': 'yellow_background',
                      'icon': {'type': 'emoji', 'emoji': '💡'},
                      'rich_text': [
                        {'plain_text': 'Remember this'},
                      ],
                    },
                  },
                  {
                    'id': 'code',
                    'type': 'code',
                    'has_children': false,
                    'code': {
                      'language': 'dart',
                      'rich_text': [
                        {'plain_text': 'final answer = 42;'},
                      ],
                    },
                  },
                  {
                    'id': 'todo',
                    'type': 'to_do',
                    'has_children': false,
                    'to_do': {
                      'checked': true,
                      'rich_text': [
                        {'plain_text': 'Review lecture'},
                      ],
                    },
                  },
                ],
              },
            ),
          );
        },
      ),
    );

    final blocks = await NotionClient(
      dio: dio,
    ).readPageContent(token: 'secret', pageId: 'page');

    expect(blocks, hasLength(4));
    expect(blocks[0].text, 'Important source');
    expect(blocks[0].color, 'blue_background');
    expect(blocks[0].spans[0].bold, isTrue);
    expect(blocks[0].spans[1].italic, isTrue);
    expect(blocks[0].spans[1].underline, isTrue);
    expect(blocks[0].spans[1].href, 'https://app.fireflies.ai/view/example');
    expect(blocks[1].icon, '💡');
    expect(blocks[1].color, 'yellow_background');
    expect(blocks[2].language, 'dart');
    expect(blocks[3].checked, isTrue);
  });
}
