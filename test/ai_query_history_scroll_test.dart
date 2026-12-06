import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';

Future<AppController> _setup() async {
  final repo = LocalFallbackRepository.inMemory();
  final c = AppController(repository: repo);
  await c.initialize();
  for (var i = 0; i < 4; i++) {
    await repo.saveAiQuery(
      AiQueryRecord(
        id: 1000 + i,
        modeId: 'free',
        modeName: '自由问',
        question: 'Q$i 问题',
        answer: List.filled(60 + i * 20, '答案行 $i').join('\n'),
        cards: const [],
        createdAt: DateTime(2026, 12, 6, 10, i).toIso8601String(),
      ),
    );
  }
  c.setTab(LxTabs.query);
  return c;
}

/// Asserts the question of the result card is fully inside the main column's
/// visible rect and the card's top sits near the top of that rect.
void _expectResultTopVisible(WidgetTester tester, String question) {
  final questionFinder = find.text(question).first;
  final cardFinder = find.ancestor(
    of: questionFinder,
    matching: find.byType(LxCard),
  ).first;
  final scrollFinder = find.ancestor(
    of: cardFinder,
    matching: find.byType(SingleChildScrollView),
  ).first;

  final viewport = tester.getRect(scrollFinder);
  final questionRect = tester.getRect(questionFinder);
  final cardRect = tester.getRect(cardFinder);

  expect(
    questionRect.top >= viewport.top && questionRect.bottom <= viewport.bottom,
    isTrue,
    reason:
        '$question not fully visible: question $questionRect, viewport $viewport',
  );
  expect(
    cardRect.top - viewport.top,
    inInclusiveRange(-1, 40),
    reason:
        '$question card top ${cardRect.top} is not near viewport top ${viewport.top}',
  );
}

/// Drags the main column (from its visible centre) down by a large amount.
Future<void> _scrollMainDown(WidgetTester tester, String question) async {
  final scrollFinder = find.ancestor(
    of: find.ancestor(
      of: find.text(question).first,
      matching: find.byType(LxCard),
    ).first,
    matching: find.byType(SingleChildScrollView),
  ).first;
  await tester.drag(scrollFinder, const Offset(0, -1500));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('desktop: opening a history record shows its question at top',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final c = await _setup();
    await tester.pumpWidget(LingoXApp(controller: c));
    await tester.pumpAndSettle();

    for (final q in ['Q3 问题', 'Q1 问题', 'Q2 问题', 'Q0 问题']) {
      await tester.tap(find.text(q).last);
      await tester.pumpAndSettle();
      _expectResultTopVisible(tester, q);

      // Scroll the main column down as if reading the answer, so the next
      // record is opened from a scrolled position.
      final cardTopBefore = tester.getRect(find.ancestor(
        of: find.text(q).first,
        matching: find.byType(LxCard),
      ).first).top;
      await _scrollMainDown(tester, q);
      final cardTopAfter = tester.getRect(find.ancestor(
        of: find.text(q).first,
        matching: find.byType(LxCard),
      ).first).top;
      expect(cardTopAfter < cardTopBefore, isTrue,
          reason: 'main column did not scroll');
    }
  });

  testWidgets('phone: opening a history record shows its question at top',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final c = await _setup();
    await tester.pumpWidget(LingoXApp(controller: c));
    await tester.pumpAndSettle();

    for (final q in ['Q3 问题', 'Q1 问题', 'Q2 问题', 'Q0 问题']) {
      await tester.tap(find.byWidgetPredicate(
          (w) => w is LxIconAction && w.tooltip == '历史记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(q).last);
      await tester.pumpAndSettle();
      _expectResultTopVisible(tester, q);

      await _scrollMainDown(tester, q);
    }
  });
}
