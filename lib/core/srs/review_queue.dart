import 'dart:math' as math;

import 'package:lingox/core/cards/listening_card.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/fsrs.dart';

/// Scopes of the 卡片复习 session: 'all', or the card kind group. 'other'
/// holds grammar, confusable, irregular and other cards.
const List<String> kReviewScopes = ['all', 'word', 'phrase', 'sentence', 'other'];

String reviewScopeLabel(String scope) => switch (scope) {
  'word' => '单词',
  'phrase' => '短语',
  'sentence' => '句子',
  'other' => '其他',
  _ => '全部',
};

/// The scope group a card kind belongs to (see [kReviewScopes]).
String reviewScopeOfKind(String kind) => switch (kind) {
  'word' || 'phrase' || 'sentence' => kind,
  _ => 'other',
};

/// Whether [card] is in [scope]. Uses the card's effective kind.
bool cardInReviewScope(StudyCard card, String scope) =>
    scope == 'all' || reviewScopeOfKind(card.effectiveKind) == scope;

/// Due count of every scope (the session size under [settings]'s limits),
/// keyed by scope id.
Map<String, int> reviewScopeDueCounts(
  List<StudyCard> cards,
  AppSettings settings,
  DateTime now,
) => {
  for (final scope in kReviewScopes)
    scope: ReviewQueue.build(cards, settings, now, scope: scope).remaining,
};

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

  /// Review cards due today, within the daily limit, in review sort order.
  final List<StudyCard> review;

  /// New cards to introduce today, within the daily limit.
  final List<StudyCard> fresh;

  /// The whole session in the order it is shown: [learning], then reviews and
  /// new cards merged by [AppSettings.srsNewReviewMix].
  final List<StudyCard> order;

  /// Answers given today, split by kind (for the daily limits and stats).
  final int newDoneToday;
  final int reviewsDoneToday;
  final int answersToday;

  /// All review cards due today, ignoring the daily limit.
  final int reviewDueTotal;

  /// All cards never reviewed in LingoX (suspended cards excluded).
  final int newTotal;

  /// The next learning card due later (when the queue is empty for now).
  final DateTime? nextLearningDue;

  const ReviewQueue({
    required this.learning,
    required this.review,
    required this.fresh,
    required this.order,
    required this.newDoneToday,
    required this.reviewsDoneToday,
    required this.answersToday,
    required this.reviewDueTotal,
    required this.newTotal,
    required this.nextLearningDue,
  });

  int get remaining => learning.length + review.length + fresh.length;

  bool get isEmpty => remaining == 0;

  /// The card to show next.
  StudyCard? get next => order.isEmpty ? null : order.first;

  /// The session for [scope] (see [kReviewScopes]). The scope only filters
  /// which cards take part: daily new and review limits count the answers
  /// and budgets of those cards only, and schedules are not changed.
  factory ReviewQueue.build(
    List<StudyCard> allCards,
    AppSettings settings,
    DateTime now, {
    String scope = 'all',
    bool includeListening = false,
  }) {
    final eligible = includeListening
        ? allCards
        : [
            for (final c in allCards)
              if (!isListeningCard(c)) c,
          ];
    final cards = scope == 'all'
        ? eligible
        : [
            for (final c in eligible)
              if (cardInReviewScope(c, scope)) c,
          ];
    final nowUtc = now.toUtc();
    final day = SrsDay.of(now, settings.srsDayStartHour);
    final dayStartUtc = day.start.toUtc();
    final dayEndUtc = day.end.toUtc();
    final learnAhead = Duration(
      minutes: settings.srsLearnAheadMinutes.clamp(0, 1440),
    );
    final scheduler = FsrsScheduler(FsrsConfig.fromSettings(settings));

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
        // Instant comparison: reviewedAt is an instant, so converting it
        // to local time per log (the old day.contains(toLocal())) is
        // wasted work in this all-cards loop.
        if (log.reviewedAt.isBefore(dayStartUtc) ||
            !log.reviewedAt.isBefore(dayEndUtc)) {
          continue;
        }
        // 墨墨 practice shares the FSRS state but has its own daily cap;
        // its answers must not eat the card-review budgets below.
        if (log.source == kCardReviewLogSourceMaiMemo) continue;
        answers++;
        if (log.stateBefore == CardSrsState.newCard) newDone++;
        if (log.stateBefore == CardSrsState.review) reviewsDone++;
      }
      if (card.suspended) continue;
      final s = card.srs;
      if (s == null) {
        fresh.add(card);
      } else if (s.state == CardSrsState.review) {
        if (s.due.isBefore(dayEndUtc)) reviews.add(card);
      } else if (!s.due.isAfter(nowUtc)) {
        learning.add(card);
      } else if (s.due.isBefore(dayEndUtc)) {
        if (!s.due.isAfter(nowUtc.add(learnAhead))) learningSoon.add(card);
        if (nextLearning == null || s.due.isBefore(nextLearning)) {
          nextLearning = s.due;
        }
      }
    }

    int byDue(StudyCard a, StudyCard b) => a.srs!.due.compareTo(b.srs!.due);
    learning.sort(byDue);
    learningSoon.sort(byDue);

    switch (settings.srsReviewSort) {
      case 'random':
        reviews.sort((a, b) => a.id.compareTo(b.id));
        reviews.shuffle(math.Random(day.start.millisecondsSinceEpoch));
      case 'retrievability':
        // Lowest recall first.
        final recall = {
          for (final c in reviews)
            c.id: scheduler.retrievability(c.srs, nowUtc),
        };
        reviews.sort((a, b) {
          final byRecall = recall[a.id]!.compareTo(recall[b.id]!);
          return byRecall != 0 ? byRecall : byDue(a, b);
        });
      case 'difficulty':
        // Hardest first.
        reviews.sort((a, b) {
          final byDifficulty = (b.srs!.difficulty ?? 0).compareTo(
            a.srs!.difficulty ?? 0,
          );
          return byDifficulty != 0 ? byDifficulty : byDue(a, b);
        });
      default:
        reviews.sort(byDue);
    }

    switch (settings.srsNewOrder) {
      case 'newest':
        fresh.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case 'random':
        fresh.sort((a, b) => a.id.compareTo(b.id));
        fresh.shuffle(math.Random(day.start.millisecondsSinceEpoch));
      default:
        fresh.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }

    // Anki: unless new cards ignore the review limit, the new cards done today
    // and the new cards shown count against srsReviewsPerDay too.
    final ignoreLimit = settings.srsNewIgnoreReviewLimit;
    final reviewBudget = math.max(
      0,
      settings.srsReviewsPerDay - reviewsDone - (ignoreLimit ? 0 : newDone),
    );
    final limitedReviews = reviews.take(reviewBudget).toList();
    final newLeft = math.max(0, settings.srsNewPerDay - newDone);
    final newBudget = ignoreLimit
        ? newLeft
        : math.min(newLeft, math.max(0, reviewBudget - limitedReviews.length));
    final limitedFresh = fresh.take(newBudget).toList();

    // Nothing else to do: pull in learning cards that are due very soon.
    final showSoon =
        learning.isEmpty && limitedReviews.isEmpty && limitedFresh.isEmpty;
    final learningNow = showSoon ? learningSoon : learning;

    return ReviewQueue(
      learning: learningNow,
      review: limitedReviews,
      fresh: limitedFresh,
      order: [
        ...learningNow,
        ...mixNewAndReviews(
          limitedReviews,
          limitedFresh,
          settings.srsNewReviewMix,
        ),
      ],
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

/// Orders reviews and new cards by Anki's "New/review order": 'newFirst',
/// 'reviewsFirst', or 'mixed' (new cards spread evenly among the reviews).
List<StudyCard> mixNewAndReviews(
  List<StudyCard> reviews,
  List<StudyCard> fresh,
  String mode,
) {
  switch (mode) {
    case 'newFirst':
      return [...fresh, ...reviews];
    case 'reviewsFirst':
      return [...reviews, ...fresh];
  }
  final n = reviews.length;
  final m = fresh.length;
  final out = <StudyCard>[];
  var ri = 0;
  var fi = 0;
  while (ri < n || fi < m) {
    // Show a new card once the reviews shown so far have earned it.
    final takeNew = fi < m && (ri >= n || (ri + 1) * m >= (fi + 1) * (n + 1));
    if (takeNew) {
      out.add(fresh[fi++]);
    } else {
      out.add(reviews[ri++]);
    }
  }
  return out;
}

/// New due dates for every review-state card under [config]: interval = the
/// FSRS interval for the card's stability, due = last review + interval.
/// Stability and difficulty are kept. Used by "Reschedule cards on change".
Map<int, CardSchedule> reschedulePlan(
  List<StudyCard> cards,
  FsrsConfig config,
) {
  final scheduler = FsrsScheduler(config);
  final plan = <int, CardSchedule>{};
  for (final card in cards) {
    final s = card.srs;
    if (s == null) continue;
    final next = scheduler.rescheduled(s);
    if (next != null) plan[card.id] = next;
  }
  return plan;
}
