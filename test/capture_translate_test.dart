import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/features/capture/capture_card.dart';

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

void main() {
  group('AiClient.captureTranslate', () {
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

    test('parses a term reply with senses, phonetic and example', () async {
      final content = jsonEncode({
        'sourceLang': 'en',
        'translation': '起飞',
        'isTerm': true,
        'phonetic': '/teɪk ɒf/',
        'senses': [
          {'pos': 'v.', 'meaning': '起飞'},
          {'pos': 'v.', 'meaning': '脱下'},
          {'pos': 'n.', 'meaning': ''},
          'not a map',
        ],
        'exampleEn': 'The plane took off on time.',
        'exampleZh': '飞机准时起飞了。',
        'note': '',
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().captureTranslate(
          settings: _configured(),
          text: '  take off  ',
          target: 'auto',
        ),
      );

      expect(result, isNotNull);
      expect(result!.source, 'take off');
      expect(result.sourceLang, 'en');
      expect(result.translation, '起飞');
      expect(result.isTerm, isTrue);
      expect(result.phonetic, '/teɪk ɒf/');
      expect(result.senses.map((s) => s.pos), ['v.', 'v.']);
      expect(result.senses.last.meaning, '脱下');
      expect(result.exampleEn, 'The plane took off on time.');
      expect(result.exampleZh, '飞机准时起飞了。');

      expect(requests, hasLength(1));
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['temperature'], 0.2);
      expect(body['max_tokens'], 1200);
      final messages = body['messages'] as List;
      expect(messages.last['content'], 'take off');
    });

    test('caps senses at five', () async {
      final content = jsonEncode({
        'sourceLang': 'en',
        'translation': 'x',
        'isTerm': true,
        'senses': [
          for (var i = 0; i < 8; i++) {'pos': 'n.', 'meaning': '义$i'},
        ],
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () =>
            AiClient().captureTranslate(settings: _configured(), text: 'word'),
      );
      expect(result!.senses, hasLength(5));
    });

    test('non-JSON reply becomes the translation text', () async {
      final result = await withClient(
        (_) => _chatResponse('**你好**，世界'),
        () => AiClient().captureTranslate(
          settings: _configured(),
          text: 'Hello, world',
          target: 'zh',
        ),
      );
      expect(result, isNotNull);
      expect(result!.translation, '你好，世界');
      expect(result.sourceLang, '');
      expect(result.isTerm, isFalse);
      expect(result.senses, isEmpty);
    });

    test('empty text returns null without a request', () async {
      final result = await withClient(
        (_) => _chatResponse('{}'),
        () => AiClient().captureTranslate(settings: _configured(), text: '   '),
      );
      expect(result, isNull);
      expect(requests, isEmpty);
    });

    test('unconfigured AI returns null without a request', () async {
      final result = await withClient(
        (_) => _chatResponse('{}'),
        () => AiClient().captureTranslate(
          settings: const AppSettings(aiBaseUrl: 'https://ai.example.com/v1'),
          text: 'hello',
        ),
      );
      expect(result, isNull);
      expect(requests, isEmpty);
    });

    test('HTTP failure returns null', () async {
      final result = await withClient(
        (_) => http.Response('boom', 500),
        () =>
            AiClient().captureTranslate(settings: _configured(), text: 'hello'),
      );
      expect(result, isNull);
    });

    test('truncates long input to 4000 characters', () async {
      final long = 'a' * 5000;
      await withClient(
        (_) => _chatResponse('{"translation": "x"}'),
        () => AiClient().captureTranslate(settings: _configured(), text: long),
      );
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      final user = (body['messages'] as List).last['content'] as String;
      expect(user.length, 4000);
    });
  });

  group('AiClient.generateExamples', () {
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

    test('parses 2 examples with ai true', () async {
      final content = jsonEncode({
        'examples': [
          {
            'en': 'I will abandon the plan because it is too risky.',
            'zh': '这个计划太冒险了，我会放弃它。',
          },
          {
            'en': 'She abandoned her old car and bought a new bicycle.',
            'zh': '她放弃了旧车，买了一辆新自行车。',
          },
        ],
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().generateExamples(
          settings: _configured(),
          word: 'abandon',
          meaningZh: '放弃, 抛弃',
        ),
      );

      expect(result, hasLength(2));
      expect(result[0].en, 'I will abandon the plan because it is too risky.');
      expect(result[0].zh, '这个计划太冒险了，我会放弃它。');
      expect(
        result[1].en,
        'She abandoned her old car and bought a new bicycle.',
      );
      expect(result[1].zh, '她放弃了旧车，买了一辆新自行车。');
      expect(result.every((e) => e.ai), isTrue);

      expect(requests, hasLength(1));
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['temperature'], 0.7);
      final messages = body['messages'] as List;
      expect(messages[0]['content'], contains('Write 2 natural'));
      expect(messages.last['content'], contains('Word: abandon'));
      expect(messages.last['content'], contains('Meaning: 放弃, 抛弃'));
    });

    test('drops item without the word', () async {
      final content = jsonEncode({
        'examples': [
          {
            'en': 'I will abandon the plan because it is too risky.',
            'zh': '这个计划太冒险了，我会放弃它。',
          },
          {
            'en': 'The weather is very nice today in this town.',
            'zh': '今天这个城镇天气很好。',
          },
          {'en': '', 'zh': '空'},
          {
            'en': 'He abandoned it yesterday without any help.',
            'zh': '他昨天毫不犹豫地放弃了它。',
          },
        ],
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().generateExamples(
          settings: _configured(),
          word: 'abandon',
          meaningZh: '放弃, 抛弃',
        ),
      );

      expect(result, hasLength(2));
      expect(result[0].en, 'I will abandon the plan because it is too risky.');
      expect(result[1].en, 'He abandoned it yesterday without any help.');
      expect(
        result.map((e) => e.en),
        isNot(contains('The weather is very nice today in this town.')),
      );
    });

    test('caps at count', () async {
      final content = jsonEncode({
        'examples': [
          {
            'en': 'I will abandon the plan because it is too risky.',
            'zh': '这个计划太冒险了，我会放弃它。',
          },
          {
            'en': 'She abandoned her old car and bought a new bicycle.',
            'zh': '她放弃了旧车，买了一辆新自行车。',
          },
          {
            'en': 'He abandoned it yesterday without any help.',
            'zh': '他昨天毫不犹豫地放弃了它。',
          },
        ],
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().generateExamples(
          settings: _configured(),
          word: 'abandon',
          meaningZh: '放弃, 抛弃',
          count: 2,
        ),
      );

      expect(result, hasLength(2));
      expect(result[0].en, 'I will abandon the plan because it is too risky.');
      expect(
        result[1].en,
        'She abandoned her old car and bought a new bicycle.',
      );
    });

    test('invalid JSON gives []', () async {
      final result = await withClient(
        (_) => _chatResponse('not json at all'),
        () => AiClient().generateExamples(
          settings: _configured(),
          word: 'abandon',
          meaningZh: '放弃, 抛弃',
        ),
      );
      expect(result, isEmpty);
      expect(requests, hasLength(1));
    });

    test('unconfigured gives [] without a request', () async {
      final result = await withClient(
        (_) => _chatResponse('{}'),
        () => AiClient().generateExamples(
          settings: const AppSettings(aiBaseUrl: 'https://ai.example.com/v1'),
          word: 'abandon',
          meaningZh: '放弃, 抛弃',
        ),
      );
      expect(result, isEmpty);
      expect(requests, isEmpty);
    });

    test('HTTP 500 gives []', () async {
      final result = await withClient(
        (_) => http.Response('boom', 500),
        () => AiClient().generateExamples(
          settings: _configured(),
          word: 'abandon',
          meaningZh: '放弃, 抛弃',
        ),
      );
      expect(result, isEmpty);
    });
  });

  group('AiClient.contextMeaning', () {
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

    test('parses meaning and translation', () async {
      final content = jsonEncode({
        'meaning': '吸引人的',
        'translation': '这个游戏变得越来越吸引人了。',
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().contextMeaning(
          settings: _configured(),
          word: 'engaging',
          sentence: 'The game is becoming more engaging.',
        ),
      );

      expect(result, isNotNull);
      expect(result!.meaning, '吸引人的');
      expect(result.translation, '这个游戏变得越来越吸引人了。');

      expect(requests, hasLength(1));
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['temperature'], 0.2);
      expect(body['max_tokens'], 400);
      final messages = body['messages'] as List;
      expect(messages.last['content'], contains('engaging'));
      expect(
        messages.last['content'],
        contains('The game is becoming more engaging.'),
      );
    });

    test('returns null for invalid JSON', () async {
      final result = await withClient(
        (_) => _chatResponse('not json at all'),
        () => AiClient().contextMeaning(
          settings: _configured(),
          word: 'engaging',
          sentence: 'The game is becoming more engaging.',
        ),
      );
      expect(result, isNull);
      expect(requests, hasLength(1));
    });

    test('returns null for empty meaning', () async {
      final content = jsonEncode({
        'meaning': '  ',
        'translation': '这个游戏变得越来越吸引人了。',
      });
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().contextMeaning(
          settings: _configured(),
          word: 'engaging',
          sentence: 'The game is becoming more engaging.',
        ),
      );
      expect(result, isNull);
    });

    test('returns null for empty translation', () async {
      final content = jsonEncode({'meaning': '吸引人的', 'translation': ''});
      final result = await withClient(
        (_) => _chatResponse(content),
        () => AiClient().contextMeaning(
          settings: _configured(),
          word: 'engaging',
          sentence: 'The game is becoming more engaging.',
        ),
      );
      expect(result, isNull);
    });
  });

  group('captureCardDraft', () {
    test('English term: phonetic, senses list, example quote, vocabulary', () {
      const t = CaptureTranslation(
        source: 'take off',
        sourceLang: 'en',
        translation: '起飞',
        isTerm: true,
        phonetic: 'teɪk ɒf',
        senses: [
          CaptureSense(pos: 'v.', meaning: '起飞'),
          CaptureSense(pos: 'v.', meaning: '脱下'),
        ],
        exampleEn: 'The plane took off.',
        exampleZh: '飞机起飞了。',
        note: '不及物时常指飞机起飞。',
      );
      final draft = captureCardDraft(t);
      expect(draft.front, 'take off');
      expect(draft.back, startsWith('/teɪk ɒf/\n\n'));
      expect(draft.back, contains('- *v.* 起飞\n- *v.* 脱下'));
      expect(draft.back, contains('> The plane took off.\n> 飞机起飞了。'));
      expect(draft.back, endsWith('不及物时常指飞机起飞。'));
      expect(draft.typingAnswer, isNull);
      expect(draft.category, WritingIssueCategory.vocabulary);
    });

    test('English term without senses falls back to the translation', () {
      const t = CaptureTranslation(
        source: 'abbreviate',
        sourceLang: 'en',
        translation: '缩写',
        isTerm: true,
      );
      final draft = captureCardDraft(t);
      expect(draft.back, '缩写');
    });

    test('Chinese term: English translation is the typing answer', () {
      const t = CaptureTranslation(
        source: '起飞',
        sourceLang: 'zh',
        translation: 'take off',
        isTerm: true,
        senses: [CaptureSense(pos: 'v.', meaning: 'to take off')],
        exampleEn: 'The plane took off.',
      );
      final draft = captureCardDraft(t);
      expect(draft.front, '起飞');
      expect(draft.back, startsWith('take off\n\n- *v.* to take off'));
      expect(draft.back, contains('> The plane took off.'));
      expect(draft.typingAnswer, 'take off');
      expect(draft.category, WritingIssueCategory.vocabulary);
    });

    test('Chinese term with a long translation has no typing answer', () {
      final t = CaptureTranslation(
        source: '词',
        sourceLang: 'zh',
        translation: 'x' * 41,
        isTerm: true,
      );
      expect(captureCardDraft(t).typingAnswer, isNull);
    });

    test('sentence: source front, translation back, other category', () {
      const t = CaptureTranslation(
        source: 'How are you?',
        sourceLang: 'en',
        translation: '你好吗？',
        senses: [CaptureSense(pos: 'v.', meaning: 'ignored')],
        phonetic: 'ignored',
      );
      final draft = captureCardDraft(t);
      expect(draft.front, 'How are you?');
      expect(draft.back, '你好吗？');
      expect(draft.typingAnswer, isNull);
      expect(draft.category, WritingIssueCategory.other);
    });

    test('draft JSON round trip', () {
      const draft = CaptureCardDraft(
        front: 'f',
        back: 'b',
        typingAnswer: 'ta',
        category: WritingIssueCategory.spelling,
      );
      final back = CaptureCardDraft.fromJson(draft.toJson());
      expect(back.front, 'f');
      expect(back.back, 'b');
      expect(back.typingAnswer, 'ta');
      expect(back.category, WritingIssueCategory.spelling);
    });
  });

  group('captureCardDraftFromDict', () {
    DictLookup lookupWith(List<DictExample> examples) => DictLookup(
      query: 'abandon',
      entry: DictEntry(
        word: 'abandon',
        phonetic: "ə'bændən",
        senses: const [DictSense(pos: 'vt.', meaning: '放弃, 抛弃')],
        tags: const [],
        collins: 0,
        oxford3000: false,
        rank: 0,
        forms: const {},
        extras: DictExtras(examples: examples),
      ),
    );

    const ex1 = DictExample(en: 'I will not abandon you.', zh: '我不会放弃你的。');
    const ex2 = DictExample(
      en: 'Never abandon your dreams.',
      zh: '永远不要放弃你的梦想。',
    );

    test('two dict examples both in back, in order', () {
      final draft = captureCardDraftFromDict(lookupWith(const [ex1, ex2]));
      expect(draft.back, contains('> I will not abandon you.\n> 我不会放弃你的。'));
      expect(
        draft.back,
        contains('> Never abandon your dreams.\n> 永远不要放弃你的梦想。'),
      );
      expect(draft.back.indexOf(ex1.en), lessThan(draft.back.indexOf(ex2.en)));
    });

    test('AI 详解 example first, then one dict example (2 total)', () {
      const ai = CaptureTranslation(
        source: 'abandon',
        sourceLang: 'en',
        translation: '放弃',
        isTerm: true,
        exampleEn: 'He abandoned the plan yesterday.',
        exampleZh: '他昨天放弃了计划。',
      );
      final draft = captureCardDraftFromDict(
        lookupWith(const [ex1, ex2]),
        ai: ai,
      );
      expect(
        draft.back,
        contains('> He abandoned the plan yesterday.\n> 他昨天放弃了计划。'),
      );
      expect(
        draft.back.indexOf('He abandoned the plan yesterday.'),
        lessThan(draft.back.indexOf(ex1.en)),
      );
      expect(draft.back, contains('> I will not abandon you.\n> 我不会放弃你的。'));
      expect(draft.back, isNot(contains(ex2.en)));
    });

    DictLookup phraseLookup({List<DictExample> examples = const []}) =>
        DictLookup(
          query: 'put off',
          entry: DictEntry(
            word: 'put off',
            phonetic: '',
            senses: const [DictSense(pos: 'phr.', meaning: '推迟')],
            tags: const [],
            collins: 0,
            oxford3000: false,
            rank: 0,
            forms: const {},
            extras: DictExtras(
              examples: examples,
              phrasalMeaning: 'to delay until later',
              phrasalExample: 'The rain put us off.',
            ),
          ),
        );

    test('phrase entries carry their phrasal example into the back', () {
      final draft = captureCardDraftFromDict(phraseLookup());
      expect(draft.front, 'put off');
      expect(draft.kind, 'phrase');
      expect(draft.back, contains('> The rain put us off.'));
      // Written as a marked blockquote, the list/preview example shows it.
      expect(markedCardExamples(draft.back), ['The rain put us off.']);
    });

    test('phrasal example is skipped when dict examples exist', () {
      final draft = captureCardDraftFromDict(
        phraseLookup(examples: const [ex1]),
      );
      expect(draft.back, contains('> I will not abandon you.'));
      expect(draft.back, isNot(contains('The rain put us off.')));
    });

    test('dict example duplicating AI example (different case) is deduped', () {
      const ai = CaptureTranslation(
        source: 'abandon',
        sourceLang: 'en',
        translation: '放弃',
        isTerm: true,
        exampleEn: 'he abandoned the plan yesterday.',
        exampleZh: '他昨天放弃了计划。',
      );
      const dup = DictExample(
        en: 'He abandoned the plan yesterday.',
        zh: '他昨天放弃了计划。',
      );
      final draft = captureCardDraftFromDict(
        lookupWith(const [dup, ex2]),
        ai: ai,
      );
      expect(
        draft.back,
        contains('> he abandoned the plan yesterday.\n> 他昨天放弃了计划。'),
      );
      expect(
        draft.back,
        contains('> Never abandon your dreams.\n> 永远不要放弃你的梦想。'),
      );
      expect(draft.back, isNot(contains('> He abandoned the plan yesterday.')));
    });
  });

  group('capture settings', () {
    const deviceLocal = {
      'captureEnabled': false,
      'captureRestoreClipboard': false,
      'capturePosition': 'center',
      'captureCloseOnBlur': false,
    };
    const synced = {
      'captureHotkey': 'Ctrl+Q',
      'captureClipboardHotkey': 'Ctrl+Shift+Q',
      'captureInputHotkey': 'Ctrl+W',
      'queryPopupHotkey': 'Ctrl+A',
      'captureTarget': 'en',
      'captureShowDetails': false,
      'captureAutoCopy': true,
    };

    test('defaults', () {
      const s = AppSettings();
      expect(s.captureEnabled, isTrue);
      expect(s.captureHotkey, 'Alt+Q');
      expect(s.captureClipboardHotkey, 'Alt+Shift+Q');
      expect(s.captureInputHotkey, 'Alt+W');
      expect(s.captureRestoreClipboard, isTrue);
      expect(s.capturePosition, 'cursor');
      expect(s.captureCloseOnBlur, isTrue);
      expect(s.captureTarget, 'auto');
      expect(s.captureShowDetails, isTrue);
      expect(s.captureAutoCopy, isFalse);
    });

    test('round-trips through toJson and fromJson', () {
      final s = AppSettings.fromJson({...deviceLocal, ...synced});
      expect(s.captureEnabled, isFalse);
      expect(s.captureHotkey, 'Ctrl+Q');
      expect(s.capturePosition, 'center');
      expect(s.captureCloseOnBlur, isFalse);
      expect(s.captureTarget, 'en');
      expect(s.captureAutoCopy, isTrue);

      final back = AppSettings.fromJson(s.toJson());
      expect(back.captureClipboardHotkey, 'Ctrl+Shift+Q');
      expect(back.captureInputHotkey, 'Ctrl+W');
      expect(back.captureRestoreClipboard, isFalse);
      expect(back.captureShowDetails, isFalse);
    });

    test('fromJson falls back to defaults when keys are missing', () {
      final s = AppSettings.fromJson(const {});
      expect(s.captureHotkey, 'Alt+Q');
      expect(s.captureTarget, 'auto');
    });

    test('device-local fields are not synced, synced fields are', () {
      final sync = AppSettings.fromJson({
        ...deviceLocal,
        ...synced,
      }).toSyncJson();
      for (final key in deviceLocal.keys) {
        expect(sync.containsKey(key), isFalse, reason: key);
      }
      for (final key in synced.keys) {
        expect(sync.containsKey(key), isTrue, reason: key);
      }
    });

    test('mergeFromSyncJson keeps device-local fields and applies synced', () {
      final local = AppSettings.fromJson(deviceLocal);
      final remote = AppSettings.fromJson({
        ...synced,
        // A remote copy carrying different device-local values must not win.
        ...{'captureEnabled': true},
      });
      final merged = local.mergeFromSyncJson(remote.toSyncJson());
      // Hotkeys are synced: the remote values win over local defaults.
      expect(merged.captureHotkey, 'Ctrl+Q');
      expect(merged.captureInputHotkey, 'Ctrl+W');
      expect(merged.queryPopupHotkey, 'Ctrl+A');
      expect(merged.captureEnabled, isFalse);
      expect(merged.captureClipboardHotkey, 'Ctrl+Shift+Q');
      expect(merged.capturePosition, 'center');
      expect(merged.captureTarget, 'en');
      expect(merged.captureShowDetails, isFalse);
      expect(merged.captureAutoCopy, isTrue);
    });
  });
}
