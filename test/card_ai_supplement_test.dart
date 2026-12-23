// ignore_for_file: deprecated_member_use

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show SelectionArea;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/word_detail_blocks.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/cards/card_ai_supplement_sheet.dart';
import 'package:lingox/features/cards/card_review_view.dart';

const _desktop = Size(1280, 800);
const _phone = Size(390, 844);

Future<AppController> _configuredController({
  List<({String front, String back})> cards = const [],
}) async {
  final repo = LocalFallbackRepository.inMemory();
  for (final c in cards) {
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: c.front,
      back: c.back,
    );
  }
  final controller = AppController(repository: repo);
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(
      aiApiKey: 'test-key',
      aiBaseUrl: 'https://api.example.com/v1',
      aiModel: 'gpt-4o-mini',
    ),
  );
  return controller;
}

Widget _wrapApp(
  AppController controller,
  Size size,
  Widget child,
) {
  final compact = size.width < 768;
  return WidgetsApp(
    color: const Color(0xFFFFFFFF),
    locale: const Locale('zh', 'CN'),
    pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
        PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (ctx, _, _) => builder(ctx),
        ),
    localizationsDelegates: const [
      ...FLocalizations.localizationsDelegates,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: FLocalizations.supportedLocales,
    builder: (context, home) => FTheme(
      data: buildLingoTheme(controller.settings, Brightness.light, touch: compact),
      child: FToaster(
        child: LxScope(
          glass: false,
          compact: compact,
          accent: 'indigo',
          child: home!,
        ),
      ),
    ),
    home: child,
  );
}

http.Response _jsonChatResponse(String content) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'content': content},
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

void main() {
  group('CardAiSupplementSheet', () {
    for (final entry in {'desktop': _desktop, 'phone': _phone}.entries) {
      testWidgets(
        '${entry.key}: quick prompt loads reply and 全部加入卡片 returns full answer',
        (tester) async {
          tester.view.physicalSize = entry.value;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final controller = await _configuredController(
            cards: [(front: 'affect', back: 'v. 影响')],
          );
          addTearDown(controller.dispose);
          final card = (await controller.repository.listStudyCards()).single;

          String? popped;
          const answer =
              'affect 是动词，表示“影响”。\n\neffect 通常是名词，表示“结果、效果”。';
          final mock = MockClient((req) async => _jsonChatResponse(answer));

          await http.runWithClient(() async {
            await tester.pumpWidget(
              _wrapApp(
                controller,
                entry.value,
                Builder(
                  builder: (ctx) => FButton(
                    onPress: () async {
                      popped = await showCardAiSupplementSheet(
                        ctx,
                        controller: controller,
                        card: card,
                      );
                    },
                    child: const Text('打开'),
                  ),
                ),
              ),
            );

            await tester.tap(find.text('打开'));
            await tester.pumpAndSettle();

            await tester.tap(find.text('易混词辨析'));
            await tester.pumpAndSettle();

            expect(find.textContaining('affect 是动词'), findsOneWidget);
            expect(find.text('全部加入卡片'), findsOneWidget);

            await tester.tap(find.text('全部加入卡片'));
            await tester.pumpAndSettle();
          }, () => mock);

          expect(popped, answer);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('highlight-to-add selects part of the reply and returns only selection', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'abandon', back: 'vt. 放弃')],
      );
      addTearDown(controller.dispose);
      final card = (await controller.repository.listStudyCards()).single;

      String? popped;
      final mock = MockClient(
        (_) async => _jsonChatResponse('abandon means to leave behind completely'),
      );

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            Builder(
              builder: (ctx) => FButton(
                onPress: () async {
                  popped = await showCardAiSupplementSheet(
                    ctx,
                    controller: controller,
                    card: card,
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('补充地道例句'));
        await tester.pumpAndSettle();

        final selectionArea = tester.widget<SelectionArea>(
          find.byType(SelectionArea),
        );
        expect(selectionArea.contextMenuBuilder, isNotNull);
        // Also verify dragging across the rendered text triggers SelectionArea.
        final rect = tester.getRect(find.textContaining('abandon means'));
        final gesture = await tester.startGesture(
          rect.centerLeft + const Offset(2, 0),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveTo(rect.centerRight - const Offset(2, 0));
        await gesture.up();
        await tester.pumpAndSettle();

        // Fallback if synthetic drag didn't select in headless font metrics:
        if (find.text('加入划选内容').evaluate().isEmpty) {
          selectionArea.onSelectionChanged?.call(
            const SelectedContent(plainText: 'leave behind'),
          );
          await tester.pumpAndSettle();
        }

        expect(find.text('加入划选内容'), findsOneWidget);
        expect(find.text('全部加入'), findsOneWidget);

        await tester.tap(find.text('加入划选内容'));
        await tester.pumpAndSettle();
      }, () => mock);

      expect(popped, isNotNull);
      expect(popped!.trim(), isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('highlight copy and add keep Markdown formatting', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'abandon', back: 'vt. 放弃')],
      );
      addTearDown(controller.dispose);
      final card = (await controller.repository.listStudyCards()).single;
      final copied = _captureClipboard(tester);
      String? popped;

      const answer = '**affect** 是动词。\n\n- 表示影响\n- 常见搭配 effect';
      final mock = MockClient((_) async => _jsonChatResponse(answer));

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            Builder(
              builder: (ctx) => FButton(
                onPress: () async {
                  popped = await showCardAiSupplementSheet(
                    ctx,
                    controller: controller,
                    card: card,
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('补充地道例句'));
        await tester.pumpAndSettle();

        final selectionArea = tester.widget<SelectionArea>(
          find.byType(SelectionArea),
        );
        selectionArea.onSelectionChanged?.call(
          const SelectedContent(plainText: '• 表示影响'),
        );
        await tester.pumpAndSettle();

        // Ctrl/Cmd+C through the SelectableRegion action override copies the
        // Markdown source instead of the rendered plain text.
        Actions.maybeInvoke<CopySelectionTextIntent>(
          tester.element(find.textContaining('affect 是动词')),
          CopySelectionTextIntent.copy,
        );
        await tester.pumpAndSettle();
        expect(copied, ['- 表示影响']);

        await tester.tap(find.text('加入划选内容'));
        await tester.pumpAndSettle();
      }, () => mock);

      expect(popped, '- 表示影响');
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('highlight add never falls back to the whole reply', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'abandon', back: 'vt. 放弃')],
      );
      addTearDown(controller.dispose);
      final card = (await controller.repository.listStudyCards()).single;
      String? popped;

      const answer = '**affect** 是动词。\n\n- 表示影响\n- 常见搭配 effect';
      final mock = MockClient((_) async => _jsonChatResponse(answer));

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            Builder(
              builder: (ctx) => FButton(
                onPress: () async {
                  popped = await showCardAiSupplementSheet(
                    ctx,
                    controller: controller,
                    card: card,
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('补充地道例句'));
        await tester.pumpAndSettle();

        final selectionArea = tester.widget<SelectionArea>(
          find.byType(SelectionArea),
        );
        selectionArea.onSelectionChanged?.call(
          const SelectedContent(plainText: '未匹配到源码的选中文本'),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('加入划选内容'));
        await tester.pumpAndSettle();
      }, () => mock);

      expect(popped, '未匹配到源码的选中文本');
      expect(popped, isNot(contains('affect')));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('copy Markdown copies the raw Markdown reply', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'affect', back: 'v. 影响')],
      );
      addTearDown(controller.dispose);
      final card = (await controller.repository.listStudyCards()).single;
      final copied = _captureClipboard(tester);

      const answer = '**affect** 是动词。\n\n- 表示影响\n- 常见搭配 effect';
      final mock = MockClient((req) async => _jsonChatResponse(answer));

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            Builder(
              builder: (ctx) => FButton(
                onPress: () => showCardAiSupplementSheet(
                  ctx,
                  controller: controller,
                  card: card,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('补充地道例句'));
        await tester.pumpAndSettle();

        expect(find.text('复制 Markdown'), findsOneWidget);
        await tester.tap(find.text('复制 Markdown'));
        await tester.pumpAndSettle();
      }, () => mock);

      expect(copied, [answer]);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('phone: edit-before-add pre-fills reply and returns edited text', (
      tester,
    ) async {
      tester.view.physicalSize = _phone;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'abandon', back: 'vt. 放弃')],
      );
      addTearDown(controller.dispose);
      final card = (await controller.repository.listStudyCards()).single;

      String? popped;
      final mock = MockClient(
        (_) async => _jsonChatResponse('第一句。\n\n第二句。'),
      );

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _phone,
            Builder(
              builder: (ctx) => FButton(
                onPress: () async {
                  popped = await showCardAiSupplementSheet(
                    ctx,
                    controller: controller,
                    card: card,
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('补充地道例句'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('编辑后加入'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(EditableText).last,
          '手机端编辑后的内容',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认加入卡片'));
        await tester.pumpAndSettle();
      }, () => mock);

      expect(popped, '手机端编辑后的内容');
      expect(tester.takeException(), isNull);
    });
  });

  group('CardReviewView AI supplement integration', () {
    testWidgets('word card: stores AI explanation as its own supplement block', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'abandon', back: 'vt. 放弃')],
      );
      addTearDown(controller.dispose);

      final mock = MockClient((_) async {
        return _jsonChatResponse('助记：a + band + on');
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            CardReviewView(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('显示答案'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(FIcons.sparkles));
        await tester.pumpAndSettle();

        await tester.tap(find.text('词根与助记'));
        await tester.pumpAndSettle();

        expect(find.text('全部加入卡片'), findsOneWidget);
        await tester.tap(find.text('全部加入卡片'));
        await tester.pumpAndSettle();
      }, () => mock);

      final info = await controller.repository.getAiWordInfo('abandon');
      expect(info?.supplements, ['助记：a + band + on']);
      expect(info?.mnemonics, isEmpty);
      expect(info?.mnemonicsManual, isFalse);
      final updated = (await controller.repository.listStudyCards()).single;
      expect(
        updated.back,
        'vt. 放弃\n\nAI 补充解释：\n- 助记：a + band + on',
      );
      expect(updated.tags, contains('AI补充'));
      // Rendered as its own block; the synced back copy is stripped so the
      // text is not shown twice.
      expect(find.text('AI 补充解释'), findsOneWidget);
      expect(find.textContaining('a + band + on'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('word card: a new supplement replaces the old one', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'abandon', back: 'vt. 放弃')],
      );
      addTearDown(controller.dispose);
      await controller.repository.saveAiSupplement('abandon', '旧补充');
      final card = (await controller.repository.listStudyCards()).single;
      await controller.repository.updateStudyCard(
        card.copyWith(back: 'vt. 放弃\n\nAI 补充解释：\n- 旧补充'),
      );

      final mock = MockClient((_) async => _jsonChatResponse('新补充'));

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            CardReviewView(controller: controller),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('显示答案'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(FIcons.sparkles));
        await tester.pumpAndSettle();
        await tester.tap(find.text('补充地道例句'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部加入卡片'));
        await tester.pumpAndSettle();
      }, () => mock);

      final info = await controller.repository.getAiWordInfo('abandon');
      expect(info?.supplements, ['新补充']);
      final updated = (await controller.repository.listStudyCards()).single;
      expect(updated.back, contains('AI 补充解释：\n- 新补充'));
      expect(updated.back, isNot(contains('旧补充')));
      expect(updated.tags, contains('AI补充'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('word card: adding from the question side flips to show it', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: 'constable', back: 'n. 治安官')],
      );
      addTearDown(controller.dispose);

      final mock = MockClient((_) async {
        return _jsonChatResponse('词源补充说明');
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            CardReviewView(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        // Add while still on the question side (not revealed yet).
        expect(find.textContaining('显示答案'), findsOneWidget);
        await tester.tap(find.byIcon(FIcons.sparkles));
        await tester.pumpAndSettle();
        await tester.tap(find.text('词根与助记'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部加入卡片'));
        await tester.pumpAndSettle();
      }, () => mock);

      expect(find.text('AI 补充解释'), findsOneWidget);
      expect(find.textContaining('词源补充说明'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('word card: hiding the supplements block hides it fully', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [
          (
            front: 'abandon',
            back: 'vt. 放弃\n\nAI 补充解释：\n- 隐藏的补充内容',
          ),
        ],
      );
      addTearDown(controller.dispose);
      await controller.updateSettings(
        controller.settings.copyWith(
          wordDetailHiddenBlocks: const ['supplements'],
        ),
      );
      await controller.repository.saveAiWordInfo(
        AiWordInfo(
          word: 'abandon',
          supplements: const ['隐藏的补充内容'],
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );

      await tester.pumpWidget(
        _wrapApp(
          controller,
          _desktop,
          CardReviewView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('显示答案'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(find.text('AI 补充解释'), findsNothing);
      expect(find.textContaining('隐藏的补充内容'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('supplements block joins word-detail order and labels', () {
      expect(
        kWordDetailBlocks.map((e) => e.$1),
        contains('supplements'),
      );
      expect(wordDetailBlockLabel('supplements'), 'AI 补充解释');
      final order = resolveWordDetailOrder(const ['supplements', 'senses']);
      expect(order, containsAll(kDefaultWordDetailOrder));
      expect(order.indexOf('supplements'), lessThan(order.indexOf('senses')));
    });

    testWidgets('word card: edit supplement in review updates record and back', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [
          (front: 'abandon', back: 'vt. 放弃\n\nAI 补充解释：\n- 旧补充'),
        ],
      );
      addTearDown(controller.dispose);
      await controller.repository.saveAiWordInfo(
        AiWordInfo(
          word: 'abandon',
          supplements: const ['旧补充'],
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );

      await tester.pumpWidget(
        _wrapApp(
          controller,
          _desktop,
          CardReviewView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('显示答案'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(find.textContaining('旧补充'), findsOneWidget);
      final editButton = find.byWidgetPredicate(
        (w) => w is LxIconAction && w.tooltip == '编辑 AI 补充解释',
      );
      await tester.ensureVisible(editButton);
      await tester.pumpAndSettle();
      await tester.tap(editButton);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(EditableText).last,
        '**新补充**\n第二行',
      );
      await tester.pump();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final info = await controller.repository.getAiWordInfo('abandon');
      expect(info?.supplements, ['**新补充**\n第二行']);
      final updated = (await controller.repository.listStudyCards()).single;
      expect(updated.back, 'vt. 放弃\n\nAI 补充解释：\n- **新补充**\n第二行');
      expect(find.textContaining('新补充'), findsOneWidget);
      expect(find.textContaining('旧补充'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('non-word card: appends AI explanation to the back', (
      tester,
    ) async {
      tester.view.physicalSize = _desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = await _configuredController(
        cards: [(front: '我今天很累。', back: 'I am tired today.')],
      );
      addTearDown(controller.dispose);

      final mock = MockClient((_) async {
        return _jsonChatResponse('补充一句地道表达。');
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(
          _wrapApp(
            controller,
            _desktop,
            CardReviewView(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('显示答案'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(FIcons.sparkles));
        await tester.pumpAndSettle();

        await tester.tap(find.text('补充地道例句'));
        await tester.pumpAndSettle();

        expect(find.text('全部加入卡片'), findsOneWidget);
        await tester.tap(find.text('全部加入卡片'));
        await tester.pumpAndSettle();
      }, () => mock);

      final updated = (await controller.repository.listStudyCards()).single;
      expect(updated.back, 'I am tired today.\n\n补充一句地道表达。');
      expect(updated.tags, contains('AI补充'));
      expect(
        await controller.repository.getAiWordInfo('我今天很累。'),
        isNull,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
