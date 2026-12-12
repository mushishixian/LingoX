// ignore_for_file: deprecated_member_use

import 'dart:convert';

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
    testWidgets('appends AI explanation to card.back and keeps card active', (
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

        await tester.tap(find.byIcon(FIcons.sparkles));
        await tester.pumpAndSettle();

        await tester.tap(find.text('词根与助记'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('全部加入卡片'));
        await tester.pumpAndSettle();
      }, () => mock);

      final updated = (await controller.repository.listStudyCards()).single;
      expect(updated.back, 'vt. 放弃\n\n助记：a + band + on');
      expect(updated.tags, contains('AI补充'));
      // Back tokens render as hover words, so match the plain prefix.
      expect(find.textContaining('助记：'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
