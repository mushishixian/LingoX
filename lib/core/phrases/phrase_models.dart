import 'package:lingox/core/practice/practice_progress.dart';

// Phrases (短语): phrasal verbs and Oxford core phrases.
//
// CONTENT is bundled JSON, one file per set (assets/phrases/, listed in
// kPhraseSetAssets in phrase_catalog.dart):
//
// {
//   "source": "phrasal_verbs" | "oxford_phrases",   // default `source`
//   "items": [
//     {
//       "id": "give-up",                  // unique across all sets
//       "phrase": "give up",
//       "kind": "phrasal" | "phrase",
//       "level": "B1" | "",               // CEFR, "" when unknown
//       "rank": 12,                       // frequency rank (phrasal verbs)
//       "meaningZh": "放弃", "meaningEn": "stop trying",
//       "senses": [{"en": "...", "zh": "..."}],
//       "examples": [{"en": "...", "zh": "..."}],
//       "forms": ["gives up", "gave up", "given up", "giving up"],
//       "synonyms": ["quit"],
//       "related": ["give in", "give out"],   // ids or phrases of the same verb
//       "quizzes": [
//         {"type": "particle" | "phrase",
//          "sentence": "He gave ___ smoking last year.",   // one ___
//          "answer": "up",
//          "options": ["up", "in", "out", "away"],        // answer + 3
//          "explanationZh": "..."}
//       ],
//       "tags": ["..."]
//     }
//   ]
// }
//
// A set that is missing or broken is skipped; a bad item or quiz is skipped
// on its own (see parsePhraseSetLenient).

/// The kind of an item: a phrasal verb or an other phrase.
enum PhraseKind { phrasal, phrase }

/// The quiz types. `meaning` questions are made at runtime (see
/// phrase_question.dart), so they never appear in the data.
enum PhraseQuizType { particle, phrase, meaning }

class PhraseSense {
  final String en;
  final String zh;

  const PhraseSense({required this.en, required this.zh});

  factory PhraseSense.fromJson(Map<String, dynamic> m) => PhraseSense(
    en: _str(m, 'en', fallback: ''),
    zh: _str(m, 'zh', fallback: ''),
  );
}

class PhraseExample {
  final String en;
  final String zh;

  const PhraseExample({required this.en, required this.zh});

  factory PhraseExample.fromJson(Map<String, dynamic> m) => PhraseExample(
    en: _str(m, 'en', fallback: ''),
    zh: _str(m, 'zh', fallback: ''),
  );
}

class PhraseQuiz {
  /// Contains exactly one `___` blank.
  final PhraseQuizType type;
  final String sentence;
  final String answer;

  /// The answer and three distractors, in data order.
  final List<String> options;
  final String explanationZh;

  const PhraseQuiz({
    required this.type,
    required this.sentence,
    required this.answer,
    required this.options,
    required this.explanationZh,
  });
}

class PhraseItem implements PracticeItem {
  /// Unique across all sets. Also the progress key.
  @override
  final String id;
  final String phrase;
  final PhraseKind kind;

  /// CEFR level such as `B1`, or '' when unknown.
  final String level;
  final int rank;
  final String meaningZh;
  final String meaningEn;
  final List<PhraseSense> senses;
  final List<PhraseExample> examples;
  final List<String> forms;
  final List<String> synonyms;

  /// Other phrases of the same verb: ids (resolved through the catalog) or
  /// phrase text.
  final List<String> related;
  final List<PhraseQuiz> quizzes;
  final List<String> tags;

  /// `phrasal_verbs` or `oxford_phrases` (the set's source).
  final String source;

  const PhraseItem({
    required this.id,
    required this.phrase,
    required this.kind,
    this.level = '',
    this.rank = 0,
    required this.meaningZh,
    this.meaningEn = '',
    this.senses = const [],
    this.examples = const [],
    this.forms = const [],
    this.synonyms = const [],
    this.related = const [],
    this.quizzes = const [],
    this.tags = const [],
    required this.source,
  });

  bool get isPhrasal => kind == PhraseKind.phrasal;

  /// The meaning shown for a meaning question: Chinese, else English.
  String get meaningForQuiz => meaningZh.isNotEmpty ? meaningZh : meaningEn;

  /// Parses one item. Throws [FormatException] when the item is invalid.
  factory PhraseItem.fromJson(
    Map<String, dynamic> m, {
    String defaultSource = 'custom',
  }) {
    final id = _str(m, 'id');
    final phrase = _str(m, 'phrase');
    final kindName = _str(m, 'kind');
    final PhraseKind kind;
    if (kindName == 'phrasal') {
      kind = PhraseKind.phrasal;
    } else if (kindName == 'phrase') {
      kind = PhraseKind.phrase;
    } else {
      throw FormatException('$id: unknown kind "$kindName"');
    }
    final meaningZh = _str(m, 'meaningZh', fallback: '');
    final meaningEn = _str(m, 'meaningEn', fallback: '');
    if (meaningZh.isEmpty && meaningEn.isEmpty) {
      throw FormatException('$id: needs meaningZh or meaningEn');
    }
    return PhraseItem(
      id: id,
      phrase: phrase,
      kind: kind,
      level: _str(m, 'level', fallback: ''),
      rank: (m['rank'] as num?)?.toInt() ?? 0,
      meaningZh: meaningZh,
      meaningEn: meaningEn,
      senses: [for (final s in _maps(m, 'senses')) PhraseSense.fromJson(s)],
      examples: [
        for (final e in _maps(m, 'examples')) PhraseExample.fromJson(e),
      ],
      forms: _strings(m, 'forms'),
      synonyms: _strings(m, 'synonyms'),
      related: _strings(m, 'related'),
      quizzes: [
        for (final q in _maps(m, 'quizzes'))
          if (_quizOrNull(q) case final quiz?) quiz,
      ],
      tags: _strings(m, 'tags'),
      source: _optStr(m, 'source') ?? defaultSource,
    );
  }
}

/// One quiz, or null when it is malformed (the item is still usable).
PhraseQuiz? _quizOrNull(Map<String, dynamic> q) {
  final type = switch (q['type']) {
    'particle' => PhraseQuizType.particle,
    'phrase' => PhraseQuizType.phrase,
    _ => null,
  };
  final sentence = q['sentence'];
  final answer = q['answer'];
  final options = q['options'];
  if (type == null ||
      sentence is! String ||
      answer is! String ||
      options is! List) {
    return null;
  }
  final opts = [for (final o in options) o.toString()];
  if (RegExp('___').allMatches(sentence).length != 1) return null;
  if (!opts.contains(answer) || opts.toSet().length != opts.length) return null;
  return PhraseQuiz(
    type: type,
    sentence: sentence,
    answer: answer,
    options: opts,
    explanationZh: _str(q, 'explanationZh', fallback: ''),
  );
}

String _str(Map<String, dynamic> m, String key, {String? fallback}) {
  final v = m[key];
  if (v is String && v.trim().isNotEmpty) return v.trim();
  if (fallback != null) return fallback;
  throw FormatException('missing "$key"');
}

String? _optStr(Map<String, dynamic> m, String key) {
  final v = m[key];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

List<String> _strings(Map<String, dynamic> m, String key) => [
  for (final v in (m[key] as List? ?? const []))
    if (v is String && v.trim().isNotEmpty) v.trim(),
];

List<Map<String, dynamic>> _maps(Map<String, dynamic> m, String key) => [
  for (final v in (m[key] as List? ?? const []))
    if (v is Map) Map<String, dynamic>.from(v),
];
