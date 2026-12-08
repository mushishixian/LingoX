import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/chat_reply.dart';

void main() {
  group('splitChatReply', () {
    test('no separator is one part', () {
      expect(splitChatReply('Oh nice!'), ['Oh nice!']);
    });

    test('two and three parts', () {
      expect(splitChatReply('What?|||Wait, you did what?'), [
        'What?',
        'Wait, you did what?',
      ]);
      expect(splitChatReply('a|||b|||c'), ['a', 'b', 'c']);
    });

    test('more than three parts are merged into the last one', () {
      expect(splitChatReply('a|||b|||c|||d|||e'), ['a', 'b', 'c d e']);
    });

    test('spaces and newlines around the token are tolerated', () {
      expect(splitChatReply('  What?  |||\nWait  \n|||  Huh  '), [
        'What?',
        'Wait',
        'Huh',
      ]);
    });

    test('empty parts are dropped, including at the start and end', () {
      expect(splitChatReply('|||Hi|||'), ['Hi']);
      expect(splitChatReply('a|||  \n|||b'), ['a', 'b']);
      expect(splitChatReply('   '), isEmpty);
      expect(splitChatReply(''), isEmpty);
    });

    test('normalize keeps the canonical token form', () {
      expect(normalizeChatReply(' What? \n|||  Wait '), 'What?|||Wait');
      expect(normalizeChatReply('Plain reply'), 'Plain reply');
    });

    test('plain text joins parts on their own lines', () {
      expect(chatReplyPlainText('What?|||Wait'), 'What?\nWait');
    });

    test('live parts hide a separator that is still being written', () {
      expect(liveChatParts('What?|'), ['What?']);
      expect(liveChatParts('What?||'), ['What?']);
      expect(liveChatParts('What?|||'), ['What?']);
      expect(liveChatParts('What?|||Wa'), ['What?', 'Wa']);
    });
  });

  group('chatTypingPause', () {
    test('350 ms plus 20 ms per character of the previous part', () {
      expect(chatTypingPause('abcde'), const Duration(milliseconds: 450));
      expect(chatTypingPause(''), const Duration(milliseconds: 350));
    });

    test('capped at 1.5 s, and 300 ms with reduced motion', () {
      final long = 'x' * 200;
      expect(chatTypingPause(long), const Duration(milliseconds: 1500));
      expect(
        chatTypingPause(long, reducedMotion: true),
        const Duration(milliseconds: 300),
      );
      expect(
        chatTypingPause('abc', reducedMotion: true),
        const Duration(milliseconds: 300),
      );
    });
  });

  group('ChatReplyReveal', () {
    test('first part shows at once, later parts wait for the pause', () async {
      final reveal = ChatReplyReveal();
      addTearDown(reveal.dispose);
      reveal.setParts(['What?']);
      expect(reveal.visibleCount, 1);
      expect(reveal.typing, isFalse);

      reveal.setParts(['What?', 'Wait, you did what?']);
      expect(reveal.visibleCount, 1);
      expect(reveal.typing, isTrue);
      expect(reveal.hidingParts, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(reveal.visibleCount, 2);
      expect(reveal.typing, isFalse);
      expect(reveal.hidingParts, isFalse);
    });

    test('reset stops a running pause', () async {
      final reveal = ChatReplyReveal();
      addTearDown(reveal.dispose);
      reveal.setParts(['a', 'b']);
      expect(reveal.typing, isTrue);
      reveal.reset();
      expect(reveal.typing, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(reveal.visibleCount, 0);
    });
  });

  group('global chat prompt in the system message', () {
    Future<String> systemPromptFor(
      AppSettings settings, {
      String persona = '',
      Random? random,
    }) async {
      String? body;
      final client = MockClient((request) async {
        body = request.body;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '{"reply": "What?|||Wait", "feedback": "", '
                      '"issues": []}',
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final reply = await http.runWithClient(
        () => AiClient().sendChatMessage(
          settings: settings,
          scenario: '日常对话',
          history: const [],
          userInput: 'I went home',
          customSystemPrompt: persona,
          random: random,
        ),
        () => client,
      );
      expect(reply.reply, 'What?|||Wait');
      final messages = (jsonDecode(body!) as Map)['messages'] as List;
      return (messages.first as Map)['content'] as String;
    }

    const base = AppSettings(
      aiApiKey: 'test-key',
      aiBaseUrl: 'https://ai.example.test/v1',
      aiModel: 'test-model',
    );

    test('default style is used when the stored value is empty', () async {
      final system = await systemPromptFor(base);
      expect(system, contains(kDefaultChatGlobalPrompt));
      expect(
        system.indexOf(kDefaultChatGlobalPrompt),
        lessThan(system.indexOf('You are an immersive')),
      );
    });

    test('the global style comes before the persona', () async {
      final system = await systemPromptFor(base, persona: 'PIRATE_PERSONA');
      expect(
        system.indexOf(kDefaultChatGlobalPrompt),
        lessThan(system.indexOf('PIRATE_PERSONA')),
      );
    });

    test('a custom style replaces the default', () async {
      final system = await systemPromptFor(
        base.copyWith(chatGlobalPrompt: 'CUSTOM_STYLE_X'),
        persona: 'PIRATE_PERSONA',
      );
      expect(system, contains('Global style (applies to every conversation): CUSTOM_STYLE_X'));
      expect(system, isNot(contains(kDefaultChatGlobalPrompt)));
      expect(
        system.indexOf('CUSTOM_STYLE_X'),
        lessThan(system.indexOf('PIRATE_PERSONA')),
      );
    });

    test('no fixed sentence count and the ||| rule is stated', () async {
      final system = await systemPromptFor(base);
      expect(system, isNot(contains('2-3 sentences')));
      expect(system, contains('|||'));
    });

    String lengthLine(String system) {
      final start = system.indexOf('Length for this reply:');
      if (start < 0) return '';
      return system.substring(start, system.indexOf('\n', start));
    }

    const defaultSettings = AppSettings(
      aiApiKey: 'test-key',
      aiBaseUrl: 'https://ai.example.test/v1',
      aiModel: 'test-model',
    );

    test('default style gets a length line right after the style line', () async {
      final system = await systemPromptFor(defaultSettings, random: Random(1));
      final styleEnd =
          system.indexOf(kDefaultChatGlobalPrompt) + kDefaultChatGlobalPrompt.length;
      final lengthAt = system.indexOf('Length for this reply:');
      expect(lengthAt, greaterThan(styleEnd));
      expect(system.substring(styleEnd, lengthAt), '\n');
    });

    test('the length line can differ between seeds', () async {
      final first = lengthLine(await systemPromptFor(defaultSettings, random: Random(1)));
      var differs = false;
      for (var seed = 2; seed < 100 && !differs; seed++) {
        final other = lengthLine(
          await systemPromptFor(defaultSettings, random: Random(seed)),
        );
        expect(other, startsWith('Length for this reply: '));
        differs = other != first;
      }
      expect(differs, isTrue);
    });

    test('a custom global style adds no length line', () async {
      final system = await systemPromptFor(
        defaultSettings.copyWith(chatGlobalPrompt: 'Be brief and dry.'),
        random: Random(1),
      );
      expect(system, isNot(contains('Length for this reply:')));
    });

    test('the default prompt no longer asks for one or two sentences', () {
      expect(
        kDefaultChatGlobalPrompt,
        isNot(contains('one or two short sentences')),
      );
    });
  });

  group('chat reply shapes', () {
    test('pickChatReplyShape follows the weights over 2000 picks', () {
      final random = Random(7);
      final counts = {for (final shape in ChatReplyShape.values) shape: 0};
      const picks = 2000;
      for (var i = 0; i < picks; i++) {
        final shape = pickChatReplyShape(random);
        counts[shape] = counts[shape]! + 1;
      }
      const weights = {
        ChatReplyShape.reaction: 0.25,
        ChatReplyShape.oneSentence: 0.40,
        ChatReplyShape.fewSentences: 0.15,
        ChatReplyShape.multiMessage: 0.20,
      };
      for (final entry in weights.entries) {
        final share = counts[entry.key]! / picks;
        expect(counts[entry.key], greaterThan(0));
        expect(
          (share - entry.value).abs(),
          lessThanOrEqualTo(0.05),
          reason: '${entry.key} share $share',
        );
      }
    });

    test('every instruction is non-empty and multiMessage mentions |||', () {
      for (final shape in ChatReplyShape.values) {
        expect(chatReplyShapeInstruction(shape).trim(), isNotEmpty);
      }
      expect(
        chatReplyShapeInstruction(ChatReplyShape.multiMessage),
        contains('|||'),
      );
    });
  });

  group('settings', () {
    test('chatGlobalPrompt round-trips through local and sync JSON', () {
      const settings = AppSettings(chatGlobalPrompt: 'Be brief.');
      expect(
        AppSettings.fromJson(settings.toJson()).chatGlobalPrompt,
        'Be brief.',
      );
      final sync = settings.toSyncJson();
      expect(sync['chatGlobalPrompt'], 'Be brief.');
      expect(
        const AppSettings().mergeFromSyncJson(sync).chatGlobalPrompt,
        'Be brief.',
      );
    });

    test('empty stays empty (default is applied at use time)', () {
      expect(const AppSettings().chatGlobalPrompt, '');
      expect(effectiveChatGlobalPrompt(''), kDefaultChatGlobalPrompt);
      expect(effectiveChatGlobalPrompt('  '), kDefaultChatGlobalPrompt);
      expect(effectiveChatGlobalPrompt(' Hi '), 'Hi');
    });
  });
}
