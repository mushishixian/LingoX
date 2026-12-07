import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/ai_query/ai_query_page.dart';

const List<String> _aiMnemonics = [
  '【词根词缀】a- 表示离开，band 表示约束，放弃即离开约束。',
  '【拆分联想】aban-don：一直“般”到“顿”，然后放弃。',
  '【谐音】“阿板顿”——阿板一顿，扔下不管。',
  '【场景故事】考试时发现题太难，他把笔一扔，放弃了这一题。',
  '【形近对比】abandon 与 abundant（丰富）形近，别混淆。',
];

const List<String> _momoNotes = ['我的助记：a 离开 + band 绑 = 放弃绑定', '我自己的联想：阿般顿'];

/// Chat-completions envelope around the assistant's [content].
String _chatEnvelope(String content) => jsonEncode({
  'choices': [
    {
      'message': {'role': 'assistant', 'content': content},
    },
  ],
});

final String _wordJson = jsonEncode({
  'type': 'word',
  'answer': 'abandon：v. 放弃；抛弃',
  'headword': 'abandon',
  'mnemonics': _aiMnemonics,
  'cards': <Object>[],
});

http.Response _json(Object body, {int status = 200}) => http.Response(
  body is String ? body : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

AppSettings _aiOnly() => const AppSettings(
  aiBaseUrl: 'https://ai.example.com/v1',
  aiApiKey: 'test-key',
  aiModel: 'test-model',
);

AppSettings _withMomo() => const AppSettings(
  aiBaseUrl: 'https://ai.example.com/v1',
  aiApiKey: 'test-key',
  aiModel: 'test-model',
  maimemoToken: 'test-token',
);

/// Routes AI chat calls to [aiContent] and 墨墨 calls to [momoStatus] /
/// [momoNotes]. Every request is recorded in [requests].
MockClient _mock({
  required List<http.Request> requests,
  String? aiContent,
  int momoStatus = 200,
  List<String> momoNotes = _momoNotes,
}) {
  return MockClient((req) async {
    requests.add(req);
    if (req.url.path.endsWith('/chat/completions')) {
      return _json(_chatEnvelope(aiContent ?? '{}'));
    }
    if (req.url.path.contains('/open/api/v1/memo/vocabulary/query')) {
      if (momoStatus != 200) {
        return _json({'success': false, 'errors': []}, status: momoStatus);
      }
      return _json({
        'success': true,
        'data': {
          'voc': [
            {'id': 'voc-1', 'spelling': 'abandon'},
          ],
        },
      });
    }
    if (req.url.path.endsWith('/open/api/v1/memo/notes')) {
      return _json({
        'success': true,
        'data': {
          'notes': [
            for (var i = 0; i < momoNotes.length; i++)
              {
                'id': 'n$i',
                'note_type': 'text',
                'note': momoNotes[i],
                'status': 'ok',
              },
          ],
        },
      });
    }
    return _json({'success': false}, status: 404);
  });
}

Future<AppController> _setup(AppSettings settings) async {
  final repo = LocalFallbackRepository.inMemory();
  final c = AppController(repository: repo);
  await c.initialize();
  await c.updateSettings(settings);
  c.setTab(LxTabs.query);
  return c;
}

bool _sentTo(List<http.Request> requests, String host) =>
    requests.any((r) => r.url.host.contains(host));

Future<void> _submitWord(WidgetTester tester) async {
  await tester.enterText(find.byType(EditableText).first, 'abandon');
  await tester.pump();
  await tester.tap(find.widgetWithText(FButton, '查询'));
  await tester.pumpAndSettle();
}

/// Runs [body] with the mock as the process-wide HTTP client, at the given
/// screen size.
Future<void> _runAt(
  WidgetTester tester,
  Size size,
  http.Client client,
  Future<void> Function(AppController c) body,
  AppSettings settings,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await http.runWithClient(() async {
    final c = await _setup(settings);
    await tester.pumpWidget(LingoXApp(controller: c));
    await tester.pumpAndSettle();
    await body(c);
  }, () => client);
}

void main() {
  group('AiClient.query 助记', () {
    late List<http.Request> requests;

    setUp(() => requests = []);

    test('parses headword and mnemonics for a word reply', () async {
      final result = await http.runWithClient(
        () => AiClient().query(
          settings: _aiOnly(),
          modes: _aiOnly().aiQueryModes,
          question: 'abandon',
        ),
        () => _mock(requests: requests, aiContent: _wordJson),
      );

      expect(result, isNotNull);
      expect(result!.modeId, 'word');
      expect(result.headword, 'abandon');
      expect(result.mnemonics, _aiMnemonics);

      final system =
          jsonDecode(requests.single.body)['messages'][0]['content'] as String;
      expect(system, contains('助记'));
      expect(system, contains('mnemonics'));
    });

    test('grammar reply has no headword or mnemonics', () async {
      final result = await http.runWithClient(
        () => AiClient().query(
          settings: _aiOnly(),
          modes: _aiOnly().aiQueryModes,
          question: 'He go to school.',
        ),
        () => _mock(
          requests: requests,
          aiContent: jsonEncode({
            'type': 'grammar',
            'answer': '主谓不一致，应为 goes。',
            'headword': 'go',
            'mnemonics': ['【场景故事】不该出现'],
            'cards': <Object>[],
          }),
        ),
      );

      expect(result, isNotNull);
      expect(result!.modeId, 'grammar');
      expect(result.headword, '');
      expect(result.mnemonics, isEmpty);
    });

    test('drops empty and duplicate mnemonics', () async {
      final result = await http.runWithClient(
        () => AiClient().query(
          settings: _aiOnly(),
          modes: _aiOnly().aiQueryModes,
          question: 'abandon',
        ),
        () => _mock(
          requests: requests,
          aiContent: jsonEncode({
            'type': 'word',
            'answer': '放弃',
            'headword': 'abandon',
            'mnemonics': ['  【谐音】阿板顿  ', '', '【谐音】阿板顿', 'x'],
            'cards': <Object>[],
          }),
        ),
      );

      expect(result!.mnemonics, ['【谐音】阿板顿', 'x']);
    });
  });

  group('AiQueryRecord mnemonics JSON', () {
    test('round trips mnemonics', () {
      const record = AiQueryRecord(
        id: 1,
        modeId: 'word',
        modeName: '查词',
        question: 'abandon',
        answer: '放弃',
        mnemonics: [
          AiQueryMnemonic(text: '【谐音】阿板顿', source: 'momo'),
          AiQueryMnemonic(text: '【场景故事】扔下', source: 'ai'),
        ],
        createdAt: '2026-12-06T10:00:00.000',
      );
      final back = AiQueryRecord.fromJson(
        jsonDecode(jsonEncode(record.toJson())) as Map<String, dynamic>,
      );

      expect(back.mnemonics.map((m) => m.text), ['【谐音】阿板顿', '【场景故事】扔下']);
      expect(back.mnemonics.map((m) => m.source), ['momo', 'ai']);
    });

    test('fromJson without the key gives an empty list', () {
      final back = AiQueryRecord.fromJson({
        'id': 2,
        'modeId': 'free',
        'modeName': '自由问',
        'question': 'q',
        'answer': 'a',
        'createdAt': '2026-12-06T10:00:00.000',
      });

      expect(back.mnemonics, isEmpty);
    });
  });

  for (final size in const [Size(1280, 800), Size(390, 844)]) {
    final label = size.width > 500 ? 'desktop' : 'phone';

    testWidgets('$label: without 墨墨 shows 5 AI mnemonics and no 墨墨 call', (
      tester,
    ) async {
      final requests = <http.Request>[];
      await _runAt(
        tester,
        size,
        _mock(requests: requests, aiContent: _wordJson),
        (c) async {
          await _submitWord(tester);

          expect(find.text('助记'), findsOneWidget);
          expect(find.text('AI'), findsNWidgets(5));
          expect(_momoPill, findsNothing);
          for (final item in _aiMnemonics) {
            expect(find.text(item), findsOneWidget);
          }
          expect(_sentTo(requests, 'maimemo.com'), isFalse);
        },
        _aiOnly(),
      );
    });

    testWidgets('$label: with 墨墨 puts its notes first, then 5 AI items', (
      tester,
    ) async {
      final requests = <http.Request>[];
      await _runAt(
        tester,
        size,
        _mock(requests: requests, aiContent: _wordJson),
        (c) async {
          await _submitWord(tester);

          expect(
            requests.any(
              (r) => r.url.path.endsWith('/open/api/v1/memo/vocabulary/query'),
            ),
            isTrue,
          );
          expect(
            requests.any(
              (r) =>
                  r.url.path.endsWith('/open/api/v1/memo/notes') &&
                  r.url.query == 'voc_id=voc-1',
            ),
            isTrue,
          );
          expect(_momoPill, findsNWidgets(2));
          expect(find.text('AI'), findsNWidgets(5));
          expect(find.text(_momoNotes[0]), findsOneWidget);
          expect(find.text(_momoNotes[1]), findsOneWidget);
        },
        _withMomo(),
      );
    });

    testWidgets('$label: 墨墨 failure keeps the 5 AI items without an error', (
      tester,
    ) async {
      final requests = <http.Request>[];
      await _runAt(
        tester,
        size,
        _mock(requests: requests, aiContent: _wordJson, momoStatus: 500),
        (c) async {
          await _submitWord(tester);

          expect(_momoPill, findsNothing);
          expect(find.text('AI'), findsNWidgets(5));
          expect(find.text('AI 查询失败'), findsNothing);
          expect(find.text('请检查 AI 配置或网络'), findsNothing);
        },
        _withMomo(),
      );
    });
  }

  testWidgets('整条加入卡片 puts 【助记】 on the saved card back', (tester) async {
    final requests = <http.Request>[];
    await _runAt(
      tester,
      const Size(1280, 800),
      _mock(requests: requests, aiContent: _wordJson),
      (c) async {
        await _submitWord(tester);
        await tester.ensureVisible(find.widgetWithText(FButton, '整条加入卡片'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FButton, '整条加入卡片'));
        await tester.pumpAndSettle();

        final cards = await c.repository.listStudyCards();
        expect(cards, hasLength(1));
        final back = cards.single.back;
        expect(back, contains('\n\n【助记】\n1. ${_aiMnemonics[0]}'));
        expect(back, contains('5. ${_aiMnemonics[4]}'));
      },
      _aiOnly(),
    );
  });
}

/// The 墨墨 source pills in the query page (the desktop sidebar has its own
/// 墨墨 status label, which isn't a mnemonic).
Finder get _momoPill =>
    find.descendant(of: find.byType(AiQueryPage), matching: find.text('墨墨'));
