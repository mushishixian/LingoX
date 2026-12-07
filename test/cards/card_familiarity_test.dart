// The familiarity rule (陌生 / 学习中 / 掌握) for StudyCards, and the 卡片整理
// stat tiles that count and filter by it.

// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/srs/card_familiarity.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/cards/cards_page.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

/// A card with no schedule (never reviewed).
StudyCard _card({CardSchedule? srs}) => StudyCard(
  id: 1,
  source: 'manual',
  sourceLabel: 'test',
  category: WritingIssueCategory.vocabulary,
  front: 'front',
  back: 'back',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  srs: srs,
);

CardSchedule _schedule(int state, {double? stability}) => CardSchedule(
  state: state,
  step: state == CardSrsState.review ? null : 0,
  stability: stability,
  difficulty: 5,
  due: DateTime.utc(2026, 1, 2),
  lastReview: DateTime.utc(2026, 1, 1),
  reps: 1,
);

/// Adds [cards] (front -> schedule, null = never reviewed) to a fresh store.
Future<AppController> _controllerWith(
  Map<String, CardSchedule?> cards, {
  bool anki = false,
}) async {
  final repo = LocalFallbackRepository.inMemory();
  for (final e in cards.entries) {
    final card = await repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: e.key,
      back: 'back of ${e.key}',
    );
    if (e.value != null) {
      await repo.saveCardReview(
        card.id,
        schedule: e.value!,
        log: CardReviewLog(
          id: 'rl_${card.id}',
          rating: CardRating.good,
          stateBefore: CardSrsState.newCard,
          reviewedAt: DateTime.utc(2026, 1, 1),
          elapsedDays: 0,
        ),
      );
    }
  }
  final controller = AppController(repository: repo);
  await controller.initialize();
  if (anki) {
    await controller.updateSettings(
      controller.settings.copyWith(ankiEnabled: true),
    );
  }
  return controller;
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
                  child: CardsPage(controller: controller),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // Repository reads are real async work.
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// The stat tile labelled [label] (card rows show the same words as badges).
Finder _tile(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byType(LxStatTile),
);

/// The value text of the stat tile labelled [label].
String _tileValue(WidgetTester tester, String label) {
  final tile = _tile(label);
  final texts = tester.widgetList<Text>(
    find.descendant(of: tile, matching: find.byType(Text)),
  );
  return texts.first.data!;
}

void main() {
  group('cardFamiliarity', () {
    test('no schedule is 陌生', () {
      expect(cardFamiliarity(_card()), CardFamiliarity.unfamiliar);
    });

    test('new state is 陌生', () {
      final c = _card(srs: _schedule(CardSrsState.newCard));
      expect(cardFamiliarity(c), CardFamiliarity.unfamiliar);
    });

    test('relearning (last answer Again) is 陌生 whatever the stability', () {
      final c = _card(
        srs: _schedule(CardSrsState.relearning, stability: 30),
      );
      expect(cardFamiliarity(c), CardFamiliarity.unfamiliar);
    });

    test('learning state is 学习中', () {
      final c = _card(srs: _schedule(CardSrsState.learning, stability: 1));
      expect(cardFamiliarity(c), CardFamiliarity.learning);
    });

    test('review below the mastery stability is 学习中', () {
      final c = _card(
        srs: _schedule(
          CardSrsState.review,
          stability: kPracticeMasteredStability - 0.5,
        ),
      );
      expect(cardFamiliarity(c), CardFamiliarity.learning);
    });

    test('review at exactly the mastery stability is 掌握', () {
      final c = _card(
        srs: _schedule(
          CardSrsState.review,
          stability: kPracticeMasteredStability,
        ),
      );
      expect(cardFamiliarity(c), CardFamiliarity.mastered);
    });

    test('review well above the mastery stability is 掌握', () {
      final c = _card(srs: _schedule(CardSrsState.review, stability: 90));
      expect(cardFamiliarity(c), CardFamiliarity.mastered);
    });

    test('review without a stability value counts as 学习中', () {
      final c = _card(srs: _schedule(CardSrsState.review));
      expect(cardFamiliarity(c), CardFamiliarity.learning);
    });

    test('uses the practice mastery threshold (21 days)', () {
      expect(kPracticeMasteredStability, 21);
    });
  });

  group('卡片整理 stat tiles', () {
    final cards = <String, CardSchedule?>{
      'fresh a': null,
      'fresh b': _schedule(CardSrsState.newCard),
      'relearn': _schedule(CardSrsState.relearning, stability: 40),
      'learn': _schedule(CardSrsState.learning, stability: 2),
      'review young': _schedule(CardSrsState.review, stability: 5),
      'mastered a': _schedule(CardSrsState.review, stability: 30),
      'mastered b': _schedule(CardSrsState.review, stability: 60),
    };

    testWidgets('count each group from the schedules', (tester) async {
      final controller = await _controllerWith(cards);
      await _pump(tester, controller);
      expect(_tileValue(tester, '总卡片'), '7');
      expect(_tileValue(tester, '陌生'), '3');
      expect(_tileValue(tester, '学习中'), '2');
      expect(_tileValue(tester, '掌握'), '2');
    });

    testWidgets('tapping a tile filters the list; tapping again clears it', (
      tester,
    ) async {
      final controller = await _controllerWith(cards);
      await _pump(tester, controller);
      expect(find.text('mastered a'), findsOneWidget);
      expect(find.text('learn'), findsOneWidget);

      await tester.tap(_tile('掌握'));
      await tester.pump();
      expect(find.text('mastered a'), findsOneWidget);
      expect(find.text('mastered b'), findsOneWidget);
      expect(find.text('learn'), findsNothing);
      expect(find.text('fresh a'), findsNothing);
      // The counts still describe all cards.
      expect(_tileValue(tester, '总卡片'), '7');

      await tester.tap(_tile('掌握'));
      await tester.pump();
      expect(find.text('learn'), findsOneWidget);
      // Rows are built lazily; the last row is below the fold now.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pump();
      expect(find.text('fresh a'), findsOneWidget);
    });

    testWidgets('tapping 总卡片 clears the group filter', (tester) async {
      final controller = await _controllerWith(cards);
      await _pump(tester, controller);
      await tester.tap(_tile('陌生'));
      await tester.pump();
      expect(find.text('learn'), findsNothing);
      await tester.tap(_tile('总卡片'));
      await tester.pump();
      expect(find.text('learn'), findsOneWidget);
    });

    for (final size in [_phone, _desktop]) {
      for (final anki in [false, true]) {
        testWidgets(
          'no overflow at ${size.width.toInt()}x${size.height.toInt()}'
          '${anki ? ' with Anki' : ''}; the four main tiles share one row',
          (tester) async {
            final controller = await _controllerWith(cards, anki: anki);
            await _pump(tester, controller, size: size);
            expect(tester.takeException(), isNull);
            final tops = {
              for (final label in ['总卡片', '陌生', '学习中', '掌握'])
                tester.getTopLeft(_tile(label)).dy,
            };
            expect(tops, hasLength(1));
            if (anki) {
              expect(_tile('待同步'), findsOneWidget);
              expect(_tile('已同步'), findsOneWidget);
              expect(
                tester.getTopLeft(_tile('待同步')).dy,
                greaterThan(tops.first),
              );
            } else {
              expect(_tile('待同步'), findsNothing);
            }
          },
        );
      }
    }
  });
}
