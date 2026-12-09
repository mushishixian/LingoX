import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';

/// The shape of a choice question on a grammar item.
enum GrammarQuizType {
  /// The sentence with a blank: pick the corrected part.
  blank,

  /// The whole sentence: pick the correct one of two.
  sentence,
}

/// One choice question on a grammar item (see [grammarQuestionFor]).
class GrammarQuestion implements PracticeQuestion {
  final GrammarQuizType type;
  final GrammarItem item;

  /// The correct option.
  @override
  final String answer;

  /// Answer plus distractors (the review shuffles them per question).
  @override
  final List<String> options;

  /// Blank questions: the sentence with one `___`.
  final String sentence;

  @override
  final String explanation;

  @override
  final String context;

  const GrammarQuestion({
    required this.type,
    required this.item,
    required this.answer,
    required this.options,
    this.sentence = '',
    this.explanation = '',
    this.context = '',
  });

  @override
  String get quizType => type.name;
}

/// The header of a grammar item's questions: its topic, for example
/// 语法 · 主谓一致. The item's sentence is never in it.
String grammarContext(GrammarItem item, GrammarCatalog catalog) {
  final topic = catalog.topicOf(item);
  return topic == null ? '语法' : '语法 · ${topic.nameZh}';
}

/// The text shown after the answer: the correction, the error and the note.
String grammarExplanation(GrammarItem item, GrammarCatalog catalog) => [
  '正确：${item.right}',
  '错误：${item.wrong}',
  if (item.note.isNotEmpty) item.note,
].join('\n');

/// The question for the [n]-th attempt on [item], by the shared kind rule
/// (see practiceKindFor). Choice: the blank with its options (every third
/// try, and an item without a blank, asks the whole sentence instead).
/// True/false: the corrected or the erroneous sentence, alternating. Input:
/// the blank typed (see [GrammarItem.canInput]). [quizKind] is the learner's
/// preference ('auto', 'choice', 'trueFalse' or 'input').
PracticeQuestion grammarQuestionFor(
  GrammarItem item,
  int n,
  GrammarCatalog catalog, {
  PracticeProgress? progress,
  String quizKind = 'auto',
}) {
  final kind = practiceKindFor(
    n,
    progress,
    canTrueFalse: true,
    canInput: item.canInput,
    quizKind: quizKind,
  );
  final context = grammarContext(item, catalog);
  final explanation = grammarExplanation(item, catalog);
  return switch (kind) {
    PracticeKind.choice =>
      item.hasBlank && n % 3 != 2
          ? GrammarQuestion(
              type: GrammarQuizType.blank,
              item: item,
              sentence: item.blank,
              answer: item.answer,
              options: item.choiceOptions,
              explanation: explanation,
              context: context,
            )
          : GrammarQuestion(
              type: GrammarQuizType.sentence,
              item: item,
              answer: item.right,
              options: [item.right, item.wrong],
              explanation: explanation,
              context: context,
            ),
    PracticeKind.trueFalse => _trueFalse(item, n, context, explanation),
    PracticeKind.input => PracticeInput(
      context: context,
      quizType: 'correct',
      label: '改正句中的错误',
      sentence: item.blank,
      hint: '原句：${item.wrong}',
      correct: item.answer,
      accepted: item.alternatives,
      explanation: explanation,
    ),
  };
}

PracticeTrueFalse _trueFalse(
  GrammarItem item,
  int n,
  String context,
  String explanation,
) {
  // Truth is a stable hash of the item id and attempt.
  final truth = practiceStatementIsTrue(item.id, n);
  return PracticeTrueFalse(
    context: context,
    quizType: 'judge',
    label: '这句话语法正确吗？',
    statement: truth ? item.right : item.wrong,
    isTrue: truth,
    explanation: explanation,
  );
}
