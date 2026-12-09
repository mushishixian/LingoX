import 'dart:math' as math;

/// The labels of a true/false question's two options, in this order.
const kTrueLabel = '对';
const kFalseLabel = '错';
const kTrueFalseOptions = [kTrueLabel, kFalseLabel];

/// Normalises a typed answer: case, and surrounding or repeated spaces, do
/// not count.
String normalizePracticeAnswer(String s) =>
    s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Whether the true/false statement of the [n]-th attempt on the item
/// [itemId] is the true one. A stable hash of both, so about half of a
/// session's statements are false whatever the attempt counts, and one
/// attempt always gets the same statement.
bool practiceStatementIsTrue(String itemId, int n) {
  var h = 17;
  for (final c in itemId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return math.Random((h ^ (n * 0x9e3779b1)) & 0x7fffffff).nextBool();
}

/// One quiz question as the shared review sees it. A module's question type
/// implements this (易混词: ConfusableQuestion; 短语: PhraseQuestion).
abstract interface class PracticeQuestion {
  /// The small header above the prompt. It is set by the generator and must
  /// never give the answer away (no phrase, no word that is the answer).
  String get context;

  /// The correct option.
  String get answer;

  /// The quiz type name kept in the answer history.
  String get quizType;

  /// Every option, the answer included, in catalog order. The review shows
  /// them in a stable shuffled order per question (true/false keeps 对 错).
  List<String> get options;

  /// Shown after the answer. Empty when there is none.
  String get explanation;
}

/// A statement the learner judges true or false: answered with 对 or 错
/// (the [kTrueFalseOptions]). [answer] is the label of [isTrue].
abstract interface class PracticeTrueFalseQuestion implements PracticeQuestion {
  /// The statement shown before the answer.
  String get statement;

  /// The line above the statement, for example 这句话用词正确吗？
  String get label;

  bool get isTrue;
}

/// A question the learner answers by typing, one input per field (for
/// example the past and the past participle). [answer] is the fields'
/// correct forms joined by a space, and [options] is empty.
abstract interface class PracticeTypedQuestion implements PracticeQuestion {
  /// The label of each field, in order (for example 过去式, 过去分词).
  List<String> get fieldLabels;

  /// The correct text of each field, shown after a wrong answer.
  List<String> get fieldAnswers;

  /// Whether each typed input is right, in the order of [fieldLabels].
  List<bool> checkFields(List<String> inputs);
}

/// A true or false question made from data: the statement and whether it is
/// true.
class PracticeTrueFalse implements PracticeTrueFalseQuestion {
  @override
  final String context;
  @override
  final String quizType;
  @override
  final String statement;
  @override
  final String label;
  @override
  final bool isTrue;
  @override
  final String explanation;

  const PracticeTrueFalse({
    required this.context,
    required this.quizType,
    required this.statement,
    required this.isTrue,
    this.label = '这个说法对吗？',
    this.explanation = '',
  });

  @override
  String get answer => isTrue ? kTrueLabel : kFalseLabel;

  @override
  List<String> get options => kTrueFalseOptions;
}

/// A single-field typed question: a sentence with one `___` ([sentence]), or
/// a meaning to put into words ([meaning]). [hint] is an extra line shown
/// under the prompt (for example the Chinese meaning of the answer). The
/// answer is accepted when it matches [correct] or one of [accepted] (case
/// and spaces do not count).
class PracticeInput implements PracticeTypedQuestion {
  @override
  final String context;
  @override
  final String quizType;

  /// The line above the prompt, for example 填入合适的小品词.
  final String label;
  final String sentence;
  final String meaning;
  final String hint;

  /// The correct text.
  final String correct;
  final List<String> accepted;
  @override
  final String explanation;

  /// The field's label: empty, so the feedback shows the answer alone.
  static const fieldLabel = '';

  const PracticeInput({
    required this.context,
    required this.quizType,
    required this.label,
    this.sentence = '',
    this.meaning = '',
    this.hint = '',
    required this.correct,
    this.accepted = const [],
    this.explanation = '',
  });

  @override
  String get answer => correct;

  @override
  List<String> get options => const [];

  @override
  List<String> get fieldLabels => const [fieldLabel];

  @override
  List<String> get fieldAnswers => [correct];

  @override
  List<bool> checkFields(List<String> inputs) => [
    accepts(inputs.isEmpty ? '' : inputs.first),
  ];

  bool accepts(String input) {
    final typed = normalizePracticeAnswer(input);
    if (typed.isEmpty) return false;
    return typed == normalizePracticeAnswer(correct) ||
        accepted.any((a) => normalizePracticeAnswer(a) == typed);
  }
}
