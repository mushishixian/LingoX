import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/easy_days.dart';
import 'package:lingox/core/srs/fsrs.dart';

/// test/fixtures/fsrs_expected.json was generated with py-fsrs 6 (the
/// reference implementation) with fuzzing off; the Dart port must match it.
void main() {
  final cases =
      jsonDecode(File('test/fixtures/fsrs_expected.json').readAsStringSync())
          as List;

  for (final raw in cases) {
    final c = raw as Map<String, dynamic>;
    test('matches py-fsrs: ${c['name']}', () {
      final cfg = c['cfg'] as Map<String, dynamic>;
      List<Duration> steps(String k, List<Duration> d) => cfg.containsKey(k)
          ? [for (final s in cfg[k] as List) Duration(seconds: s as int)]
          : d;
      final scheduler = FsrsScheduler(
        FsrsConfig(
          params: cfg.containsKey('parameters')
              ? [for (final p in cfg['parameters'] as List) (p as num).toDouble()]
              : kFsrsDefaultParams,
          desiredRetention:
              (cfg['desired_retention'] as num?)?.toDouble() ?? 0.9,
          maximumInterval: (cfg['maximum_interval'] as int?) ?? 36500,
          learningSteps: steps('learning_steps', const [
            Duration(minutes: 1),
            Duration(minutes: 10),
          ]),
          relearningSteps: steps('relearning_steps', const [
            Duration(minutes: 10),
          ]),
          enableFuzzing: false,
        ),
      );
      CardSchedule? card;
      for (final s in (c['steps'] as List).cast<Map<String, dynamic>>()) {
        final at = DateTime.parse(s['at'] as String);
        final rating = CardRating.fromValue(s['rating'] as int);
        card = scheduler.review(card, rating, at).schedule;
        final where = 'after ${rating.name} at ${s['at']}';
        expect(card.state, s['state'], reason: 'state $where');
        expect(card.step, s['step'], reason: 'step $where');
        expect(card.stability, closeTo((s['s'] as num).toDouble(), 1e-6),
            reason: 'stability $where');
        expect(card.difficulty, closeTo((s['d'] as num).toDouble(), 1e-6),
            reason: 'difficulty $where');
        // py-fsrs orders nothing, so the passing buttons can only be pushed
        // later (Hard < Good < Easy in days): the due is never earlier.
        expect(card.due.isBefore(DateTime.parse(s['due'] as String)), isFalse,
            reason: 'due $where');
      }
    });
  }

  test('reps and lapses are counted', () {
    final f = FsrsScheduler(const FsrsConfig(enableFuzzing: false));
    final t0 = DateTime.utc(2026, 1, 1);
    var s = f.review(null, CardRating.easy, t0).schedule;
    expect(s.state, CardSrsState.review);
    s = f.review(s, CardRating.again, s.due).schedule;
    expect(s.state, CardSrsState.relearning);
    s = f.review(s, CardRating.good, s.due).schedule;
    expect((s.reps, s.lapses), (3, 1));
  });

  test('graduatePassing sends a new Good straight to review', () {
    final f = FsrsScheduler(const FsrsConfig(enableFuzzing: false));
    final t0 = DateTime.utc(2026, 1, 1);
    final plain = f.review(null, CardRating.good, t0).schedule;
    expect(plain.state, CardSrsState.learning);
    expect(plain.due, t0.add(const Duration(minutes: 10)));

    final graduated = f.review(
      null,
      CardRating.good,
      t0,
      graduatePassing: true,
    );
    expect(graduated.schedule.state, CardSrsState.review);
    expect(graduated.schedule.step, isNull);
    expect(graduated.schedule.stability, plain.stability);
    expect(graduated.interval.inSeconds, greaterThanOrEqualTo(86400));

    // Weak ratings keep their learning steps even when graduating passes.
    final again = f.review(
      null,
      CardRating.again,
      t0,
      graduatePassing: true,
    ).schedule;
    expect(again.state, CardSrsState.learning);
  });

  test('fuzz keeps review intervals near the unfuzzed value', () {
    final t0 = DateTime.utc(2026, 1, 1);
    final plain = FsrsScheduler(const FsrsConfig(enableFuzzing: false));
    final fuzzy = FsrsScheduler(const FsrsConfig(), random: math.Random(7));
    var s = plain.review(null, CardRating.easy, t0).schedule;
    s = plain.review(s, CardRating.good, s.due).schedule;
    final base = plain.review(s, CardRating.good, s.due).interval.inDays;
    expect(base, greaterThan(10));
    for (var i = 0; i < 50; i++) {
      final d = fuzzy.review(s, CardRating.good, s.due).interval.inDays;
      expect((d - base).abs(), lessThanOrEqualTo((base * 0.15).ceil() + 1));
    }
  });

  group('button ordering', () {
    final now = DateTime.utc(2026, 6, 10, 12);

    /// The bug card: review state, stability 0.424, reviewed a day ago.
    CardSchedule bugCard() => CardSchedule(
      state: CardSrsState.review,
      step: null,
      stability: 0.424,
      difficulty: 6.79,
      due: now,
      lastReview: now.subtract(const Duration(days: 1)),
      reps: 4,
      lapses: 1,
    );

    /// A review card with a long interval, so Easy Days and fuzz apply.
    CardSchedule matureCard() => CardSchedule(
      state: CardSrsState.review,
      step: null,
      stability: 10,
      difficulty: 5,
      due: now,
      lastReview: now.subtract(const Duration(days: 5)),
      reps: 6,
      lapses: 0,
    );

    List<int> passingDays(Map<CardRating, FsrsReviewResult> p) => [
      for (final r in [CardRating.hard, CardRating.good, CardRating.easy])
        p[r]!.interval.inDays,
    ];

    test('preview keeps the buttons ordered for the bug card', () {
      final f = FsrsScheduler(const FsrsConfig(enableFuzzing: false));
      final days = passingDays(f.preview(bugCard(), now, fuzz: false));
      expect(days, [2, 3, 4]);
      expect(days[0] < days[1] && days[1] < days[2], isTrue);
    });

    test('preview gives Again the learning step and the others review days', () {
      final f = FsrsScheduler(const FsrsConfig(enableFuzzing: false));
      final p = f.preview(bugCard(), now, fuzz: false);
      expect(p[CardRating.again]!.interval, const Duration(minutes: 10));
      expect(p[CardRating.again]!.schedule.state, CardSrsState.relearning);
    });

    test('Easy graduating from learning is past Good', () {
      final f = FsrsScheduler(const FsrsConfig(enableFuzzing: false));
      final t0 = DateTime.utc(2026, 6, 10, 12);
      // First Good moves a new card to its second learning step.
      final step1 = f.review(null, CardRating.good, t0).schedule;
      final p = f.preview(step1, step1.due, fuzz: false);
      expect(p[CardRating.good]!.schedule.state, CardSrsState.review);
      expect(p[CardRating.easy]!.schedule.state, CardSrsState.review);
      expect(
        p[CardRating.easy]!.interval.inDays >
            p[CardRating.good]!.interval.inDays,
        isTrue,
      );
    });

    test('fuzz keeps hard <= good <= easy, strictly when not capped', () {
      for (final card in [bugCard(), matureCard()]) {
        for (var seed = 0; seed < 300; seed++) {
          final f = FsrsScheduler(
            const FsrsConfig(),
            random: math.Random(seed),
          );
          final days = passingDays(f.preview(card, now));
          expect(days[0] < days[1] && days[1] < days[2], isTrue,
              reason: 'seed $seed: $days');
        }
      }
    });

    test('Easy Days placement keeps the order', () {
      final easyDays = [
        EasyDayLoad.minimum,
        EasyDayLoad.minimum,
        EasyDayLoad.normal,
        EasyDayLoad.minimum,
        EasyDayLoad.reduced,
        EasyDayLoad.normal,
        EasyDayLoad.minimum,
      ];
      for (var seed = 0; seed < 300; seed++) {
        final f = FsrsScheduler(
          FsrsConfig(easyDays: easyDays),
          random: math.Random(seed),
          dayLoad: const DayLoad(),
        );
        final days = passingDays(f.preview(matureCard(), now));
        expect(days[0] < days[1] && days[1] < days[2], isTrue,
            reason: 'seed $seed: $days');
      }
    });

    test('at the maximum interval the passing buttons may tie', () {
      final card = CardSchedule(
        state: CardSrsState.review,
        step: null,
        stability: 400,
        difficulty: 3,
        due: now,
        lastReview: now.subtract(const Duration(days: 1)),
        reps: 9,
        lapses: 0,
      );
      final plain = FsrsScheduler(
        const FsrsConfig(enableFuzzing: false, maximumInterval: 30),
      );
      expect(passingDays(plain.preview(card, now, fuzz: false)), [30, 30, 30]);
      for (var seed = 0; seed < 100; seed++) {
        final f = FsrsScheduler(
          const FsrsConfig(maximumInterval: 30),
          random: math.Random(seed),
        );
        final days = passingDays(f.preview(card, now));
        expect(days[0] <= days[1] && days[1] <= days[2], isTrue,
            reason: 'seed $seed: $days');
        expect(days.every((d) => d <= 30), isTrue, reason: 'seed $seed');
      }
    });

    test('review() equals preview() for the same random source', () {
      final cards = [null, bugCard(), matureCard()];
      for (final card in cards) {
        for (var seed = 0; seed < 40; seed++) {
          for (final fuzz in [true, false]) {
            for (final rating in CardRating.values) {
              FsrsScheduler make() => FsrsScheduler(
                const FsrsConfig(),
                random: math.Random(seed),
                dayLoad: const DayLoad(),
              );
              final p = make().preview(card, now, fuzz: fuzz)[rating]!;
              final one = make().review(card, rating, now, fuzz: fuzz);
              expect(one.interval, p.interval,
                  reason: 'seed $seed $rating fuzz $fuzz');
              expect(one.schedule.due, p.schedule.due);
              expect(one.schedule.state, p.schedule.state);
              expect(one.schedule.stability, p.schedule.stability);
            }
          }
        }
      }
    });
  });

  group('study days', () {
    /// A mature review card, reviewed at [last] (stability 0.42, D 6.79).
    CardSchedule card(DateTime last) => CardSchedule(
      state: CardSrsState.review,
      step: null,
      stability: 0.42,
      difficulty: 6.79,
      due: last,
      lastReview: last,
      reps: 4,
      lapses: 1,
    );

    FsrsScheduler sched(int? dayStart) => FsrsScheduler(
      FsrsConfig(enableFuzzing: false, dayStartHour: dayStart),
    );

    List<int> passingDays(Map<CardRating, FsrsReviewResult> p) => [
      for (final r in [CardRating.hard, CardRating.good, CardRating.easy])
        p[r]!.interval.inDays,
    ];

    test('00:34 review, noon the same calendar date: 1 study day, long-term', () {
      // 00:34 is still the previous study day (before the 04:00 rollover).
      final last = DateTime(2026, 6, 10, 0, 34);
      final now = DateTime(2026, 6, 10, 12);
      final c = card(last);
      final p = sched(4).preview(c, now, fuzz: false);
      expect(p[CardRating.good]!.elapsedDays, 1);
      expect(sched(4).retrievability(c, now), lessThan(1));
      final days = passingDays(p);
      expect(days[0], lessThan(days[1]), reason: 'hard < good');
      expect(days[1], lessThan(days[2]), reason: 'good < easy');
      expect(days[1], greaterThan(1));
    });

    test('05:00 and 23:00 on the same date are the same study day', () {
      final last = DateTime(2026, 6, 10, 5);
      final now = DateTime(2026, 6, 10, 23);
      final c = card(last);
      expect(sched(4).preview(c, now, fuzz: false)[CardRating.good]!.elapsedDays,
          0);
      expect(sched(4).retrievability(c, now), 1);
    });

    test('23:00 and 03:00 next date are the same study day with dayStart 4', () {
      final last = DateTime(2026, 6, 10, 23);
      final now = DateTime(2026, 6, 11, 3);
      final c = card(last);
      expect(sched(4).preview(c, now, fuzz: false)[CardRating.good]!.elapsedDays,
          0);
      expect(sched(4).retrievability(c, now), 1);
    });

    test('dayStart 0 rolls over at calendar midnight', () {
      final c = card(DateTime(2026, 6, 10, 23));
      final next = DateTime(2026, 6, 11, 3);
      expect(sched(0).preview(c, next, fuzz: false)[CardRating.good]!.elapsedDays,
          1);
      final early = card(DateTime(2026, 6, 10, 0, 30));
      expect(
        sched(0).preview(early, DateTime(2026, 6, 10, 23, 30), fuzz: false)[
          CardRating.good
        ]!.elapsedDays,
        0,
      );
    });

    test('null dayStartHour keeps whole 24-hour periods (py-fsrs mode)', () {
      // 23 real hours across two calendar dates: 0 periods of 24 h.
      final c = card(DateTime(2026, 6, 9, 12));
      final now = DateTime(2026, 6, 10, 11);
      expect(sched(null).preview(c, now, fuzz: false)[CardRating.good]!
          .elapsedDays, 0);
      // The same pair with a study-day start counts one day.
      expect(sched(4).preview(c, now, fuzz: false)[CardRating.good]!
          .elapsedDays, 1);
      // 00:34 to noon the same date: 11 h 26 m, still 0 periods.
      final late = card(DateTime(2026, 6, 10, 0, 34));
      expect(sched(null).preview(late, DateTime(2026, 6, 10, 12), fuzz: false)[
          CardRating.good]!.elapsedDays, 0);
    });

    test('fromSettings clamps the study-day start like the queue', () {
      expect(
        FsrsConfig.fromSettings(const AppSettings(srsDayStartHour: 4))
            .dayStartHour,
        4,
      );
      expect(
        FsrsConfig.fromSettings(const AppSettings(srsDayStartHour: 30))
            .dayStartHour,
        23,
      );
      expect(const FsrsConfig().dayStartHour, isNull);
    });
  });

  group('parsing', () {
    test('learning steps', () {
      expect(parseLearningSteps('1m 10m'), const [
        Duration(minutes: 1),
        Duration(minutes: 10),
      ]);
      expect(parseLearningSteps('30s, 1h 1d 5'), const [
        Duration(seconds: 30),
        Duration(hours: 1),
        Duration(days: 1),
        Duration(minutes: 5),
      ]);
      expect(parseLearningSteps('  '), isEmpty);
      expect(() => parseLearningSteps('10x'), throwsFormatException);
    });

    test('FSRS params', () {
      expect(parseFsrsParams(''), isNull);
      expect(parseFsrsParams(kFsrsDefaultParams.join(', ')), kFsrsDefaultParams);
      final v5 = parseFsrsParams(kFsrsDefaultParams.take(19).join(' '))!;
      expect(v5.length, 21);
      expect(v5.sublist(19), [0.0, 0.5]);
      expect(() => parseFsrsParams('1, 2, 3'), throwsFormatException);
      final bad = [...kFsrsDefaultParams]..[4] = 99;
      expect(() => parseFsrsParams(bad.join(',')), throwsFormatException);
    });

    test('settings fall back to defaults when invalid', () {
      final cfg = FsrsConfig.fromSettings(
        const AppSettings(srsParams: 'oops', srsLearningSteps: '??'),
      );
      expect(cfg.params, kFsrsDefaultParams);
      expect(cfg.learningSteps, const [
        Duration(minutes: 1),
        Duration(minutes: 10),
      ]);
    });

    test('interval labels', () {
      expect(formatSrsInterval(const Duration(seconds: 30)), '<1分');
      expect(formatSrsInterval(const Duration(minutes: 10)), '10分');
      expect(formatSrsInterval(const Duration(hours: 5)), '5小时');
      expect(formatSrsInterval(const Duration(days: 3)), '3天');
      expect(formatSrsInterval(const Duration(days: 75)), '2.5月');
      expect(formatSrsInterval(const Duration(days: 730)), '2年');
    });
  });
}
