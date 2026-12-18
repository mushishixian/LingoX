import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/ai_stream.dart';

final _settings = AppSettings(
  aiApiKey: 'test-key',
  aiBaseUrl: 'https://ai.example.test/v1',
  aiModel: 'test-model',
);

String _sseDelta(String content) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': content},
        },
      ],
    })}\n\n';

http.StreamedResponse _sseResponse(
  Stream<List<int>> body, {
  String contentType = 'text/event-stream; charset=utf-8',
  int status = 200,
}) {
  return http.StreamedResponse(
    body,
    status,
    headers: {'content-type': contentType},
  );
}

Stream<List<int>> _chunksOf(List<String> parts) =>
    Stream.fromIterable(parts.map(utf8.encode));

/// Like [_chunksOf] but with a short pause before each chunk, so the
/// throttled emitter sees separate updates.
Stream<List<int>> _pacedChunks(List<String> parts) async* {
  for (final part in parts) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    yield utf8.encode(part);
  }
}

/// Splits [text] into pieces of [size] code units (so escapes break apart).
List<String> _split(String text, int size) => [
      for (var i = 0; i < text.length; i += size)
        text.substring(i, i + size > text.length ? text.length : i + size),
    ];

/// Runs [body] with [client] as the zone-wide http client.
T _withMock<T>(http.Client client, T Function() body) =>
    http.runWithClient(body, () => client);

const _queryJson =
    '{"type": "free", "answer": "【释义】起飞；脱下\\n【搭配】take off your coat\\n'
    '引号 \\"quoted\\" 中文 \\u4e2d\\u6587 emoji \\ud83d\\ude00 end", '
    '"headword": "", "mnemonics": [], '
    '"cards": [{"question": "take off 是及物还是不及物？", "answer": "不及物", '
    '"typingAnswer": "intransitive", "category": "vocabulary"}, '
    '{"question": "脱掉？", "answer": "take off something", "typingAnswer": "", '
    '"category": "spelling"}]}';

void main() {
  group('transport (SSE)', () {
    test('accumulates delta chunks, reports partial text, ends on [DONE]',
        () async {
      final sseParts = <String>[
        ..._split(_queryJson, 23).map(_sseDelta),
        'data: [DONE]\n\n',
      ];
      final updates = <AiStreamUpdate>[];
      late http.BaseRequest seen;
      final client = MockClient.streaming((req, body) async {
        seen = req;
        return _sseResponse(_pacedChunks(sseParts));
      });

      final result = await _withMock(
        client,
        () => AiClient().query(
          settings: _settings,
          modes: const [AiQueryMode(id: 'free', name: 'free', prompt: '')],
          question: 'take off',
          onUpdate: updates.add,
        ),
      );

      expect(result, isNotNull);
      expect(result!.answer, contains('引号 "quoted" 中文 中文 emoji 😀 end'));
      expect(result.cards.map((c) => c.question), [
        'take off 是及物还是不及物？',
        '脱掉？',
      ]);
      expect(updates, isNotEmpty);
      // Text grows monotonically and some update was shown before the end.
      final texts = updates.map((u) => u.text).toList();
      for (var i = 1; i < texts.length; i++) {
        expect(texts[i].length >= texts[i - 1].length, isTrue);
      }
      expect(texts.any((t) => t.isNotEmpty && t.length < result.answer.length),
          isTrue);
      // The request asked for a stream.
      final body = jsonDecode((seen as http.Request).body) as Map;
      expect(body['stream'], true);
      expect(seen.headers['Authorization'], 'Bearer test-key');
    });

    test('ignores non-data lines and keeps a multi-byte character split across chunks',
        () async {
      final bytes = utf8.encode(_sseDelta('你好 world'));
      // Split inside the UTF-8 bytes of the first Chinese character.
      final cut = bytes.indexWhere((b) => b > 0x7f) + 1;
      final client = MockClient.streaming((req, body) async {
        return _sseResponse(
          Stream.fromIterable([
            utf8.encode(': keep-alive\n\n'),
            bytes.sublist(0, cut),
            bytes.sublist(cut),
            utf8.encode('data: [DONE]\n\n'),
          ]),
        );
      });
      final result = await _withMock(
        client,
        () => AiClient().translateToZh(
          settings: _settings,
          englishText: 'hi',
          onUpdate: (_) {},
        ),
      );
      expect(result, '你好 world');
    });

    test('falls back to a plain JSON body when the server ignores stream',
        () async {
      final updates = <AiStreamUpdate>[];
      final client = MockClient.streaming((req, body) async {
        final json = jsonEncode({
          'choices': [
            {
              'message': {'content': '{"polished": "I went home.", "explanation": "ok"}'},
            },
          ],
        });
        return http.StreamedResponse(
          Stream.value(utf8.encode(json)),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final result = await _withMock(
        client,
        () => AiClient().polishInput(
          settings: _settings,
          draft: 'i go home',
          onUpdate: updates.add,
        ),
      );
      expect(result.polished, 'I went home.');
      expect(updates.last.text, 'I went home.');
    });

    test('non-2xx status returns null',
        () async {
      final client = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"error": "bad key"}')),
          401,
          headers: {'content-type': 'application/json'},
        );
      });
      final result = await _withMock(
        client,
        () => AiClient().query(
          settings: _settings,
          modes: const [AiQueryMode(id: 'free', name: 'free', prompt: '')],
          question: 'x',
          onUpdate: (_) {},
        ),
      );
      expect(result, isNull);
    });

    test('an error event in the stream returns null', () async {
      final client = MockClient.streaming((req, body) async {
        return _sseResponse(
          _chunksOf([
            _sseDelta('{"translation": "part'),
            'data: {"error": {"message": "overloaded"}}\n\n',
          ]),
        );
      });
      final result = await _withMock(
        client,
        () => AiClient().captureTranslate(
          settings: _settings,
          text: 'hello',
          onUpdate: (_) {},
        ),
      );
      expect(result, isNull);
    });

    test('first-byte timeout returns null', () async {
      final saved = aiStreamFirstByteTimeout;
      aiStreamFirstByteTimeout = const Duration(milliseconds: 100);
      addTearDown(() => aiStreamFirstByteTimeout = saved);
      final never = Completer<http.StreamedResponse>();
      final client = MockClient.streaming((req, body) => never.future);
      final result = await _withMock(
        client,
        () => AiClient().captureTranslate(
          settings: _settings,
          text: 'hello',
          onUpdate: (_) {},
        ),
      );
      expect(result, isNull);
    });

    test('idle timeout between chunks returns null', () async {
      final saved = aiStreamIdleTimeout;
      aiStreamIdleTimeout = const Duration(milliseconds: 150);
      addTearDown(() => aiStreamIdleTimeout = saved);
      final controller = StreamController<List<int>>();
      final client = MockClient.streaming(
        (req, body) async => _sseResponse(controller.stream),
      );
      final future = _withMock(
        client,
        () => AiClient().query(
          settings: _settings,
          modes: const [AiQueryMode(id: 'free', name: 'free', prompt: '')],
          question: 'hello',
          onUpdate: (_) {},
        ),
      );
      controller.add(utf8.encode(_sseDelta('{"answer": "partial')));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      controller.add(utf8.encode(_sseDelta(' text')));
      // Stall: no more chunks, longer than the idle window.
      expect(await future, isNull);
      await controller.close();
    });

    test('cancel token stops the call and returns null', () async {
      final token = AiCancelToken();
      final controller = StreamController<List<int>>();
      final client = MockClient.streaming(
        (req, body) async => _sseResponse(controller.stream),
      );
      final future = _withMock(
        client,
        () => AiClient().query(
          settings: _settings,
          modes: const [AiQueryMode(id: 'free', name: 'free', prompt: '')],
          question: 'hello',
          onUpdate: (_) {},
          cancel: token,
        ),
      );
      controller.add(utf8.encode(_sseDelta('{"answer": "x')));
      await Future<void>.delayed(Duration.zero);
      token.cancel();
      expect(await future, isNull);
      expect(token.isCancelled, isTrue);
      await controller.close();
    });
  });

  group('partial JSON helpers', () {
    test('string field grows through every prefix and matches the final value',
        () {
      const expected =
          '【释义】起飞；脱下\n【搭配】take off your coat\n引号 "quoted" 中文 中文 emoji 😀 end';
      final full = _queryJson;
      final finalValue = partialJsonStringField(full, 'answer');
      expect(finalValue, expected);

      String? previous;
      for (var i = 0; i <= full.length; i++) {
        final value = partialJsonStringField(full.substring(0, i), 'answer');
        if (value == null) continue;
        expect(expected.startsWith(value), isTrue,
            reason: 'prefix $i gave ${jsonEncode(value)}');
        if (previous != null) {
          expect(value.length >= previous.length, isTrue);
        }
        previous = value;
      }
      expect(previous, expected);
    });

    test('escape split across chunks is never decoded half-way', () {
      const raw = '{"answer": "a\\u4e';
      expect(partialJsonStringField(raw, 'answer'), 'a');
      expect(partialJsonStringField('{"answer": "a\\', 'answer'), 'a');
      expect(partialJsonStringField('{"answer": "a\\n', 'answer'), 'a\n');
      expect(partialJsonStringField('{"answer": "a\\u4e2d', 'answer'), 'a中');
    });

    test('missing closing quote and code fences', () {
      const fenced = '```json\n{"reply": "Hello there, how';
      expect(partialJsonStringField(fenced, 'reply'), 'Hello there, how');
      expect(partialJsonStringField('```json\n{"reply": "', 'reply'), '');
      expect(partialJsonStringField('```json\n{"rep', 'reply'), isNull);
      expect(partialJsonStringField('{"reply": 42', 'reply'), isNull);
    });

    test('nested keys with the same name are ignored', () {
      const raw = '{"cards": [{"answer": "inner"}], "answer": "outer';
      expect(partialJsonStringField(raw, 'answer'), 'outer');
      const onlyNested = '{"cards": [{"answer": "inner"}]';
      expect(partialJsonStringField(onlyNested, 'answer'), isNull);
    });

    test('array helper returns only complete objects on every prefix', () {
      const full =
          '{"type": "free", "answer": "x", "cards": ['
          '{"question": "q1 [a]", "answer": "a1 }", "category": "grammar"}, '
          '{"question": "q2", "answer": "a2", "category": "spelling"}, '
          '{"question": "q3", "answer": "a3\\"", "category": "other"}]}';
      final finalItems = completedJsonObjects(full, 'cards');
      expect(finalItems.map((m) => m['question']), ['q1 [a]', 'q2', 'q3']);

      var previousCount = 0;
      for (var i = 0; i <= full.length; i++) {
        final items = completedJsonObjects(full.substring(0, i), 'cards');
        expect(items.length >= previousCount, isTrue, reason: 'prefix $i');
        previousCount = items.length;
        for (var j = 0; j < items.length; j++) {
          expect(items[j], finalItems[j], reason: 'prefix $i item $j');
        }
      }
      expect(previousCount, 3);
    });

    test('array helper handles fences and missing array', () {
      const raw = '```json\n{"issues": [{"original": "a"}, {"original": "b"';
      expect(completedJsonObjects(raw, 'issues'), [
        {'original': 'a'},
      ]);
      expect(completedJsonObjects(raw, 'cards'), isEmpty);
      expect(completedJsonObjects('{"items": [1, "x", {"v": 1}]}', 'items'), [
        {'v': 1},
      ]);
    });

    test('buildAiStreamUpdate uses raw text for non-JSON replies', () {
      final update = buildAiStreamUpdate('**Hello** there', textKey: 'reply');
      expect(update.text, 'Hello there');
      expect(update.raw, '**Hello** there');
      final plain = buildAiStreamUpdate('  Bonjour  ');
      expect(plain.text, 'Bonjour');
    });

    test('partialJsonMap decodes partial strings, completed items, and nested objects', () {
      const partial = '```json\n'
          '{"phonetic": "dɪs\\"eɪb", '
          '"senses": [{"pos": "v.", "meaning": "使丧失能力"}, {"pos": "adj.", "mean';
      expect(partialJsonMap(partial), {
        'phonetic': 'dɪs"eɪb',
        'senses': [
          {'pos': 'v.', 'meaning': '使丧失能力'},
        ],
      });

      const withNested =
          '{"collocations": ["disable access"], '
          '"decomposition": {"parts": [{"text": "dis", "role": "前缀", "meaningZh": "否定"}], '
          '"summary": "dis + able 表';
      expect(partialJsonMap(withNested), {
        'collocations': ['disable access'],
        'decomposition': {
          'parts': [
            {'text': 'dis', 'role': '前缀', 'meaningZh': '否定'},
          ],
          'summary': 'dis + able 表',
        },
      });

      expect(
        partialJsonMap('{"collocations": ["disable access", "unclosed'),
        {
          'collocations': ['disable access'],
        },
      );
    });
  });

  group('enrichWord and generateMnemonic streaming', () {
    test('enrichWord streams SSE updates and returns normalized result', () async {
      const fullJson =
          '{"phonetic": "test", '
          '"senses": [{"pos": "n.", "meaning": "测试"}], '
          '"collocations": ["run a test", "pass the test"], '
          '"synonyms": ["trial"]}';
      final sseParts = <String>[
        ..._split(fullJson, 20).map(_sseDelta),
        'data: [DONE]\n\n',
      ];
      final updates = <Map<String, dynamic>>[];
      late http.BaseRequest seen;
      final client = MockClient.streaming((req, body) async {
        seen = req;
        return _sseResponse(_pacedChunks(sseParts));
      });

      final result = await _withMock(
        client,
        () => AiClient().enrichWord(
          settings: _settings,
          word: 'test',
          onUpdate: updates.add,
        ),
      );

      expect(result, isNotNull);
      expect(result!['phonetic'], 'test');
      expect(result['synonyms'], ['trial']);
      expect(updates.length, greaterThan(1));
      expect(updates.any((u) => !u.containsKey('synonyms')), isTrue);
      final body = jsonDecode((seen as http.Request).body) as Map;
      expect(body['stream'], true);
    });

    test('generateMnemonic streams SSE updates and returns full result', () async {
      const fullJson =
          '{"mnemonic": "【场景联想】记住这个词的画面", '
          '"example_en": "This is a test.", '
          '"example_zh": "这是一个测试。"}';
      final sseParts = <String>[
        ..._split(fullJson, 18).map(_sseDelta),
        'data: [DONE]\n\n',
      ];
      final updates = <AiStreamUpdate>[];
      late http.BaseRequest seen;
      final client = MockClient.streaming((req, body) async {
        seen = req;
        return _sseResponse(_pacedChunks(sseParts));
      });

      final result = await _withMock(
        client,
        () => AiClient().generateMnemonic(
          settings: _settings,
          word: 'test',
          meaningZh: '测试',
          onUpdate: updates.add,
        ),
      );

      expect(result, isNotNull);
      expect(result!.mnemonic, '【场景联想】记住这个词的画面');
      expect(result.exampleEn, 'This is a test.');
      expect(result.exampleZh, '这是一个测试。');
      expect(updates, isNotEmpty);
      final texts = updates.map((u) => u.text).toList();
      expect(
        texts.any((t) => t.isNotEmpty && t.length < result.mnemonic.length),
        isTrue,
      );
      final body = jsonDecode((seen as http.Request).body) as Map;
      expect(body['stream'], true);
    });

    test('generateMnemonic returns null on request failure (no fake hook)',
        () async {
      final client = MockClient(
        (_) async => http.Response('server error', 500),
      );
      final result = await _withMock(
        client,
        () => AiClient().generateMnemonic(
          settings: _settings,
          word: 'test',
          meaningZh: '测试',
        ),
      );
      expect(result, isNull);
    });

    test('generateMnemonic accepts a plain-text reply', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': '【场景联想】画面助记'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      final result = await _withMock(
        client,
        () => AiClient().generateMnemonic(
          settings: _settings,
          word: 'test',
          meaningZh: '测试',
        ),
      );
      expect(result, isNotNull);
      expect(result!.mnemonic, '【场景联想】画面助记');
    });
  });
}
