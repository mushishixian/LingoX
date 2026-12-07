import 'dart:math' as math;

import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';

/// Distractors for a meaning question.
const kPhraseMeaningDistractors = 3;

/// One question on a phrase. Particle and phrase questions come from the
/// item's quizzes; meaning questions are made here.
class PhraseQuestion implements PracticeQuestion {
  final PhraseQuizType type;
  final PhraseItem item;

  /// The correct option: a particle or a phrase.
  @override
  final String answer;

  /// Answer plus distractors (the review shuffles them per question).
  @override
  final List<String> options;

  /// Particle and phrase questions: the sentence with one `___`.
  final String sentence;

  /// Meaning questions: the meaning to match (meaningZh, else meaningEn).
  final String meaning;

  @override
  final String explanation;

  @override
  final String context;

  const PhraseQuestion({
    required this.type,
    required this.item,
    required this.answer,
    required this.options,
    this.sentence = '',
    this.meaning = '',
    this.explanation = '',
    this.context = '',
  });

  @override
  String get quizType => type.name;
}

/// The header of a phrase's questions: its kind and level, never the phrase.
/// For example 短语动词 · B1.
String phraseContext(PhraseItem item) {
  final kind = item.isPhrasal ? '短语动词' : '短语';
  return item.level.isEmpty ? kind : '$kind · ${item.level}';
}

/// The question for the [n]-th attempt on [item], by the shared kind rule
/// (see practiceKindFor).
///
/// Choice: an item without quizzes only has meaning questions; otherwise
/// every third choice (n % 3 == 2) is a meaning question and the rest cycle
/// through the quizzes. True/false: the phrase with its own meaning or another
/// phrase's meaning (never a swapped particle, which is often still valid). Input: the particle or phrase typed (for example `up`), or the
/// phrase typed for its meaning. [catalog] supplies the distractors.
/// Without [progress] the attempt counts as new (choice). [quizKind] is the
/// learner's preference ('auto', 'choice', 'trueFalse' or 'input').
PracticeQuestion phraseQuestionFor(
  PhraseItem item,
  int n,
  List<PhraseItem> catalog, {
  PracticeProgress? progress,
  String quizKind = 'auto',
}) {
  final kind = practiceKindFor(
    n,
    progress,
    canTrueFalse: _otherMeanings(item, catalog).isNotEmpty,
    quizKind: quizKind,
  );
  return switch (kind) {
    PracticeKind.trueFalse => _trueFalse(item, n, catalog),
    PracticeKind.input => _input(item, n),
    PracticeKind.choice => _choice(item, n, catalog),
  };
}

PhraseQuestion _choice(PhraseItem item, int n, List<PhraseItem> catalog) {
  if (item.quizzes.isEmpty || n % 3 == 2) {
    return _meaningQuestion(item, n, catalog);
  }
  final quiz = item.quizzes[n % item.quizzes.length];
  return PhraseQuestion(
    type: quiz.type,
    item: item,
    answer: quiz.answer,
    options: quiz.options,
    sentence: quiz.sentence,
    explanation: quiz.explanationZh,
    context: phraseContext(item),
  );
}

PhraseQuestion _meaningQuestion(
  PhraseItem item,
  int n,
  List<PhraseItem> catalog,
) {
  return PhraseQuestion(
    type: PhraseQuizType.meaning,
    item: item,
    answer: item.phrase,
    options: [
      item.phrase,
      ...phraseDistractors(item, catalog, seed: item.id.hashCode * 31 + n),
    ],
    meaning: item.meaningForQuiz,
    context: phraseContext(item),
  );
}

/// Other items whose meaning differs from [item]'s, in catalog order.
List<PhraseItem> _otherMeanings(PhraseItem item, List<PhraseItem> catalog) => [
  for (final i in catalog)
    if (i.id != item.id && i.meaningForQuiz != item.meaningForQuiz) i,
];

PracticeTrueFalse _trueFalse(PhraseItem item, int n, List<PhraseItem> catalog) {
  // Truth and the kind use different bits of n: a learning item gets odd n.
  final isTrue = (n ~/ 4).isEven;
  // Only meaning statements: a sentence with a swapped particle is often
  // still good English with another phrasal verb ("get out early"), so
  // marking it 错 would teach something wrong.
  final others = _otherMeanings(item, catalog);
  final wrongMeaning = others.isEmpty
      ? item.meaningForQuiz
      : others[(n ~/ 4) % others.length].meaningForQuiz;
  final truth = isTrue || others.isEmpty;
  return PracticeTrueFalse(
    context: phraseContext(item),
    quizType: PhraseQuizType.meaning.name,
    statement:
        '「${item.phrase}」的意思是「${truth ? item.meaningForQuiz : wrongMeaning}」',
    isTrue: truth,
    explanation: '${item.phrase}：${item.meaningForQuiz}',
  );
}

PracticeInput _input(PhraseItem item, int n) {
  if (item.quizzes.isNotEmpty && n.isOdd) {
    final quiz = item.quizzes[(n ~/ 2) % item.quizzes.length];
    final particle = quiz.type == PhraseQuizType.particle;
    return PracticeInput(
      context: phraseContext(item),
      quizType: quiz.type.name,
      label: particle ? '填入合适的小品词' : '填入合适的短语',
      sentence: quiz.sentence,
      correct: quiz.answer,
      accepted: [quiz.answer],
      explanation: quiz.explanationZh,
    );
  }
  return PracticeInput(
    context: phraseContext(item),
    quizType: PhraseQuizType.meaning.name,
    label: '写出这个意思的短语',
    meaning: item.meaningForQuiz,
    correct: item.phrase,
    // The phrase, and its inflected forms when the data lists them.
    accepted: [item.phrase, ...item.forms],
  );
}

/// Up to [kPhraseMeaningDistractors] other phrases for a meaning question:
/// the item's `related` phrases first, then phrases of the same level and
/// kind, then any others. Chosen with [seed], so one question always gets the
/// same distractors.
List<String> phraseDistractors(
  PhraseItem target,
  List<PhraseItem> catalog, {
  required int seed,
}) {
  final rnd = math.Random(seed);
  final byId = {for (final i in catalog) i.id: i};
  final out = <String>[];
  void add(String phrase) {
    if (phrase != target.phrase &&
        !out.contains(phrase) &&
        out.length < kPhraseMeaningDistractors) {
      out.add(phrase);
    }
  }

  for (final r in target.related) {
    add(byId[r]?.phrase ?? r);
  }
  bool others(PhraseItem i) => i.id != target.id;
  final sameLevel = [
    for (final i in catalog)
      if (others(i) && i.level == target.level && i.kind == target.kind) i,
  ]..shuffle(rnd);
  for (final i in sameLevel) {
    add(i.phrase);
  }
  final rest = [
    for (final i in catalog)
      if (others(i)) i,
  ]..shuffle(rnd);
  for (final i in rest) {
    add(i.phrase);
  }
  return out;
}
