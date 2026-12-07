import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';

const _desktop = Size(1280, 800);
const _phone = Size(390, 844);

const _sources = [
  '会议的时间已经改到下周三下午两点。',
  '这家餐厅的招牌菜是烤鸭和酸辣汤。',
  '我们需要重新评估这个项目的预算分配。',
];
const _refs = [
  'The meeting has been moved to 2 p.m. next Wednesday.',
  'The signature dishes of this restaurant are roast duck and hot and sour soup.',
  'We need to reassess how the budget for this project is allocated.',
];
const _builtInZh = '每天坚持十五分钟的沉浸式练习，比周末突击三小时更有效。';

http.Response _chat(String content) => http.Response(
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

/// Stands in for the AI endpoint: answers question generation with as many
/// items as requested and every correction with one issue.
class _FakeAi {
  final generateRequests = <String>[];
  final correctRequests = <String>[];

  Future<http.Response> handle(http.Request req) async {
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
    final system = messages.first['content'] as String;
    final user = messages.last['content'] as String;
    if (system.contains('出题专家')) {
      generateRequests.add(user);
      final n = int.parse(RegExp(r'请生成 (\d+) 道').firstMatch(user)!.group(1)!);
      return _chat(
        jsonEncode({
          'items': [
            for (var i = 0; i < n; i++)
              {
                'source': _sources[i],
                'reference': _refs[i],
                'topic': '主题${i + 1}',
              },
          ],
        }),
      );
    }
    correctRequests.add(user);
    return _chat(
      jsonEncode({
        'corrected': 'I went to the meeting yesterday.',
        'comment': '整体通顺。',
        'issues': [
          {
            'kind': 'correction',
            'category': 'grammar',
            'original': 'go',
            'suggestion': 'went',
            'explanation': '这里需要过去时。',
            'qa': {'question': '过去时怎么用？', 'answer': '用 went'},
          },
        ],
      }),
    );
  }
}

Future<AppController> _pump(
  WidgetTester tester,
  Size size, {
  String apiKey = 'test-key',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(
      aiBaseUrl: 'https://ai.example.com/v1',
      aiApiKey: apiKey,
      aiModel: 'm',
    ),
  );
  controller.setTab(LxTabs.translation);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('practice-module-translation')));
  await tester.pumpAndSettle();
  return controller;
}

/// Pumps frames for a while. Used instead of pumpAndSettle because progress
/// indicators animate forever while AI calls are in flight.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await _settle(tester);
  await tester.tap(finder.first);
  await _settle(tester);
}

Future<void> _typeInto(WidgetTester tester, int index, String text) async {
  final field = find.descendant(
    of: find.byKey(ValueKey('set-item-$index')),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await _settle(tester);
}

Finder _iconAction(String tooltip) =>
    find.byWidgetPredicate((w) => w is LxIconAction && w.tooltip == tooltip);

Finder _aiButton(Size size) =>
    size.width < 600 ? _iconAction('AI 出题') : find.text('AI 出题');

Finder _shuffleButton(Size size) =>
    size.width < 600 ? _iconAction('换一题') : find.text('换一题');

/// Opens the AI 出题 sheet, picks [count] questions and generates.
Future<void> _generate(WidgetTester tester, Size size, {int count = 3}) async {
  await _tap(tester, _aiButton(size));
  await tester.tap(find.text('$count').last);
  await _settle(tester);
  await _tap(tester, find.text('生成题目'));
}

void main() {
  for (final entry in {'desktop': _desktop, 'phone': _phone}.entries) {
    final size = entry.value;

    group('translation AI prompts (${entry.key})', () {
      testWidgets('AI 出题 builds a 题组 and avoids built-in sources', (
        tester,
      ) async {
        final ai = _FakeAi();
        await http.runWithClient(() async {
          final controller = await _pump(tester, size);
          await _generate(tester, size);

          for (var i = 1; i <= 3; i++) {
            expect(find.text('第 $i 题'), findsOneWidget);
          }
          for (final source in _sources) {
            expect(find.text(source), findsOneWidget);
          }
          expect(find.text('题组 · 中译英 · B1 · 3 题'), findsOneWidget);

          expect(ai.generateRequests, hasLength(1));
          expect(ai.generateRequests.single, contains(_builtInZh));
          expect(
            (await controller.repository.listGeneratedPrompts()).length,
            3,
          );
          expect(tester.takeException(), isNull);
        }, () => MockClient(ai.handle));
      });

      testWidgets('one requested question opens the single view', (
        tester,
      ) async {
        final ai = _FakeAi();
        await http.runWithClient(() async {
          await _pump(tester, size);
          await _generate(tester, size, count: 1);

          expect(find.text('第 1 题'), findsNothing);
          expect(find.text(_sources[0]), findsOneWidget);
          expect(find.text('主题1'), findsOneWidget);
          expect(ai.correctRequests, isEmpty);
          expect(tester.takeException(), isNull);
        }, () => MockClient(ai.handle));
      });

      testWidgets('answer two of three, then 全部批改 grades only those', (
        tester,
      ) async {
        final ai = _FakeAi();
        await http.runWithClient(() async {
          final controller = await _pump(tester, size);
          await _generate(tester, size);

          await _typeInto(tester, 0, 'I go to the meeting yesterday.');
          await _typeInto(tester, 1, 'We go to the restaurant for roast duck.');
          await _tap(tester, find.text('全部批改'));

          expect(ai.correctRequests, hasLength(2));
          expect(find.text('1 个问题'), findsNWidgets(2));
          expect(find.text('未作答'), findsOneWidget);
          expect(find.text('未作答 · 参考答案'), findsOneWidget);
          expect(find.text(_refs[2]), findsOneWidget);
          expect(find.text('已批改 2 题 · 共 2 个问题'), findsOneWidget);
          expect(
            (await controller.repository.listTranslationRecords()).length,
            2,
          );
          expect(tester.takeException(), isNull);
        }, () => MockClient(ai.handle));
      });

      testWidgets('显示全部答案 reveals every reference before grading', (
        tester,
      ) async {
        final ai = _FakeAi();
        await http.runWithClient(() async {
          await _pump(tester, size);
          await _generate(tester, size);

          for (final ref in _refs) {
            expect(find.text(ref), findsNothing);
          }
          await _tap(tester, find.text('显示全部答案'));
          for (final ref in _refs) {
            expect(find.text(ref), findsOneWidget);
          }
          expect(find.text('隐藏答案'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }, () => MockClient(ai.handle));
      });

      testWidgets('退出题组 with typed text asks first; 取消 keeps the set', (
        tester,
      ) async {
        final ai = _FakeAi();
        await http.runWithClient(() async {
          await _pump(tester, size);
          await _generate(tester, size);

          await _typeInto(tester, 0, 'draft not graded');
          await _tap(tester, find.text('退出题组'));
          expect(find.text('退出题组？'), findsOneWidget);
          expect(find.text('还有未批改的译文，退出后不会保存。'), findsOneWidget);

          await _tap(tester, find.text('取消'));
          expect(find.text('第 1 题'), findsOneWidget);

          await _tap(tester, find.text('退出题组'));
          await _tap(tester, find.text('退出'));
          expect(find.text('第 1 题'), findsNothing);
          expect(find.text('题目'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }, () => MockClient(ai.handle));
      });

      testWidgets(
        'without an API key, AI 出题 toasts the error and opens no set',
        (tester) async {
          final ai = _FakeAi();
          await http.runWithClient(() async {
            await _pump(tester, size, apiKey: '');
            await _generate(tester, size);

            expect(find.text('请先在「设置 → AI 配置」中填写 API Key'), findsOneWidget);
            expect(find.text('第 1 题'), findsNothing);
            expect(ai.generateRequests, isEmpty);
            expect(tester.takeException(), isNull);
          }, () => MockClient(ai.handle));
        },
      );

      testWidgets('换一题 can reach a generated question', (tester) async {
        final ai = _FakeAi();
        await http.runWithClient(() async {
          await _pump(tester, size);
          await _generate(tester, size);
          // Nothing typed, so leaving the set needs no confirmation.
          await _tap(tester, find.text('退出题组'));
          expect(find.text('题目'), findsOneWidget);

          var reached = false;
          for (var i = 0; i < 8 && !reached; i++) {
            reached = find.text(_sources[0]).evaluate().isNotEmpty;
            if (!reached) await _tap(tester, _shuffleButton(size));
          }
          expect(reached, isTrue);
          expect(find.text(_sources[0]), findsOneWidget);
          expect(tester.takeException(), isNull);
        }, () => MockClient(ai.handle));
      });
    });
  }
}
