import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/cards/card_review_view.dart';

Future<AppController> _pump(
  WidgetTester tester, {
  required Size size,
  required String back,
  String? typing,
  int tab = LxTabs.review,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(ankiEnabled: true),
  );
  await controller.repository.addStudyCard(
    source: 'manual',
    sourceLabel: 'test',
    category: WritingIssueCategory.grammar,
    front: 'front of the card',
    back: back,
    typingAnswer: typing,
  );
  controller.setTab(tab);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

/// Rect of the first text labelled [text], in logical pixels.
Rect _textRect(WidgetTester tester, String text) =>
    tester.getRect(find.text(text).first);

/// Rect of the first finder match that is a descendant of the review view.
Rect _reviewRect(WidgetTester tester, Finder finder) => tester.getRect(
  find.descendant(of: find.byType(CardReviewView), matching: finder).first,
);

void main() {
  testWidgets('phone: reveal button is pinned near the bottom nav', (
    WidgetTester tester,
  ) async {
    await _pump(tester, size: const Size(390, 844), back: 'short back');

    final reveal = find.text('显示答案');
    expect(reveal, findsOneWidget);
    final revealRect = tester.getRect(reveal);
    final navTop = _textRect(tester, '复习').top;
    expect(revealRect.center.dy, greaterThan(600));
    expect(revealRect.bottom, lessThanOrEqualTo(navTop));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: rating row is pinned near the bottom after reveal', (
    WidgetTester tester,
  ) async {
    await _pump(tester, size: const Size(390, 844), back: 'short back');

    await tester.tap(find.text('显示答案'));
    await tester.pumpAndSettle();

    final navTop = _textRect(tester, '复习').top;
    for (final rating in CardRating.values) {
      final rect = _textRect(tester, rating.labelZh);
      expect(rect.center.dy, greaterThan(600), reason: rating.labelZh);
      expect(rect.bottom, lessThanOrEqualTo(navTop), reason: rating.labelZh);
    }
    expect(find.text('显示答案'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: reveal button stays directly under the card', (
    WidgetTester tester,
  ) async {
    await _pump(tester, size: const Size(1280, 800), back: 'short back');

    final cardRect = tester.getRect(find.byType(LxCard).first);
    final revealRect = tester.getRect(find.text('显示答案（空格）'));
    expect(revealRect.top, greaterThanOrEqualTo(cardRect.bottom - 1));
    expect(revealRect.top - cardRect.bottom, lessThan(40));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: very long back scrolls fully and keeps ratings visible', (
    WidgetTester tester,
  ) async {
    final longBack = List.generate(
      300,
      (i) => 'Line $i of a very long answer that wraps across the card.',
    ).join('\n\n');
    await _pump(tester, size: const Size(390, 844), back: longBack);

    await tester.tap(find.text('显示答案'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final scrollable = find.descendant(
      of: find.byType(CardReviewView),
      matching: find.byType(Scrollable),
    );
    final pos = tester.state<ScrollableState>(scrollable.first).position;
    // Scroll well past the end of the answer (the answer is ~33000 px tall).
    for (var i = 0; i < 20; i++) {
      await tester.drag(scrollable.first, const Offset(0, -3000));
      await tester.pumpAndSettle();
    }
    expect(pos.pixels, pos.maxScrollExtent);
    expect(tester.takeException(), isNull);

    final navTop = _textRect(tester, '复习').top;
    final goodRect = _textRect(tester, CardRating.good.labelZh);
    expect(goodRect.bottom, lessThanOrEqualTo(navTop));
    expect(goodRect.center.dy, greaterThan(600));
    // The end of the answer is reachable above the bar.
    expect(
      _reviewRect(tester, find.textContaining('Line 299')).bottom,
      lessThanOrEqualTo(_textRect(tester, CardRating.good.labelZh).top),
    );
  });

  testWidgets(
    'typing field is focused on show and not while another tab is up',
    (WidgetTester tester) async {
      // A never-visited tab is not mounted at all (and after a visit it
      // stays mounted offstage); either way its field must not hold focus
      // while another tab is shown. Look inside it anyway.
      bool fieldFocused() {
        final field = find.descendant(
          of: find.byType(CardReviewView, skipOffstage: false),
          matching: find.byType(EditableText, skipOffstage: false),
        );
        if (field.evaluate().isEmpty) return false;
        return tester.widget<EditableText>(field).focusNode.hasFocus;
      }

      final controller = await _pump(
        tester,
        size: const Size(1280, 800),
        back: 'short back',
        typing: 'Typed Answer',
        tab: LxTabs.chat,
      );
      expect(fieldFocused(), isFalse);

      controller.setTab(LxTabs.review);
      await tester.pumpAndSettle();
      expect(fieldFocused(), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone: keyboard inset keeps 显示答案 on screen, no overflow', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      size: const Size(390, 844),
      back: 'short back',
      typing: 'Typed Answer',
    );
    // On phone the field doesn't take focus by itself: the user taps it,
    // and the keyboard opens.
    final field = find.descendant(
      of: find.byType(CardReviewView),
      matching: find.byType(EditableText),
    );
    await tester.tap(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    final fieldFocused = tester
        .widget<EditableText>(
          find.descendant(
            of: find.byType(CardReviewView),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode
        .hasFocus;
    expect(fieldFocused, isTrue);

    final revealRect = tester.getRect(find.text('显示答案'));
    expect(revealRect.bottom, lessThanOrEqualTo(844 - 300));
    expect(revealRect.top, greaterThanOrEqualTo(0));
    expect(tester.takeException(), isNull);
  });
}
