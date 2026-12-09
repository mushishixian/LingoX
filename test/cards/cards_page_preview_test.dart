// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/cards/card_review_view.dart';
import 'package:lingox/features/cards/cards_page.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

Future<StudyCard> _addCard(
  AppController controller,
  String front, {
  String back = '',
  List<String> tags = const [],
  String? kind,
}) => controller.repository.addStudyCard(
  source: 'manual',
  sourceLabel: 'test',
  category: WritingIssueCategory.vocabulary,
  front: front,
  back: back.isEmpty ? 'back of $front' : back,
  tags: tags,
  kind: kind,
);

Future<AppController> _controllerWithCards(
  Future<void> Function(AppController controller) add,
) async {
  final repo = LocalFallbackRepository.inMemory();
  final controller = AppController(repository: repo);
  await add(controller);
  await controller.initialize();
  return controller;
}

Future<void> _settle(WidgetTester tester) async {
  // Repository reads are real async work.
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _desktop,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final compact = size.width < 600;
  await tester.pumpWidget(
    Localizations(
      locale: const Locale('zh'),
      delegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: size),
          child: FTheme(
            data: buildLingoTheme(
              controller.settings,
              Brightness.light,
              touch: compact,
            ),
            child: LxScope(
              glass: false,
              compact: compact,
              accent: controller.settings.themeColor,
              child: FToaster(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  // The preview page and the card editor (both pushed
                  // routes) need a Navigator ancestor, which the plain
                  // sort-test harness does not provide.
                  child: Navigator(
                    onGenerateRoute: (settings) => PageRouteBuilder<void>(
                      settings: settings,
                      pageBuilder: (ctx, _, _) =>
                          CardsPage(controller: controller),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

/// Opens the preview page for the single card on the page.
/// (LxIconAction uses FTooltip on desktop, which find.byTooltip does not
/// match, so tap the eye icon directly.)
Future<void> _openPreview(WidgetTester tester) async {
  expect(find.byIcon(FIcons.eye), findsOneWidget);
  await tester.tap(find.byIcon(FIcons.eye));
  await tester.pumpAndSettle();
}

const _multiLineBack = 'line one\nline two\nline three\nLAST LINE';

void main() {
  group('卡片预览', () {
    testWidgets('preview page shows front, reveals back, no ratings', (
      tester,
    ) async {
      final controller = await _controllerWithCards(
        (c) => _addCard(c, 'preview front', back: _multiLineBack),
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);

      await _openPreview(tester);

      expect(find.text('卡片预览'), findsOneWidget);
      expect(find.text('preview front'), findsOneWidget);
      expect(find.textContaining('LAST LINE'), findsNothing);

      await tester.tap(find.textContaining('显示答案'));
      await tester.pumpAndSettle();

      expect(find.textContaining('LAST LINE'), findsOneWidget);
      expect(find.text('良好'), findsNothing);
      expect(find.text('重来'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('preview page 编辑 opens the card editor', (tester) async {
      final controller = await _controllerWithCards(
        (c) => _addCard(c, 'preview front', back: _multiLineBack),
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);

      await _openPreview(tester);
      expect(find.text('卡片预览'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(CardReviewView),
          matching: find.byIcon(FIcons.pencil),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('编辑卡片'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('preview page 再看一遍 covers the answer again', (tester) async {
      final controller = await _controllerWithCards(
        (c) => _addCard(c, 'preview front', back: _multiLineBack),
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);

      await _openPreview(tester);
      await tester.tap(find.textContaining('显示答案'));
      await tester.pumpAndSettle();
      expect(find.textContaining('LAST LINE'), findsOneWidget);

      await tester.tap(find.textContaining('再看一遍'));
      await tester.pumpAndSettle();

      expect(find.textContaining('LAST LINE'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('list row and word preview front show the marked example', (
      tester,
    ) async {
      const example =
          '例：The rocket followed a curved trajectory. — 火箭沿着一条曲线轨迹飞行。';
      final controller = await _controllerWithCards(
        (c) => _addCard(
          c,
          'trajectory',
          back:
              '/trəˈdʒektəri/\n\n'
              '> The rocket followed a curved trajectory.\n'
              '> 火箭沿着一条曲线轨迹飞行。',
          kind: 'word',
        ),
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);

      // The 卡片整理 row surfaces the example the back preview truncates away.
      expect(find.text(example), findsOneWidget);

      await _openPreview(tester);
      // Before reveal, the preview front carries the example as context.
      expect(
        find.descendant(
          of: find.byType(CardReviewView),
          matching: find.text(example),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('phrase row shows the example; its preview front does not', (
      tester,
    ) async {
      const example = '例：He gave up smoking last year. — 他去年戒了烟。';
      final controller = await _controllerWithCards(
        (c) => _addCard(
          c,
          '短语：give up\n\nHe gave ___ smoking last year.（up / in）',
          back: '答案：up\n\n$example',
          kind: 'phrase',
        ),
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);

      expect(find.text(example), findsOneWidget);

      await _openPreview(tester);
      // The cloze front must not leak the answer through the full example.
      expect(
        find.descendant(
          of: find.byType(CardReviewView),
          matching: find.textContaining('gave up smoking'),
        ),
        findsNothing,
      );

      await tester.tap(find.textContaining('显示答案'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(CardReviewView),
          matching: find.textContaining('gave up smoking'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('AI补充 tag shows only on rows carrying the tag', (tester) async {
      final controller = await _controllerWithCards((c) async {
        await _addCard(c, 'tagged front', tags: ['AI补充']);
        await _addCard(c, 'untagged front');
      });
      addTearDown(controller.dispose);
      await _pump(tester, controller, size: _phone);

      final taggedRow = find.ancestor(
        of: find.text('tagged front'),
        matching: find.byType(LxCard),
      );
      final untaggedRow = find.ancestor(
        of: find.text('untagged front'),
        matching: find.byType(LxCard),
      );
      expect(
        find.descendant(of: taggedRow, matching: find.text('AI补充')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: untaggedRow, matching: find.text('AI补充')),
        findsNothing,
      );
      // Also guards against row overflow at phone width.
      expect(tester.takeException(), isNull);
    });
  });
}
