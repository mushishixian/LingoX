import 'dart:math' as math;

import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/review_queue.dart';

/// New groups introduced per day.
const int kConfusableNewPerDay = 10;

/// Answers faster than this (and right) count as Easy.
const Duration kConfusableEasyThreshold = Duration(seconds: 6);

/// Today's confusable groups: reviews due today (oldest due first), then new
/// groups within the daily new limit.
class ConfusableQueue {
  final List<ConfusableGroup> due;
  final List<ConfusableGroup> fresh;

  /// Groups first answered today (counts against the new limit).
  final int newDoneToday;

  const ConfusableQueue({
    required this.due,
    required this.fresh,
    required this.newDoneToday,
  });

  List<ConfusableGroup> get all => [...due, ...fresh];

  int get length => due.length + fresh.length;

  bool get isEmpty => length == 0;

  factory ConfusableQueue.build(
    List<ConfusableGroup> groups,
    Map<String, ConfusableProgress> progress, {
    required DateTime now,
    required int dayStartHour,
    required int newPerDay,
  }) {
    final day = SrsDay.of(now, dayStartHour);
    final dayEndUtc = day.end.toUtc();

    var newDone = 0;
    final dueEntries = <(ConfusableGroup, DateTime)>[];
    final fresh = <ConfusableGroup>[];
    for (final g in groups) {
      final p = progress[g.id];
      final intro = p?.introducedAt == null
          ? null
          : DateTime.tryParse(p!.introducedAt!);
      if (intro != null && day.contains(intro.toLocal())) newDone++;
      final s = p?.schedule;
      if (s == null) {
        fresh.add(g);
      } else if (!s.due.isAfter(dayEndUtc)) {
        dueEntries.add((g, s.due));
      }
    }
    dueEntries.sort((a, b) => a.$2.compareTo(b.$2));
    final limit = math.max(0, newPerDay - newDone);
    return ConfusableQueue(
      due: [for (final e in dueEntries) e.$1],
      fresh: fresh.take(limit).toList(),
      newDoneToday: newDone,
    );
  }
}

/// The FSRS rating for a quiz answer: wrong → Again, right → Good, right and
/// quick → Easy.
CardRating ratingForAnswer({required bool correct, required Duration elapsed}) {
  if (!correct) return CardRating.again;
  return elapsed < kConfusableEasyThreshold ? CardRating.easy : CardRating.good;
}

/// The progress after answering [group] (FSRS update). Pure: the caller
/// stores the result (the repository stamps `updatedAt`).
ConfusableProgress applyConfusableAnswer(
  ConfusableGroup group,
  ConfusableProgress? current, {
  required bool correct,
  required Duration elapsed,
  required FsrsConfig config,
  required DateTime now,
  bool fuzz = true,
}) {
  final rating = ratingForAnswer(correct: correct, elapsed: elapsed);
  final result = FsrsScheduler(
    config,
  ).review(current?.schedule, rating, now, fuzz: fuzz);
  final base = current ?? ConfusableProgress(groupId: group.id);
  return base.copyWith(
    schedule: result.schedule,
    correct: base.correct + (correct ? 1 : 0),
    wrong: base.wrong + (correct ? 0 : 1),
    lastResult: correct ? 'right' : 'wrong',
    introducedAt: base.introducedAt ?? now.toUtc().toIso8601String(),
  );
}
