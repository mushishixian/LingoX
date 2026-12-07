import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/srs/leech.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/cards/card_review_view.dart';

const _desktop = Size(1280, 800);

/// Starts the app on the review tab. [seed] adds cards; [tune] edits settings.
Future<AppController> _app(
  WidgetTester tester, {
  required Future<void> Function(LingoRepository repo) seed,
  AppSettings Function(AppSettings s)? tune,
}) async {
  tester.view.physicalSize = _desktop;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  if (tune != null) {
    await controller.updateSettings(tune(controller.settings));
  }
  await seed(controller.repository);
  controller.setTab(LxTabs.review);
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

Future<StudyCard> _addCard(
  LingoRepository repo,
  String front, {
  String back = 'back',
  String? typing,
}) => repo.addStudyCard(
  source: 'manual',
  sourceLabel: 'test',
  category: WritingIssueCategory.vocabulary,
  front: front,
  back: back,
  typingAnswer: typing,
);

/// A review-state card that is due now and has [lapses] lapses already.
Future<void> _seedLeech(
  LingoRepository repo,
  String front, {
  required int lapses,
}) async {
  final card = await _addCard(repo, front, back: '$front back');
  final now = DateTime.now().toUtc();
  await repo.saveCardReview(
    card.id,
    schedule: CardSchedule(
      state: CardSrsState.review,
      step: null,
      stability: 3,
      difficulty: 5,
      due: now.subtract(const Duration(hours: 1)),
      lastReview: now.subtract(const Duration(days: 2)),
      reps: lapses + 5,
      lapses: lapses,
    ),
    log: CardReviewLog(
      id: 'seed_$front',
      rating: CardRating.again,
      stateBefore: CardSrsState.review,
      reviewedAt: now.subtract(const Duration(days: 2)),
    ),
  );
}

Finder _reveal() => find.textContaining('显示答案');

final _timerLabel = find.byWidgetPredicate(
  (w) => w is Text && RegExp(r'^\d\d:\d\d$').hasMatch(w.data ?? ''),
);

void main() {
  testWidgets('auto advance shows the answer, then answers after the delay', (
    tester,
  ) async {
    final controller = await _app(
      tester,
      seed: (repo) async {
        await _addCard(repo, 'first front', back: 'first back');
        await _addCard(repo, 'second front', back: 'second back');
      },
      tune: (s) => s.copyWith(
        srsAutoShowAnswerSeconds: 2,
        srsAutoAnswerSeconds: 3,
        srsAutoAnswerAction: 'good',
      ),
    );
    expect(find.text('first back'), findsNothing);

    var pumps = 0;
    while (find.text('first back').evaluate().isEmpty && pumps < 6) {
      await tester.pump(const Duration(seconds: 1));
      pumps++;
    }
    expect(find.text('first back'), findsOneWidget, reason: 'answer shown');
    expect(find.textContaining('显示答案'), findsNothing);

    // Three seconds after the reveal the card is answered; not before.
    var afterReveal = 0;
    while (true) {
      final cards = await controller.repository.listStudyCards();
      if (cards.firstWhere((c) => c.front == 'first front').srs != null) break;
      expect(afterReveal, lessThan(8), reason: 'auto answer never happened');
      await tester.pump(const Duration(seconds: 1));
      afterReveal++;
    }
    expect(afterReveal, greaterThanOrEqualTo(2));
    await tester.pumpAndSettle();

    final first = (await controller.repository.listStudyCards()).firstWhere(
      (c) => c.front == 'first front',
    );
    expect(first.reviewLogs.single.rating, CardRating.good);
    expect(find.text('second front'), findsOneWidget);
    expect(find.text('second back'), findsNothing, reason: 'next card hidden');
  });

  testWidgets(
    'a typed answer is not shown automatically while the input has text',
    (tester) async {
      await _app(
        tester,
        seed: (repo) async {
          await _addCard(
            repo,
            'typed front',
            back: 'typed back',
            typing: 'Hello',
          );
        },
        tune: (s) => s.copyWith(srsAutoShowAnswerSeconds: 1),
      );
      final field = find.descendant(
        of: find.byType(CardReviewView),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, 'He');
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(_reveal(), findsOneWidget, reason: 'still hidden while typing');

      await tester.enterText(field, '');
      var pumps = 0;
      while (_reveal().evaluate().isNotEmpty && pumps < 4) {
        await tester.pump(const Duration(seconds: 1));
        pumps++;
      }
      expect(find.text('typed back'), findsOneWidget);
    },
  );

  testWidgets('auto advance pauses while a route covers the review', (
    tester,
  ) async {
    await _app(
      tester,
      seed: (repo) async {
        await _addCard(repo, 'paused front', back: 'paused back');
      },
      tune: (s) => s.copyWith(srsAutoShowAnswerSeconds: 1),
    );
    // The review sits under this route (offstage to finders), so look for the
    // reveal button with skipOffstage off.
    final answer = find.textContaining('显示答案', skipOffstage: false);
    Navigator.of(tester.element(find.byType(CardReviewView))).push(
      PageRouteBuilder<void>(pageBuilder: (_, _, _) => const SizedBox.shrink()),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(answer, findsOneWidget, reason: 'no auto show under a route');

    Navigator.of(tester.element(find.byType(SizedBox).first)).pop();
    await tester.pumpAndSettle();
    var pumps = 0;
    while (answer.evaluate().isNotEmpty && pumps < 4) {
      await tester.pump(const Duration(seconds: 1));
      pumps++;
    }
    expect(find.text('paused back'), findsOneWidget);
  });

  testWidgets(
    'the lapse that reaches the threshold tags the card; undo restores it',
    (tester) async {
      final controller = await _app(
        tester,
        seed: (repo) async {
          await _seedLeech(repo, 'leech front', lapses: 7);
          await _addCard(repo, 'other front', back: 'other back');
        },
      );
      await tester.tap(_reveal());
      await tester.pumpAndSettle();
      await tester.tap(find.text('重来'));
      await tester.pumpAndSettle();

      var card = (await controller.repository.listStudyCards()).firstWhere(
        (c) => c.front == 'leech front',
      );
      expect(card.srs!.lapses, 8);
      expect(card.tags, contains(kLeechTag));
      expect(card.suspended, isFalse);
      expect(find.text('这张卡片多次遗忘，已标记为难记'), findsOneWidget);
      expect(find.text('other front'), findsOneWidget);

      // Undo the answer: the card comes back without the leech tag.
      await tester.tap(find.byIcon(FIcons.undo2));
      await tester.pumpAndSettle();
      card = (await controller.repository.listStudyCards()).firstWhere(
        (c) => c.front == 'leech front',
      );
      expect(card.tags, isNot(contains(kLeechTag)));
      expect(card.srs!.lapses, 7);
      await tester.pump(const Duration(seconds: 10));
    },
  );

  testWidgets('leech action suspend: the card leaves the queue', (
    tester,
  ) async {
    final controller = await _app(
      tester,
      seed: (repo) async {
        await _seedLeech(repo, 'leech front', lapses: 7);
        await _addCard(repo, 'other front', back: 'other back');
      },
      tune: (s) => s.copyWith(srsLeechAction: 'suspend'),
    );
    await tester.tap(_reveal());
    await tester.pumpAndSettle();
    await tester.tap(find.text('重来'));
    await tester.pumpAndSettle();

    final card = (await controller.repository.listStudyCards()).firstWhere(
      (c) => c.front == 'leech front',
    );
    expect(card.suspended, isTrue);
    expect(card.tags, contains(kLeechTag));
    expect(find.text('这张卡片多次遗忘，已暂停'), findsOneWidget);
    expect(find.text('other front'), findsOneWidget);
    expect(find.text('leech front'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the elapsed time label shows when enabled', (tester) async {
    await _app(
      tester,
      seed: (repo) async {
        await _addCard(repo, 'timed front', back: 'timed back');
      },
      tune: (s) => s.copyWith(srsShowTimer: true),
    );
    expect(_timerLabel, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}
