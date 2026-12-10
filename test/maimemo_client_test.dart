import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/maimemo_client.dart';

const _settings = AppSettings(maimemoToken: 'test-token');

Map<String, Object?> _notepad(int i) => {
  'id': 'np-$i',
  'type': 'WORD',
  'status': 'PUBLISHED',
  'title': 'Notepad $i',
  'brief': 'brief $i',
  'tags': ['LingoX'],
  'created_time': '2026-01-01T00:00:00Z',
  'updated_time': '2026-01-01T00:00:00Z',
};

http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<T> _runWithMock<T>(
  List<http.Request> requests,
  http.Response Function(http.Request) handler,
  Future<T> Function() body,
) {
  return http.runWithClient(body, () {
    return MockClient((req) async {
      requests.add(req);
      return handler(req);
    });
  });
}

http.Response _ok(Map<String, Object?> data) =>
    _json({'success': true, 'errors': [], 'data': data}, 200);

Map<String, dynamic> _bodyOf(http.Request req) =>
    jsonDecode(req.body) as Map<String, dynamic>;

void main() {
  group('MaiMemoClient.listNotepads', () {
    late List<http.Request> requests;

    setUp(() => requests = []);

    Future<T> withMock<T>(
      http.Response Function(http.Request) handler,
      Future<T> Function() body,
    ) {
      return http.runWithClient(body, () {
        return MockClient((req) async {
          requests.add(req);
          return handler(req);
        });
      });
    }

    test('pages through 23 notepads as 10/10/3', () async {
      final all = List.generate(23, _notepad);
      final result = await withMock(
        (req) {
          final offset = int.parse(req.url.queryParameters['offset']!);
          final page = all.skip(offset).take(10).toList();
          return _json({
            'success': true,
            'errors': [],
            'data': {'notepads': page},
          }, 200);
        },
        () => MaiMemoClient().listNotepads(_settings),
      );

      expect(result.length, 23);
      expect(result.first.id, 'np-0');
      expect(result.last.title, 'Notepad 22');
      expect(requests.length, 3);
      expect(
        requests.map((r) => r.url.queryParameters['limit']).toSet(),
        {'10'},
      );
      expect(
        requests.map((r) => r.url.queryParameters['offset']).toList(),
        ['0', '10', '20'],
      );
      expect(requests.first.headers['Authorization'], 'Bearer test-token');
    });

    test('stops after an exactly-full page followed by an empty page', () async {
      final all = List.generate(10, _notepad);
      final result = await withMock(
        (req) {
          final offset = int.parse(req.url.queryParameters['offset']!);
          final page = all.skip(offset).take(10).toList();
          return _json({
            'success': true,
            'errors': [],
            'data': {'notepads': page},
          }, 200);
        },
        () => MaiMemoClient().listNotepads(_settings),
      );

      expect(result.length, 10);
      expect(requests.length, 2);
    });

    test('formats API error objects without a raw map dump', () async {
      await expectLater(
        withMock(
          (req) => _json({
            'success': false,
            'errors': [
              {
                'code': 'common_invalid_param',
                'msg': 'Invalid parameters',
                'info': "property 'limit' must be <= 10",
              },
            ],
            'data': null,
          }, 400),
          () => MaiMemoClient().listNotepads(_settings),
        ),
        throwsA(
          isA<StateError>()
              .having(
                (e) => e.message,
                'message',
                contains("property 'limit' must be <= 10"),
              )
              .having(
                (e) => e.message,
                'message',
                isNot(contains('{code:')),
              ),
        ),
      );
    });

    test('reports the HTTP status for a non-JSON gateway body', () async {
      await expectLater(
        withMock(
          (req) => http.Response(
            '<html><body>502 Bad Gateway</body></html>',
            502,
            headers: {'content-type': 'text/html'},
          ),
          () => MaiMemoClient().listNotepads(_settings),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('HTTP 502'),
          ),
        ),
      );
    });
  });

  group('MaiMemoClient vocabulary lookup', () {
    test('lookupVocabularyIds sends one de-duplicated batch', () async {
      final requests = <http.Request>[];
      final result = await _runWithMock(
        requests,
        (req) => _ok({
          'voc': [
            {'id': 'v-abandon', 'spelling': 'abandon'},
            {'id': 'v-spring', 'spelling': 'spring'},
          ],
        }),
        () => MaiMemoClient().lookupVocabularyIds(_settings, [
          '  Abandon ',
          'abandon',
          '',
          'spring',
          'notawordxyz',
        ]),
      );

      expect(requests.length, 1);
      expect(
        requests.first.url.path,
        '/open/api/v1/memo/vocabulary/query',
      );
      expect(requests.first.method, 'POST');
      expect(_bodyOf(requests.first)['spellings'], [
        'Abandon',
        'spring',
        'notawordxyz',
      ]);
      expect(result, {'abandon': 'v-abandon', 'spring': 'v-spring'});
    });

    test('lookupVocabularyIds with empty input makes no request', () async {
      final requests = <http.Request>[];
      final result = await _runWithMock(
        requests,
        (req) => _ok({'voc': []}),
        () => MaiMemoClient().lookupVocabularyIds(_settings, ['', '  ']),
      );

      expect(result, isEmpty);
      expect(requests, isEmpty);
    });

    test('queryVocabulary keeps working on top of the batch lookup', () async {
      final requests = <http.Request>[];
      final voc = await _runWithMock(
        requests,
        (req) => _ok({
          'voc': [
            {'id': 'v-abandon', 'spelling': 'abandon'},
          ],
        }),
        () => MaiMemoClient().queryVocabulary(_settings, ' Abandon '),
      );

      expect(requests.length, 1);
      expect(voc?.id, 'v-abandon');
      expect(voc?.spelling, 'abandon');
    });
  });

  group('MaiMemoClient.addWordsBySpelling', () {
    test('one lookup then one add_words with found ids and advance', () async {
      final requests = <http.Request>[];
      final report = await _runWithMock(
        requests,
        (req) => req.url.path.endsWith('vocabulary/query')
            ? _ok({
                'voc': [
                  {'id': 'v1', 'spelling': 'abandon'},
                  {'id': 'v2', 'spelling': 'spring'},
                ],
              })
            : _ok({'added_count': 2}),
        () => MaiMemoClient().addWordsBySpelling(
          _settings,
          ['abandon', 'spring', 'notawordxyz', 'Spring'],
          advance: true,
        ),
      );

      expect(requests.length, 2);
      expect(requests[1].url.path, '/open/api/v1/memo/study/add_words');
      final body = _bodyOf(requests[1]);
      expect(body['words'], [
        {'id': 'v1'},
        {'id': 'v2'},
      ]);
      expect(body['advance'], true);
      expect(report.requested, 3);
      expect(report.found, 2);
      expect(report.added, 2);
      expect(report.notFound, ['notawordxyz']);
    });

    test('no add_words request when nothing is found', () async {
      final requests = <http.Request>[];
      final report = await _runWithMock(
        requests,
        (req) => _ok({'voc': []}),
        () => MaiMemoClient().addWordsBySpelling(_settings, ['zzzz']),
      );

      expect(requests.length, 1);
      expect(report.found, 0);
      expect(report.added, 0);
      expect(report.notFound, ['zzzz']);
    });

    test('empty input makes no request', () async {
      final requests = <http.Request>[];
      final report = await _runWithMock(
        requests,
        (req) => _ok({}),
        () => MaiMemoClient().addWordsBySpelling(_settings, [' ', '']),
      );

      expect(requests, isEmpty);
      expect(report.requested, 0);
      expect(report.notFound, isEmpty);
    });
  });

  group('MaiMemoClient.getMyNotes', () {
    test('unknown word returns [] after one lookup request', () async {
      final requests = <http.Request>[];
      final notes = await _runWithMock(
        requests,
        (req) => _ok({'voc': []}),
        () => MaiMemoClient().getMyNotes(_settings, 'notawordxyz'),
      );

      expect(notes, isEmpty);
      expect(requests.length, 1);
    });

    test('known word fetches notes by voc_id and respects limit', () async {
      final requests = <http.Request>[];
      final notes = await _runWithMock(
        requests,
        (req) => req.url.path.endsWith('vocabulary/query')
            ? _ok({
                'voc': [
                  {'id': 'v1', 'spelling': 'abandon'},
                ],
              })
            : _ok({
                'notes': [
                  {'id': 1, 'note_type': 'x', 'note': ' first ', 'status': 'PUBLISHED'},
                  {'id': 2, 'note_type': 'x', 'note': '  ', 'status': 'PUBLISHED'},
                  {'id': 3, 'note_type': 'x', 'note': 'second', 'status': 'PUBLISHED'},
                  {'id': 4, 'note_type': 'x', 'note': 'third', 'status': 'PUBLISHED'},
                ],
              }),
        () => MaiMemoClient().getMyNotes(_settings, 'abandon', limit: 2),
      );

      expect(notes, ['first', 'second']);
      expect(requests.length, 2);
      expect(requests[1].method, 'GET');
      expect(requests[1].url.path, '/open/api/v1/memo/notes');
      expect(requests[1].url.queryParameters['voc_id'], 'v1');
    });
  });

  group('MaiMemoClient.getStudyProgress', () {
    test('parses finished/total/study_time, defaults when absent', () async {
      final requests = <http.Request>[];
      final progress = await _runWithMock(
        requests,
        (req) => _ok({
          'progress': {'finished': 12, 'total': 60, 'study_time': 3456},
        }),
        () => MaiMemoClient().getStudyProgress(_settings),
      );
      expect(progress.finished, 12);
      expect(progress.total, 60);
      expect(progress.studyTimeMs, 3456);
      expect(
        requests.single.url.path,
        '/open/api/v1/memo/study/get_study_progress',
      );

      final empty = await _runWithMock(
        <http.Request>[],
        (req) => _ok({}),
        () => MaiMemoClient().getStudyProgress(_settings),
      );
      expect(empty.finished, 0);
      expect(empty.total, 0);
      expect(empty.studyTimeMs, 0);
    });
  });

  group('MaiMemoClient.getPlanSummary', () {
    test('uses Beijing-time windows and maps counts', () async {
      final requests = <http.Request>[];
      final summary = await _runWithMock(
        requests,
        (req) {
          if (req.url.path.endsWith('get_study_progress')) {
            return _ok({
              'progress': {'finished': 5, 'total': 20, 'study_time': 1000},
            });
          }
          final body = _bodyOf(req);
          final window = body['next_study_date'] as Map<String, dynamic>?;
          if (window == null) return _ok({'count': 100});
          if (window['end'] == '2026-12-08T23:59:59+08:00') {
            return _ok({'count': 7});
          }
          return _ok({'count': 30});
        },
        () => MaiMemoClient().getPlanSummary(
          _settings,
          now: DateTime.utc(2026, 12, 6, 17, 0),
        ),
      );

      expect(requests.length, 4);
      expect(_bodyOf(requests[1]), {'as_count': true});
      expect(_bodyOf(requests[2]), {
        'next_study_date': {
          'start': '2026-12-08T00:00:00+08:00',
          'end': '2026-12-08T23:59:59+08:00',
        },
        'as_count': true,
      });
      expect(_bodyOf(requests[3]), {
        'next_study_date': {
          'start': '2026-12-08T00:00:00+08:00',
          'end': '2026-12-14T23:59:59+08:00',
        },
        'as_count': true,
      });
      expect(summary.todayFinished, 5);
      expect(summary.todayTotal, 20);
      expect(summary.planTotal, 100);
      expect(summary.dueTomorrow, 7);
      expect(summary.dueNext7Days, 30);
    });
  });

  group('MaiMemoClient.getUpcomingWords', () {
    test('sends today-to-+days Beijing window and parses records', () async {
      final requests = <http.Request>[];
      final records = await _runWithMock(
        requests,
        (req) => _ok({
          'records': [
            {
              'voc_id': 'v1',
              'voc_spelling': 'abandon',
              'study_count': 3,
              'last_response': 'GOOD',
              'next_study_date': '2026-12-08T04:00:00+08:00',
              'tags': 'STICKING',
            },
            {'voc_id': 'v2', 'voc_spelling': '', 'study_count': 0},
          ],
        }),
        () => MaiMemoClient().getUpcomingWords(
          _settings,
          days: 3,
          limit: 5,
          now: DateTime.utc(2026, 12, 6, 17, 0),
        ),
      );

      expect(requests.length, 1);
      expect(_bodyOf(requests.first), {
        'next_study_date': {
          'start': '2026-12-07T00:00:00+08:00',
          'end': '2026-12-10T23:59:59+08:00',
        },
        'limit': 5,
      });
      expect(records.length, 1);
      expect(records.first.vocId, 'v1');
      expect(records.first.spelling, 'abandon');
      expect(records.first.studyCount, 3);
      expect(records.first.lastResponse, 'GOOD');
      expect(records.first.nextStudyDate, '2026-12-08T04:00:00+08:00');
      expect(records.first.tags, 'STICKING');
    });
  });

  group('MaiMemoClient.fetchAllStickingWords', () {
    Map<String, Object?> rec(int i) => {
      'voc_id': 'v$i',
      'voc_spelling': 'w$i',
      'study_count': 1,
      'next_study_date': DateTime.utc(
        2026,
        1,
        1,
      ).add(Duration(days: i)).toIso8601String(),
      'tags': 'STICKING',
    };

    test('a single short page under the total returns after 2 requests', () async {
      final requests = <http.Request>[];
      final progress = <(int, int)>[];
      final result = await _runWithMock(
        requests,
        (req) => _bodyOf(req)['as_count'] == true
            ? _ok({'records': [], 'count': 3})
            : _ok({
                'records': [rec(0), rec(1), rec(2)],
                'count': 3,
              }),
        () => MaiMemoClient().fetchAllStickingWords(
          _settings,
          onProgress: (fetched, total) => progress.add((fetched, total)),
        ),
      );

      expect(result.total, 3);
      expect(result.words.map((w) => w.vocId), ['v0', 'v1', 'v2']);
      expect(result.words.map((w) => w.spelling), ['w0', 'w1', 'w2']);
      expect(requests.length, 2);
      expect(_bodyOf(requests[0]), {'tags': 'STICKING', 'as_count': true});
      final listBody = _bodyOf(requests[1]);
      expect(listBody['tags'], 'STICKING');
      expect(listBody['limit'], 1000);
      expect(listBody.containsKey('next_study_date'), isFalse);
      expect(progress, [(3, 3)]);
    });

    test(
      'walks past 1000 by next_study_date and de-duplicates the overlap',
      () async {
        final requests = <http.Request>[];
        final result = await _runWithMock(
          requests,
          (req) {
            final body = _bodyOf(req);
            if (body['as_count'] == true) {
              return _ok({'records': [], 'count': 1500});
            }
            if (body['next_study_date'] != null) {
              return _ok({
                'records': [for (var i = 999; i < 1500; i++) rec(i)],
                'count': 1500,
              });
            }
            return _ok({
              'records': [for (var i = 0; i < 1000; i++) rec(i)],
              'count': 1500,
            });
          },
          () => MaiMemoClient().fetchAllStickingWords(_settings),
        );

        expect(result.total, 1500);
        expect(result.words.length, 1500);
        expect(result.words.map((w) => w.vocId).toList(), [
          for (var i = 0; i < 1500; i++) 'v$i',
        ]);
        expect(requests.length, 3);
        final secondBody = _bodyOf(requests[2]);
        expect(
          (secondBody['next_study_date'] as Map<String, dynamic>)['start'],
          rec(999)['next_study_date'],
        );
      },
    );

    test('a page with no new ids stops the loop', () async {
      final requests = <http.Request>[];
      final result = await _runWithMock(
        requests,
        (req) => _bodyOf(req)['as_count'] == true
            ? _ok({'records': [], 'count': 5000})
            : _ok({
                'records': [for (var i = 0; i < 1000; i++) rec(i)],
                'count': 5000,
              }),
        () => MaiMemoClient().fetchAllStickingWords(_settings),
      );

      expect(result.total, 5000);
      expect(result.words.length, 1000);
      expect(requests.length, 3);
    });
  });

  group('MaiMemoClient.getTodayItems firstResponse', () {
    test('parses first_response, null when absent', () async {
      final requests = <http.Request>[];
      final items = await _runWithMock(
        requests,
        (req) => _ok({
          'today_items': [
            {
              'voc_id': 'v1',
              'voc_spelling': 'abandon',
              'order': 2,
              'is_new': false,
              'is_finished': true,
              'first_response': 'FORGET',
            },
            {
              'voc_id': 'v2',
              'voc_spelling': 'spring',
              'order': 1,
              'is_new': true,
              'is_finished': false,
            },
            {
              'voc_id': 'v3',
              'voc_spelling': 'able',
              'order': 3,
              'is_new': false,
              'is_finished': true,
              'first_response': 'VAGUE',
            },
          ],
        }),
        () => MaiMemoClient().getTodayItems(_settings, limit: 1000),
      );

      expect(requests.length, 1);
      expect(
        requests.first.url.path,
        '/open/api/v1/memo/study/get_today_items',
      );
      expect(items.map((e) => e.spelling), ['abandon', 'spring', 'able']);
      expect(items[0].firstResponse, 'FORGET');
      expect(items[1].firstResponse, isNull);
      expect(items[2].firstResponse, 'VAGUE');
    });
  });

  group('MaiMemoClient.studyRecordsBySpellings', () {
    test(
      '1500 spellings send 1000 + 500 and key by lower-cased spelling',
      () async {
        final requests = <http.Request>[];
        final spellings = [for (var i = 0; i < 1500; i++) 'Word$i'];
        final result = await _runWithMock(
          requests,
          (req) {
            final body = _bodyOf(req);
            final chunk = (body['spellings'] as List).cast<String>();
            return _ok({
              'records': [
                for (final s in chunk)
                  {
                    'voc_id': 'v-$s',
                    'voc_spelling': s,
                    'study_count': 1,
                    'last_response': 'FAMILIAR',
                  },
              ],
            });
          },
          () => MaiMemoClient().studyRecordsBySpellings(_settings, spellings),
        );

        expect(requests.length, 2);
        expect(
          requests.map(
            (r) => (_bodyOf(r)['spellings'] as List).length,
          ).toList(),
          [1000, 500],
        );
        expect(_bodyOf(requests.first)['limit'], 1000);
        expect(
          requests.first.url.path,
          '/open/api/v1/memo/study/query_study_records',
        );
        expect(result.length, 1500);
        expect(result['word0']?.spelling, 'Word0');
        expect(result['word1499']?.spelling, 'Word1499');
        expect(result.containsKey('Word0'), isFalse);
      },
    );

    test('empty list makes no request', () async {
      final requests = <http.Request>[];
      final result = await _runWithMock(
        requests,
        (req) => _ok({'records': []}),
        () => MaiMemoClient().studyRecordsBySpellings(_settings, const []),
      );

      expect(result, isEmpty);
      expect(requests, isEmpty);
    });
  });

  group('MaiMemoClient rate limiter', () {
    test('10-second window blocks the 16th request', () async {
      var now = DateTime.utc(2026, 1, 1);
      final client = MaiMemoClient(clock: () => now);
      final requests = <http.Request>[];
      await _runWithMock(requests, (req) => _ok({'voc': []}), () async {
        for (var i = 0; i < 15; i++) {
          await client.lookupVocabularyIds(_settings, ['a']);
        }
        await expectLater(
          client.lookupVocabularyIds(_settings, ['a']),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('10秒内最多15次'),
            ),
          ),
        );
      });
      expect(requests.length, 15);
    });

    test('60-second window blocks the 36th request', () async {
      var now = DateTime.utc(2026, 1, 1);
      final client = MaiMemoClient(clock: () => now);
      final requests = <http.Request>[];
      await _runWithMock(requests, (req) => _ok({'voc': []}), () async {
        // 15 + 15 + 5 requests, spaced so the 10 s window is never full.
        for (var i = 0; i < 15; i++) {
          await client.lookupVocabularyIds(_settings, ['a']);
        }
        now = now.add(const Duration(seconds: 11));
        for (var i = 0; i < 15; i++) {
          await client.lookupVocabularyIds(_settings, ['a']);
        }
        now = now.add(const Duration(seconds: 11));
        for (var i = 0; i < 5; i++) {
          await client.lookupVocabularyIds(_settings, ['a']);
        }
        await expectLater(
          client.lookupVocabularyIds(_settings, ['a']),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('60秒内最多35次'),
            ),
          ),
        );
      });
      expect(requests.length, 35);
    });
  });
}
