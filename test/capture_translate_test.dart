import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
        () => AiClient().captureTranslate(
          settings: _configured(),
          text: 'word',
        ),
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
        () => AiClient().captureTranslate(
          settings: _configured(),
          text: '   ',
        ),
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
        () => AiClient().captureTranslate(
          settings: _configured(),
          text: 'hello',
        ),
      );
      expect(result, isNull);
    });

    test('truncates long input to 4000 characters', () async {
      final long = 'a' * 5000;
      await withClient(
        (_) => _chatResponse('{"translation": "x"}'),
        () => AiClient().captureTranslate(
          settings: _configured(),
          text: long,
        ),
      );
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      final user = (body['messages'] as List).last['content'] as String;
      expect(user.length, 4000);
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
      final sync = AppSettings.fromJson({...deviceLocal, ...synced})
          .toSyncJson();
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
        ...{
          'captureEnabled': true,
        },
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
