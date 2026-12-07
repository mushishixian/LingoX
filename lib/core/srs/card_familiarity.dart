// Familiarity groups for StudyCards, derived from their FSRS schedule.
// Used by the 卡片整理 stat tiles and filter.

import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/practice/practice_progress.dart';

/// Familiarity group of one card.
enum CardFamiliarity {
  /// 陌生: never reviewed, or forgotten and in relearning.
  unfamiliar('陌生'),

  /// 学习中: in learning, or reviewed with stability below the mastery
  /// threshold.
  learning('学习中'),

  /// 掌握: review state with stability at or above the mastery threshold.
  mastered('掌握');

  final String labelZh;
  const CardFamiliarity(this.labelZh);
}

/// Groups [c] by its FSRS schedule.
///
/// - no schedule, or [CardSrsState.newCard], or [CardSrsState.relearning]
///   (the last answer was Again) -> [CardFamiliarity.unfamiliar];
/// - [CardSrsState.learning], or review with stability below
///   [kPracticeMasteredStability] days -> [CardFamiliarity.learning];
/// - review with stability at or above [kPracticeMasteredStability] days
///   -> [CardFamiliarity.mastered].
///
/// A review-state card without a stability value counts as 0 days.
CardFamiliarity cardFamiliarity(StudyCard c) {
  final schedule = c.srs;
  if (schedule == null) return CardFamiliarity.unfamiliar;
  switch (schedule.state) {
    case CardSrsState.newCard:
    case CardSrsState.relearning:
      return CardFamiliarity.unfamiliar;
    case CardSrsState.learning:
      return CardFamiliarity.learning;
    case CardSrsState.review:
      final stability = schedule.stability ?? 0;
      return stability >= kPracticeMasteredStability
          ? CardFamiliarity.mastered
          : CardFamiliarity.learning;
    default:
      return CardFamiliarity.unfamiliar;
  }
}
