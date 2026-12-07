// Confusable word groups (易混词): content and progress.
//
// CONTENT is bundled JSON, one file per set (see assets/confusables/). A set
// is a flat object; a future user-provided set is just another file, listed
// in kConfusableSetAssets (lib/core/confusables/confusable_catalog.dart):
//
// {
//   "source": "starter",               // default `source` of its groups
//   "groups": [
//     {
//       "id": "affect-effect",         // unique across all sets
//       "words": [                     // 2 or more
//         {"word": "affect", "pos": "v.", "phonetic": "/əˈfekt/" /* optional */,
//          "meaningZh": "影响", "example": "...", "exampleZh": "..."}
//       ],
//       "note": ["1-3 short 辨析 bullets, Chinese"],
//       "tip": "optional 记忆口诀",
//       "quizzes": [                   // 0 or more; empty = meaning quizzes only;
//                                      // a sentence must contain ___
//         {"sentence": "The cold weather might ___ your mood.",
//          "answer": "affect",         // must be one of the group's words
//          "explanationZh": "..."}
//       ],
//       "tags": ["动词名词"],
//       "source": "optional, overrides the file's source"
//     }
//   ]
// }
//
// PROGRESS is stored per group id (ConfusableProgress), never the content.

import 'package:lingox/core/practice/practice_progress.dart';

/// Days of stability below which a group is fuzzy (not yet familiar).
const int kConfusableFuzzyStability = kPracticeFuzzyStability;

/// Days of stability after which a group counts as mastered.
const double kConfusableMasteredStability = kPracticeMasteredStability;

/// Answers kept per group (oldest dropped first).
const int kConfusableHistoryLength = kPracticeHistoryLength;

/// The kind of a quiz answer: a sentence fill-in or a meaning choice.
enum ConfusableQuizType { sentence, meaning }

/// Familiarity shown on a group (the shared rule, see practice_progress.dart).
typedef ConfusableLevel = FamiliarityLevel;

class ConfusableWord {
  final String word;
  final String pos;
  final String? phonetic;
  final String meaningZh;
  final String example;
  final String exampleZh;

  const ConfusableWord({
    required this.word,
    required this.pos,
    this.phonetic,
    required this.meaningZh,
    required this.example,
    required this.exampleZh,
  });

  factory ConfusableWord.fromJson(Map<String, dynamic> m) => ConfusableWord(
    word: _str(m, 'word'),
    pos: _str(m, 'pos', fallback: ''),
    phonetic: _optStr(m, 'phonetic'),
    meaningZh: _str(m, 'meaningZh'),
    example: _str(m, 'example', fallback: ''),
    exampleZh: _str(m, 'exampleZh', fallback: ''),
  );
}

class ConfusableQuiz {
  /// Contains exactly one `___` blank.
  final String sentence;
  final String answer;
  final String explanationZh;

  const ConfusableQuiz({
    required this.sentence,
    required this.answer,
    required this.explanationZh,
  });

  factory ConfusableQuiz.fromJson(Map<String, dynamic> m) => ConfusableQuiz(
    sentence: _str(m, 'sentence'),
    answer: _str(m, 'answer'),
    explanationZh: _str(m, 'explanationZh', fallback: ''),
  );
}

class ConfusableGroup implements PracticeItem {
  @override
  final String id;
  final List<ConfusableWord> words;
  final List<String> note;
  final String? tip;
  final List<ConfusableQuiz> quizzes;
  final List<String> tags;
  final String source;

  const ConfusableGroup({
    required this.id,
    required this.words,
    this.note = const [],
    this.tip,
    required this.quizzes,
    this.tags = const [],
    this.source = 'starter',
  });

  /// `affect / effect`.
  String get title => words.map((w) => w.word).join(' / ');

  List<String> get wordStrings => [for (final w in words) w.word];

  /// The quiz for the [n]-th attempt (cycles through the group's quizzes).
  /// Throws when [quizzes] is empty: use confusableQuestionFor instead.
  ConfusableQuiz quizFor(int n) => quizzes[n % quizzes.length];

  /// Parses one group. Throws [FormatException] when the group is invalid:
  /// the rules are listed in the file format at the top of this file.
  factory ConfusableGroup.fromJson(
    Map<String, dynamic> m, {
    String defaultSource = 'starter',
  }) {
    final id = _str(m, 'id');
    final rawWords = _list(m, 'words', id);
    final words = [
      for (final w in rawWords) ConfusableWord.fromJson(_asMap(w, id, 'words')),
    ];
    if (words.length < 2) throw FormatException('$id: needs at least 2 words');
    final wordSet = words.map((w) => w.word).toSet();
    if (wordSet.length != words.length) {
      throw FormatException('$id: duplicate words');
    }
    final rawQuizzes = _list(m, 'quizzes', id);
    final quizzes = [
      for (final q in rawQuizzes)
        ConfusableQuiz.fromJson(_asMap(q, id, 'quizzes')),
    ];
    for (final q in quizzes) {
      if (RegExp('___').allMatches(q.sentence).length != 1) {
        throw FormatException('$id: quiz needs exactly one ___');
      }
      if (!wordSet.contains(q.answer)) {
        throw FormatException('$id: quiz answer "${q.answer}" is not a word');
      }
    }
    return ConfusableGroup(
      id: id,
      words: words,
      note: [for (final n in (m['note'] as List? ?? const [])) n.toString()],
      tip: _optStr(m, 'tip'),
      quizzes: quizzes,
      tags: [for (final t in (m['tags'] as List? ?? const [])) t.toString()],
      source: _optStr(m, 'source') ?? defaultSource,
    );
  }

  /// Plain-text comparison used as the back of a study card.
  String get comparisonText {
    final buf = StringBuffer();
    for (final w in words) {
      buf.writeln('${w.word} (${w.pos}) ${w.meaningZh}');
      if (w.example.isNotEmpty) buf.writeln(w.example);
      if (w.exampleZh.isNotEmpty) buf.writeln(w.exampleZh);
      buf.writeln();
    }
    for (final n in note) {
      buf.writeln('· $n');
    }
    return buf.toString().trim();
  }
}

/// A user's progress on one group (the shared model, see practice_progress.dart).
typedef ConfusableProgress = PracticeProgress;

/// One answer in a group's history (the shared model).
typedef ConfusableAnswer = PracticeAnswer;

/// The familiarity level of a group, with its manual override applied.
ConfusableLevel confusableLevel(ConfusableProgress? p) => familiarityLevel(p);

/// The familiarity level from the answers and the schedule (no override).
ConfusableLevel confusableDerivedLevel(ConfusableProgress? p) =>
    familiarityDerivedLevel(p);

String _str(Map<String, dynamic> m, String key, {String? fallback}) {
  final v = m[key];
  if (v is String && v.trim().isNotEmpty) return v;
  if (fallback != null) return fallback;
  throw FormatException('missing "$key"');
}

String? _optStr(Map<String, dynamic> m, String key) {
  final v = m[key];
  return v is String && v.trim().isNotEmpty ? v : null;
}

List<dynamic> _list(Map<String, dynamic> m, String key, String id) {
  final v = m[key];
  if (v is! List) throw FormatException('$id: "$key" must be a list');
  return v;
}

Map<String, dynamic> _asMap(Object? v, String id, String key) {
  if (v is! Map) {
    throw FormatException('$id: each $key entry must be an object');
  }
  return Map<String, dynamic>.from(v);
}
