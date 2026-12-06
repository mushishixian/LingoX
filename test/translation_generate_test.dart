import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';

AppSettings _configured() => const AppSettings(
  aiBaseUrl: 'https://ai.example.com/v1',
  aiApiKey: 'test-key',
  aiModel: 'test-model',
);

http.Response _chatResponse(String content) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'role': 'assistant', 'content': content},
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

TranslationPrompt _prompt(String id, String source, {DateTime? at}) =>
    TranslationPrompt(
      id: id,
      level: 'B1',
      direction: 'zh2en',
      source: source,
      reference: 'ref $id',
      generated: true,
      createdAt: at,
    );

void main() {
  group('AiClient.generateTranslationPrompts', () {
    late List<http.Request> requests;
    late http.Response Function(http.Request) handler;

    Future<GeneratedPromptsResult> run(
      AppSettings settings, {
      String direction = 'zh2en',
      String level = 'B1',
      int count = 3,
      String topic = '',
      List<String> avoid = const [],
      Random? random,
    }) {
      return http.runWithClient(
        () => AiClient().generateTranslationPrompts(
          settings: settings,
          direction: direction,
          level: level,
          count: count,
          topic: topic,
          avoid: avoid,
          random: random,
        ),
        () => MockClient((req) async {
          requests.add(req);
          return handler(req);
        }),
      );
    }

    String userMessage() {
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      final messages = body['messages'] as List;
      return (messages[1] as Map)['content'] as String;
    }

    setUp(() {
      requests = [];
      handler = (_) => _chatResponse('{"items": []}');
    });

    test('unconfigured settings return an error without any request', () async {
      final result = await run(const AppSettings());
      expect(result.prompts, isEmpty);
      expect(result.error, contains('API Key'));
      expect(requests, isEmpty);
    });

    test('request uses temperature 0.9 and includes avoid entries and topics', () async {
      handler = (_) => _chatResponse('{"items": []}');
      await run(
        _configured(),
        count: 4,
        avoid: const ['I like apples.', '  The  train is late. '],
        random: Random(1),
      );
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['temperature'], 0.9);

      final message = userMessage();
      expect(message, contains('I like apples.'));
      expect(message, contains('The  train is late.'));
      expect(message, contains('已经出过的题目'));
      for (var i = 1; i <= 4; i++) {
        expect(RegExp('^$i\\. 主题：', multiLine: true).hasMatch(message), isTrue);
      }
    });

    test('different seeds produce different topic assignments', () async {
      Future<String> messageFor(int seed) async {
        requests.clear();
        await run(_configured(), count: 5, random: Random(seed));
        return userMessage();
      }

      final a = await messageFor(1);
      final b = await messageFor(2);
      expect(a, isNot(equals(b)));
    });

    test('a user topic is used for every question', () async {
      await run(_configured(), count: 3, topic: '旅行', random: Random(3));
      final message = userMessage();
      final topicLines = RegExp('主题：([^；\n]*)').allMatches(message).toList();
      expect(topicLines, hasLength(3));
      for (final m in topicLines) {
        expect(m.group(1), contains('旅行'));
      }
    });

    test('parses items, drops avoid duplicates and empty references', () async {
      handler = (_) => _chatResponse(jsonEncode({
        'items': [
          {'source': '  I  LIKE apples. ', 'reference': '我喜欢苹果。', 'topic': '饮食烹饪'},
          {'source': '我昨天去了图书馆。', 'reference': ''},
          {'source': '他把窗户关上了。', 'reference': 'He closed the window.', 'topic': '日常生活'},
          {'source': '他把窗户关上了。', 'reference': 'He shut the window.'},
        ],
      }));
      final result = await run(
        _configured(),
        direction: 'zh2en',
        level: 'B1',
        count: 3,
        avoid: const ['i like apples.'],
      );
      expect(result.error, isNull);
      expect(result.prompts, hasLength(1));
      final p = result.prompts.single;
      expect(p.generated, isTrue);
      expect(p.direction, 'zh2en');
      expect(p.level, 'B1');
      expect(p.source, '他把窗户关上了。');
      expect(p.reference, 'He closed the window.');
      expect(p.topic, '日常生活');
      expect(p.id, startsWith('gen-'));
    });

    test('fenced json response parses', () async {
      handler = (_) => _chatResponse(
        '```json\n${jsonEncode({
          'items': [
            {'source': 'Hello there.', 'reference': '你好。', 'topic': '日常生活'},
          ],
        })}\n```',
      );
      final result = await run(_configured(), direction: 'en2zh', count: 1);
      expect(result.error, isNull);
      expect(result.prompts, hasLength(1));
      expect(result.prompts.single.direction, 'en2zh');
    });

    test('garbage response returns a format error and no prompts', () async {
      handler = (_) => _chatResponse('sorry, I cannot do that');
      final result = await run(_configured());
      expect(result.prompts, isEmpty);
      expect(result.error, 'AI 返回格式有误，请重试');
    });

    test('failed request returns a network error and no prompts', () async {
      handler = (_) => http.Response('boom', 500);
      final result = await run(_configured());
      expect(result.prompts, isEmpty);
      expect(result.error, '生成失败，请检查网络或 AI 配置后重试');
    });
  });

  group('LocalFallbackRepository generated prompts', () {
    test('dedupes by normalized source, newest first, capped at 300, deletable', () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();

      await repo.addGeneratedPrompts([_prompt('a', 'Hello world.')]);
      await repo.addGeneratedPrompts([
        _prompt('b', '  hello   WORLD. '),
        _prompt('c', 'Good morning.'),
      ]);
      var list = await repo.listGeneratedPrompts();
      expect(list.map((p) => p.id), ['c', 'a']);

      await repo.deleteGeneratedPrompt('c');
      list = await repo.listGeneratedPrompts();
      expect(list.map((p) => p.id), ['a']);

      final batch = [for (var i = 0; i < 305; i++) _prompt('p$i', 'sentence $i')];
      await repo.addGeneratedPrompts(batch);
      list = await repo.listGeneratedPrompts();
      expect(list, hasLength(300));
      expect(list.first.id, 'p0');
      expect(list.last.id, 'p299');
      expect(list.any((p) => p.id == 'a'), isFalse);
    });
  });

  group('TranslationPrompt', () {
    test('toJson and fromJson round trip', () {
      final original = TranslationPrompt(
        id: 'gen-1-0',
        level: 'C1',
        direction: 'en2zh',
        source: 'Hello.',
        reference: '你好。',
        topic: '日常生活',
        generated: true,
        createdAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
      );
      final copy = TranslationPrompt.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );
      expect(copy.id, original.id);
      expect(copy.level, original.level);
      expect(copy.direction, original.direction);
      expect(copy.source, original.source);
      expect(copy.reference, original.reference);
      expect(copy.topic, original.topic);
      expect(copy.generated, isTrue);
      expect(copy.createdAt, original.createdAt);
    });

    test('fromJson is tolerant of missing fields', () {
      final p = TranslationPrompt.fromJson({'id': 'x'});
      expect(p.id, 'x');
      expect(p.source, '');
      expect(p.topic, '');
      expect(p.generated, isTrue);
      expect(p.createdAt, isNull);
    });
  });
}
