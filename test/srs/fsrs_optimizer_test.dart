import 'dart:ui' show Size;
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/fsrs_optimizer.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/settings/settings_page.dart';

/// Reviews at local noon, one per day, starting [startDay] days after
/// 2026-01-05 (so day keys are exact with dayStartHour 0).
DateTime _noon(int dayOffset, {int hour = 12}) =>
    DateTime(2026, 1, 5 + dayOffset, hour);

FsrsReviewRecord _rec(DateTime t, int rating, {required bool isNew}) =>
    FsrsReviewRecord(
      epochMs: t.millisecondsSinceEpoch,
      rating: rating,
      stateBefore: isNew ? CardSrsState.newCard : CardSrsState.review,
    );

/// A card with [ratings.length] reviews, one per day, starting at [startDay].
List<FsrsReviewRecord> _card(List<int> ratings, {int startDay = 0}) => [
  for (var i = 0; i < ratings.length; i++)
    _rec(_noon(startDay + i), ratings[i], isNew: i == 0),
];

/// A card with [items] training items (items + 1 daily reviews).
List<FsrsReviewRecord> _cardWithItems(int items, {int startDay = 0}) =>
    _card([for (var i = 0; i <= items; i++) i % 4 == 1 ? 1 : 3], startDay: startDay);

/// Simulates a learner with [truth] parameters using FsrsScheduler itself
/// (no fuzz). Each review is recalled with the true retrievability (seeded).
List<List<FsrsReviewRecord>> _simulate({
  required List<double> truth,
  required int cards,
  required int reviewsPerCard,
  required int seed,
}) {
  final rnd = math.Random(seed);
  final config = FsrsConfig(params: truth, enableFuzzing: false);
  final out = <List<FsrsReviewRecord>>[];
  for (var c = 0; c < cards; c++) {
    final sched = FsrsScheduler(config, random: math.Random(seed + c));
    CardSchedule? card;
    var now = DateTime.utc(2026, 1, 5, 10).add(Duration(hours: c % 7));
    final logs = <FsrsReviewRecord>[];
    for (var i = 0; i < reviewsPerCard; i++) {
      final stateBefore = card?.state ?? CardSrsState.newCard;
      final recalled = card == null || rnd.nextDouble() < sched.retrievability(card, now);
      final rating = recalled ? CardRating.good : CardRating.again;
      logs.add(
        FsrsReviewRecord(
          epochMs: now.millisecondsSinceEpoch,
          rating: rating.value,
          stateBefore: stateBefore,
        ),
      );
      final result = sched.review(card, rating, now, fuzz: false);
      card = result.schedule;
      now = card.due;
    }
    out.add(logs);
  }
  return out;
}

void main() {
  settingsButtonTests();

  group('dual numbers', () {
    test('loss gradient matches central finite differences', () {
      final cards = _simulate(
        truth: kFsrsDefaultParams,
        cards: 6,
        reviewsPerCard: 12,
        seed: 7,
      );
      final params = List<double>.of(kFsrsDefaultParams);
      params[20] = 0.25;
      params[8] = 1.3;
      final request = FsrsOptimizeRequest(cards: cards, currentParams: params);

      final (loss, grad) = fsrsLossAndGradient(request);
      expect(loss.isFinite, isTrue);
      const h = 1e-6;
      for (var i = 0; i < kFsrsParamCount; i++) {
        final up = List<double>.of(params)..[i] += h;
        final down = List<double>.of(params)..[i] -= h;
        final lUp = fsrsLossAndGradient(
          FsrsOptimizeRequest(cards: cards, currentParams: up),
        ).$1;
        final lDown = fsrsLossAndGradient(
          FsrsOptimizeRequest(cards: cards, currentParams: down),
        ).$1;
        final numeric = (lUp - lDown) / (2 * h);
        expect(
          grad[i],
          closeTo(numeric, 1e-5 * math.max(1, numeric.abs())),
          reason: 'parameter w$i',
        );
      }
    });
  });

  group('forward pass', () {
    test('stability and difficulty equal FsrsScheduler for the same history', () {
      // Daily reviews with a same-day review, a lapse and an easy answer.
      final ratings = [3, 3, 1, 3, 4, 2, 3, 3];
      final logs = <FsrsReviewRecord>[];
      final now0 = DateTime.utc(2026, 1, 5, 10);
      for (var i = 0; i < ratings.length; i++) {
        final t = now0.add(Duration(days: i * 2));
        logs.add(_rec(t, ratings[i], isNew: i == 0));
      }
      // A same-day review a few hours after the last one.
      logs.add(_rec(now0.add(const Duration(days: 14, hours: 3)), 3, isNew: false));
      for (final params in [
        kFsrsDefaultParams,
        [...kFsrsDefaultParams]..[20] = 0.3..[4] = 5.5,
      ]) {
        final config = FsrsConfig(params: params, enableFuzzing: false);
        final scheduler = FsrsScheduler(config);
        CardSchedule? card;
        final expected = <(double, double)>[];
        for (final l in logs) {
          final t = DateTime.fromMillisecondsSinceEpoch(l.epochMs, isUtc: true);
          final res = scheduler.review(card, CardRating.values[l.rating - 1], t, fuzz: false);
          card = res.schedule;
          expected.add((card.stability!, card.difficulty!));
        }
        final got = replayFsrsMemory(logs, params);
        expect(got.length, expected.length);
        for (var i = 0; i < got.length; i++) {
          expect(got[i].$1, closeTo(expected[i].$1, 1e-9), reason: 'S after review $i');
          expect(got[i].$2, closeTo(expected[i].$2, 1e-9), reason: 'D after review $i');
        }
      }
    });
  });

  group('evaluate', () {
    test('log loss and RMSE match a hand-computed single item', () {
      // Day 0 new card rated Good (w2), recalled again 2 days later.
      final logs = [
        _rec(_noon(0), 3, isNew: true),
        _rec(_noon(2), 3, isNew: false),
      ];
      final p = kFsrsDefaultParams;
      final decay = -p[20];
      final factor = math.pow(0.9, 1 / decay).toDouble() - 1;
      final stability = p[2];
      final recall = math.pow(1 + factor * 2 / stability, decay).toDouble();

      final eval = evaluateFsrsParams(
        [logs],
        p,
        dayStartHour: 0,
      );
      expect(eval.itemCount, 1);
      expect(eval.logLoss, closeTo(-math.log(recall), 1e-9));
      expect(eval.rmse, closeTo(1 - recall, 1e-9));
    });
  });

  group('training data', () {
    test('cards whose first log is not a new-card review are skipped', () async {
      final good = _cardWithItems(40);
      // Imported mid-history: the first kept log is a review.
      final truncated = [
        for (final l in _card([3, 3, 3, 3, 3, 3], startDay: 100))
          FsrsReviewRecord(
            epochMs: l.epochMs,
            rating: l.rating,
            stateBefore: CardSrsState.review,
          ),
      ];
      final request = FsrsOptimizeRequest(
        cards: [good, truncated],
        currentParams: kFsrsDefaultParams,
        dayStartHour: 0,
      );
      final result = await _run(request);
      expect(result.skippedCards, 1);
      expect(result.cardCount, 1);
      expect(result.itemCount, 40);
    });

    test('reviews on the same study day are not training items', () {
      // Three reviews on day 0 and one on day 1: only the day-1 review is an
      // item (the same-day ones only update the state).
      final logs = [
        _rec(DateTime(2026, 1, 5, 9), 3, isNew: true),
        _rec(DateTime(2026, 1, 5, 12), 3, isNew: false),
        _rec(DateTime(2026, 1, 5, 20), 3, isNew: false),
        _rec(DateTime(2026, 1, 6, 9), 3, isNew: false),
      ];
      final eval = evaluateFsrsParams([logs], kFsrsDefaultParams, dayStartHour: 0);
      expect(eval.itemCount, 1);
    });

    test('ignore-before date drops items on earlier study days', () {
      final logs = _cardWithItems(40); // reviews on days 0..40
      final all = evaluateFsrsParams([logs], kFsrsDefaultParams, dayStartHour: 0);
      expect(all.itemCount, 40);

      // Cut at day 20: items on days 20..40 remain (21 of them).
      final cut = evaluateFsrsParams(
        [logs],
        kFsrsDefaultParams,
        dayStartHour: 0,
        ignoreBefore: _iso(_noon(20)),
      );
      expect(cut.itemCount, 21);

      // An unparsable date means no cut-off.
      final bad = evaluateFsrsParams(
        [logs],
        kFsrsDefaultParams,
        dayStartHour: 0,
        ignoreBefore: 'not a date',
      );
      expect(bad.itemCount, 40);
    });
  });

  group('thresholds', () {
    test('31 items refuse, 32 pretrain only, 400 run full training', () async {
      Future<FsrsOptimizeResult> run(int items, {int cards = 1}) {
        final list = [
          for (var c = 0; c < cards; c++)
            _cardWithItems(items ~/ cards + (c < items % cards ? 1 : 0)),
        ];
        return _run(
          FsrsOptimizeRequest(
            cards: list,
            currentParams: kFsrsDefaultParams,
            dayStartHour: 0,
          ),
        );
      }

      final refused = await run(31);
      expect(refused.mode, FsrsOptimizeMode.refused);
      expect(refused.itemCount, 31);
      expect(refused.params, kFsrsDefaultParams);
      expect(refused.before, isNull);

      final pretrain = await run(32);
      expect(pretrain.mode, FsrsOptimizeMode.pretrain);
      expect(pretrain.itemCount, 32);
      // Only w0-w3 may change in pretrain mode.
      expect(pretrain.params.sublist(4), kFsrsDefaultParams.sublist(4));

      final full = await run(400, cards: 20);
      expect(full.mode, FsrsOptimizeMode.full);
      expect(full.itemCount, 400);
    });
  });

  group('learning', () {
    test('training lowers the log loss and moves params toward the truth', () async {
      final truth = [...kFsrsDefaultParams]
        ..[0] = 0.5
        ..[2] = 4.0
        ..[20] = 0.3;
      final cards = _simulate(
        truth: truth,
        cards: 60,
        reviewsPerCard: 25,
        seed: 11,
      );
      final result = await optimizeFsrsParams(
        FsrsOptimizeRequest(
          cards: cards,
          currentParams: kFsrsDefaultParams,
          dayStartHour: 0,
        ),
      );
      expect(result.mode, FsrsOptimizeMode.full);
      expect(result.before, isNotNull);
      expect(result.after, isNotNull);
      expect(result.after!.logLoss, lessThan(result.before!.logLoss));
      expect(result.improved, isTrue);

      double dist(List<double> p) {
        var s = 0.0;
        for (var i = 0; i < kFsrsParamCount; i++) {
          final d = p[i] - truth[i];
          s += d * d;
        }
        return math.sqrt(s);
      }

      expect(dist(result.params), lessThan(dist(kFsrsDefaultParams)));
    });

    test('a result that does not lower log loss keeps the current params', () async {
      // Current params fitted to this history already: nothing to improve.
      final cards = _simulate(
        truth: kFsrsDefaultParams,
        cards: 40,
        reviewsPerCard: 10,
        seed: 3,
      );
      final result = await optimizeFsrsParams(
        FsrsOptimizeRequest(
          cards: cards,
          currentParams: kFsrsDefaultParams,
          dayStartHour: 0,
        ),
      );
      if (!result.improved) {
        expect(result.params, kFsrsDefaultParams);
        expect(result.after!.logLoss, result.before!.logLoss);
      } else {
        expect(result.after!.logLoss, lessThan(result.before!.logLoss));
      }
    });
  });

  group('isolate job', () {
    test('runs in a background isolate and reports progress', () async {
      final cards = _simulate(
        truth: kFsrsDefaultParams,
        cards: 25,
        reviewsPerCard: 20,
        seed: 5,
      );
      final job = startFsrsOptimizer(
        FsrsOptimizeRequest(
          cards: cards,
          currentParams: kFsrsDefaultParams,
          dayStartHour: 0,
        ),
      );
      final epochs = <(int, int)>[];
      final sub = job.progress.listen(epochs.add);
      final result = await job.result;
      await sub.cancel();
      expect(result.cancelled, isFalse);
      expect(result.mode, FsrsOptimizeMode.full);
      expect(epochs.map((e) => e.$1), [1, 2, 3, 4, 5]);
      expect(epochs.every((e) => e.$2 == kFsrsOptimizeEpochs), isTrue);
    });

    test('cancel stops the run', () async {
      final cards = _simulate(
        truth: kFsrsDefaultParams,
        cards: 60,
        reviewsPerCard: 25,
        seed: 9,
      );
      final job = startFsrsOptimizer(
        FsrsOptimizeRequest(
          cards: cards,
          currentParams: kFsrsDefaultParams,
          dayStartHour: 0,
        ),
      );
      job.cancel();
      final result = await job.result;
      expect(result.cancelled, isTrue);
      expect(result.params, kFsrsDefaultParams);
    });
  });
}

Future<FsrsOptimizeResult> _run(FsrsOptimizeRequest request) =>
    optimizeFsrsParams(request);

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Fake optimizer: completes at once with [_result], no isolate.
class _FakeOptimizerJob implements FsrsOptimizerJob {
  _FakeOptimizerJob(this._result);
  final FsrsOptimizeResult _result;

  @override
  Stream<(int, int)> get progress => const Stream.empty();

  @override
  void cancel() {}

  @override
  Future<FsrsOptimizeResult> get result => Future.value(_result);
}

void settingsButtonTests() {
  Future<void> pumpSettings(WidgetTester tester, Size size) async {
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
    controller.setTab(LxTabs.settings);
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    if (size.width < 600) {
      await tester.ensureVisible(find.text('卡片复习').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('卡片复习').first);
    } else {
      await tester.ensureVisible(find.text('卡片复习').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('卡片复习').last);
    }
    await tester.pumpAndSettle();
  }

  group('settings buttons', () {
    testWidgets('Optimize, Evaluate and the date field exist at 390 px', (
      tester,
    ) async {
      await pumpSettings(tester, const Size(390, 844));
      await tester.ensureVisible(find.text('优化参数'));
      await tester.pumpAndSettle();
      expect(find.text('优化参数'), findsOneWidget);
      expect(find.text('评估'), findsOneWidget);
      expect(find.text('忽略此日期之前的复习'), findsOneWidget);
      expect(find.text('根据你的复习记录计算个人参数；建议每月优化一次'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Optimize shows the result of the job without running the optimizer', (
      tester,
    ) async {
      final result = FsrsOptimizeResult(
        mode: FsrsOptimizeMode.pretrain,
        params: kFsrsDefaultParams,
        improved: true,
        cancelled: false,
        itemCount: 40,
        cardCount: 2,
        skippedCards: 1,
        before: const FsrsEvaluation(logLoss: 0.4, rmse: 0.05, itemCount: 40),
        after: const FsrsEvaluation(logLoss: 0.3, rmse: 0.03, itemCount: 40),
      );
      fsrsOptimizerStarter = (_) => _FakeOptimizerJob(result);
      addTearDown(() => fsrsOptimizerStarter = startFsrsOptimizer);

      await pumpSettings(tester, const Size(390, 844));
      await tester.ensureVisible(find.text('优化参数'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('优化参数'));
      // The in-memory repository finishes its reads in real time.
      for (var i = 0; i < 20 && find.text('优化结果').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pumpAndSettle();
      }

      expect(find.text('优化结果'), findsOneWidget);
      expect(find.text('应用'), findsOneWidget);
      expect(find.textContaining('0.4000'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
