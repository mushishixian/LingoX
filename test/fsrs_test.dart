import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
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
        expect(card.due, DateTime.parse(s['due'] as String),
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

  test('previewIntervals orders the buttons for a review card', () {
    final f = FsrsScheduler(const FsrsConfig(enableFuzzing: false));
    final t0 = DateTime.utc(2026, 1, 1);
    var s = f.review(null, CardRating.good, t0).schedule;
    s = f.review(s, CardRating.good, s.due).schedule;
    final p = f.previewIntervals(s, s.due);
    expect(p[CardRating.again], const Duration(minutes: 10));
    expect(p[CardRating.hard]! <= p[CardRating.good]!, isTrue);
    expect(p[CardRating.good]! < p[CardRating.easy]!, isTrue);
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
