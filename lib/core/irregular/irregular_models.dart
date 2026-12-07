import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:lingox/core/practice/practice_progress.dart';

// 不规则动词 (irregular verbs): the past and past participle forms.
//
// CONTENT is bundled JSON (assets/irregular/irregular_verbs.json, built by
// tools/build_irregular_verbs.py):
//
// {
//   "source": "irregular_verbs",
//   "items": [
//     {
//       "id": "go", "base": "go",
//       "past": ["went"], "pastParticiple": ["gone"],
//       "phonetics": {"base": "/gou/", "past": "/went/", "pp": "/gɒn/"},
//       "meaningZh": "去，走", "level": "A1", "pattern": "ABC",
//       "examples": [{"en": "...", "zh": "...", "form": "past" | "pp"}],
//       "quizzes": [
//         {"type": "sentence", "sentence": "Yesterday I ___ home.",
//          "hint": "go", "answer": "went", "accepted": ["went"],
//          "form": "past", "explanationZh": "..."}
//       ],
//       "tags": ["不规则动词", "ABC"]
//     }
//   ]
// }
//
// Every accepted form of a verb is in `past` or `pastParticiple` (learned and
// learnt both). A set that is missing or broken is skipped; a bad item or quiz
// is skipped on its own (see parseIrregularSetLenient).

/// The two forms a verb has beyond its base.
enum IrregularForm {
  past('过去式', 'past'),
  participle('过去分词', 'pp');

  final String label;

  /// The name used in the data (`form`).
  final String json;

  const IrregularForm(this.label, this.json);

  static IrregularForm? fromJson(Object? v) => switch (v) {
    'past' => IrregularForm.past,
    'pp' => IrregularForm.participle,
    _ => null,
  };
}

/// The spelling patterns, from the three forms: AAA cut-cut-cut, ABB
/// buy-bought-bought, ABA come-came-come, ABC go-went-gone, AAB beat-beat-beaten.
const kIrregularPatterns = ['AAA', 'ABB', 'ABA', 'ABC', 'AAB'];

class IrregularExample {
  final String en;
  final String zh;
  final IrregularForm form;

  const IrregularExample({
    required this.en,
    required this.zh,
    required this.form,
  });
}

class IrregularQuiz {
  /// The form the blank asks for.
  final IrregularForm form;

  /// Contains exactly one `___`.
  final String sentence;
  final String answer;

  /// Every spelling of the answer that is right here (learned and learnt
  /// where both are), already normalised.
  final Set<String> accepted;
  final String explanationZh;

  const IrregularQuiz({
    required this.form,
    required this.sentence,
    required this.answer,
    required this.accepted,
    required this.explanationZh,
  });
}

class IrregularVerb implements PracticeItem {
  /// The base form. Unique, and the progress key.
  @override
  final String id;
  final String base;

  /// Accepted past forms, the first is the one shown first.
  final List<String> pastForms;

  /// Accepted past participles, the first is the one shown first.
  final List<String> participleForms;

  /// IPA-like text per form: `base`, `past` and `pp` (only when ECDICT has it).
  final Map<String, String> phonetics;
  final String meaningZh;

  /// CEFR level such as `A1`, or '' when unknown.
  final String level;

  /// One of [kIrregularPatterns].
  final String pattern;
  final List<IrregularExample> examples;
  final List<IrregularQuiz> quizzes;
  final List<String> tags;

  const IrregularVerb({
    required this.id,
    required this.base,
    required this.pastForms,
    required this.participleForms,
    this.phonetics = const {},
    required this.meaningZh,
    this.level = '',
    required this.pattern,
    this.examples = const [],
    this.quizzes = const [],
    this.tags = const [],
  });

  /// The form shown first in the tables and the card.
  String get pastPrimary => pastForms.first;
  String get participlePrimary => participleForms.first;

  List<String> formsOf(IrregularForm form) => switch (form) {
    IrregularForm.past => pastForms,
    IrregularForm.participle => participleForms,
  };

  String primaryOf(IrregularForm form) => formsOf(form).first;

  /// The forms as one text, for example `learned/learnt`.
  String formText(IrregularForm form) => formsOf(form).join('/');

  /// Whether [input] is one of the accepted spellings of [form]: case and
  /// surrounding spaces do not count.
  bool accepts(IrregularForm form, String input) {
    final typed = normalizeAnswer(input);
    if (typed.isEmpty) return false;
    return formsOf(form).any((v) => normalizeAnswer(v) == typed);
  }

  /// The meaning up to its first comma: 去 for 去，走.
  String get shortMeaning => shortMeaningOf(meaningZh);

  /// Parses one verb. Throws [FormatException] when it is invalid.
  factory IrregularVerb.fromJson(Map<String, dynamic> m) {
    final base = _str(m, 'base');
    final past = _strings(m, 'past');
    final pp = _strings(m, 'pastParticiple');
    if (past.isEmpty || pp.isEmpty) {
      throw FormatException('$base: needs past and pastParticiple');
    }
    final pattern = _str(m, 'pattern');
    if (!kIrregularPatterns.contains(pattern)) {
      throw FormatException('$base: unknown pattern "$pattern"');
    }
    final phonetics = <String, String>{
      if (m['phonetics'] is Map)
        for (final e in (m['phonetics'] as Map).entries)
          if (e.value is String && (e.value as String).isNotEmpty)
            e.key.toString(): e.value as String,
    };
    return IrregularVerb(
      id: _optStr(m, 'id') ?? base,
      base: base,
      pastForms: past,
      participleForms: pp,
      phonetics: phonetics,
      meaningZh: _str(m, 'meaningZh'),
      level: _optStr(m, 'level') ?? '',
      pattern: pattern,
      examples: [
        for (final e in _maps(m, 'examples'))
          if (IrregularForm.fromJson(e['form']) case final form?)
            IrregularExample(
              en: _str(e, 'en'),
              zh: _optStr(e, 'zh') ?? '',
              form: form,
            ),
      ],
      quizzes: [
        for (final q in _maps(m, 'quizzes'))
          if (_quizOrNull(q) case final quiz?) quiz,
      ],
      tags: _strings(m, 'tags'),
    );
  }
}

/// One quiz, or null when it is malformed (the verb is still usable).
IrregularQuiz? _quizOrNull(Map<String, dynamic> q) {
  final form = IrregularForm.fromJson(q['form']);
  final sentence = q['sentence'];
  final answer = q['answer'];
  final accepted = _strings(q, 'accepted');
  if (form == null || sentence is! String || answer is! String) return null;
  if (RegExp('___').allMatches(sentence).length != 1) return null;
  if (!accepted.any((a) => normalizeAnswer(a) == normalizeAnswer(answer))) {
    return null;
  }
  return IrregularQuiz(
    form: form,
    sentence: sentence,
    answer: answer,
    accepted: {for (final a in accepted) normalizeAnswer(a)},
    explanationZh: _optStr(q, 'explanationZh') ?? '',
  );
}

/// Parses one set. Throws [FormatException] when the file is not a set.
/// Verbs that fail are logged and skipped.
List<IrregularVerb> parseIrregularSetLenient(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map) throw const FormatException('set must be an object');
  final items = decoded['items'];
  if (items is! List) throw const FormatException('"items" must be a list');
  final out = <IrregularVerb>[];
  for (final raw in items) {
    try {
      if (raw is! Map) throw const FormatException('item must be an object');
      out.add(IrregularVerb.fromJson(Map<String, dynamic>.from(raw)));
    } catch (e) {
      debugPrint('[irregular] skipping verb: $e');
    }
  }
  return out;
}

/// Lowercase, trimmed, inner spaces collapsed: what the typed answers are
/// compared with.
String normalizeAnswer(String s) => s.trim().toLowerCase().replaceAll(
  RegExp(r'\s+'),
  ' ',
);

/// The part of a Chinese meaning before its first comma or semicolon.
String shortMeaningOf(String zh) {
  final first = zh.split(RegExp('[，；,;、]')).first.trim();
  return first.isEmpty ? zh.trim() : first;
}

String _str(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is String && v.trim().isNotEmpty) return v.trim();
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
