import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/easy_days.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/leech.dart';
import 'package:lingox/core/srs/review_queue.dart';

StudyCard _card(
  int id, {
  CardSchedule? srs,
  String createdAt = '2026-01-01T00:00:00.000Z',
  List<CardReviewLog> logs = const [],
  bool suspended = false,
  List<String> tags = const [],
}) => StudyCard(
  id: id,
  source: 'manual',
  sourceLabel: '',
  category: WritingIssueCategory.other,
  front: 'q$id',
  back: 'a$id',
  createdAt: createdAt,
  updatedAt: createdAt,
  srs: srs,
  reviewLogs: logs,
  suspended: suspended,
  tags: tags,
);

CardSchedule _review({
  required DateTime due,
  DateTime? last,
  double stability = 5,
  double difficulty = 5,
  int lapses = 0,
}) => CardSchedule(
  state: CardSrsState.review,
  step: null,
  stability: stability,
  difficulty: difficulty,
  due: due.toUtc(),
  lastReview: (last ?? due.subtract(const Duration(days: 1))).toUtc(),
  lapses: lapses,
);

CardSchedule _learning(DateTime due) => CardSchedule(
  state: CardSrsState.learning,
  step: 1,
  stability: 1,
  difficulty: 5,
  due: due.toUtc(),
  lastReview: due.subtract(const Duration(minutes: 10)).toUtc(),
);

/// Replays [values] in order, then repeats the last one.
class _SeqRandom implements math.Random {
  final List<double> values;
  int _i = 0;

  _SeqRandom(this.values);

  @override
  double nextDouble() {
    final v = values[math.min(_i, values.length - 1)];
    _i++;
    return v;
  }

  @override
  int nextInt(int max) => (nextDouble() * max).floor();

  @override
  bool nextBool() => nextDouble() >= 0.5;
}

void main() {
  group('settings', () {
    test('the new deck options have the documented defaults', () {
      const s = AppSettings();
      expect(s.srsNewIgnoreReviewLimit, isFalse);
      expect(s.srsNewReviewMix, 'mixed');
      expect(s.srsReviewSort, 'due');
      expect(s.srsLearnAheadMinutes, 20);
      expect(s.srsLeechThreshold, 8);
      expect(s.srsLeechAction, 'tag');
      expect(s.srsRescheduleOnChange, isFalse);
      expect(s.srsMaxAnswerSeconds, 60);
      expect(s.srsShowTimer, isFalse);
      expect(s.srsAutoShowAnswerSeconds, 0);
      expect(s.srsAutoAnswerSeconds, 0);
      expect(s.srsAutoAnswerAction, 'again');
      expect(s.srsEasyDays, 'normal,normal,normal,normal,normal,normal,normal');
    });

    test('JSON round trip keeps every new option', () {
      const s = AppSettings(
        srsNewIgnoreReviewLimit: true,
        srsNewReviewMix: 'reviewsFirst',
        srsReviewSort: 'retrievability',
        srsLearnAheadMinutes: 5,
        srsLeechThreshold: 4,
        srsLeechAction: 'suspend',
        srsRescheduleOnChange: true,
        srsMaxAnswerSeconds: 30,
        srsShowTimer: true,
        srsAutoShowAnswerSeconds: 2.5,
        srsAutoAnswerSeconds: 4,
        srsAutoAnswerAction: 'hard',
        srsEasyDays: 'normal,reduced,minimum,normal,normal,normal,normal',
      );
      final back = AppSettings.fromJson(s.toJson());
      expect(back.srsNewIgnoreReviewLimit, isTrue);
      expect(back.srsNewReviewMix, 'reviewsFirst');
      expect(back.srsReviewSort, 'retrievability');
      expect(back.srsLearnAheadMinutes, 5);
      expect(back.srsLeechThreshold, 4);
      expect(back.srsLeechAction, 'suspend');
      expect(back.srsRescheduleOnChange, isTrue);
      expect(back.srsMaxAnswerSeconds, 30);
      expect(back.srsShowTimer, isTrue);
      expect(back.srsAutoShowAnswerSeconds, 2.5);
      expect(back.srsAutoAnswerSeconds, 4);
      expect(back.srsAutoAnswerAction, 'hard');
      expect(back.srsEasyDays, s.srsEasyDays);
    });

    test('the options travel with the synced settings', () {
      const s = AppSettings(
        srsLeechThreshold: 3,
        srsShowTimer: true,
        srsEasyDays: 'minimum,normal,normal,normal,normal,normal,normal',
      );
      final sync = s.toSyncJson();
      for (final key in [
        'srsNewIgnoreReviewLimit',
        'srsNewReviewMix',
        'srsReviewSort',
        'srsLearnAheadMinutes',
        'srsLeechThreshold',
        'srsLeechAction',
        'srsRescheduleOnChange',
        'srsMaxAnswerSeconds',
        'srsShowTimer',
        'srsAutoShowAnswerSeconds',
        'srsAutoAnswerSeconds',
        'srsAutoAnswerAction',
        'srsEasyDays',
      ]) {
        expect(sync, contains(key), reason: key);
      }
      final remote = const AppSettings().mergeFromSyncJson(sync);
      expect(remote.srsLeechThreshold, 3);
      expect(remote.srsShowTimer, isTrue);
      expect(remote.srsEasyDays, s.srsEasyDays);
    });

    test('old JSON without the options loads the defaults', () {
      final s = AppSettings.fromJson(<String, dynamic>{'srsNewPerDay': 7});
      expect(s.srsNewPerDay, 7);
      expect(s.srsNewIgnoreReviewLimit, isFalse);
      expect(s.srsNewReviewMix, 'mixed');
      expect(s.srsReviewSort, 'due');
      expect(s.srsLearnAheadMinutes, 20);
      expect(s.srsLeechThreshold, 8);
      expect(s.srsLeechAction, 'tag');
      expect(s.srsMaxAnswerSeconds, 60);
      expect(s.srsAutoAnswerAction, 'again');
      expect(s.srsAutoShowAnswerSeconds, 0);
      expect(s.srsEasyDays, contains('normal'));
    });

    test('unknown enum values fall back to the defaults', () {
      final s = AppSettings.fromJson(<String, dynamic>{
        'srsReviewSort': 'bogus',
        'srsNewReviewMix': 'bogus',
        'srsLeechAction': 'bogus',
        'srsAutoAnswerAction': 'bogus',
      });
      expect(s.srsReviewSort, 'due');
      expect(s.srsNewReviewMix, 'mixed');
      expect(s.srsLeechAction, 'tag');
      expect(s.srsAutoAnswerAction, 'again');
    });

    test('a card without the suspended field loads as not suspended', () {
      final card = StudyCard.fromJson(<String, dynamic>{
        'id': 3,
        'front': 'f',
        'back': 'b',
        'createdAt': '2026-01-01T00:00:00.000Z',
        'updatedAt': '2026-01-01T00:00:00.000Z',
      });
      expect(card.suspended, isFalse);
      final suspended = card.copyWith(suspended: true);
      expect(StudyCard.fromJson(suspended.toJson()).suspended, isTrue);
    });
  });

  group('ReviewQueue order', () {
    final now = DateTime(2026, 5, 10, 10);

    // Learning card 20 is due now; reviews are due in the order 10, 12, 11;
    // new cards 1, 2, 3 were created in that order.
    List<StudyCard> deck() => [
      _card(1, createdAt: '2026-01-01T00:00:00.000Z'),
      _card(2, createdAt: '2026-01-02T00:00:00.000Z'),
      _card(3, createdAt: '2026-01-03T00:00:00.000Z'),
      _card(10, srs: _review(due: now.subtract(const Duration(days: 3)))),
      _card(11, srs: _review(due: now.subtract(const Duration(days: 1)))),
      _card(12, srs: _review(due: now.subtract(const Duration(days: 2)))),
      _card(20, srs: _learning(now.subtract(const Duration(minutes: 1)))),
    ];

    List<int> ids(ReviewQueue q) => [for (final c in q.order) c.id];

    test('learning cards due now come first, then mixed reviews and new', () {
      final q = ReviewQueue.build(deck(), const AppSettings(), now);
      expect(ids(q), [20, 10, 1, 12, 2, 11, 3]);
      expect(q.next!.id, 20);
    });

    test('new/review order: new cards first', () {
      final q = ReviewQueue.build(
        deck(),
        const AppSettings(srsNewReviewMix: 'newFirst'),
        now,
      );
      expect(ids(q), [20, 1, 2, 3, 10, 12, 11]);
    });

    test('new/review order: reviews first', () {
      final q = ReviewQueue.build(
        deck(),
        const AppSettings(srsNewReviewMix: 'reviewsFirst'),
        now,
      );
      expect(ids(q), [20, 10, 12, 11, 1, 2, 3]);
    });

    test('review sort: due date (oldest due first)', () {
      final q = ReviewQueue.build(deck(), const AppSettings(), now);
      expect(q.review.map((c) => c.id), [10, 12, 11]);
    });

    test('review sort: hardest first', () {
      final cards = [
        _card(
          10,
          srs: _review(
            due: now.subtract(const Duration(hours: 1)),
            difficulty: 3,
          ),
        ),
        _card(
          11,
          srs: _review(
            due: now.subtract(const Duration(hours: 1)),
            difficulty: 9,
          ),
        ),
        _card(
          12,
          srs: _review(
            due: now.subtract(const Duration(hours: 1)),
            difficulty: 6,
          ),
        ),
      ];
      final q = ReviewQueue.build(
        cards,
        const AppSettings(srsReviewSort: 'difficulty'),
        now,
      );
      expect(q.review.map((c) => c.id), [11, 12, 10]);
    });

    test('review sort: lowest retrievability first', () {
      final due = now.subtract(const Duration(hours: 1));
      final cards = [
        // Retrievability: 10 is lowest (10 days since review, stability 1),
        // 12 is mid (2 days, stability 5), 11 is highest (1 day, stability 100).
        _card(
          10,
          srs: _review(
            due: due,
            last: now.subtract(const Duration(days: 10)),
            stability: 1,
          ),
        ),
        _card(
          11,
          srs: _review(
            due: due,
            last: now.subtract(const Duration(days: 1)),
            stability: 100,
          ),
        ),
        _card(
          12,
          srs: _review(
            due: due,
            last: now.subtract(const Duration(days: 2)),
            stability: 5,
          ),
        ),
      ];
      final q = ReviewQueue.build(
        cards,
        const AppSettings(srsReviewSort: 'retrievability'),
        now,
      );
      expect(q.review.map((c) => c.id), [10, 12, 11]);
    });

    test('review sort: random is stable within a day', () {
      final cards = [
        for (var i = 1; i <= 8; i++)
          _card(
            i,
            srs: _review(due: now.subtract(Duration(hours: i))),
          ),
      ];
      const settings = AppSettings(srsReviewSort: 'random');
      final a = ReviewQueue.build(cards, settings, now);
      final b = ReviewQueue.build(cards, settings, now);
      expect(a.review.map((c) => c.id), b.review.map((c) => c.id));
      expect(a.review.map((c) => c.id).toSet(), {
        for (var i = 1; i <= 8; i++) i,
      });
    });

    test(
      'learn-ahead shows a learning card due soon when nothing else is due',
      () {
        final soon = _card(
          1,
          srs: _learning(now.add(const Duration(minutes: 10))),
        );
        final q = ReviewQueue.build([soon], const AppSettings(), now);
        expect(q.learning.map((c) => c.id), [1]);
        expect(q.isEmpty, isFalse);
      },
    );

    test('learn-ahead minutes set the window', () {
      final soon = _card(
        1,
        srs: _learning(now.add(const Duration(minutes: 10))),
      );
      final q = ReviewQueue.build(
        [soon],
        const AppSettings(srsLearnAheadMinutes: 5),
        now,
      );
      expect(q.isEmpty, isTrue);
      expect(q.nextLearningDue, soon.srs!.due);
    });

    test('learn-ahead does not pull in cards while reviews are due', () {
      final soon = _card(
        1,
        srs: _learning(now.add(const Duration(minutes: 10))),
      );
      final due = _card(
        2,
        srs: _review(due: now.subtract(const Duration(hours: 1))),
      );
      final q = ReviewQueue.build([soon, due], const AppSettings(), now);
      expect(q.learning, isEmpty);
      expect(q.review.map((c) => c.id), [2]);
    });

    test('new cards count against the review limit unless they ignore it', () {
      final cards = [
        for (var i = 1; i <= 2; i++)
          _card(i, createdAt: '2026-01-0${i}T00:00:00.000Z'),
        for (var i = 10; i <= 14; i++)
          _card(
            i,
            srs: _review(due: now.subtract(Duration(hours: i))),
          ),
        _card(
          30,
          srs: _review(due: now.add(const Duration(days: 3))),
          logs: [
            CardReviewLog(
              id: 'n1',
              rating: CardRating.good,
              stateBefore: CardSrsState.newCard,
              reviewedAt: now.subtract(const Duration(hours: 1)),
            ),
          ],
        ),
      ];
      final counted = ReviewQueue.build(
        cards,
        const AppSettings(srsNewPerDay: 5, srsReviewsPerDay: 4),
        now,
      );
      // One new card done today uses one of the 4 review slots.
      expect(counted.review, hasLength(3));
      expect(counted.fresh, isEmpty);

      final ignored = ReviewQueue.build(
        cards,
        const AppSettings(
          srsNewPerDay: 5,
          srsReviewsPerDay: 4,
          srsNewIgnoreReviewLimit: true,
        ),
        now,
      );
      expect(ignored.review, hasLength(4));
      expect(ignored.fresh, hasLength(2));
    });

    test('suspended cards are skipped', () {
      final cards = [
        _card(1, suspended: true),
        _card(
          2,
          srs: _review(due: now.subtract(const Duration(hours: 1))),
          suspended: true,
        ),
        _card(
          3,
          srs: _learning(now.subtract(const Duration(minutes: 1))),
          suspended: true,
        ),
        _card(4),
      ];
      final q = ReviewQueue.build(cards, const AppSettings(), now);
      expect(q.order.map((c) => c.id), [4]);
      expect(q.newTotal, 1);
      expect(q.reviewDueTotal, 0);
    });
  });

  group('reschedule on change', () {
    final last = DateTime.utc(2026, 5, 1);

    test(
      'recomputes due from stability and keeps stability and difficulty',
      () {
        final card = _card(
          1,
          srs: CardSchedule(
            state: CardSrsState.review,
            step: null,
            stability: 10,
            difficulty: 6,
            due: last.add(const Duration(days: 2)),
            lastReview: last,
          ),
        );
        final plan = reschedulePlan([
          card,
        ], const FsrsConfig(enableFuzzing: false));
        final s = plan[1]!;
        expect(s.stability, 10);
        expect(s.difficulty, 6);
        expect(s.lastReview, last);
        // Retention 0.9: the interval is about the stability.
        expect(s.due.difference(last).inDays, closeTo(10, 1));
      },
    );

    test('a higher retention target gives shorter intervals', () {
      final card = _card(
        1,
        srs: CardSchedule(
          state: CardSrsState.review,
          step: null,
          stability: 10,
          difficulty: 6,
          due: last,
          lastReview: last,
        ),
      );
      final low = reschedulePlan([
        card,
      ], const FsrsConfig(desiredRetention: 0.80, enableFuzzing: false))[1]!;
      final high = reschedulePlan([
        card,
      ], const FsrsConfig(desiredRetention: 0.95, enableFuzzing: false))[1]!;
      expect(high.due.isBefore(low.due), isTrue);
    });

    test('learning and new cards are left out', () {
      final plan = reschedulePlan([
        _card(1),
        _card(2, srs: _learning(last)),
        _card(
          3,
          srs: _review(due: last, last: last),
        ),
      ], const FsrsConfig());
      expect(plan.keys, [3]);
    });
  });

  group('leech', () {
    test('a leech at the threshold and every half threshold after', () {
      final leeches = [
        for (var lapses = 0; lapses <= 20; lapses++)
          if (isLeechLapse(lapses, 8)) lapses,
      ];
      expect(leeches, [8, 12, 16, 20]);
    });

    test('threshold 0 turns leeches off', () {
      for (var lapses = 0; lapses <= 30; lapses++) {
        expect(isLeechLapse(lapses, 0), isFalse);
      }
    });

    test('becameLeech needs a new lapse that lands on the rule', () {
      final before = _review(due: DateTime.utc(2026), lapses: 7);
      final after = _review(due: DateTime.utc(2026), lapses: 8);
      expect(becameLeech(before: before, after: after, threshold: 8), isTrue);
      expect(becameLeech(before: after, after: after, threshold: 8), isFalse);
      expect(
        becameLeech(
          before: _review(due: DateTime.utc(2026), lapses: 3),
          after: _review(due: DateTime.utc(2026), lapses: 4),
          threshold: 8,
        ),
        isFalse,
      );
    });

    test('tag adds 难记 once and keeps the other tags', () {
      final card = _card(1, tags: const ['verb']);
      final tagged = applyLeechAction(card, action: 'tag');
      expect(tagged.tags, ['verb', kLeechTag]);
      expect(tagged.suspended, isFalse);
      expect(applyLeechAction(tagged, action: 'tag'), same(tagged));
    });

    test('suspend tags the card and suspends it', () {
      final card = _card(1);
      final suspended = applyLeechAction(card, action: 'suspend');
      expect(suspended.tags, [kLeechTag]);
      expect(suspended.suspended, isTrue);
      expect(applyLeechAction(suspended, action: 'suspend'), same(suspended));
    });
  });

  group('answer time', () {
    test('the logged time is capped at the maximum answer seconds', () {
      expect(capAnswerDurationMs(const Duration(seconds: 200), 60), 60000);
      expect(capAnswerDurationMs(const Duration(seconds: 30), 60), 30000);
      expect(capAnswerDurationMs(const Duration(seconds: -3), 60), 0);
      expect(capAnswerDurationMs(const Duration(seconds: 90), 0), 5000);
    });
  });

  group('easy days', () {
    final now = DateTime(2026, 5, 6, 10);
    final allNormal = List.of(parseEasyDays(''));

    int weekdayOf(int daysAhead) =>
        DayLoad.dayKey(now.add(Duration(days: daysAhead)), 4).weekday;

    test('parse and format round trip; malformed text gives normal days', () {
      const text = 'normal,reduced,minimum,normal,normal,normal,normal';
      expect(formatEasyDays(parseEasyDays(text)), text);
      expect(parseEasyDays('bogus'), everyElement(EasyDayLoad.normal));
      expect(parseEasyDays('normal,minimum'), hasLength(7));
    });

    test('never picks a minimum day when another candidate exists', () {
      final easy = List.of(allNormal);
      easy[weekdayOf(4) - 1] = EasyDayLoad.minimum;
      final random = _SeqRandom([0.0, 0.2, 0.4, 0.6, 0.8, 0.99]);
      for (var i = 0; i < 6; i++) {
        final k = pickEasyDueDays(
          now: now,
          minDays: 3,
          maxDays: 5,
          easyDays: easy,
          load: const DayLoad(),
          random: random,
        );
        expect(k, isNotNull);
        expect(k, isNot(4), reason: 'draw $i');
      }
    });

    test('prefers the lighter day, counting the cards already due', () {
      // Day +3 already has 10 cards due, day +4 none: +4 should win most draws.
      final load = DayLoad(
        dueCounts: {DayLoad.dayKey(now.add(const Duration(days: 3)), 4): 10},
      );
      var light = 0;
      var heavy = 0;
      for (var i = 0; i < 100; i++) {
        final k = pickEasyDueDays(
          now: now,
          minDays: 3,
          maxDays: 4,
          easyDays: allNormal,
          load: load,
          random: _SeqRandom([i / 100]),
        );
        if (k == 4) light++;
        if (k == 3) heavy++;
      }
      expect(light, greaterThan(heavy * 5));
    });

    test('a reduced day is picked less often than a normal one', () {
      final easy = List.of(allNormal);
      easy[weekdayOf(3) - 1] = EasyDayLoad.reduced;
      var reduced = 0;
      var normal = 0;
      for (var i = 0; i < 300; i++) {
        final k = pickEasyDueDays(
          now: now,
          minDays: 3,
          maxDays: 4,
          easyDays: easy,
          load: const DayLoad(),
          random: math.Random(i),
        );
        if (k == 3) reduced++;
        if (k == 4) normal++;
      }
      expect(reduced, lessThan(normal));
      expect(reduced, greaterThan(0));
    });

    test('when every candidate is a minimum day a day is still picked', () {
      final easy = List.of(allNormal);
      for (var i = 0; i < 7; i++) {
        easy[i] = EasyDayLoad.minimum;
      }
      final k = pickEasyDueDays(
        now: now,
        minDays: 3,
        maxDays: 5,
        easyDays: easy,
        load: const DayLoad(),
        random: math.Random(1),
      );
      expect(k, inInclusiveRange(3, 5));
    });

    test('the scheduler keeps a review off a minimum weekday (fuzz on)', () {
      final minimumWeekday = weekdayOf(10);
      final easy = List.of(allNormal);
      easy[minimumWeekday - 1] = EasyDayLoad.minimum;
      final card = CardSchedule(
        state: CardSrsState.review,
        step: null,
        stability: 10,
        difficulty: 5,
        due: now.toUtc(),
        lastReview: now.subtract(const Duration(days: 10)).toUtc(),
      );
      for (var seed = 0; seed < 30; seed++) {
        final scheduler = FsrsScheduler(
          FsrsConfig(easyDays: easy),
          dayLoad: const DayLoad(),
          random: math.Random(seed),
        );
        final result = scheduler.review(card, CardRating.good, now);
        expect(
          DayLoad.dayKey(result.schedule.due, 4).weekday,
          isNot(minimumWeekday),
          reason: 'seed $seed',
        );
      }
    });
  });
}
