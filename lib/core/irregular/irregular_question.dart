import 'dart:math' as math;

import 'package:lingox/core/irregular/irregular_catalog.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';

/// Wrong answers offered with the right one in a choice question.
const kIrregularChoiceDistractors = 3;

/// Verbs shown by name in the pattern tip.
const kIrregularTipPeers = 3;

/// One typed field: its label, the correct text and every accepted spelling
/// (normalised).
class IrregularField {
  final String label;
  final String answer;
  final Set<String> accepted;

  const IrregularField({
    required this.label,
    required this.answer,
    required this.accepted,
  });

  bool accepts(String input) {
    final typed = normalizeAnswer(input);
    return typed.isNotEmpty && accepted.contains(typed);
  }
}

/// A choice question: one form of one verb, four options.
class IrregularChoiceQuestion implements PracticeQuestion {
  final IrregularVerb verb;
  final IrregularForm form;

  @override
  final String answer;

  /// The answer and three wrong forms (the review shuffles them).
  @override
  final List<String> options;

  @override
  final String explanation;

  const IrregularChoiceQuestion({
    required this.verb,
    required this.form,
    required this.answer,
    required this.options,
    required this.explanation,
  });

  @override
  String get quizType => 'choice';

  @override
  String get context => irregularContext(verb);
}

/// A typed question: the past and past participle (`typing`), or one blank
/// of an example sentence (`sentence`).
class IrregularTypedQuestion implements PracticeTypedQuestion {
  final IrregularVerb verb;

  /// `typing` or `sentence`.
  @override
  final String quizType;

  /// The sentence with one `___` (sentence questions only).
  final String sentence;
  final List<IrregularField> fields;

  @override
  final String explanation;

  const IrregularTypedQuestion({
    required this.verb,
    required this.quizType,
    this.sentence = '',
    required this.fields,
    required this.explanation,
  });

  @override
  String get answer => fieldAnswers.join(' ');

  @override
  String get context => irregularContext(verb);

  @override
  List<String> get options => const [];

  @override
  List<String> get fieldLabels => [for (final f in fields) f.label];

  @override
  List<String> get fieldAnswers => [for (final f in fields) f.answer];

  @override
  List<bool> checkFields(List<String> inputs) => [
    for (var i = 0; i < fields.length; i++)
      fields[i].accepts(i < inputs.length ? inputs[i] : ''),
  ];
}

/// The header of a verb's questions: the base form and its meaning, for
/// example go（去）. The base is not the answer (the forms are).
String irregularContext(IrregularVerb verb) =>
    '${verb.base}（${verb.shortMeaning}）';

/// The question for the [n]-th attempt on [verb], by the shared kind rule
/// (see practiceKindFor): choice for a new, unfamiliar or recently wrong verb;
/// choice and true/false for a learning one; typing for a known one (the
/// sentence blank every third typed try, when the verb has one, and a choice
/// every fourth). [catalog] gives the pattern tip and the distractors.
/// [quizKind] is the learner's preference ('auto', 'choice', 'trueFalse' or
/// 'input'); a fixed 'trueFalse' on a verb with no wrong form falls to choice.
PracticeQuestion irregularQuestionFor(
  IrregularVerb verb,
  int n,
  PracticeProgress? progress,
  List<IrregularVerb> catalog, {
  String quizKind = 'auto',
}) {
  final tip = patternTip(verb, catalog);
  final kind = practiceKindFor(n, progress, quizKind: quizKind);
  if (kind == PracticeKind.trueFalse) {
    final q = _trueFalse(verb, n, tip);
    if (q != null) return q;
  }
  if (kind == PracticeKind.input) {
    if (verb.quizzes.isNotEmpty && n % 3 == 2) {
      return _sentence(verb, n ~/ 3, tip);
    }
    return _typing(verb, tip);
  }
  return _choice(verb, n, catalog, tip);
}

/// The pattern and up to [kIrregularTipPeers] other verbs of it, for example
/// `ABB 型：bring-brought-brought, buy-bought-bought…`.
String patternTip(IrregularVerb verb, List<IrregularVerb> catalog) {
  final peers = patternPeers(verb, catalog);
  if (peers.isEmpty) return '${verb.pattern} 型';
  final shown = peers
      .take(kIrregularTipPeers)
      .map((v) => '${v.base}-${v.pastPrimary}-${v.participlePrimary}')
      .join(', ');
  final more = peers.length > kIrregularTipPeers ? '…' : '';
  return '${verb.pattern} 型：$shown$more';
}

/// The regular -ed spelling of [base] with the doubling of a short stressed
/// verb: goed, stopped, carried. The wrong form a learner who regularises
/// writes.
String regularizedForm(String base) {
  if (base.endsWith('e')) return '${base}d';
  if (base.length > 1 &&
      base.endsWith('y') &&
      !'aeiou'.contains(base[base.length - 2])) {
    return '${base.substring(0, base.length - 1)}ied';
  }
  if (RegExp(r'^[^aeiou]*[aeiou][^aeiouwxy]$').hasMatch(base)) {
    return '$base${base[base.length - 1]}ed';
  }
  return '${base}ed';
}

/// A statement about one form: `go 的过去分词是 went。` The shown form is the
/// right one or the wrong one a learner would write (the regularised form, or
/// the other form). Null when no wrong form differs from the right ones.
PracticeTrueFalse? _trueFalse(IrregularVerb verb, int n, String tip) {
  final form = (n ~/ 2).isEven ? IrregularForm.past : IrregularForm.participle;
  final other = form == IrregularForm.past
      ? IrregularForm.participle
      : IrregularForm.past;
  final correct = {for (final f in verb.formsOf(form)) normalizeAnswer(f)};
  final wrong = [
    regularizedForm(verb.base),
    verb.primaryOf(other),
  ].where((w) => !correct.contains(normalizeAnswer(w))).toList();
  if (wrong.isEmpty) return null;
  final isTrue = practiceStatementIsTrue(verb.id, n);
  final shown = isTrue ? verb.primaryOf(form) : wrong.first;
  return PracticeTrueFalse(
    context: irregularContext(verb),
    quizType: 'trueFalse',
    statement: '${verb.base} 的${form.label}是 $shown。',
    label: '这个形式对吗？',
    isTrue: isTrue,
    explanation: '${verb.base} - ${verb.pastPrimary} - ${verb.participlePrimary}\n$tip',
  );
}

IrregularChoiceQuestion _choice(
  IrregularVerb verb,
  int n,
  List<IrregularVerb> catalog,
  String tip,
) {
  final form = n.isEven ? IrregularForm.past : IrregularForm.participle;
  final other = form == IrregularForm.past
      ? IrregularForm.participle
      : IrregularForm.past;
  final correct = {for (final f in verb.formsOf(form)) normalizeAnswer(f)};
  final rnd = math.Random(verb.id.hashCode * 31 + n);
  final wrong = <String>[];

  // Keeps a wrong form only when it is not a right spelling and not yet there.
  void offer(String word) {
    if (word.isEmpty || wrong.length >= kIrregularChoiceDistractors) return;
    final norm = normalizeAnswer(word);
    if (correct.contains(norm)) return;
    if (wrong.any((w) => normalizeAnswer(w) == norm)) return;
    wrong.add(word);
  }

  // The regularised form, then the other form of this verb (went for a
  // participle question), then the same form of verbs of the same pattern
  // (flew/flown/flowed: a confusion, not a spelling), then any verb.
  offer(regularizedForm(verb.base));
  offer(verb.primaryOf(other));
  final peers = [...patternPeers(verb, catalog)]..shuffle(rnd);
  for (final v in peers) {
    offer(v.primaryOf(form));
  }
  final rest = [
    for (final v in catalog)
      if (v.id != verb.id) v,
  ]..shuffle(rnd);
  for (final v in rest) {
    offer(v.primaryOf(form));
  }
  final answer = verb.primaryOf(form);
  return IrregularChoiceQuestion(
    verb: verb,
    form: form,
    answer: answer,
    options: [answer, ...wrong],
    explanation: tip,
  );
}

IrregularTypedQuestion _typing(IrregularVerb verb, String tip) =>
    IrregularTypedQuestion(
      verb: verb,
      quizType: 'typing',
      fields: [
        _field(IrregularForm.past, verb),
        _field(IrregularForm.participle, verb),
      ],
      explanation: tip,
    );

IrregularTypedQuestion _sentence(IrregularVerb verb, int k, String tip) {
  final quiz = verb.quizzes[k % verb.quizzes.length];
  final note = quiz.explanationZh.isEmpty
      ? tip
      : '${quiz.explanationZh}\n$tip';
  return IrregularTypedQuestion(
    verb: verb,
    quizType: 'sentence',
    sentence: quiz.sentence,
    fields: [
      IrregularField(
        label: quiz.form.label,
        answer: quiz.answer,
        accepted: quiz.accepted,
      ),
    ],
    explanation: note,
  );
}

IrregularField _field(IrregularForm form, IrregularVerb verb) =>
    IrregularField(
      label: form.label,
      answer: verb.primaryOf(form),
      accepted: {for (final f in verb.formsOf(form)) normalizeAnswer(f)},
    );
