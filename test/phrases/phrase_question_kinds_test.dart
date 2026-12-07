// 短语 true/false and input questions: the statements are really true or
// false, typed answers are accepted only when right (inflected forms only
// when the data lists them), and the header never names the phrase.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/phrases/phrase_question.dart';
import 'package:lingox/core/practice/practice_question.dart';

import '../practice/practice_test_support.dart';

const _giveUp = PhraseItem(
  id: 'give-up',
  phrase: 'give up',
  kind: PhraseKind.phrasal,
  level: 'B1',
  meaningZh: '放弃',
  forms: ['gives up', 'gave up', 'given up', 'giving up'],
  source: 'phrasal_verbs',
  quizzes: [
    PhraseQuiz(
      type: PhraseQuizType.particle,
      sentence: 'He gave ___ smoking last year.',
      answer: 'up',
      options: ['up', 'in', 'out', 'away'],
      explanationZh: 'give up 放弃。',
    ),
  ],
);

const _getUp = PhraseItem(
  id: 'get-up',
  phrase: 'get up',
  kind: PhraseKind.phrasal,
  level: 'A2',
  meaningZh: '起床',
  source: 'phrasal_verbs',
  quizzes: [
    PhraseQuiz(
      type: PhraseQuizType.particle,
      sentence: 'Unfortunately, I have to get ___ early every morning.',
      answer: 'up',
      options: ['up', 'on', 'off', 'out'],
      explanationZh: 'get up 起床。',
    ),
  ],
);

const _lookAfter = PhraseItem(
  id: 'look-after',
  phrase: 'look after',
  kind: PhraseKind.phrasal,
  meaningZh: '照顾',
  source: 'phrasal_verbs',
);

const _catalog = [_giveUp, _getUp, _lookAfter];

void main() {
  test('true/false never swaps particles: only meaning statements', () {
    // A swapped particle is often still good English with another phrasal
    // verb ("give in"), so such a statement can't honestly be marked 错.
    final seen = <bool>{};
    for (var n = 0; n < 24; n++) {
      final q = phraseQuestionFor(
        _giveUp,
        n,
        _catalog,
        progress: fuzzyProgress('give-up'),
      );
      if (q is! PracticeTrueFalseQuestion) continue;
      expect(q.quizType, 'meaning', reason: 'n=$n ${q.statement}');
      expect(q.statement, startsWith('「give up」的意思是'));
      seen.add(q.isTrue);
    }
    expect(seen, {true, false});
  });

  test('a meaning statement is true or false against the meaning', () {
    var checked = 0;
    for (var n = 1; n < 12; n += 2) {
      final q = phraseQuestionFor(
        _lookAfter,
        n,
        _catalog,
        progress: fuzzyProgress('look-after'),
      );
      if (q is! PracticeTrueFalseQuestion) continue;
      checked++;
      final shown = RegExp(r'「([^」]+)」$').firstMatch(q.statement)!.group(1);
      expect(shown == '照顾', q.isTrue, reason: q.statement);
    }
    expect(checked, greaterThan(0));
  });

  test('the particle is typed; the wrong particle is refused', () {
    final q = phraseQuestionFor(
      _getUp,
      1,
      _catalog,
      progress: familiarProgress('get-up'),
    );
    expect(q, isA<PracticeInput>());
    final input = q as PracticeInput;
    expect(
      input.sentence,
      'Unfortunately, I have to get ___ early every morning.',
    );
    expect(input.accepts('up'), isTrue);
    expect(input.accepts(' UP '), isTrue);
    expect(input.accepts('on'), isFalse);
    expect(input.context, '短语动词 · A2');
    expect(input.context, isNot(contains('get')));
  });

  test('a meaning input takes the phrase and its listed forms', () {
    // Familiar items get input on most tries; find the meaning one.
    final input = [
      for (var n = 0; n < 8; n++)
        phraseQuestionFor(
          _giveUp,
          n,
          _catalog,
          progress: familiarProgress('give-up'),
        ),
    ].whereType<PracticeInput>().firstWhere((q) => q.sentence.isEmpty);
    expect(input.meaning, '放弃');
    expect(input.accepts('give up'), isTrue);
    expect(input.accepts('Gave up'), isTrue);
    expect(input.accepts('get up'), isFalse);
    expect(input.context, isNot(contains('give')));
  });
}
