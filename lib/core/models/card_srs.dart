// Card review (spaced repetition) data stored on each StudyCard.

/// The four FSRS answer buttons.
enum CardRating {
  again('重来'),
  hard('困难'),
  good('良好'),
  easy('简单');

  final String labelZh;
  const CardRating(this.labelZh);

  /// FSRS rating value (1-4).
  int get value => index + 1;

  static CardRating fromValue(int v) => CardRating.values[(v - 1).clamp(0, 3)];
}

/// FSRS card states. A card without a [CardSchedule] is a new card.
abstract final class CardSrsState {
  static const newCard = 0;
  static const learning = 1;
  static const review = 2;
  static const relearning = 3;

  static String labelZh(int state) => switch (state) {
    learning => '学习中',
    review => '复习',
    relearning => '重新学习',
    _ => '新卡片',
  };
}

/// FSRS memory state and due date of one card.
class CardSchedule {
  /// [CardSrsState.learning], [CardSrsState.review] or [CardSrsState.relearning].
  final int state;

  /// Index into the (re)learning steps; null in the review state.
  final int? step;

  /// Memory stability in days; null before the first answer.
  final double? stability;

  /// Difficulty 1-10; null before the first answer.
  final double? difficulty;

  /// When the card is due next (UTC).
  final DateTime due;

  /// When the card was last answered (UTC).
  final DateTime? lastReview;

  /// Number of answers.
  final int reps;

  /// Times the card was forgotten (Again) while in the review state.
  final int lapses;

  const CardSchedule({
    required this.state,
    required this.step,
    required this.stability,
    required this.difficulty,
    required this.due,
    required this.lastReview,
    this.reps = 0,
    this.lapses = 0,
  });

  /// The starting point of a card that has never been answered.
  factory CardSchedule.fresh(DateTime now) => CardSchedule(
    state: CardSrsState.learning,
    step: 0,
    stability: null,
    difficulty: null,
    due: now.toUtc(),
    lastReview: null,
  );

  Map<String, dynamic> toJson() => {
    'state': state,
    'step': step,
    'stability': stability,
    'difficulty': difficulty,
    'due': due.toUtc().toIso8601String(),
    'lastReview': lastReview?.toUtc().toIso8601String(),
    'reps': reps,
    'lapses': lapses,
  };

  factory CardSchedule.fromJson(Map<String, dynamic> m) => CardSchedule(
    state: (m['state'] as num?)?.toInt() ?? CardSrsState.learning,
    step: (m['step'] as num?)?.toInt(),
    stability: (m['stability'] as num?)?.toDouble(),
    difficulty: (m['difficulty'] as num?)?.toDouble(),
    due:
        DateTime.tryParse(m['due'] as String? ?? '')?.toUtc() ??
        DateTime.now().toUtc(),
    lastReview: DateTime.tryParse(m['lastReview'] as String? ?? '')?.toUtc(),
    reps: (m['reps'] as num?)?.toInt() ?? 0,
    lapses: (m['lapses'] as num?)?.toInt() ?? 0,
  );
}

/// [CardReviewLog.source] value for answers given in 墨墨 practice
/// (see _recordPractice in the MaiMemo page). Such logs advance the same
/// shared FSRS state but do not count against the card-review daily
/// budgets (new/review per day in Settings), which govern the card
/// review queue only; the MaiMemo queue has its own daily cap.
const String kCardReviewLogSourceMaiMemo = 'maimemo';

/// Whether [id] was minted by 墨墨 practice before logs carried a source.
/// Card-review log ids always end in exactly 4 hex characters
/// (`rl_<micros>_<4 hex>`, see `_newLogId` in card review), while the
/// MaiMemo recorder used a decimal suffix from `Random(1 << 30)` — a
/// value that is therefore virtually never exactly 4 digits. A 4-digit
/// suffix is treated as card review; anything else decimal is MaiMemo.
bool isLegacyMaiMemoLogId(String id) {
  final match = RegExp(r'^rl_\d+_(\d+)$').firstMatch(id);
  return match != null && match.group(1)!.length != 4;
}

/// One answer given to a card during review.
class CardReviewLog {
  /// Unique id (`rl_<micros>_<rand>`).
  final String id;
  final CardRating rating;

  /// Card state before this answer ([CardSrsState.newCard] for a new card).
  final int stateBefore;

  /// When the answer was given (UTC).
  final DateTime reviewedAt;

  /// Days since the previous answer (0 for the first one or same day).
  final int elapsedDays;

  /// Interval scheduled by this answer, in seconds.
  final int scheduledSeconds;

  /// Time spent on the card before answering.
  final int durationMs;

  /// Where the answer was given: '' for card review, or
  /// [kCardReviewLogSourceMaiMemo] for 墨墨 practice.
  final String source;

  const CardReviewLog({
    required this.id,
    required this.rating,
    required this.stateBefore,
    required this.reviewedAt,
    this.elapsedDays = 0,
    this.scheduledSeconds = 0,
    this.durationMs = 0,
    this.source = '',
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'rating': rating.value,
    'stateBefore': stateBefore,
    'reviewedAt': reviewedAt.toUtc().toIso8601String(),
    'elapsedDays': elapsedDays,
    'scheduledSeconds': scheduledSeconds,
    'durationMs': durationMs,
    if (source.isNotEmpty) 'source': source,
  };

  factory CardReviewLog.fromJson(Map<String, dynamic> m) => CardReviewLog(
    id: m['id'] as String? ?? '',
    rating: CardRating.fromValue((m['rating'] as num?)?.toInt() ?? 3),
    stateBefore: (m['stateBefore'] as num?)?.toInt() ?? CardSrsState.newCard,
    reviewedAt:
        DateTime.tryParse(m['reviewedAt'] as String? ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    elapsedDays: (m['elapsedDays'] as num?)?.toInt() ?? 0,
    scheduledSeconds: (m['scheduledSeconds'] as num?)?.toInt() ?? 0,
    durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
    source: m['source']?.toString() ?? '',
  );
}
