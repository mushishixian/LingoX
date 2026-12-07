import 'dart:math' as math;

import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/easy_days.dart';

/// FSRS-6 default parameters (same as py-fsrs 6 / Anki).
const List<double> kFsrsDefaultParams = [
  0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, //
  0.1666, 0.796, 1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425,
  0.0912, 0.0658, 0.1542,
];

const double _stabilityMin = 0.001;

const List<double> _lowerBounds = [
  _stabilityMin, _stabilityMin, _stabilityMin, _stabilityMin, 1.0, 0.001, //
  0.001, 0.001, 0.0, 0.0, 0.001, 0.001, 0.001, 0.001, 0.0, 0.0, 1.0, 0.0,
  0.0, 0.0, 0.1,
];

const List<double> _upperBounds = [
  100.0, 100.0, 100.0, 100.0, 10.0, 4.0, 4.0, 0.75, 4.5, 0.8, 3.5, 5.0, //
  0.25, 0.9, 4.0, 1.0, 6.0, 2.0, 2.0, 0.8, 0.8,
];

/// Parses FSRS parameters pasted by the user (e.g. copied from Anki's FSRS
/// options). Accepts 21 (FSRS-6), 19 (FSRS-5) or 17 (FSRS-4.5) numbers,
/// separated by commas or whitespace; older sets are extended so they behave
/// like their original version. Returns null for an empty text, throws a
/// [FormatException] with a Chinese message when the text is invalid.
List<double>? parseFsrsParams(String text) {
  final parts = text
      .split(RegExp(r'[\s,，]+'))
      .where((p) => p.trim().isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;
  final values = <double>[];
  for (final p in parts) {
    final v = double.tryParse(p);
    if (v == null || v.isNaN || v.isInfinite) {
      throw FormatException('「$p」不是数字');
    }
    values.add(v);
  }
  switch (values.length) {
    case 21:
      break;
    case 19:
      values.addAll(const [0.0, 0.5]);
    case 17:
      values.addAll(const [0.0, 0.0, 0.0, 0.5]);
    default:
      throw FormatException('需要 21 个参数（FSRS-6），当前 ${values.length} 个');
  }
  for (var i = 0; i < values.length; i++) {
    if (values[i] < _lowerBounds[i] || values[i] > _upperBounds[i]) {
      throw FormatException(
        '第 ${i + 1} 个参数 ${values[i]} 超出范围 '
        '[${_lowerBounds[i]}, ${_upperBounds[i]}]',
      );
    }
  }
  return values;
}

/// Parses learning steps such as `1m 10m`, `30s 5m 1h 1d`. Units: s, m, h, d
/// (a bare number means minutes). Returns an empty list for an empty text,
/// throws a [FormatException] with a Chinese message when invalid.
List<Duration> parseLearningSteps(String text) {
  final parts = text
      .split(RegExp(r'[\s,，]+'))
      .where((p) => p.trim().isNotEmpty);
  final steps = <Duration>[];
  for (final raw in parts) {
    final m = RegExp(r'^(\d+(?:\.\d+)?)([smhd]?)$').firstMatch(raw.trim());
    if (m == null) throw FormatException('无法识别「$raw」，请用 1m、10m、1h、1d 这样的格式');
    final n = double.parse(m.group(1)!);
    final seconds = switch (m.group(2)) {
      's' => n,
      'h' => n * 3600,
      'd' => n * 86400,
      _ => n * 60,
    };
    if (seconds < 1) throw FormatException('步长「$raw」太短');
    steps.add(Duration(seconds: seconds.round()));
  }
  return steps;
}

/// The review time logged for one answer: [elapsed] capped at
/// [maxAnswerSeconds] (Anki's maximum answer seconds, 5-3600), never negative.
int capAnswerDurationMs(Duration elapsed, int maxAnswerSeconds) {
  final maxMs = maxAnswerSeconds.clamp(5, 3600) * 1000;
  return elapsed.inMilliseconds.clamp(0, maxMs).toInt();
}

/// Short Chinese label for an interval: `<1分`, `10分`, `3小时`, `5天`,
/// `2.3月`, `1.5年`.
String formatSrsInterval(Duration d) {
  final secs = d.inSeconds;
  if (secs < 60) return '<1分';
  if (secs < 3600) return '${(secs / 60).round()}分';
  if (secs < 86400) return '${_trim(secs / 3600)}小时';
  final days = secs / 86400;
  if (days < 30) return '${days.round()}天';
  if (days < 365) return '${_trim(days / 30)}月';
  return '${_trim(days / 365)}年';
}

String _trim(double v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? r.round().toString() : r.toStringAsFixed(1);
}

/// FSRS scheduler options, usually built from [AppSettings].
class FsrsConfig {
  final List<double> params;
  final double desiredRetention;
  final int maximumInterval;
  final List<Duration> learningSteps;
  final List<Duration> relearningSteps;
  final bool enableFuzzing;

  /// Easy Days levels, Mon..Sun (see easy_days.dart).
  final List<EasyDayLoad> easyDays;

  const FsrsConfig({
    this.params = kFsrsDefaultParams,
    this.desiredRetention = 0.9,
    this.maximumInterval = 36500,
    this.learningSteps = const [Duration(minutes: 1), Duration(minutes: 10)],
    this.relearningSteps = const [Duration(minutes: 10)],
    this.enableFuzzing = true,
    this.easyDays = const [
      EasyDayLoad.normal,
      EasyDayLoad.normal,
      EasyDayLoad.normal,
      EasyDayLoad.normal,
      EasyDayLoad.normal,
      EasyDayLoad.normal,
      EasyDayLoad.normal,
    ],
  });

  /// Reads the review settings; invalid values fall back to the defaults.
  factory FsrsConfig.fromSettings(AppSettings s) {
    List<double> params = kFsrsDefaultParams;
    try {
      params = parseFsrsParams(s.srsParams) ?? kFsrsDefaultParams;
    } on FormatException {
      params = kFsrsDefaultParams;
    }
    List<Duration> steps(String text, List<Duration> fallback) {
      try {
        return parseLearningSteps(text);
      } on FormatException {
        return fallback;
      }
    }

    return FsrsConfig(
      params: params,
      desiredRetention: s.srsDesiredRetention.clamp(0.7, 0.99),
      maximumInterval: s.srsMaxIntervalDays.clamp(1, 36500),
      learningSteps: steps(s.srsLearningSteps, const [
        Duration(minutes: 1),
        Duration(minutes: 10),
      ]),
      relearningSteps: steps(s.srsRelearningSteps, const [
        Duration(minutes: 10),
      ]),
      enableFuzzing: s.srsFuzz,
      easyDays: parseEasyDays(s.srsEasyDays),
    );
  }
}

/// The result of answering a card.
class FsrsReviewResult {
  final CardSchedule schedule;

  /// Time until the card is due again.
  final Duration interval;

  /// Whole days since the previous answer (used in the review log).
  final int elapsedDays;

  const FsrsReviewResult({
    required this.schedule,
    required this.interval,
    required this.elapsedDays,
  });
}

/// FSRS-6 scheduler. A port of py-fsrs 6 (`fsrs.Scheduler.review_card`),
/// plus reps / lapses counting.
class FsrsScheduler {
  FsrsScheduler(this.config, {math.Random? random, this.dayLoad})
    : _random = random ?? math.Random(),
      _decay = -config.params[20],
      _factor = math.pow(0.9, 1 / -config.params[20]).toDouble() - 1;

  final FsrsConfig config;
  final math.Random _random;

  /// Cards already due per day; when set, review intervals of 3+ days land on
  /// a day chosen by the Easy Days load balancer instead of plain fuzz.
  final DayLoad? dayLoad;
  final double _decay;
  final double _factor;

  List<double> get _w => config.params;

  /// Probability (0-1) of recalling the card at [now]; 0 before the first
  /// answer.
  double retrievability(CardSchedule? s, DateTime now) {
    if (s == null || s.lastReview == null || s.stability == null) return 0;
    final elapsed = math.max(0, now.toUtc().difference(s.lastReview!).inDays);
    return math.pow(1 + _factor * elapsed / s.stability!, _decay).toDouble();
  }

  /// Answers [current] (null = new card) with [rating] at [now].
  FsrsReviewResult review(
    CardSchedule? current,
    CardRating rating,
    DateTime now, {
    bool fuzz = true,
  }) {
    now = now.toUtc();
    final card = current ?? CardSchedule.fresh(now);
    final daysSince = card.lastReview == null
        ? null
        : now.difference(card.lastReview!).inDays;
    final sameDay = daysSince != null && daysSince < 1;
    final r = rating.value;

    var state = card.state;
    var step = card.step;
    double stability;
    double difficulty;
    Duration interval;

    switch (card.state) {
      case CardSrsState.review:
        final s = card.stability!;
        final d = card.difficulty!;
        stability = sameDay
            ? _shortTermStability(s, r)
            : _nextStability(d, s, retrievability(card, now), r);
        difficulty = _nextDifficulty(d, r);
        if (rating == CardRating.again) {
          if (config.relearningSteps.isEmpty) {
            interval = _days(_nextInterval(stability));
          } else {
            state = CardSrsState.relearning;
            step = 0;
            interval = config.relearningSteps[0];
          }
        } else {
          interval = _days(_nextInterval(stability));
        }
      default:
        // Learning or relearning.
        final steps = card.state == CardSrsState.relearning
            ? config.relearningSteps
            : config.learningSteps;
        final s = card.stability;
        final d = card.difficulty;
        if (s == null || d == null) {
          stability = _initialStability(r);
          difficulty = _initialDifficulty(r, clamp: true);
        } else if (sameDay) {
          stability = _shortTermStability(s, r);
          difficulty = _nextDifficulty(d, r);
        } else {
          stability = _nextStability(d, s, retrievability(card, now), r);
          difficulty = _nextDifficulty(d, r);
        }
        final curStep = step ?? 0;
        if (steps.isEmpty ||
            (curStep >= steps.length && rating != CardRating.again)) {
          state = CardSrsState.review;
          step = null;
          interval = _days(_nextInterval(stability));
        } else {
          switch (rating) {
            case CardRating.again:
              step = 0;
              interval = steps[0];
            case CardRating.hard:
              if (curStep == 0 && steps.length == 1) {
                interval = steps[0] * 1.5;
              } else if (curStep == 0 && steps.length >= 2) {
                interval = (steps[0] + steps[1]) ~/ 2;
              } else {
                interval = steps[curStep];
              }
            case CardRating.good:
              if (curStep + 1 == steps.length) {
                state = CardSrsState.review;
                step = null;
                interval = _days(_nextInterval(stability));
              } else {
                step = curStep + 1;
                interval = steps[step];
              }
            case CardRating.easy:
              state = CardSrsState.review;
              step = null;
              interval = _days(_nextInterval(stability));
          }
        }
    }

    if (fuzz && state == CardSrsState.review) {
      interval = _placeReview(interval, now);
    }

    final lapse =
        card.state == CardSrsState.review && rating == CardRating.again;
    return FsrsReviewResult(
      schedule: CardSchedule(
        state: state,
        step: step,
        stability: stability,
        difficulty: difficulty,
        due: now.add(interval),
        lastReview: now,
        reps: card.reps + 1,
        lapses: card.lapses + (lapse ? 1 : 0),
      ),
      interval: interval,
      elapsedDays: daysSince == null ? 0 : math.max(0, daysSince),
    );
  }

  /// The review-state card [s] with its due date recomputed from its stability
  /// with this config's retention (no fuzz). Null for cards not in review.
  CardSchedule? rescheduled(CardSchedule s) {
    final stability = s.stability;
    final last = s.lastReview;
    if (s.state != CardSrsState.review || stability == null || last == null) {
      return null;
    }
    return CardSchedule(
      state: s.state,
      step: s.step,
      stability: stability,
      difficulty: s.difficulty,
      due: last.add(Duration(days: _nextInterval(stability))),
      lastReview: last,
      reps: s.reps,
      lapses: s.lapses,
    );
  }

  /// What each button would schedule, without fuzz (for button labels).
  Map<CardRating, Duration> previewIntervals(
    CardSchedule? current,
    DateTime now,
  ) => {
    for (final rating in CardRating.values)
      rating: review(current, rating, now, fuzz: false).interval,
  };

  static Duration _days(int days) => Duration(days: days);

  double _clampStability(double s) => math.max(s, _stabilityMin);

  double _clampDifficulty(double d) => d.clamp(1.0, 10.0).toDouble();

  double _initialStability(int r) => _clampStability(_w[r - 1]);

  double _initialDifficulty(int r, {required bool clamp}) {
    final d = _w[4] - math.exp(_w[5] * (r - 1)) + 1;
    return clamp ? _clampDifficulty(d) : d;
  }

  int _nextInterval(double stability) {
    final raw =
        stability /
        _factor *
        (math.pow(config.desiredRetention, 1 / _decay) - 1);
    final days = _roundHalfEven(raw);
    return days.clamp(1, config.maximumInterval);
  }

  double _shortTermStability(double s, int r) {
    var increase =
        math.exp(_w[17] * (r - 3 + _w[18])) * math.pow(s, -_w[19]).toDouble();
    if (r >= 2) increase = math.max(increase, 1.0);
    return _clampStability(s * increase);
  }

  double _nextDifficulty(double d, int r) {
    final easyInit = _initialDifficulty(4, clamp: false);
    final delta = -(_w[6] * (r - 3));
    final damped = d + (10.0 - d) * delta / 9.0;
    return _clampDifficulty(_w[7] * easyInit + (1 - _w[7]) * damped);
  }

  double _nextStability(double d, double s, double retr, int r) {
    final next = r == 1
        ? _forgetStability(d, s, retr)
        : _recallStability(d, s, retr, r);
    return _clampStability(next);
  }

  double _forgetStability(double d, double s, double retr) {
    final longTerm =
        _w[11] *
        math.pow(d, -_w[12]) *
        (math.pow(s + 1, _w[13]) - 1) *
        math.exp((1 - retr) * _w[14]);
    final shortTerm = s / math.exp(_w[17] * _w[18]);
    return math.min(longTerm.toDouble(), shortTerm);
  }

  double _recallStability(double d, double s, double retr, int r) {
    final hardPenalty = r == 2 ? _w[15] : 1.0;
    final easyBonus = r == 4 ? _w[16] : 1.0;
    return s *
        (1 +
            math.exp(_w[8]) *
                (11 - d) *
                math.pow(s, -_w[9]) *
                (math.exp((1 - retr) * _w[10]) - 1) *
                hardPenalty *
                easyBonus);
  }

  /// Review interval after fuzz and the Easy Days balancer.
  Duration _placeReview(Duration interval, DateTime now) {
    final load = dayLoad;
    final days = interval.inDays;
    if (load == null || days < 3) {
      return config.enableFuzzing ? _fuzz(interval) : interval;
    }
    final (minDays, maxDays) = config.enableFuzzing
        ? _fuzzRange(days)
        : _plainRange(days);
    final picked = pickEasyDueDays(
      now: now,
      minDays: minDays,
      maxDays: maxDays,
      easyDays: config.easyDays,
      load: load,
      random: _random,
    );
    return Duration(days: picked ?? days);
  }

  /// Fuzz window of an interval of [days] (at least 2.5 days).
  (int, int) _fuzzRange(int days) {
    final d = days.toDouble();
    var delta = 1.0;
    for (final (start, end, factor) in const [
      (2.5, 7.0, 0.15),
      (7.0, 20.0, 0.1),
      (20.0, double.infinity, 0.05),
    ]) {
      delta += factor * math.max(math.min(d, end) - start, 0.0);
    }
    var minIvl = _roundHalfEven(d - delta);
    var maxIvl = _roundHalfEven(d + delta);
    minIvl = math.max(2, minIvl);
    maxIvl = math.min(maxIvl, config.maximumInterval);
    minIvl = math.min(minIvl, maxIvl);
    return (minIvl, maxIvl);
  }

  /// Window used when fuzz is off: plus or minus 5%, at least 1 day.
  (int, int) _plainRange(int days) {
    final delta = math.max(1, _roundHalfEven(days * 0.05));
    final minIvl = math.max(1, days - delta);
    final maxIvl = math.max(minIvl, math.min(days + delta, config.maximumInterval));
    return (minIvl, maxIvl);
  }

  Duration _fuzz(Duration interval) {
    final days = interval.inDays;
    if (days < 2.5) return interval;
    final (minIvl, maxIvl) = _fuzzRange(days);
    final fuzzed = (_random.nextDouble() * (maxIvl - minIvl + 1) + minIvl)
        .floor();
    return Duration(days: math.min(fuzzed, config.maximumInterval));
  }

  /// Python's round(): halves go to the even neighbour.
  static int _roundHalfEven(double v) {
    final floor = v.floorToDouble();
    final diff = v - floor;
    if (diff > 0.5) return floor.toInt() + 1;
    if (diff < 0.5) return floor.toInt();
    return floor.toInt().isEven ? floor.toInt() : floor.toInt() + 1;
  }
}
