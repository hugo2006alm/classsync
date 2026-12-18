import 'package:classsync/core/integrations/notion/notion_client.dart';
import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 200),
            );
            return;
          }
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: {'has_more': false, 'results': <dynamic>[]},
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
