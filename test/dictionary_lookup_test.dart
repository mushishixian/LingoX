import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

// Entries must be sorted by key, forms by form (as the build script writes).
const String _entriesTsv =
    'abandon\tabandon\tə\'bændən\tvt. 放弃, 抛弃\\n n. 放任\tcet4 cet6 ky'
    '\tp:abandoned/d:abandoned/i:abandoning/3:abandons\t2\t1\t3000\n'
    'go\tgo\tgəu\tvi. 去, 走\tzk gk\tp:went/d:gone/i:going/3:goes\t0\t1\t10\n';

const String _formsTsv = 'went\tgo\tp\n';

Future<OfflineDictionary> _fixture() async =>
    OfflineDictionary.fromStrings(_entriesTsv, _formsTsv);

void main() {
  group('OfflineDictionary fixtures', () {
    test('exact lookup gives senses, tags, flags and forms', () async {
      final dict = await _fixture();
      final hit = dict.lookup('abandon');

      expect(hit, isNotNull);
      expect(hit!.inflectionNote, isNull);
      final e = hit.entry;
      expect(e.word, 'abandon');
      expect(e.senses.map((s) => s.pos), ['vt.', 'n.']);
      expect(e.senses.map((s) => s.meaning), ['放弃, 抛弃', '放任']);
      expect(e.tags, ['四级', '六级', '考研']);
      expect(e.collins, 2);
      expect(e.oxford3000, isTrue);
      expect(e.forms['过去式'], 'abandoned');
      expect(e.forms['现在分词'], 'abandoning');
      expect(e.forms['第三人称单数'], 'abandons');
    });

    test('inflected form resolves to its lemma with a note', () async {
      final dict = await _fixture();
      final hit = dict.lookup('went');

      expect(hit, isNotNull);
      expect(hit!.entry.word, 'go');
      expect(hit.inflectionNote, 'went 是 go 的过去式');
    });

    test('punctuation and case are ignored at the edges', () async {
      final dict = await _fixture();

      expect(dict.lookup('  Abandon. ')?.entry.word, 'abandon');
      expect(dict.lookup('Abandon. ')?.query, 'Abandon.');
    });

    test('unknown words and sentences are not hits', () async {
      final dict = await _fixture();

      expect(dict.lookup('zzzqq'), isNull);
      expect(dict.lookup('how do I use present perfect?'), isNull);
      expect(dict.lookup('你好'), isNull);
    });

    test('looksLikeEnglishTerm accepts words and short phrases only', () {
      expect(OfflineDictionary.looksLikeEnglishTerm('abandon'), isTrue);
      expect(OfflineDictionary.looksLikeEnglishTerm('give up'), isTrue);
      expect(OfflineDictionary.looksLikeEnglishTerm('你好'), isFalse);
      expect(OfflineDictionary.looksLikeEnglishTerm('what?'), isFalse);
      expect(
        OfflineDictionary.looksLikeEnglishTerm('one two three four five'),
        isFalse,
      );
    });
  });

  group('dictionary text helpers', () {
    test('dictSensesText joins senses on one line', () async {
      final hit = (await _fixture()).lookup('abandon')!;

      expect(dictSensesText(hit.entry), 'vt. 放弃, 抛弃；n. 放任');
      expect(dictSensesText(hit.entry, max: 1), 'vt. 放弃, 抛弃');
    });

    test('dictCardBack gives phonetic and one sense per line', () async {
      final hit = (await _fixture()).lookup('abandon')!;

      // The shared word-card template: phonetic, then bulleted senses.
      expect(
        dictCardBack(hit),
        "/ə'bændən/\n\n- *vt.* 放弃, 抛弃\n- *n.* 放任",
      );
    });

    test('dictCardBack includes the inflection note when present', () async {
      final hit = (await _fixture()).lookup('went')!;

      expect(dictCardBack(hit).split('\n'), contains('went 是 go 的过去式'));
    });
  });

  group('AI 查询 with the dictionary', () {
    late List<http.Request> requests;

    setUp(() => requests = []);

    Future<AppController> setup(AppSettings settings) async {
      final repo = LocalFallbackRepository.inMemory();
      final c = AppController(repository: repo);
      await c.initialize();
      await c.updateSettings(settings);
      c.setTab(LxTabs.query);
      return c;
    }

    Future<void> runAt(
      WidgetTester tester,
      Size size,
      http.Client client,
      AppSettings settings,
      Future<void> Function(AppController c) body,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      // Warm the real asset load outside the fake clock.
      await tester.runAsync(preloadDictionary);
      await http.runWithClient(() async {
        final c = await setup(settings);
        await tester.pumpWidget(LingoXApp(controller: c));
        await tester.pumpAndSettle();
        await body(c);
      }, () => client);
    }

    Future<void> submit(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(EditableText).first, text);
      await tester.pump();
      await tester.tap(find.widgetWithText(FButton, '查询'));
      await tester.pumpAndSettle();
    }

    http.Response json(Object body, {int status = 200}) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

    MockClient aiClient({int status = 200}) {
      return MockClient((req) async {
        requests.add(req);
        if (req.url.path.endsWith('/chat/completions')) {
          if (status != 200) return json({'error': 'boom'}, status: status);
          return json({
            'choices': [
              {
                'message': {
                  'role': 'assistant',
                  'content': jsonEncode({
                    'type': 'word',
                    'answer': 'abandon：v. 放弃',
                    'headword': 'abandon',
                    'mnemonics': ['【谐音】阿板顿'],
                    'cards': <Object>[],
                  }),
                },
              },
            ],
          });
        }
        return json({'success': false}, status: 404);
      });
    }

    const aiOn = AppSettings(
      aiBaseUrl: 'https://ai.example.com/v1',
      aiApiKey: 'test-key',
      aiModel: 'test-model',
    );

    for (final size in const [Size(1280, 800), Size(390, 844)]) {
      final label = size.width > 500 ? 'desktop' : 'phone';

      testWidgets('$label: AI unconfigured, abandon -> dictionary card and '
          'saved record, no failure toast', (tester) async {
        await runAt(tester, size, aiClient(), const AppSettings(), (c) async {
          await submit(tester, 'abandon');

          expect(find.text('词典'), findsOneWidget);
          expect(find.textContaining('放弃'), findsWidgets);
          expect(find.text('配置 AI 后可获得讲解、例句和助记'), findsOneWidget);
          expect(find.text('AI 查询失败'), findsNothing);
          expect(requests, isEmpty);

          final saved = await c.repository.listAiQueries();
          expect(saved, hasLength(1));
          expect(saved.single.modeId, 'word');
          expect(saved.single.modeName, '查词');
          expect(saved.single.cards, isEmpty);
        });
      });

      testWidgets('$label: AI slow, dictionary card shows before the AI '
          'answer, then both', (tester) async {
        final gate = Completer<void>();
        final client = MockClient((req) async {
          requests.add(req);
          await gate.future;
          return json({
            'choices': [
              {
                'message': {
                  'role': 'assistant',
                  'content': jsonEncode({
                    'type': 'word',
                    'answer': 'abandon：v. 放弃',
                    'headword': 'abandon',
                    'mnemonics': ['【谐音】阿板顿'],
                    'cards': <Object>[],
                  }),
                },
              },
            ],
          });
        });
        await runAt(tester, size, client, aiOn, (c) async {
          await tester.enterText(find.byType(EditableText).first, 'abandon');
          await tester.pump();
          await tester.tap(find.widgetWithText(FButton, '查询'));
          await tester.pump();
          await tester.pump();

          expect(find.text('词典'), findsOneWidget);
          expect(find.text('助记'), findsNothing);

          gate.complete();
          await tester.pumpAndSettle();

          expect(find.text('词典'), findsOneWidget);
          expect(find.text('助记'), findsOneWidget);
          expect(find.text('【谐音】阿板顿'), findsOneWidget);
        });
      });

      testWidgets('$label: AI failure (500) keeps a dictionary-only record '
          'with a soft toast', (tester) async {
        await runAt(tester, size, aiClient(status: 500), aiOn, (c) async {
          await submit(tester, 'abandon');

          expect(find.text('AI 补充失败，已显示词典释义'), findsOneWidget);
          expect(find.text('AI 查询失败'), findsNothing);
          expect(find.text('配置 AI 后可获得讲解、例句和助记'), findsNothing);
          expect(find.text('词典'), findsOneWidget);

          final saved = await c.repository.listAiQueries();
          expect(saved, hasLength(1));
          expect(saved.single.modeName, '查词');
        });
      });

      // Phone only: the desktop history column previews every answer as a
      // list snippet, which is not the result card.
      if (size.width < 500) {
          testWidgets('$label: dictionary-only record shows its senses once', (
          tester,
        ) async {
          await runAt(tester, size, aiClient(), const AppSettings(), (c) async {
            await submit(tester, 'spring');

            expect(find.text('词典'), findsOneWidget);
            expect(find.textContaining('弹簧'), findsOneWidget);
            expect(find.text('配置 AI 后可获得讲解、例句和助记'), findsOneWidget);
            expect(find.text('复制'), findsOneWidget);
          });
        });
      }

      testWidgets('$label: not a term with AI unconfigured keeps today\'s '
          'failure toast', (tester) async {
        await runAt(tester, size, aiClient(), const AppSettings(), (c) async {
          await submit(tester, 'how do I use present perfect?');

          expect(find.text('AI 查询失败'), findsOneWidget);
          expect(find.text('词典'), findsNothing);
          expect(await c.repository.listAiQueries(), isEmpty);
        });
      });
    }
  });
}
