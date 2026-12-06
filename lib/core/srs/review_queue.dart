import 'dart:math' as math;

import 'package:lingox/core/models/models.dart';

/// Learning cards due within this window are shown early when nothing else
/// is left (Anki's "learn ahead limit").
const Duration kLearnAhead = Duration(minutes: 20);

/// The current review day in local time. A day starts at
/// [AppSettings.srsDayStartHour] (default 4:00, like Anki), so late-night
/// reviews still count for the previous day.
class SrsDay {
  final DateTime start;
  final DateTime end;

  const SrsDay(this.start, this.end);

  factory SrsDay.of(DateTime now, int startHour) {
    final local = now.toLocal();
    final hour = startHour.clamp(0, 23);
    var start = DateTime(local.year, local.month, local.day, hour);
    if (local.isBefore(start)) {
      start = DateTime(local.year, local.month, local.day - 1, hour);
    }
    final end = DateTime(start.year, start.month, start.day + 1, hour);
    return SrsDay(start, end);
  }

  bool contains(DateTime t) => !t.isBefore(start) && t.isBefore(end);
}

/// Today's review session: which cards to show and in what order.
class ReviewQueue {
  /// Learning / relearning cards that are due now (shown first).
  final List<StudyCard> learning;

  /// Review cards due today, oldest due first, within the daily limit.
  final List<StudyCard> review;

  /// New cards to introduce today, within the daily limit.
  final List<StudyCard> fresh;

  /// Answers given today, split by kind (for the daily limits and stats).
  final int newDoneToday;
  final int reviewsDoneToday;
  final int answersToday;

  /// All review cards due today, ignoring the daily limit.
  final int reviewDueTotal;

  /// All cards never reviewed in LingoX.
  final int newTotal;

  /// The next learning card due later (when the queue is empty for now).
  final DateTime? nextLearningDue;

  const ReviewQueue({
    required this.learning,
    required this.review,
    required this.fresh,
    required this.newDoneToday,
    required this.reviewsDoneToday,
    required this.answersToday,
    required this.reviewDueTotal,
    required this.newTotal,
    required this.nextLearningDue,
  });

  int get remaining => learning.length + review.length + fresh.length;

  bool get isEmpty => remaining == 0;

  /// The card to show next: learning, then reviews, then new cards.
  StudyCard? get next => learning.isNotEmpty
      ? learning.first
      : review.isNotEmpty
      ? review.first
      : fresh.isNotEmpty
      ? fresh.first
      : null;

  factory ReviewQueue.build(
    List<StudyCard> cards,
    AppSettings settings,
    DateTime now,
  ) {
    final nowUtc = now.toUtc();
    final day = SrsDay.of(now, settings.srsDayStartHour);
    final dayEndUtc = day.end.toUtc();

    var newDone = 0;
    var reviewsDone = 0;
    var answers = 0;
    final learning = <StudyCard>[];
    final learningSoon = <StudyCard>[];
    final reviews = <StudyCard>[];
    final fresh = <StudyCard>[];
    DateTime? nextLearning;

    for (final card in cards) {
      for (final log in card.reviewLogs) {
        if (!day.contains(log.reviewedAt.toLocal())) continue;
        answers++;
        if (log.stateBefore == CardSrsState.newCard) newDone++;
        if (log.stateBefore == CardSrsState.review) reviewsDone++;
      }
      final s = card.srs;
      if (s == null) {
        fresh.add(card);
      } else if (s.state == CardSrsState.review) {
        if (s.due.isBefore(dayEndUtc)) reviews.add(card);
      } else if (!s.due.isAfter(nowUtc)) {
        learning.add(card);
      } else if (s.due.isBefore(dayEndUtc)) {
        if (!s.due.isAfter(nowUtc.add(kLearnAhead))) learningSoon.add(card);
        if (nextLearning == null || s.due.isBefore(nextLearning)) {
          nextLearning = s.due;
        }
      }
    }

    int byDue(StudyCard a, StudyCard b) => a.srs!.due.compareTo(b.srs!.due);
    learning.sort(byDue);
    learningSoon.sort(byDue);
    reviews.sort(byDue);

    switch (settings.srsNewOrder) {
      case 'newest':
        fresh.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case 'random':
        fresh.sort((a, b) => a.id.compareTo(b.id));
        fresh.shuffle(math.Random(day.start.millisecondsSinceEpoch));
      default:
        fresh.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }

    final reviewLeft = math.max(0, settings.srsReviewsPerDay - reviewsDone);
    final newLeft = math.max(0, settings.srsNewPerDay - newDone);
    final limitedReviews = reviews.take(reviewLeft).toList();
    final limitedFresh = fresh.take(newLeft).toList();

    // Nothing else to do: pull in learning cards that are due very soon.
    final showSoon =
        learning.isEmpty && limitedReviews.isEmpty && limitedFresh.isEmpty;

    return ReviewQueue(
      learning: showSoon ? learningSoon : learning,
      review: limitedReviews,
      fresh: limitedFresh,
      newDoneToday: newDone,
      reviewsDoneToday: reviewsDone,
      answersToday: answers,
      reviewDueTotal: reviews.length,
      newTotal: fresh.length,
      nextLearningDue: showSoon && learningSoon.isNotEmpty
          ? null
          : nextLearning,
    );
  }
}
