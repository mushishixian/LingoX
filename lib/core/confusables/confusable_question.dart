import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';

/// One question on a group: a sentence or a meaning choice.
class ConfusableQuestion implements PracticeQuestion {
  final ConfusableQuizType type;
  final ConfusableGroup group;

  /// The correct word.
  @override
  final String answer;

  /// Sentence type: the quiz sentence with `___`.
  final String sentence;

  /// Meaning type: the target word's meaningZh.
  final String meaningZh;

  /// Meaning type: the target word's pos.
  final String pos;

  /// Sentence type: the quiz explanation. Empty for meaning questions.
  final String explanationZh;

  @override
  String get quizType => type.name;

  /// The word set: the choice options name both words anyway.
  @override
  String get context => group.title;

  @override
  List<String> get options => group.wordStrings;

  @override
  String get explanation => explanationZh;

  const ConfusableQuestion({
    required this.type,
    required this.group,
    required this.answer,
    this.sentence = '',
    this.meaningZh = '',
    this.pos = '',
    this.explanationZh = '',
  });
}

/// The question for the [n]-th attempt on [group], by the shared kind rule
/// (see practiceKindFor). Choice: a group without quizzes only has meaning
/// questions; otherwise every third choice (n % 3 == 2) is a meaning question
/// and the rest cycle through the sentence quizzes. True/false: the quiz
/// sentence filled with the right or the other word, or a meaning statement.
/// Input: the quiz sentence, typed, with the answer's Chinese meaning as a
/// hint. Without [progress] the attempt counts as new (choice). [quizKind] is
/// the learner's preference ('auto', 'choice', 'trueFalse' or 'input').
PracticeQuestion confusableQuestionFor(
  ConfusableGroup group,
  int n, {
  PracticeProgress? progress,
  String quizKind = 'auto',
}) {
  final kind = practiceKindFor(
    n,
    progress,
    canTrueFalse: group.words.length > 1,
    canInput: group.quizzes.isNotEmpty,
    quizKind: quizKind,
  );
  return switch (kind) {
    PracticeKind.trueFalse => _trueFalse(group, n),
    PracticeKind.input => _input(group, n),
    PracticeKind.choice => confusableChoiceFor(group, n),
  };
}

/// The choice question for the [n]-th attempt: a sentence or a meaning.
ConfusableQuestion confusableChoiceFor(ConfusableGroup group, int n) {
  if (group.quizzes.isEmpty) {
    return _meaningQuestion(group, group.words[n % group.words.length]);
  }
  if (n % 3 == 2) {
    final target = group.words[(n ~/ 3) % group.words.length];
    return _meaningQuestion(group, target);
  }
  final quiz = group.quizzes[n % group.quizzes.length];
  return ConfusableQuestion(
    type: ConfusableQuizType.sentence,
    group: group,
    answer: quiz.answer,
    sentence: quiz.sentence,
    explanationZh: quiz.explanationZh,
  );
}

ConfusableQuestion _meaningQuestion(ConfusableGroup group, ConfusableWord t) =>
    ConfusableQuestion(
      type: ConfusableQuizType.meaning,
      group: group,
      answer: t.word,
      meaningZh: t.meaningZh,
      pos: t.pos,
    );

/// The other words of the group, in order.
List<ConfusableWord> _others(ConfusableGroup group, String word) => [
  for (final w in group.words)
    if (w.word != word) w,
];

PracticeTrueFalse _trueFalse(ConfusableGroup group, int n) {
  // Truth and the kind use different bits of n: a learning item gets odd n.
  final isTrue = (n ~/ 4).isEven;
  if (group.quizzes.isNotEmpty && (n ~/ 2).isEven) {
    final quiz = group.quizzes[n % group.quizzes.length];
    final others = _others(group, quiz.answer);
    final other = others.isEmpty
        ? quiz.answer
        : others[(n ~/ 4) % others.length].word;
    final shown = isTrue ? quiz.answer : other;
    return PracticeTrueFalse(
      context: group.title,
      quizType: ConfusableQuizType.sentence.name,
      statement: quiz.sentence.replaceFirst('___', shown),
      isTrue: isTrue || others.isEmpty,
      label: '这句话用词正确吗？',
      explanation: quiz.explanationZh,
    );
  }
  final target = group.words[(n ~/ 4) % group.words.length];
  final others = _others(group, target.word);
  final wrong = others.isEmpty ? target : others[(n ~/ 4) % others.length];
  // Two words with the same meaning cannot give a false statement.
  final truth = isTrue || wrong.meaningZh == target.meaningZh;
  return PracticeTrueFalse(
    context: group.title,
    quizType: ConfusableQuizType.meaning.name,
    statement:
        '${target.word} 的意思是「${truth ? target.meaningZh : wrong.meaningZh}」',
    isTrue: truth,
    explanation: _meaningNote(group, target),
  );
}

String _meaningNote(ConfusableGroup group, ConfusableWord word) {
  final head = '${word.word}（${word.pos}）：${word.meaningZh}';
  final tip = group.tip;
  return tip == null ? head : '$head\n$tip';
}

PracticeInput _input(ConfusableGroup group, int n) {
  final quiz = group.quizzes[n % group.quizzes.length];
  final hint = [
    for (final w in group.words)
      if (w.word == quiz.answer) w.meaningZh,
  ];
  return PracticeInput(
    context: '易混词 · 拼写',
    quizType: ConfusableQuizType.sentence.name,
    label: '填入正确的词',
    sentence: quiz.sentence,
    hint: hint.isEmpty ? '' : '（${hint.first}）',
    correct: quiz.answer,
    accepted: [quiz.answer],
    explanation: quiz.explanationZh,
  );
}
