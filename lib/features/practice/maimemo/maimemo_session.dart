import 'dart:math';

/// One word shown by the 墨墨单词 / 墨墨顽固词 page.
///
/// [response] is the raw 墨墨 response code (`FORGET`, `VAGUE`, `FAMILIAR`,
/// `WELL_FAMILIAR`, …) the word carried when it was pulled from 墨墨, used
/// for the pill and for session ordering. [meta] is a short muted suffix
/// (e.g. the sticking words' study count); '' when none.
class MaiMemoWordEntry {
  const MaiMemoWordEntry({
    required this.spelling,
    this.response,
    this.meta = '',
    this.vocId = '',
    this.studyCount = 0,
    this.nextStudyDate,
    this.isNew = false,
    this.isFinished = true,
  });

  final String spelling;
  final String? response;
  final String meta;

  /// Whether 墨墨 still counts this word as new today (today source only).
  final bool isNew;

  /// Whether the word already has today's 墨墨 feedback. Today's unfinished
  /// queue words are false; sticking entries carry prior feedback, so they
  /// stay true (the default) and keep response-based session ordering.
  final bool isFinished;

  /// 墨墨 vocabulary id (sticking-words triage key); '' when unknown.
  final String vocId;

  /// 墨墨 study count (sticking triage sorting); 0 when unknown.
  final int studyCount;

  /// Next 墨墨 study date (ISO string), for triage sorting.
  final String? nextStudyDate;

  /// Identity for parking/triage: the vocId, falling back to the spelling.
  String get parkKey =>
      vocId.isNotEmpty ? vocId : 'spelling:${spelling.trim().toLowerCase()}';
}

/// How the user rated a word in a practice session, mirroring the 墨墨
/// response codes so local ratings and 墨墨 feedback share one vocabulary.
enum MaiMemoRating {
  forget('忘记', 'FORGET'),
  vague('模糊', 'VAGUE'),
  familiar('认识', 'FAMILIAR'),
  wellFamiliar('熟知', 'WELL_FAMILIAR');

  const MaiMemoRating(this.label, this.responseCode);

  final String label;
  final String responseCode;

  bool get isWeak =>
      this == MaiMemoRating.forget || this == MaiMemoRating.vague;

  /// Cards to show before this word reappears when it is requeued.
  int get requeueAfter => switch (this) {
    MaiMemoRating.forget => 3,
    MaiMemoRating.vague => 5,
    _ => 0,
  };

  /// Extra exposures beyond the first when the latest rating stays weak:
  /// forgotten words get two more chances spaced through the round,
  /// vague words one, and the round always terminates.
  int get maxRepeats => switch (this) {
    MaiMemoRating.forget => 2,
    MaiMemoRating.vague => 1,
    _ => 0,
  };

  static MaiMemoRating? fromResponseCode(String? code) => switch (code) {
    'FORGET' => MaiMemoRating.forget,
    'VAGUE' => MaiMemoRating.vague,
    'FAMILIAR' => MaiMemoRating.familiar,
    'WELL_FAMILIAR' || 'CANCEL_WELL_FAMILIAR' => MaiMemoRating.wellFamiliar,
    _ => null,
  };

  /// Session ordering rank for a pulled 墨墨 response: forgotten words
  /// first, then vague, familiar, well-familiar, unknown last.
  static int responseRank(String? code) => (fromResponseCode(code)?.index ?? 4);
}

/// A review round over [MaiMemoWordEntry]s with spaced requeueing of weak
/// words: a word rated 忘记 reappears after 3 other cards (twice at most),
/// 模糊 after 5 (once at most); 认识/熟知 leave the round immediately.
/// Ratings are session-local — nothing here writes back to 墨墨.
class MaiMemoReviewSession {
  MaiMemoReviewSession(List<MaiMemoWordEntry> words, {Random? random})
    : _total = words.length,
      _queue = _grouped(words, random ?? Random()),
      _latest = {},
      _repeats = {},
      _finished = {};

  /// A session resumed from a persisted snapshot: [queue] is the remaining
  /// words in their saved order; [total] is the round's distinct word count.
  MaiMemoReviewSession.restored(
    List<MaiMemoWordEntry> queue, {
    required int total,
    Map<String, MaiMemoRating> latest = const {},
    Map<String, int> repeats = const {},
    Set<String> finished = const {},
  }) : _total = total,
       _queue = List.of(queue),
       _latest = Map.of(latest),
       _repeats = Map.of(repeats),
       _finished = Set.of(finished);

  final int _total;
  final List<MaiMemoWordEntry> _queue;

  /// Latest rating per park key.
  final Map<String, MaiMemoRating> _latest;

  /// How many times each word has been requeued so far.
  final Map<String, int> _repeats;

  /// Words that left the round for good (rated familiar+, or repeats spent).
  final Set<String> _finished;

  static String _key(MaiMemoWordEntry word) => word.parkKey;

  /// Session rank: today's unfinished due words first (bucket 0), then
  /// forget-first by the pulled 墨墨 response, unknown responses last.
  static int _rank(MaiMemoWordEntry w) =>
      w.isFinished ? MaiMemoRating.responseRank(w.response) + 1 : 0;

  /// Rank-ordered, shuffled within each rank group so the round is not in
  /// 墨墨 order but due/weakest words still come first.
  static List<MaiMemoWordEntry> _grouped(
    List<MaiMemoWordEntry> words,
    Random random,
  ) {
    final buckets = <int, List<MaiMemoWordEntry>>{};
    for (final w in words) {
      buckets.putIfAbsent(_rank(w), () => []).add(w);
    }
    final out = <MaiMemoWordEntry>[];
    final ranks = buckets.keys.toList()..sort();
    for (final rank in ranks) {
      final bucket = [...buckets[rank]!];
      for (var i = bucket.length - 1; i > 0; i--) {
        final j = random.nextInt(i + 1);
        final tmp = bucket[i];
        bucket[i] = bucket[j];
        bucket[j] = tmp;
      }
      out.addAll(bucket);
    }
    return out;
  }

  MaiMemoWordEntry? get current => _queue.isEmpty ? null : _queue.first;

  bool get isFinished => _queue.isEmpty;

  int get total => _total;

  /// Exposures left in the round, including requeued repeats.
  int get remainingExposures => _queue.length;

  /// Distinct words that left the round for good.
  int get completedDistinct => _finished.length;

  /// Extra exposures already granted to the current word (0 on first sight).
  int get repeatsOfCurrent =>
      current == null ? 0 : (_repeats[_key(current!)] ?? 0);

  MaiMemoRating? ratingOfEntry(MaiMemoWordEntry word) => _latest[_key(word)];

  /// Remaining queue in order (for persistence snapshots).
  List<MaiMemoWordEntry> get queue => List.unmodifiable(_queue);

  /// Latest rating per park key (for persistence snapshots).
  Map<String, MaiMemoRating> get latestRatings => Map.unmodifiable(_latest);

  /// Requeues granted per park key (for persistence snapshots).
  Map<String, int> get repeats => Map.unmodifiable(_repeats);

  /// Words that left the round for good (for persistence snapshots).
  Set<String> get finishedKeys => Set.unmodifiable(_finished);

  /// Distinct words whose latest rating is [rating].
  int countOf(MaiMemoRating rating) =>
      _latest.values.where((r) => r == rating).length;

  /// Words from [all] whose latest rating is weak, in [all] order.
  List<MaiMemoWordEntry> weakWordsFrom(List<MaiMemoWordEntry> all) => [
    for (final w in all)
      if (_latest[_key(w)]?.isWeak ?? false) w,
  ];

  /// Rates the current word and advances the round, requeueing it spaced
  /// a few cards later while repeats remain and the rating is weak.
  void rate(MaiMemoRating rating) {
    if (_queue.isEmpty) return;
    final word = _queue.removeAt(0);
    final key = _key(word);
    _latest[key] = rating;
    final repeats = _repeats[key] ?? 0;
    if (rating.isWeak && repeats < rating.maxRepeats) {
      _repeats[key] = repeats + 1;
      final at = rating.requeueAfter < _queue.length
          ? rating.requeueAfter
          : _queue.length;
      _queue.insert(at, word);
    } else {
      _finished.add(key);
    }
  }
}
