import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_srs.dart';
import 'package:lingox/core/srs/fsrs.dart';

export 'package:lingox/core/practice/practice_srs.dart'
    show ratingForAnswer, kPracticeEasyThreshold;

/// New groups introduced per day (default).
const int kConfusableNewPerDay = kPracticeNewPerDayDefault;

/// Choices for the daily new-group limit (Settings).
const List<int> kConfusableNewPerDayOptions = kPracticeNewPerDayOptions;

/// A right typed answer faster than this counts as Easy.
const Duration kConfusableEasyThreshold = kPracticeEasyThreshold;

/// Today's confusable groups: reviews due today, then new groups within the
/// daily new limit (see [PracticeQueue]).
typedef ConfusableQueue = PracticeQueue<ConfusableGroup>;

/// The progress after answering [group] (FSRS update). Pure: the caller
/// stores the result (the repository stamps `updatedAt`). [kind] is how the
/// answer was given (see [ratingForAnswer]).
ConfusableProgress applyConfusableAnswer(
  ConfusableGroup group,
  ConfusableProgress? current, {
  required bool correct,
  required Duration elapsed,
  required FsrsConfig config,
  required DateTime now,
  bool fuzz = true,
  ConfusableQuizType quizType = ConfusableQuizType.sentence,
  PracticeKind kind = PracticeKind.choice,
}) => applyPracticeAnswer(
  group.id,
  current,
  correct: correct,
  elapsed: elapsed,
  config: config,
  now: now,
  fuzz: fuzz,
  quizType: quizType.name,
  kind: kind,
);
