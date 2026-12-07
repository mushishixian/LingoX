import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/review_queue.dart';

/// New items introduced per day (default) and the choices in Settings.
const int kPracticeNewPerDayDefault = 10;
const List<int> kPracticeNewPerDayOptions = [5, 10, 20, 30];

/// A right typed (input) answer faster than this counts as Easy.
const Duration kPracticeEasyThreshold = Duration(seconds: 6);

/// Today's practice items for one module: items due for review first, then
/// new items within the daily new limit.
class PracticeQueue<T extends PracticeItem> {
  /// Items to review. Manually-unfamiliar items and derived-unfamiliar items
  /// that are due come first (by due time); then other due items by due time.
  final List<T> due;

  /// Items never answered, in catalog order, within the daily limit.
  final List<T> fresh;

  /// Items first answered today (counts against the new limit).
  final int newDoneToday;

  const PracticeQueue({
    required this.due,
    required this.fresh,
    required this.newDoneToday,
  });

  List<T> get all => [...due, ...fresh];

  int get length => due.length + fresh.length;

  bool get isEmpty => length == 0;

  static PracticeQueue<T> build<T extends PracticeItem>(
    List<T> items,
    Map<String, PracticeProgress> progress, {
    required DateTime now,
    required int dayStartHour,
    required int newPerDay,
  }) {
    final day = SrsDay.of(now, dayStartHour);
    final dayEndUtc = day.end.toUtc();

    var newDone = 0;
    final dueEntries = <_DueEntry<T>>[];
    final fresh = <T>[];
    for (final item in items) {
      final p = progress[item.id];
      final intro = p?.introducedAt == null
          ? null
          : DateTime.tryParse(p!.introducedAt!);
      if (intro != null && day.contains(intro.toLocal())) newDone++;
      final manual = p?.manualLevel;
      if (manual == 'mastered') continue;
      final s = p?.schedule;
      if (s == null) {
        if (manual == 'unfamiliar') {
          dueEntries.add(
            _DueEntry(item, null, priority: true, index: dueEntries.length),
          );
        } else {
          fresh.add(item);
        }
        continue;
      }
      final isDue = !s.due.isAfter(dayEndUtc);
      final derivedUnfamiliar =
          familiarityDerivedLevel(p) == FamiliarityLevel.unfamiliar;
      if (manual == 'unfamiliar' || (isDue && derivedUnfamiliar)) {
        dueEntries.add(
          _DueEntry(item, s.due, priority: true, index: dueEntries.length),
        );
      } else if (isDue) {
        dueEntries.add(
          _DueEntry(item, s.due, priority: false, index: dueEntries.length),
        );
      }
    }
    dueEntries.sort(_compareDue);
    final limit = newPerDay - newDone < 0 ? 0 : newPerDay - newDone;
    return PracticeQueue<T>(
      due: [for (final e in dueEntries) e.item],
      fresh: fresh.take(limit).toList(),
      newDoneToday: newDone,
    );
  }
}

class _DueEntry<T> {
  final T item;

  /// Null for a manually-unfamiliar item that has no schedule yet.
  final DateTime? dueAt;
  final bool priority;
  final int index;

  const _DueEntry(
    this.item,
    this.dueAt, {
    required this.priority,
    required this.index,
  });
}

/// Priority items first, then by due time (no due time last), then the
/// input order.
int _compareDue<T>(_DueEntry<T> a, _DueEntry<T> b) {
  if (a.priority != b.priority) return a.priority ? -1 : 1;
  final ad = a.dueAt;
  final bd = b.dueAt;
  if (ad != null && bd != null) {
    final byDue = ad.compareTo(bd);
    if (byDue != 0) return byDue;
  } else if (ad != null || bd != null) {
    return ad != null ? -1 : 1;
  }
  return a.index.compareTo(b.index);
}

/// The FSRS rating for a quiz answer, by how the answer was given:
/// - wrong → Again;
/// - right by choice or true/false → Hard: the answer was recognised, not
///   recalled (a true/false answer can be right by chance);
/// - right by typing ([PracticeKind.input]) → Easy when quick
///   (under [kPracticeEasyThreshold]), else Good.
CardRating ratingForAnswer({
  required bool correct,
  required Duration elapsed,
  required PracticeKind kind,
}) {
  if (!correct) return CardRating.again;
  return switch (kind) {
    PracticeKind.input =>
      elapsed < kPracticeEasyThreshold ? CardRating.easy : CardRating.good,
    PracticeKind.choice || PracticeKind.trueFalse => CardRating.hard,
  };
}

/// The progress after one answer on [itemId] (FSRS update). Pure: the caller
/// stores the result (the repository stamps `updatedAt`). [quizType] is the
/// quiz type name and [kind] the question kind; both are kept in the history.
/// The rating follows [ratingForAnswer].
PracticeProgress applyPracticeAnswer(
  String itemId,
  PracticeProgress? current, {
  required bool correct,
  required Duration elapsed,
  required FsrsConfig config,
  required DateTime now,
  required String quizType,
  required PracticeKind kind,
  bool fuzz = true,
}) {
  final rating = ratingForAnswer(
    correct: correct,
    elapsed: elapsed,
    kind: kind,
  );
  final result = FsrsScheduler(
    config,
  ).review(current?.schedule, rating, now, fuzz: fuzz);
  final base = current ?? PracticeProgress(itemId: itemId);
  final at = now.toUtc().toIso8601String();
  final history = [
    ...base.history,
    PracticeAnswer(
      at: at,
      right: correct,
      type: quizType,
      ms: elapsed.inMilliseconds,
      kind: kind.name,
    ),
  ];
  return base.copyWith(
    schedule: result.schedule,
    correct: base.correct + (correct ? 1 : 0),
    wrong: base.wrong + (correct ? 0 : 1),
    lastResult: correct ? 'right' : 'wrong',
    introducedAt: base.introducedAt ?? at,
    history: history.length > kPracticeHistoryLength
        ? history.sublist(history.length - kPracticeHistoryLength)
        : history,
    lastReviewedAt: at,
  );
}
