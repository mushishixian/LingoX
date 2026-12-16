import 'dart:math';

/// How a 墨墨 review card is practiced: 看词想义 (spelling shown, recall the
/// meaning), 听写 (listen and type the spelling), or 中到英 (read the Chinese
/// meaning and type the English spelling). The two spelling modes show a
/// blanked example sentence as a clue and share the check-then-rate flow;
/// their [code]s are what the persisted session snapshot stores.
enum MaiMemoPracticeMode {
  recall('recall', '看词想义'),
  dictation('dictation', '听写'),
  zhToEn('zh2en', '中到英');

  const MaiMemoPracticeMode(this.code, this.label);

  /// Persisted code in the session snapshot.
  final String code;

  final String label;

  bool get isSpelling => this != MaiMemoPracticeMode.recall;

  /// Decodes a persisted [code]; falls back to [dictation] (the legacy
  /// snapshot flag) when no code was stored.
  static MaiMemoPracticeMode fromCode(String? code, {bool dictation = false}) {
    for (final mode in values) {
      if (mode.code == code) return mode;
    }
    return dictation
        ? MaiMemoPracticeMode.dictation
        : MaiMemoPracticeMode.recall;
  }
}

/// Blanks the [target] word out of an example sentence for a spelling clue,
/// or returns null when the sentence does not use [target] at all (such an
/// example would not clue the spelling, and showing it unblanked would leak
/// the answer). An exact (case-insensitive) match wins; otherwise inflected
/// forms are tried, in order:
///
/// * [alternateForms] (the dictionary entry's lemma and inflected forms,
///   e.g. `went` for `go`) — exact first, then stem-prefix;
/// * a form sharing the target as a prefix (abandoned/abandons for abandon);
/// * stem-changing inflections of the target's first word: e-drop before
///   -ing/-ed (smuggle → smuggling) and consonant+y → i (exemplify →
///   exemplifies/exemplified, try → tried).
String? blankedSpellingExample(
  String en,
  String target, {
  List<String> alternateForms = const [],
}) {
  final word = target.trim();
  final sentence = en.trim();
  if (word.isEmpty || sentence.isEmpty) return null;

  RegExp exactOf(String form) => RegExp(
    r'\b'
    '${form.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+')}'
    r'\b',
    caseSensitive: false,
  );
  RegExp stemOf(String form) {
    final first = form.split(RegExp(r'\s+')).first;
    return RegExp(
      r'\b' + RegExp.escape(first) + r"[\w'’\-]*",
      caseSensitive: false,
    );
  }

  final forms = <String>[
    word,
    for (final f in alternateForms)
      if (f.trim().isNotEmpty &&
          f.trim().toLowerCase() != word.toLowerCase())
        f.trim(),
  ];
  for (final form in forms) {
    final exact = exactOf(form);
    if (exact.hasMatch(sentence)) {
      return sentence.replaceAll(exact, '______');
    }
  }
  for (final form in forms) {
    final stem = stemOf(form);
    if (stem.hasMatch(sentence)) {
      return sentence.replaceAll(stem, '______');
    }
  }

  // Stem-changing inflections of the target's first word. The suffix is
  // required, so a shorter unrelated token sharing the stem (the pronoun
  // "us" for "use") never matches.
  final first = word.split(RegExp(r'\s+')).first.toLowerCase();
  final variants = <RegExp>[
    if (first.length > 2 && first.endsWith('e'))
      RegExp(
        r'\b' + RegExp.escape(first.substring(0, first.length - 1)) +
            r'(?:ing|ed)\b',
        caseSensitive: false,
      ),
    if (first.length > 2 &&
        first.endsWith('y') &&
        !'aeiou'.contains(first[first.length - 2]))
      RegExp(
        r'\b' +
            RegExp.escape('${first.substring(0, first.length - 1)}i') +
            r'(?:es|ed|er|est)\b',
        caseSensitive: false,
      ),
  ];
  for (final variant in variants) {
    if (variant.hasMatch(sentence)) {
      return sentence.replaceAll(variant, '______');
    }
  }
  return null;
}

/// Whether a typed spelling [typed] matches the [target] word, ignoring
/// surrounding whitespace and case.
bool spellingMatches(String typed, String target) =>
    typed.trim().toLowerCase() == target.trim().toLowerCase();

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

  static const _maxHistory = 50;
  final List<_RateStep> _history = [];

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

  bool get canUndo => _history.isNotEmpty;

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

  /// Park keys of words rated weak (忘记/模糊） at any point in this round,
  /// even when a later requeue appearance was rated familiar+: a word
  /// recognised minutes later in the same round (short-term memory) is not
  /// yet mastered, so the summary and its retry list count it here. A word
  /// qualifies when its latest rating is weak or it was requeued after a
  /// weak rating (repeats granted > 0; the card-log rebuild marks
  /// ever-weak finished words the same way).
  Set<String> get everWeakKeys => {
    for (final e in _latest.entries)
      if (e.value.isWeak || (_repeats[e.key] ?? 0) > 0) e.key,
  };

  /// Distinct words rated weak at any point this round.
  int get everWeakCount => everWeakKeys.length;

  /// Words from [all] rated weak at any point this round, in [all] order.
  List<MaiMemoWordEntry> everWeakWordsFrom(List<MaiMemoWordEntry> all) => [
    for (final w in all)
      if (everWeakKeys.contains(_key(w))) w,
  ];

  /// Rates the current word and advances the round, requeueing it spaced
  /// a few cards later while repeats remain and the rating is weak.
  void rate(MaiMemoRating rating) {
    if (_queue.isEmpty) return;
    final word = _queue.removeAt(0);
    final key = _key(word);
    final previousRating = _latest[key];
    final previousRepeats = _repeats[key];
    final wasFinished = _finished.contains(key);
    _latest[key] = rating;
    final repeats = previousRepeats ?? 0;
    int? requeuedAt;
    if (rating.isWeak && repeats < rating.maxRepeats) {
      _repeats[key] = repeats + 1;
      final at = rating.requeueAfter < _queue.length
          ? rating.requeueAfter
          : _queue.length;
      _queue.insert(at, word);
      requeuedAt = at;
    } else {
      _finished.add(key);
    }
    _history.add(
      _RateStep(
        word: word,
        previousRating: previousRating,
        previousRepeats: previousRepeats,
        requeuedAt: requeuedAt,
        wasFinished: wasFinished,
      ),
    );
    if (_history.length > _maxHistory) _history.removeAt(0);
  }

  /// Reverts the most recent [rate] call and puts that word back at the front
  /// of the queue. Returns the restored word, or null when nothing to undo.
  MaiMemoWordEntry? undo() {
    if (_history.isEmpty) return null;
    final step = _history.removeLast();
    final key = _key(step.word);
    final requeuedAt = step.requeuedAt;
    if (requeuedAt != null && requeuedAt < _queue.length) {
      _queue.removeAt(requeuedAt);
    }
    if (!step.wasFinished) _finished.remove(key);
    if (step.previousRating == null) {
      _latest.remove(key);
    } else {
      _latest[key] = step.previousRating!;
    }
    if (step.previousRepeats == null) {
      _repeats.remove(key);
    } else {
      _repeats[key] = step.previousRepeats!;
    }
    _queue.insert(0, step.word);
    return step.word;
  }
}

class _RateStep {
  const _RateStep({
    required this.word,
    required this.previousRating,
    required this.previousRepeats,
    required this.requeuedAt,
    required this.wasFinished,
  });

  final MaiMemoWordEntry word;
  final MaiMemoRating? previousRating;
  final int? previousRepeats;
  final int? requeuedAt;
  final bool wasFinished;
}
