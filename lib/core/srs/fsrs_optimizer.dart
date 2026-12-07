// FSRS parameter optimizer (Anki's "Optimize" button), pure Dart.
//
// The forward pass below re-states the memory formulas of fsrs.dart
// (FsrsScheduler._nextStability, _nextDifficulty, _shortTermStability,
// _initialDifficulty, retrievability) on [Dual] numbers, so gradients come
// out exact by forward-mode automatic differentiation. If a formula changes in
// fsrs.dart, change it here too; the forward-pass test in
// test/srs/fsrs_optimizer_test.dart compares both implementations.
//
// Training follows fsrs-rs: one training item per review after the first one
// (label = recall, t = whole study days since the previous review), loss =
// binary cross-entropy plus an L2 pull toward the defaults, Adam, cosine decay.

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/srs/fsrs.dart';

/// Number of FSRS-6 parameters.
const int kFsrsParamCount = 21;

/// Fewer training items than this: the optimizer refuses to run.
const int kFsrsOptimizeMinItems = 32;

/// Fewer items than this: only the initial stabilities (w0-w3) are fitted.
const int kFsrsOptimizeFullItems = 400;

/// Items per Adam step (whole cards are added until a batch reaches this).
const int kFsrsOptimizeBatchItems = 512;

const int kFsrsOptimizeEpochs = 5;
const double kFsrsOptimizeLearningRate = 0.04;

/// Weight of the L2 pull toward the defaults. The penalty added to the mean
/// BCE is `kFsrsOptimizeL2 / itemCount * sum((w - default)^2)`, so it matters
/// for small histories and fades as data grows.
const double kFsrsOptimizeL2 = 1.0;

/// Seed for the card shuffle; the same history always trains the same way.
const int kFsrsOptimizeSeed = 42;

/// Valid (lower, upper) bound of each FSRS-6 parameter, from fsrs-rs. Keep in
/// sync with `_lowerBounds` / `_upperBounds` in fsrs.dart.
const List<(double, double)> kFsrsParamBounds = [
  (0.001, 100.0), (0.001, 100.0), (0.001, 100.0), (0.001, 100.0), //
  (1.0, 10.0), (0.001, 4.0), (0.001, 4.0), (0.001, 0.75), //
  (0.0, 4.5), (0.0, 0.8), (0.001, 3.5), (0.001, 5.0), //
  (0.001, 0.25), (0.001, 0.9), (0.0, 4.0), (0.0, 1.0), //
  (1.0, 6.0), (0.0, 2.0), (0.0, 2.0), (0.0, 0.8), (0.1, 0.8),
];

/// One logged review as plain data, so it can be sent to an isolate.
class FsrsReviewRecord {
  const FsrsReviewRecord({
    required this.epochMs,
    required this.rating,
    required this.stateBefore,
  });

  factory FsrsReviewRecord.fromLog(CardReviewLog log) => FsrsReviewRecord(
    epochMs: log.reviewedAt.millisecondsSinceEpoch,
    rating: log.rating.value,
    stateBefore: log.stateBefore,
  );

  final int epochMs;

  /// 1 (Again) to 4 (Easy).
  final int rating;
  final int stateBefore;
}

/// Input of one optimization run. Plain data only (sent to the isolate).
class FsrsOptimizeRequest {
  const FsrsOptimizeRequest({
    required this.cards,
    required this.currentParams,
    this.dayStartHour = 4,
    this.ignoreBefore,
    this.seed = kFsrsOptimizeSeed,
  });

  /// Review logs per card, in any order.
  final List<List<FsrsReviewRecord>> cards;

  /// The parameters in use now (21 values).
  final List<double> currentParams;

  /// Local hour when a review day starts (see SrsDay).
  final int dayStartHour;

  /// ISO date `YYYY-MM-DD`. Reviews on earlier study days are not training
  /// items or evaluation points; they still shape each card's memory state.
  /// Null or unparsable means no cut-off.
  final String? ignoreBefore;

  final int seed;
}

/// Log loss and binned RMSE of one parameter set.
class FsrsEvaluation {
  const FsrsEvaluation({
    required this.logLoss,
    required this.rmse,
    required this.itemCount,
  });

  /// Mean binary cross-entropy (lower is better).
  final double logLoss;

  /// Calibration RMSE over 20 predicted-recall bins (lower is better).
  final double rmse;
  final int itemCount;
}

enum FsrsOptimizeMode {
  /// Too few items; nothing was computed.
  refused,

  /// w0-w3 fitted; the other parameters kept.
  pretrain,

  /// w0-w3 fitted, then all 21 parameters trained.
  full,
}

/// Outcome of an optimization run.
class FsrsOptimizeResult {
  const FsrsOptimizeResult({
    required this.mode,
    required this.params,
    required this.improved,
    required this.cancelled,
    required this.itemCount,
    required this.cardCount,
    required this.skippedCards,
    this.before,
    this.after,
  });

  final FsrsOptimizeMode mode;

  /// The new parameters (4 decimals), or the current ones when the new set
  /// does not lower the log loss or when the run was refused or cancelled.
  final List<double> params;

  /// Whether [params] are new (the log loss went down).
  final bool improved;
  final bool cancelled;

  /// Training items (reviews after the first one, at least one study day
  /// after the previous review, not before the cut-off).
  final int itemCount;

  /// Cards that contributed at least one review.
  final int cardCount;

  /// Cards whose first log is not a new-card review (e.g. imported mid-history
  /// or truncated to the last logs kept), so their state is unknown.
  final int skippedCards;

  /// Evaluation with the current parameters (null when refused).
  final FsrsEvaluation? before;

  /// Evaluation with the new parameters (equals [before] when not improved).
  final FsrsEvaluation? after;
}

/// A reference to a running optimization.
abstract interface class FsrsOptimizerJob {
  /// Reports `(epoch, totalEpochs)` at the start of each training epoch.
  Stream<(int, int)> get progress;

  /// Stops the run after the current batch.
  void cancel();

  /// The result; a cancelled run completes with `cancelled: true`.
  Future<FsrsOptimizeResult> get result;
}

/// Starts [request] in a background isolate.
FsrsOptimizerJob startFsrsOptimizer(FsrsOptimizeRequest request) =>
    _IsolateOptimizerJob(request);

/// Runs the optimizer in the current isolate. Yields to the event loop after
/// each batch, so [isCancelled] can be set by other code in the same isolate.
Future<FsrsOptimizeResult> optimizeFsrsParams(
  FsrsOptimizeRequest request, {
  void Function(int epoch, int totalEpochs)? onProgress,
  bool Function()? isCancelled,
}) async {
  if (request.currentParams.length != kFsrsParamCount) {
    throw ArgumentError('需要 21 个 FSRS 参数');
  }
  final data = _FsrsDataset.build(request);
  final current = List<double>.of(request.currentParams);
  if (data.itemCount < kFsrsOptimizeMinItems) {
    return FsrsOptimizeResult(
      mode: FsrsOptimizeMode.refused,
      params: current,
      improved: false,
      cancelled: false,
      itemCount: data.itemCount,
      cardCount: data.seqs.length,
      skippedCards: data.skippedCards,
    );
  }

  final before = _evaluateDataset(data, current);
  final mode = data.itemCount < kFsrsOptimizeFullItems
      ? FsrsOptimizeMode.pretrain
      : FsrsOptimizeMode.full;

  var w = _pretrainStabilities(data, current);
  if (mode == FsrsOptimizeMode.full) {
    final trained = await _trainAdam(
      data,
      w,
      seed: request.seed,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    if (trained == null) {
      return FsrsOptimizeResult(
        mode: mode,
        params: current,
        improved: false,
        cancelled: true,
        itemCount: data.itemCount,
        cardCount: data.seqs.length,
        skippedCards: data.skippedCards,
        before: before,
      );
    }
    w = trained;
  }

  final rounded = [
    for (var i = 0; i < kFsrsParamCount; i++)
      _clampToBounds(i, (w[i] * 10000).roundToDouble() / 10000),
  ];
  final after = _evaluateDataset(data, rounded);
  final improved = after.logLoss < before.logLoss;
  return FsrsOptimizeResult(
    mode: mode,
    params: improved ? rounded : current,
    improved: improved,
    cancelled: false,
    itemCount: data.itemCount,
    cardCount: data.seqs.length,
    skippedCards: data.skippedCards,
    before: before,
    after: improved ? after : before,
  );
}

/// Log loss and RMSE of [params] over the training items of [cards] (same
/// items the optimizer trains on).
FsrsEvaluation evaluateFsrsParams(
  List<List<FsrsReviewRecord>> cards,
  List<double> params, {
  int dayStartHour = 4,
  String? ignoreBefore,
}) {
  final data = _FsrsDataset.build(
    FsrsOptimizeRequest(
      cards: cards,
      currentParams: params,
      dayStartHour: dayStartHour,
      ignoreBefore: ignoreBefore,
    ),
  );
  return _evaluateDataset(data, params);
}

/// Replays one card's logs with [params] and returns the stability and
/// difficulty after each review (same rules as the training pass; no fuzz).
/// Used to check the forward pass against FsrsScheduler.
List<(double, double)> replayFsrsMemory(
  List<FsrsReviewRecord> logs,
  List<double> params, {
  int dayStartHour = 4,
}) {
  final data = _FsrsDataset.build(
    FsrsOptimizeRequest(
      cards: [logs],
      currentParams: params,
      dayStartHour: dayStartHour,
    ),
  );
  final out = <(double, double)>[];
  if (data.seqs.isEmpty) return out;
  final w = [for (final p in params) _c(p)];
  _replay(data.seqs.single, w, _curveOf(w), trace: out);
  return out;
}

/// Training loss (mean BCE plus the L2 term) and its gradient at
/// `request.currentParams`, over all items at once. For checks and tests; the
/// optimizer itself uses mini-batches.
(double, List<double>) fsrsLossAndGradient(
  FsrsOptimizeRequest request, {
  double l2 = kFsrsOptimizeL2,
}) {
  final data = _FsrsDataset.build(request);
  final n = math.max(1, data.itemCount);
  final params = request.currentParams;
  final w = [
    for (var i = 0; i < kFsrsParamCount; i++) Dual.param(params[i], i),
  ];
  final curve = _curveOf(w);
  var loss = _c(0);
  for (final seq in data.seqs) {
    loss = loss + _replay(seq, w, curve);
  }
  final grad = List<double>.generate(
    kFsrsParamCount,
    (i) => (loss.g?[i] ?? 0) / n,
  );
  var value = loss.v / n;
  for (var i = 0; i < kFsrsParamCount; i++) {
    final dev = params[i] - kFsrsDefaultParams[i];
    value += l2 / n * dev * dev;
    grad[i] += 2 * l2 / n * dev;
  }
  return (value, grad);
}

// ---------------------------------------------------------------------------
// Dual numbers: a value plus a gradient over the 21 parameters.

/// A number with its gradient with respect to the 21 FSRS parameters. A null
/// gradient means zero (a constant), which keeps forward-only evaluation cheap.
final class Dual {
  const Dual._(this.v, this.g);

  factory Dual.constant(double v) => Dual._(v, null);

  /// Parameter [index] at value [v] (its gradient is the unit vector).
  factory Dual.param(double v, int index) {
    final g = Float64List(kFsrsParamCount);
    g[index] = 1;
    return Dual._(v, g);
  }

  final double v;
  final Float64List? g;

  Dual operator +(Dual o) => Dual._(v + o.v, _comb(g, 1, o.g, 1));
  Dual operator -(Dual o) => Dual._(v - o.v, _comb(g, 1, o.g, -1));
  Dual operator *(Dual o) => Dual._(v * o.v, _comb(g, o.v, o.g, v));
  Dual operator /(Dual o) =>
      Dual._(v / o.v, _comb(g, 1 / o.v, o.g, -v / (o.v * o.v)));
  Dual operator -() => Dual._(-v, _comb(g, -1, null, 0));

  Dual exp() {
    final e = math.exp(v);
    return Dual._(e, _comb(g, e, null, 0));
  }

  Dual ln() => Dual._(math.log(v), _comb(g, 1 / v, null, 0));

  /// `this` raised to [e]; [this] must be positive.
  Dual pow(Dual e) {
    final r = math.pow(v, e.v).toDouble();
    return Dual._(r, _comb(g, e.v * r / v, e.g, r * math.log(v)));
  }

  /// Clamped to [lo, hi]; the gradient is zero outside the range.
  Dual clampTo(double lo, double hi) {
    if (v < lo) return Dual.constant(lo);
    if (v > hi) return Dual.constant(hi);
    return this;
  }

  /// The larger of the two; on a tie, this one's gradient.
  Dual maxWith(Dual o) => v >= o.v ? this : o;

  /// The smaller of the two; on a tie, this one's gradient.
  Dual minWith(Dual o) => v <= o.v ? this : o;
}

Dual _c(num x) => Dual.constant(x.toDouble());

Float64List? _comb(Float64List? a, double ka, Float64List? b, double kb) {
  if (a == null && b == null) return null;
  final out = Float64List(kFsrsParamCount);
  if (a != null) {
    for (var i = 0; i < kFsrsParamCount; i++) {
      out[i] += ka * a[i];
    }
  }
  if (b != null) {
    for (var i = 0; i < kFsrsParamCount; i++) {
      out[i] += kb * b[i];
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// FSRS-6 formulas on Dual numbers (mirrors fsrs.dart).

/// Forgetting-curve constants: decay = -w20, factor = 0.9^(1/decay) - 1.
class _Curve {
  const _Curve(this.decay, this.factor);
  final Dual decay;
  final Dual factor;
}

_Curve _curveOf(List<Dual> w) {
  final decay = -w[20];
  final factor = _c(0.9).pow(_c(1) / decay) - _c(1);
  return _Curve(decay, factor);
}

/// fsrs.dart: retrievability(), with [elapsed] days.
Dual _retrievability(_Curve curve, double elapsed, Dual s) =>
    (_c(1) + curve.factor * _c(elapsed) / s).pow(curve.decay);

Dual _clampStability(Dual s) => s.maxWith(_c(0.001));

/// fsrs.dart: _initialDifficulty(r, clamp: clamp).
Dual _initialDifficulty(List<Dual> w, int r, {required bool clamp}) {
  final d = w[4] - (w[5] * _c(r - 1)).exp() + _c(1);
  return clamp ? d.clampTo(1, 10) : d;
}

/// fsrs.dart: _shortTermStability.
Dual _shortTermStability(List<Dual> w, Dual s, int r) {
  var increase = (w[17] * (_c(r - 3) + w[18])).exp() * s.pow(-w[19]);
  if (r >= 2) increase = increase.maxWith(_c(1));
  return _clampStability(s * increase);
}

/// fsrs.dart: _nextDifficulty.
Dual _nextDifficulty(List<Dual> w, Dual d, int r) {
  final easyInit = _initialDifficulty(w, 4, clamp: false);
  final delta = -(w[6] * _c(r - 3));
  final damped = d + (_c(10) - d) * delta / _c(9);
  return (w[7] * easyInit + (_c(1) - w[7]) * damped).clampTo(1, 10);
}

/// fsrs.dart: _nextStability (with the forget or recall branch).
Dual _nextStability(List<Dual> w, Dual d, Dual s, Dual retr, int r) {
  final next = r == 1
      ? _forgetStability(w, d, s, retr)
      : _recallStability(w, d, s, retr, r);
  return _clampStability(next);
}

Dual _forgetStability(List<Dual> w, Dual d, Dual s, Dual retr) {
  final longTerm =
      w[11] *
      d.pow(-w[12]) *
      ((s + _c(1)).pow(w[13]) - _c(1)) *
      ((_c(1) - retr) * w[14]).exp();
  final shortTerm = s / (w[17] * w[18]).exp();
  return longTerm.minWith(shortTerm);
}

Dual _recallStability(List<Dual> w, Dual d, Dual s, Dual retr, int r) {
  final hardPenalty = r == 2 ? w[15] : _c(1);
  final easyBonus = r == 4 ? w[16] : _c(1);
  return s *
      (_c(1) +
          w[8].exp() *
              (_c(11) - d) *
              s.pow(-w[9]) *
              (((_c(1) - retr) * w[10]).exp() - _c(1)) *
              hardPenalty *
              easyBonus);
}

/// Binary cross-entropy of predicted recall [p] against label [recalled].
Dual _bce(Dual p0, bool recalled) {
  final p = p0.clampTo(1e-9, 1 - 1e-9);
  return recalled ? -(p.ln()) : -((_c(1) - p).ln());
}

// ---------------------------------------------------------------------------
// Training data.

/// Study-day index (days since 1970-01-01 of the local date, where a day
/// starts at [startHour]) of an epoch time.
int _studyDay(int epochMs, int startHour) {
  final local = DateTime.fromMillisecondsSinceEpoch(
    epochMs,
  ).toLocal().subtract(Duration(hours: startHour.clamp(0, 23)));
  return DateTime.utc(local.year, local.month, local.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

int? _ignoreBeforeDay(String? iso) {
  if (iso == null || iso.trim().isEmpty) return null;
  final d = DateTime.tryParse(iso.trim());
  if (d == null) return null;
  return DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

/// One card's reviews, sorted by time.
class _Seq {
  _Seq(this.ratings, this.days, this.isItem);

  /// Rating (1-4) of each review.
  final List<int> ratings;

  /// Study-day index of each review.
  final List<int> days;

  /// Whether review i is a training item (i >= 1, one or more days after the
  /// previous review, and not before the cut-off).
  final List<bool> isItem;

  int get items => isItem.where((b) => b).length;
}

class _FsrsDataset {
  _FsrsDataset(this.seqs, this.skippedCards, this.itemCount, this.firstPoints);

  /// Cards with a known start (first log is a new-card review).
  final List<_Seq> seqs;
  final int skippedCards;
  final int itemCount;

  /// Per first rating (index 0-3): (days to the next review, recalled).
  final List<List<(int, bool)>> firstPoints;

  factory _FsrsDataset.build(FsrsOptimizeRequest request) {
    final ignoreDay = _ignoreBeforeDay(request.ignoreBefore);
    final seqs = <_Seq>[];
    final firstPoints = [for (var r = 0; r < 4; r++) <(int, bool)>[]];
    var skipped = 0;
    var items = 0;
    for (final cardLogs in request.cards) {
      if (cardLogs.isEmpty) continue;
      final logs = [...cardLogs]
        ..sort((a, b) => a.epochMs.compareTo(b.epochMs));
      if (logs.first.stateBefore != CardSrsState.newCard) {
        skipped++;
        continue;
      }
      final days = [
        for (final l in logs) _studyDay(l.epochMs, request.dayStartHour),
      ];
      final isItem = [
        for (var i = 0; i < logs.length; i++)
          i >= 1 &&
              days[i] - days[i - 1] >= 1 &&
              (ignoreDay == null || days[i] >= ignoreDay),
      ];
      final seq = _Seq([for (final l in logs) l.rating], days, isItem);
      items += seq.items;
      if (logs.length > 1 && isItem[1]) {
        firstPoints[logs.first.rating - 1].add((
          days[1] - days[0],
          logs[1].rating > 1,
        ));
      }
      seqs.add(seq);
    }
    return _FsrsDataset(seqs, skipped, items, firstPoints);
  }
}

/// Replays one card. Returns the summed BCE of its items as a Dual.
/// [onItem] gets each item's predicted recall; [trace] gets (stability,
/// difficulty) after each review.
Dual _replay(
  _Seq seq,
  List<Dual> w,
  _Curve curve, {
  void Function(Dual p, bool recalled)? onItem,
  List<(double, double)>? trace,
}) {
  Dual s = _clampStability(w[seq.ratings[0] - 1]);
  Dual d = _initialDifficulty(w, seq.ratings[0], clamp: true);
  trace?.add((s.v, d.v));
  var loss = _c(0);
  for (var i = 1; i < seq.ratings.length; i++) {
    final r = seq.ratings[i];
    final t = seq.days[i] - seq.days[i - 1];
    final Dual nextS;
    if (t == 0) {
      nextS = _shortTermStability(w, s, r);
    } else {
      final retr = _retrievability(curve, t.toDouble(), s);
      if (seq.isItem[i]) {
        final recalled = r > 1;
        onItem?.call(retr, recalled);
        loss = loss + _bce(retr, recalled);
      }
      nextS = _nextStability(w, d, s, retr, r);
    }
    d = _nextDifficulty(w, d, r);
    s = nextS;
    trace?.add((s.v, d.v));
  }
  return loss;
}

FsrsEvaluation _evaluateDataset(_FsrsDataset data, List<double> params) {
  final w = [for (final p in params) _c(p)];
  final curve = _curveOf(w);
  final preds = <double>[];
  final labels = <bool>[];
  for (final seq in data.seqs) {
    _replay(
      seq,
      w,
      curve,
      onItem: (p, y) {
        preds.add(p.v);
        labels.add(y);
      },
    );
  }
  final n = preds.length;
  if (n == 0) return const FsrsEvaluation(logLoss: 0, rmse: 0, itemCount: 0);

  var logLoss = 0.0;
  const bins = 20;
  final binCount = List<int>.filled(bins, 0);
  final binPred = List<double>.filled(bins, 0);
  final binTrue = List<double>.filled(bins, 0);
  for (var i = 0; i < n; i++) {
    final p = preds[i];
    final y = labels[i];
    logLoss += _bce(Dual.constant(p), y).v;
    final b = math.min((p * bins).floor(), bins - 1);
    binCount[b]++;
    binPred[b] += p;
    if (y) binTrue[b] += 1;
  }
  // RMSE over bins: sqrt(sum_b n_b * (mean_true_b - mean_pred_b)^2 / N).
  var sq = 0.0;
  for (var b = 0; b < bins; b++) {
    if (binCount[b] == 0) continue;
    final gap = binTrue[b] / binCount[b] - binPred[b] / binCount[b];
    sq += binCount[b] * gap * gap;
  }
  return FsrsEvaluation(
    logLoss: logLoss / n,
    rmse: math.sqrt(sq / n),
    itemCount: n,
  );
}

double _clampToBounds(int i, double v) {
  final (lo, hi) = kFsrsParamBounds[i];
  return v < lo ? lo : (v > hi ? hi : v);
}

// ---------------------------------------------------------------------------
// Pretraining (w0-w3) and full training (Adam).

/// Fits the initial stability of each first rating to the recall of the
/// second review (fsrs-rs "pretrain"). Ratings with fewer than 8 points keep
/// the FSRS default.
List<double> _pretrainStabilities(_FsrsDataset data, List<double> current) {
  final out = List<double>.of(current);
  final curve = _curveOf([for (final p in current) _c(p)]);
  for (var r = 0; r < 4; r++) {
    final pts = data.firstPoints[r];
    if (pts.length < 8) {
      out[r] = kFsrsDefaultParams[r];
      continue;
    }
    out[r] = _fitInitialStability(pts, curve);
  }
  return out;
}

/// Minimises the BCE over S in log space: a coarse grid, then golden-section
/// search around the best grid point.
double _fitInitialStability(List<(int, bool)> pts, _Curve curve) {
  double loss(double logS) {
    final s = _c(math.exp(logS));
    var sum = 0.0;
    for (final (t, y) in pts) {
      sum += _bce(_retrievability(curve, t.toDouble(), s), y).v;
    }
    return sum;
  }

  final (lo, hi) = kFsrsParamBounds[0];
  final a0 = math.log(lo), b0 = math.log(hi);
  const grid = 200;
  final step = (b0 - a0) / (grid - 1);
  var best = 0;
  var bestLoss = double.infinity;
  for (var i = 0; i < grid; i++) {
    final l = loss(a0 + i * step);
    if (l < bestLoss) {
      bestLoss = l;
      best = i;
    }
  }
  var a = a0 + math.max(best - 1, 0) * step;
  var b = a0 + math.min(best + 1, grid - 1) * step;
  const phi = 0.6180339887498949;
  for (var k = 0; k < 40; k++) {
    final c = b - phi * (b - a);
    final d = a + phi * (b - a);
    if (loss(c) < loss(d)) {
      b = d;
    } else {
      a = c;
    }
  }
  return _clampToBounds(0, math.exp((a + b) / 2));
}

/// Adam over the 21 parameters, starting from [start]. Returns null when
/// cancelled.
Future<List<double>?> _trainAdam(
  _FsrsDataset data,
  List<double> start, {
  required int seed,
  void Function(int epoch, int totalEpochs)? onProgress,
  bool Function()? isCancelled,
}) async {
  const beta1 = 0.9, beta2 = 0.999, eps = 1e-8;
  final defaults = kFsrsDefaultParams;
  final rnd = math.Random(seed);
  final w = List<double>.of(start);
  final m = Float64List(kFsrsParamCount);
  final v = Float64List(kFsrsParamCount);
  final n = data.itemCount;
  final batchesPerEpoch = math.max(1, (n / kFsrsOptimizeBatchItems).ceil());
  final totalSteps = kFsrsOptimizeEpochs * batchesPerEpoch;
  final order = List<int>.generate(data.seqs.length, (i) => i);
  var step = 0;

  for (var epoch = 0; epoch < kFsrsOptimizeEpochs; epoch++) {
    onProgress?.call(epoch + 1, kFsrsOptimizeEpochs);
    order.shuffle(rnd);
    var pos = 0;
    while (pos < order.length) {
      var end = pos;
      var batchItems = 0;
      while (end < order.length && batchItems < kFsrsOptimizeBatchItems) {
        batchItems += data.seqs[order[end]].items;
        end++;
      }
      final batch = order.sublist(pos, end);
      pos = end;
      if (batchItems == 0) continue;

      final wd = [
        for (var i = 0; i < kFsrsParamCount; i++) Dual.param(w[i], i),
      ];
      final curve = _curveOf(wd);
      final grad = Float64List(kFsrsParamCount);
      for (final idx in batch) {
        final g = _replay(data.seqs[idx], wd, curve).g;
        if (g == null) continue;
        for (var i = 0; i < kFsrsParamCount; i++) {
          grad[i] += g[i];
        }
      }
      final penaltyScale = kFsrsOptimizeL2 / n;
      for (var i = 0; i < kFsrsParamCount; i++) {
        grad[i] = grad[i] / batchItems + 2 * penaltyScale * (w[i] - defaults[i]);
      }

      step++;
      final progress = math.min(step, totalSteps) / totalSteps;
      final lr =
          kFsrsOptimizeLearningRate * 0.5 * (1 + math.cos(math.pi * progress));
      final bc1 = 1 - math.pow(beta1, step);
      final bc2 = 1 - math.pow(beta2, step);
      for (var i = 0; i < kFsrsParamCount; i++) {
        final gi = grad[i];
        m[i] = beta1 * m[i] + (1 - beta1) * gi;
        v[i] = beta2 * v[i] + (1 - beta2) * gi * gi;
        final mHat = m[i] / bc1;
        final vHat = v[i] / bc2;
        w[i] = _clampToBounds(i, w[i] - lr * mHat / (math.sqrt(vHat) + eps));
      }

      await Future<void>.delayed(Duration.zero);
      if (isCancelled?.call() ?? false) return null;
    }
  }
  return w;
}

// ---------------------------------------------------------------------------
// Isolate plumbing.

class _JobStart {
  const _JobStart(this.request, this.events);
  final FsrsOptimizeRequest request;
  final SendPort events;
}

Future<void> _fsrsOptimizerIsolateMain(_JobStart start) async {
  final commands = ReceivePort();
  var cancelled = false;
  commands.listen((_) => cancelled = true);
  start.events.send(commands.sendPort);
  final result = await optimizeFsrsParams(
    start.request,
    onProgress: (epoch, total) => start.events.send(<int>[epoch, total]),
    isCancelled: () => cancelled,
  );
  start.events.send(result);
  commands.close();
}

class _IsolateOptimizerJob implements FsrsOptimizerJob {
  _IsolateOptimizerJob(FsrsOptimizeRequest request) {
    _events = ReceivePort();
    _errors = ReceivePort();
    _progress = StreamController<(int, int)>.broadcast();
    _events.listen(_onMessage);
    // Errors arrive as [message, stack]. An exit notice (null) is checked
    // after a short delay, since the result message may still be in flight.
    _errors.listen((dynamic e) {
      if (_done.isCompleted) return;
      if (e is List) {
        _fail(StateError('参数优化出错：${e.first}'));
      } else {
        Future<void>.delayed(const Duration(milliseconds: 200), () {
          _fail(StateError('参数优化进程已退出'));
        });
      }
    });
    Isolate.spawn(
      _fsrsOptimizerIsolateMain,
      _JobStart(request, _events.sendPort),
      onError: _errors.sendPort,
      onExit: _errors.sendPort,
    ).then<void>((_) {}, onError: (Object e) => _fail(e));
  }

  late final ReceivePort _events;
  late final ReceivePort _errors;
  late final StreamController<(int, int)> _progress;
  final _done = Completer<FsrsOptimizeResult>();
  SendPort? _commands;
  bool _cancelRequested = false;

  void _onMessage(dynamic msg) {
    if (msg is SendPort) {
      _commands = msg;
      if (_cancelRequested) msg.send('cancel');
    } else if (msg is FsrsOptimizeResult) {
      if (!_done.isCompleted) _done.complete(msg);
      _shutdown();
    } else if (msg is List<int>) {
      _progress.add((msg[0], msg[1]));
    }
  }

  void _fail(Object error) {
    if (!_done.isCompleted) _done.completeError(error);
    _shutdown();
  }

  void _shutdown() {
    _events.close();
    _errors.close();
    if (!_progress.isClosed) _progress.close();
  }

  @override
  Stream<(int, int)> get progress => _progress.stream;

  @override
  void cancel() {
    _cancelRequested = true;
    _commands?.send('cancel');
  }

  @override
  Future<FsrsOptimizeResult> get result => _done.future;
}
