// Progress builders for the practice tests: a learner's familiarity is set by
// the FSRS stability (fuzzy below 7 days, familiar below 21).

import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/practice/practice_progress.dart';

/// Progress for [id] with a schedule due now (so the queue picks it up) and
/// the given stability. [correct] answers are counted, the last one right.
PracticeProgress practiceProgressAt(
  String id, {
  required double stability,
  int correct = 1,
  int wrong = 0,
  String? lastResult = 'right',
}) => PracticeProgress(
  itemId: id,
  schedule: CardSchedule(
    state: CardSrsState.review,
    step: null,
    stability: stability,
    difficulty: 5,
    due: DateTime.now().subtract(const Duration(hours: 1)),
    lastReview: DateTime.now().subtract(const Duration(days: 2)),
    reps: 2,
    lapses: 0,
  ),
  correct: correct,
  wrong: wrong,
  lastResult: lastResult,
  introducedAt: DateTime.now().subtract(const Duration(days: 3)).toIso8601String(),
);

/// Fuzzy (模糊): stability 3.
PracticeProgress fuzzyProgress(String id, {int correct = 1}) =>
    practiceProgressAt(id, stability: 3, correct: correct);

/// Familiar (熟悉): stability 10, no answer yet (attempts 0, so n = 0).
PracticeProgress familiarProgress(String id) => practiceProgressAt(
  id,
  stability: 10,
  correct: 0,
  lastResult: null,
);
