import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';

AppSettings _configured({AppSettings? base}) =>
    (base ?? const AppSettings()).copyWith(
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

const _custom = AiMnemonicPromptPreset(
  id: 'custom_1',
  name: '谐音优先',
  prompt: '只用中文谐音编口诀，口诀要押韵。',
);

void main() {
  group('AppSettings AI mnemonic prompt presets', () {
    test('default settings expose only the built-in preset', () {
      const settings = AppSettings();
      expect(settings.aiMnemonicPrompts, [
        kDefaultAiMnemonicPromptPreset,
      ]);
      expect(settings.activeAiMnemonicPrompt, kDefaultAiMnemonicPromptPreset);
      expect(settings.aiMnemonicActivePromptId, 'default');
    });

    test('custom presets follow the default and resolve when active', () {
      final settings = const AppSettings().copyWith(
        aiMnemonicCustomPrompts: const [_custom],
        aiMnemonicActivePromptId: 'custom_1',
      );
      expect(settings.aiMnemonicPrompts.map((p) => p.id), [
        'default',
        'custom_1',
      ]);
      expect(settings.activeAiMnemonicPrompt, _custom);
    });

    test('edited default prompt overrides the built-in text', () {
      final settings = const AppSettings().copyWith(
        aiMnemonicDefaultPrompt: '我的默认策略：先拆词根。',
      );
      expect(settings.aiMnemonicPrompts.first.id, 'default');
      expect(settings.aiMnemonicPrompts.first.name, '默认');
      expect(settings.aiMnemonicPrompts.first.prompt, '我的默认策略：先拆词根。');
      expect(settings.activeAiMnemonicPrompt.prompt, '我的默认策略：先拆词根。');

      // Clearing the override restores the shipped strategy.
      final cleared = settings.copyWith(aiMnemonicDefaultPrompt: '');
      expect(cleared.aiMnemonicPrompts.first, kDefaultAiMnemonicPromptPreset);
    });

    test('default prompt override round-trips and syncs', () {
      final settings = const AppSettings().copyWith(
        aiMnemonicDefaultPrompt: '我的默认策略：先拆词根。',
      );
      final restored = AppSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
      );
      expect(restored.aiMnemonicDefaultPrompt, '我的默认策略：先拆词根。');
      expect(
        restored.activeAiMnemonicPrompt.prompt,
        '我的默认策略：先拆词根。',
      );

      final merged = const AppSettings().mergeFromSyncJson(
        jsonDecode(jsonEncode(settings.toSyncJson())) as Map<String, dynamic>,
      );
      expect(merged.aiMnemonicDefaultPrompt, '我的默认策略：先拆词根。');
    });

    test('unknown active id falls back to the built-in default', () {
      final settings = const AppSettings().copyWith(
        aiMnemonicCustomPrompts: const [_custom],
        aiMnemonicActivePromptId: 'custom_gone',
      );
      expect(settings.activeAiMnemonicPrompt, kDefaultAiMnemonicPromptPreset);

      final edited = settings.copyWith(
        aiMnemonicDefaultPrompt: '我的默认策略：先拆词根。',
      );
      expect(edited.activeAiMnemonicPrompt.id, kDefaultAiMnemonicPromptPreset.id);
      expect(edited.activeAiMnemonicPrompt.prompt, '我的默认策略：先拆词根。');
    });

    test('getter caps custom presets at the maximum', () {
      final many = [
        for (var i = 0; i < kMaxAiMnemonicCustomPrompts + 2; i++)
          AiMnemonicPromptPreset(
            id: 'custom_$i',
            name: 'c$i',
            prompt: 'p$i',
          ),
      ];
      final settings = const AppSettings().copyWith(
        aiMnemonicCustomPrompts: many,
      );
      expect(settings.aiMnemonicPrompts, hasLength(1 + kMaxAiMnemonicCustomPrompts));
    });

    test('toJson/fromJson round trip keeps presets and active id', () {
      final settings = const AppSettings().copyWith(
        aiMnemonicCustomPrompts: const [_custom],
        aiMnemonicActivePromptId: 'custom_1',
      );
      final back = AppSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
      );
      expect(back.aiMnemonicCustomPrompts.single.id, 'custom_1');
      expect(back.aiMnemonicCustomPrompts.single.name, '谐音优先');
      expect(back.aiMnemonicCustomPrompts.single.prompt, '只用中文谐音编口诀，口诀要押韵。');
      expect(back.aiMnemonicActivePromptId, 'custom_1');
      expect(back.activeAiMnemonicPrompt, _custom);
    });

    test('toSyncJson includes both fields and merge restores them', () {
      final settings = const AppSettings().copyWith(
        aiMnemonicCustomPrompts: const [_custom],
        aiMnemonicActivePromptId: 'custom_1',
      );
      final sync = settings.toSyncJson();
      expect(sync['aiMnemonicCustomPrompts'], [_custom.toJson()]);
      expect(sync['aiMnemonicActivePromptId'], 'custom_1');

      final merged = const AppSettings().mergeFromSyncJson(
        jsonDecode(jsonEncode(sync)) as Map<String, dynamic>,
      );
      expect(merged.aiMnemonicCustomPrompts.single, _custom);
      expect(merged.activeAiMnemonicPrompt, _custom);
    });
  });

  group('AiClient.generateMnemonic preset prompt', () {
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

    final reply = jsonEncode({
      'mnemonic': '【谐音】测试口诀',
      'example_en': 'I will abandon the plan.',
      'example_zh': '我会放弃这个计划。',
    });

    String systemOf() {
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      final messages = body['messages'] as List;
      return messages[0]['content'] as String;
    }

    String userOf() {
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      final messages = body['messages'] as List;
      return messages[1]['content'] as String;
    }

    test('default preset keeps the built-in strategy', () async {
      final result = await withClient(
        (_) => _chatResponse(reply),
        () => AiClient().generateMnemonic(
          settings: _configured(),
          word: 'abandon',
          meaningZh: '放弃',
        ),
      );
      expect(result, isNotNull);
      expect(result!.mnemonic, '【谐音】测试口诀');
      final system = systemOf();
      expect(system, contains(kDefaultAiMnemonicPromptPreset.prompt));
      expect(system, contains('只返回一个 JSON 对象'));
      // Confusable-first priority stays; the model picks the confusable
      // itself and is explicitly told not to stick to any stored list.
      expect(system, contains('易混词组句（优先，必须先尝试）'));
      expect(system, contains('不要局限于任何现成的词典易混词清单'));
    });

    test('dictionary confusables are never sent to the prompt', () async {
      await withClient(
        (_) => _chatResponse(reply),
        () => AiClient().generateMnemonic(
          settings: _configured(),
          word: 'abandon',
          meaningZh: '放弃',
        ),
      );
      // No stored confusable list is injected into the user message, so
      // the model is free to choose any real confusable word.
      expect(userOf(), isNot(contains('易混')));
      expect(userOf(), isNot(contains('abundant')));
    });

    test('two confusable hooks in a row force strategy 2 next time', () async {
      final client = AiClient();
      String lastSystem() {
        final body = jsonDecode(requests.last.body) as Map<String, dynamic>;
        final messages = body['messages'] as List;
        return messages[0]['content'] as String;
      }

      Future<void> gen() async {
        await withClient(
          (req) => _chatResponse(
            req.body.contains('本次特别要求')
                ? jsonEncode({
                    'mnemonic': '【场景联想】把 abandon 想成扔下。',
                    'example_en': 'I will abandon the plan.',
                    'example_zh': '我会放弃这个计划。',
                  })
                : jsonEncode({
                    'mnemonic': '【易混词组句】abandon 与 abundant 对比。',
                    'example_en': 'I will abandon the plan.',
                    'example_zh': '我会放弃这个计划。',
                  }),
          ),
          () => client.generateMnemonic(
            settings: _configured(),
            word: 'abandon',
            meaningZh: '放弃',
          ),
        );
      }

      await gen();
      expect(lastSystem(), isNot(contains('本次特别要求')));
      await gen();
      expect(lastSystem(), isNot(contains('本次特别要求')));
      // Third consecutive generation: strategy 1 is forced off.
      await gen();
      expect(lastSystem(), contains('本次特别要求：不要使用策略1'));
      // The strategy-2 result resets the streak.
      await gen();
      expect(lastSystem(), isNot(contains('本次特别要求')));
    });

    test('active custom preset replaces the strategy section', () async {
      await withClient(
        (_) => _chatResponse(reply),
        () => AiClient().generateMnemonic(
          settings: _configured(
            base: const AppSettings().copyWith(
              aiMnemonicCustomPrompts: const [_custom],
              aiMnemonicActivePromptId: 'custom_1',
            ),
          ),
          word: 'abandon',
          meaningZh: '放弃',
        ),
      );
      final system = systemOf();
      expect(system, contains('只用中文谐音编口诀，口诀要押韵。'));
      expect(system, isNot(contains(kDefaultAiMnemonicPromptPreset.prompt)));
      // The fixed JSON contract stays in front of the strategy.
      expect(system, contains('只返回一个 JSON 对象'));
    });

    test('edited default prompt is used for generation and skips rotation', () async {
      final client = AiClient();
      final settings = _configured(
        base: const AppSettings().copyWith(
          aiMnemonicDefaultPrompt: '我的默认策略：先拆词根。',
        ),
      );
      for (var i = 0; i < 3; i++) {
        await withClient(
          (_) => _chatResponse(
            jsonEncode({
              'mnemonic': '【易混词组句】测试',
              'example_en': 'I will abandon the plan.',
              'example_zh': '我会放弃这个计划。',
            }),
          ),
          () => client.generateMnemonic(
            settings: settings,
            word: 'abandon',
            meaningZh: '放弃',
          ),
        );
      }
      final lastBody = jsonDecode(requests.last.body) as Map<String, dynamic>;
      final lastSystem = (lastBody['messages'] as List)[0]['content'] as String;
      expect(lastSystem, contains('我的默认策略：先拆词根。'));
      expect(lastSystem, isNot(contains(kDefaultAiMnemonicPromptPreset.prompt)));
      expect(lastSystem, isNot(contains('本次特别要求')));
    });

    test('empty custom prompt falls back to the built-in strategy', () async {
      await withClient(
        (_) => _chatResponse(reply),
        () => AiClient().generateMnemonic(
          settings: _configured(
            base: const AppSettings().copyWith(
              aiMnemonicCustomPrompts: const [
                AiMnemonicPromptPreset(id: 'custom_1', name: '空', prompt: '  '),
              ],
              aiMnemonicActivePromptId: 'custom_1',
            ),
          ),
          word: 'abandon',
          meaningZh: '放弃',
        ),
      );
      expect(systemOf(), contains(kDefaultAiMnemonicPromptPreset.prompt));
    });
  });

  group('AiClient.optimizeMnemonicPrompt', () {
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

    test('returns the trimmed optimized text', () async {
      final result = await withClient(
        (_) => _chatResponse('  优化后的提示词正文。\n'),
        () => AiClient().optimizeMnemonicPrompt(
          settings: _configured(),
          draft: '用谐音',
        ),
      );
      expect(result, '优化后的提示词正文。');
      expect(requests, hasLength(1));
    });

    test('unconfigured AI returns null without calling', () async {
      final result = await withClient(
        (_) => _chatResponse('不应被调用'),
        () => AiClient().optimizeMnemonicPrompt(
          settings: const AppSettings(),
          draft: '用谐音',
        ),
      );
      expect(result, isNull);
      expect(requests, isEmpty);
    });
  });
}
