import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';

AiQueryRecord _record(int id, {String question = 'q'}) => AiQueryRecord(
  id: id,
  modeId: 'word',
  modeName: '查词',
  question: question,
  answer: 'answer $id',
  createdAt: '2026-01-01T00:00:00.000Z',
);

const _word = AiQueryMode(
  id: 'word',
  name: '查词',
  prompt: 'Explain the word.',
  builtIn: true,
);

AppSettings _configured({String baseUrl = 'https://ai.example.com/v1'}) =>
    AppSettings(aiBaseUrl: baseUrl, aiApiKey: 'test-key', aiModel: 'test-model');

/// Wraps a chat-completion body in the OpenAI response shape.
http.Response _chatResponse(String content, {int status = 200}) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'role': 'assistant', 'content': content},
      },
    ],
  }),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  group('AI query models', () {
    test('AiQueryMode JSON round trip', () {
      const mode = AiQueryMode(
        id: 'custom_42',
        name: '商务邮件',
        prompt: '请检查邮件语气',
        hint: '粘贴邮件',
      );
      final back = AiQueryMode.fromJson(mode.toJson());
      expect(back.id, 'custom_42');
      expect(back.name, '商务邮件');
      expect(back.prompt, '请检查邮件语气');
      expect(back.hint, '粘贴邮件');
      expect(back.builtIn, isFalse);
    });

    test('AiQueryCard JSON round trip keeps category and typing answer', () {
      const card = AiQueryCard(
        question: '“take off” 作“起飞”讲时的用法？',
        answer: '不及物动词，表示飞机离开地面。',
        typingAnswer: 'take off',
        category: WritingIssueCategory.vocabulary,
      );
      final back = AiQueryCard.fromJson(card.toJson());
      expect(back.question, card.question);
      expect(back.answer, card.answer);
      expect(back.typingAnswer, 'take off');
      expect(back.category, WritingIssueCategory.vocabulary);

      final noTyping = AiQueryCard.fromJson(
        const AiQueryCard(
          question: 'q',
          answer: 'a',
          category: WritingIssueCategory.grammar,
        ).toJson(),
      );
      expect(noTyping.typingAnswer, isNull);
      expect(noTyping.category, WritingIssueCategory.grammar);
    });

    test('AiQueryRecord JSON round trip', () {
      const record = AiQueryRecord(
        id: 1700000000000000,
        modeId: 'correct',
        modeName: '纠错',
        question: 'He go to school.',
        answer: '【修改】He goes to school.\n【原因】主谓一致。',
        cards: [
          AiQueryCard(
            question: 'He ___ (go) to school.',
            answer: 'goes',
            category: WritingIssueCategory.grammar,
          ),
        ],
        addedCardIndexes: [0],
        wholeAdded: true,
        createdAt: '2026-01-01T00:00:00.000Z',
      );
      final back = AiQueryRecord.fromJson(
        jsonDecode(jsonEncode(record.toJson())) as Map<String, dynamic>,
      );
      expect(back.id, record.id);
      expect(back.modeId, 'correct');
      expect(back.modeName, '纠错');
      expect(back.question, record.question);
      expect(back.answer, record.answer);
      expect(back.cards.single.question, 'He ___ (go) to school.');
      expect(back.cards.single.category, WritingIssueCategory.grammar);
      expect(back.addedCardIndexes, [0]);
      expect(back.wholeAdded, isTrue);
      expect(back.createdAt, record.createdAt);
    });

    test('built-in modes and default category mapping', () {
      expect(kBuiltInAiQueryModes.map((m) => m.id), [
        'word',
        'grammar',
        'correct',
        'free',
      ]);
      for (final mode in kBuiltInAiQueryModes) {
        expect(mode.builtIn, isTrue);
        expect(mode.prompt.trim(), isNotEmpty);
        expect(mode.hint.trim(), isNotEmpty);
      }
      expect(
        defaultCategoryForAiQueryMode('word'),
        WritingIssueCategory.vocabulary,
      );
      expect(
        defaultCategoryForAiQueryMode('grammar'),
        WritingIssueCategory.grammar,
      );
      expect(
        defaultCategoryForAiQueryMode('correct'),
        WritingIssueCategory.grammar,
      );
      expect(defaultCategoryForAiQueryMode('free'), WritingIssueCategory.other);
      expect(
        defaultCategoryForAiQueryMode('custom_1'),
        WritingIssueCategory.other,
      );
    });
  });

  group('AppSettings AI query fields', () {
    test('aiQueryModes applies overrides and appends custom modes', () {
      const custom = AiQueryMode(
        id: 'custom_1',
        name: '口语',
        prompt: '纠正口语',
        hint: '输入句子',
      );
      final settings = const AppSettings().copyWith(
        aiQueryPromptOverrides: {
          'word': '只讲音标和释义',
          'grammar': '   ', // blank override falls back to the default
        },
        aiQueryCustomModes: [custom],
      );

      final modes = settings.aiQueryModes;
      expect(modes.map((m) => m.id), ['word', 'grammar', 'correct', 'free', 'custom_1']);
      expect(modes[0].prompt, '只讲音标和释义');
      expect(modes[0].name, '查词');
      expect(modes[0].builtIn, isTrue);
      expect(modes[1].prompt, kBuiltInAiQueryModes[1].prompt);
      expect(modes[2].prompt, kBuiltInAiQueryModes[2].prompt);
      expect(modes[4].name, '口语');
      expect(modes[4].builtIn, isFalse);
    });

    test('default settings expose the four built-in modes only', () {
      expect(const AppSettings().aiQueryModes, kBuiltInAiQueryModes);
    });

    test('toJson/fromJson round trip keeps overrides and custom modes', () {
      final settings = const AppSettings().copyWith(
        aiQueryPromptOverrides: {'free': '用一句话回答'},
        aiQueryCustomModes: const [
          AiQueryMode(id: 'custom_9', name: '词源', prompt: '讲词源'),
        ],
      );
      final back = AppSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
      );
      expect(back.aiQueryPromptOverrides, {'free': '用一句话回答'});
      expect(back.aiQueryCustomModes.single.id, 'custom_9');
      expect(back.aiQueryCustomModes.single.name, '词源');
      expect(back.aiQueryCustomModes.single.prompt, '讲词源');
      expect(back.aiQueryModes.last.id, 'custom_9');
    });

    test('toSyncJson includes both fields and mergeFromSyncJson restores them', () {
      final settings = const AppSettings().copyWith(
        aiQueryPromptOverrides: {'correct': '只列出错误'},
        aiQueryCustomModes: const [
          AiQueryMode(id: 'custom_3', name: '商务', prompt: '商务写作'),
        ],
      );
      final sync = settings.toSyncJson();
      expect(sync['aiQueryPromptOverrides'], {'correct': '只列出错误'});
      expect(sync['aiQueryCustomModes'], [
        settings.aiQueryCustomModes.single.toJson(),
      ]);

      final merged = const AppSettings().mergeFromSyncJson(
        jsonDecode(jsonEncode(sync)) as Map<String, dynamic>,
      );
      expect(merged.aiQueryPromptOverrides, {'correct': '只列出错误'});
      expect(merged.aiQueryModes.last.name, '商务');
    });
  });

  group('LocalFallbackRepository AI queries', () {
    late LocalFallbackRepository repo;

    setUp(() async {
      repo = LocalFallbackRepository.inMemory();
      await repo.init();
    });

    test('save inserts at the front and list is newest first', () async {
      await repo.saveAiQuery(_record(1));
      await repo.saveAiQuery(_record(2));
      await repo.saveAiQuery(_record(3));
      final list = await repo.listAiQueries();
      expect(list.map((r) => r.id), [3, 2, 1]);
    });

    test('saving an existing id replaces it in place', () async {
      await repo.saveAiQuery(_record(1));
      await repo.saveAiQuery(_record(2));
      await repo.saveAiQuery(
        _record(1, question: 'edited').copyWith(wholeAdded: true),
      );
      final list = await repo.listAiQueries();
      expect(list.map((r) => r.id), [2, 1]);
      expect(list.last.question, 'edited');
      expect(list.last.wholeAdded, isTrue);
    });

    test('delete removes one record and clear removes all', () async {
      await repo.saveAiQuery(_record(1));
      await repo.saveAiQuery(_record(2));
      await repo.deleteAiQuery(1);
      expect((await repo.listAiQueries()).map((r) => r.id), [2]);

      await repo.clearAiQueries();
      expect(await repo.listAiQueries(), isEmpty);
    });

    test('keeps at most 300 records and drops the oldest', () async {
      for (var i = 0; i < 305; i++) {
        await repo.saveAiQuery(_record(i));
      }
      final list = await repo.listAiQueries();
      expect(list.length, 300);
      expect(list.first.id, 304);
      expect(list.last.id, 5);
    });
  });

  group('AiClient.query', () {
    late List<http.Request> requests;

    T withClient<T>(
      http.Response Function(http.Request) handler,
      T Function() body,
    ) {
      return http.runWithClient(body, () {
        return MockClient((req) async {
          requests.add(req);
          return handler(req);
        });
      });
    }

    setUp(() => requests = []);

    test('valid JSON reply yields answer and categorised cards', () async {
      final content = jsonEncode({
        'answer': '【释义】起飞；脱下\n【搭配】take off your coat',
        'cards': [
          {
            'question': 'take off 表示“起飞”时是及物还是不及物？',
            'answer': '不及物，主语通常是飞机或鸟。',
            'typingAnswer': 'intransitive',
            'category': 'vocabulary',
          },
          {
            'question': '脱掉的意思？',
            'answer': 'take off something',
            'typingAnswer': '',
            'category': 'unknown-thing',
          },
        ],
      });

      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().query(
          settings: _configured(),
          modes: [_word],
          question: ' take off ',
        ),
      );

      expect(result, isNotNull);
      expect(result!.answer, startsWith('【释义】起飞；脱下'));
      expect(result.cards.length, 2);
      expect(result.cards[0].category, WritingIssueCategory.vocabulary);
      expect(result.cards[0].typingAnswer, 'intransitive');
      // Unknown category falls back to the mode default (word -> vocabulary).
      expect(result.cards[1].category, WritingIssueCategory.vocabulary);
      expect(result.cards[1].typingAnswer, isNull);

      expect(requests.single.url.toString(),
          'https://ai.example.com/v1/chat/completions');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      final messages = body['messages'] as List;
      final system = (messages[0] as Map)['content'] as String;
      expect(system, startsWith('你是一名面向中文母语者的英语学习助手。'));
      expect(system, contains('类型 id: word（查词）'));
      expect(system, contains('回答要求：Explain the word.'));
      expect(result.modeId, 'word');
      expect(system, contains('"cards"'));
      expect(system, contains('只返回一个 JSON 对象'));
      expect((messages[1] as Map)['content'], 'take off');
    });

    test('malformed cards are skipped and at most 5 are kept', () async {
      final content = jsonEncode({
        'answer': 'ok',
        'cards': [
          'not a map',
          {'question': '', 'answer': 'no question'},
          {'question': 'no answer', 'answer': '  '},
          for (var i = 0; i < 7; i++)
            {'question': 'q$i', 'answer': 'a$i', 'category': 'grammar'},
        ],
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().query(
          settings: _configured(),
          modes: [_word],
          question: 'x',
        ),
      );
      expect(result!.cards.length, 5);
      expect(result.cards.first.question, 'q0');
      expect(result.cards.every((c) => c.category == WritingIssueCategory.grammar), isTrue);
    });

    test('missing cards field gives an empty card list', () async {
      final result = await withClient(
        (_) => _chatResponse(jsonEncode({'answer': 'plain answer'})),
        () => AiClient().query(
          settings: _configured(),
          modes: [_word],
          question: 'x',
        ),
      );
      expect(result!.answer, 'plain answer');
      expect(result.cards, isEmpty);
    });

    test('non-JSON reply becomes the answer text without cards', () async {
      final result = await withClient(
        (_) => _chatResponse('**take off** 表示起飞。\n# 用法\n```'),
        () => AiClient().query(
          settings: _configured(),
          modes: [_word],
          question: 'take off',
        ),
      );
      expect(result, isNotNull);
      expect(result!.answer, 'take off 表示起飞。\n用法');
      expect(result.cards, isEmpty);
    });

    test('HTTP 500 returns null', () async {
      final result = await withClient(
        (_) => http.Response('server error', 500),
        () => AiClient().query(
          settings: _configured(),
          modes: [_word],
          question: 'take off',
        ),
      );
      expect(result, isNull);
      expect(requests, hasLength(1));
    });

    test('no API key with a remote base URL returns null without a request', () async {
      final result = await withClient(
        (_) => _chatResponse('should not be called'),
        () => AiClient().query(
          settings: const AppSettings(
            aiBaseUrl: 'https://ai.example.com/v1',
            aiApiKey: '',
          ),
          modes: [_word],
          question: 'take off',
        ),
      );
      expect(result, isNull);
      expect(requests, isEmpty);
    });

    test('"type" in the reply selects the mode and grammar card defaults', () async {
      final content = jsonEncode({
        'type': 'grammar',
        'answer': '【规则】现在完成时表示过去动作对现在的影响。',
        'cards': [
          {'question': '现在完成时的基本结构？', 'answer': 'have/has + 过去分词'},
          {
            'question': 'I ___ (see) it.',
            'answer': 'have seen',
            'category': 'not-a-category',
          },
        ],
      });

      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().query(
          settings: _configured(),
          modes: kBuiltInAiQueryModes,
          question: 'I have seen it.',
        ),
      );

      expect(result!.modeId, 'grammar');
      expect(result.cards.length, 2);
      expect(
        result.cards.map((c) => c.category),
        everyElement(WritingIssueCategory.grammar),
      );
    });

    test('unknown type falls back to free, or to the first mode', () async {
      final content = jsonEncode({
        'type': 'translation',
        'answer': 'ok',
        'cards': [
          {'question': 'q', 'answer': 'a'},
        ],
      });

      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().query(
          settings: _configured(),
          modes: kBuiltInAiQueryModes,
          question: 'x',
        ),
      );
      expect(result!.modeId, 'free');
      // Card with no category falls back to the resolved type (free -> other).
      expect(result.cards.single.category, WritingIssueCategory.other);

      final withoutFree = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().query(
          settings: _configured(),
          modes: [_word],
          question: 'x',
        ),
      );
      expect(withoutFree!.modeId, 'word');
    });

    test('system prompt lists every type id, name and 适用场景 including custom', () async {
      const custom = AiQueryMode(
        id: 'custom_7',
        name: '商务邮件',
        prompt: '检查邮件语气',
        hint: '粘贴一封英文邮件并要求检查语气',
      );
      final modes = [...kBuiltInAiQueryModes, custom];

      await withClient(
        (_) => _chatResponse(jsonEncode({'answer': 'ok', 'cards': []})),
        () => AiClient().query(
          settings: _configured(),
          modes: modes,
          question: 'x',
        ),
      );

      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      final system = ((body['messages'] as List).first as Map)['content'] as String;
      for (final mode in modes) {
        expect(system, contains('类型 id: ${mode.id}（${mode.name}）'));
        expect(system, contains('适用场景：${mode.hint}'));
        expect(system, contains(mode.prompt));
      }
      expect(system, contains('"type": "<所选类型的 id>"'));
    });

    test('non-JSON fallback resolves modeId to free', () async {
      final result = await withClient(
        (_) => _chatResponse('纯文本回答'),
        () => AiClient().query(
          settings: _configured(),
          modes: kBuiltInAiQueryModes,
          question: 'x',
        ),
      );
      expect(result!.answer, '纯文本回答');
      expect(result.modeId, 'free');
      expect(result.cards, isEmpty);
    });
  });
}
