// Guards the scroll repaint fix: the content of each long-page vertical
// SingleChildScrollView sits inside a RepaintBoundary, so moving the scroll
// offset only re-composites a cached layer instead of repainting all text,
// Markdown and card decoration on every frame.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/ai_query/ai_query_page.dart';
import 'package:lingox/features/cards/card_review_view.dart';
import 'package:lingox/features/settings/settings_page.dart';
import 'package:lingox/features/translation/translation_page.dart';

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<AppController> _controller() async {
  final repo = LocalFallbackRepository.inMemory();
  await repo.addStudyCard(
    source: 'manual',
    sourceLabel: 'test',
    category: WritingIssueCategory.vocabulary,
    front: 'take off',
    back: '起飞',
  );
  final controller = AppController(repository: repo);
  await controller.initialize();
  return controller;
}

/// Every vertical SingleChildScrollView under [page] must wrap its content
/// in a RepaintBoundary. Horizontal scrolls (chips, code blocks) are skipped.
void _expectVerticalScrollsCached(
  WidgetTester tester,
  Finder page,
  String name,
) {
  final scrolls = tester
      .widgetList<SingleChildScrollView>(
        find.descendant(of: page, matching: find.byType(SingleChildScrollView)),
      )
      .where((s) => s.scrollDirection == Axis.vertical)
      .toList();
  expect(scrolls, isNotEmpty, reason: '$name has no vertical scroll view');
  for (final s in scrolls) {
    expect(
      s.child,
      isA<RepaintBoundary>(),
      reason: '$name: vertical scroll content is not a RepaintBoundary',
    );
  }
}

void main() {
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('AI查询 scroll content is cached ($label)', (tester) async {
      _useViewport(tester, size);
      final controller = await _controller();
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.query);
      await tester.pumpAndSettle();

      _expectVerticalScrollsCached(
        tester,
        find.byType(AiQueryPage),
        'AI查询 $label',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('翻译 scroll content is cached ($label)', (tester) async {
      _useViewport(tester, size);
      final controller = await _controller();
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.translation);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('practice-module-translation')));
      await tester.pumpAndSettle();

      _expectVerticalScrollsCached(
        tester,
        find.byType(TranslationPage),
        '翻译 $label',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('设置 scroll content is cached ($label)', (tester) async {
      _useViewport(tester, size);
      final controller = await _controller();
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.settings);
      await tester.pumpAndSettle();

      _expectVerticalScrollsCached(
        tester,
        find.byType(SettingsPage),
        '设置 $label',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('复习 scroll content is cached ($label)', (tester) async {
      _useViewport(tester, size);
      final controller = await _controller();
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.review);
      await tester.pumpAndSettle();

      final review = find.byType(CardReviewView);
      expect(review, findsOneWidget, reason: '复习 $label');
      _expectVerticalScrollsCached(tester, review, '复习 $label');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
