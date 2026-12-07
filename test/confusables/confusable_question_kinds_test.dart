// 易混词 true/false and input questions: the statements are really true or
// false, the typed answer takes the right word (any case) and not the other,
// and the header never names the answer.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/confusables/confusable_question.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_question.dart';

import '../practice/practice_test_support.dart';

final _group = ConfusableGroup(
  id: 'complement-compliment',
  words: [
    ConfusableWord(
      word: 'complement',
      pos: 'n./v.',
      meaningZh: '补充，互补',
      example: 'The wine is a complement to the meal.',
      exampleZh: '这酒与饭菜相配。',
    ),
    ConfusableWord(
      word: 'compliment',
      pos: 'n./v.',
      meaningZh: '赞美，恭维',
      example: 'She paid me a compliment.',
      exampleZh: '她赞美了我。',
    ),
  ],
  tip: 'complement 补充；compliment 赞美。',
  quizzes: [
    ConfusableQuiz(
      sentence: 'The teacher gave me a ___ on my neat handwriting.',
      answer: 'compliment',
      explanationZh: 'compliment 是赞美。',
    ),
    ConfusableQuiz(
      sentence: 'The red wine is a perfect ___ to the meal.',
      answer: 'complement',
      explanationZh: 'complement 是补充、相配。',
    ),
  ],
);

final _meaningStatement = RegExp(r'^(\w+) 的意思是「(.+)」$');

void main() {
  test('true/false statements are really true or false', () {
    var sentenceTf = 0;
    var meaningTf = 0;
    for (var n = 0; n < 40; n++) {
      final q = confusableQuestionFor(_group, n, progress: fuzzyProgress('g'));
      if (q is! PracticeTrueFalseQuestion) continue;
      if (q.quizType == 'sentence') {
        sentenceTf++;
        // The statement is one quiz sentence, filled with one of the words.
        final quiz = _group.quizzes.firstWhere(
          (z) => z.sentence.contains('___') && q.statement.startsWith(z.sentence.split('___').first),
        );
        final right = quiz.sentence.replaceFirst('___', quiz.answer);
        if (q.isTrue) {
          expect(q.statement, right, reason: 'n=$n');
        } else {
          expect(q.statement, isNot(right), reason: 'n=$n');
          expect(
            _group.wordStrings.any((w) => q.statement.contains(w)),
            isTrue,
            reason: 'n=$n',
          );
        }
        expect(q.answer, q.isTrue ? kTrueLabel : kFalseLabel);
      } else {
        meaningTf++;
        final m = _meaningStatement.firstMatch(q.statement);
        expect(m, isNotNull, reason: 'n=$n ${q.statement}');
        final word = _group.words.firstWhere((w) => w.word == m!.group(1));
        expect(
          m!.group(2) == word.meaningZh,
          q.isTrue,
          reason: 'n=$n ${q.statement}',
        );
      }
    }
    expect(sentenceTf, greaterThan(0));
    expect(meaningTf, greaterThan(0));
  });

  test('true/false answers are 对 or 错, and the options keep that order', () {
    final q = confusableQuestionFor(_group, 1, progress: fuzzyProgress('g'));
    expect(q, isA<PracticeTrueFalseQuestion>());
    expect(q.options, [kTrueLabel, kFalseLabel]);
    expect(q.answer, anyOf(kTrueLabel, kFalseLabel));
  });

  test('input: the sentence with a hint, the right word typed in any case', () {
    final q = confusableQuestionFor(_group, 0, progress: familiarProgress('g'));
    expect(q, isA<PracticeInput>());
    final input = q as PracticeInput;
    expect(input.sentence, 'The teacher gave me a ___ on my neat handwriting.');
    expect(input.hint, '（赞美，恭维）');
    expect(input.accepts('compliment'), isTrue);
    expect(input.accepts(' Compliment '), isTrue);
    expect(input.accepts('complement'), isFalse);
    expect(input.accepts(''), isFalse);
    expect(input.checkFields(['complement']), [false]);
    expect(input.checkFields(['COMPLIMENT']), [true]);
  });

  test('an input header never names the words', () {
    for (var n = 0; n < 12; n++) {
      for (final p in [null, fuzzyProgress('g'), familiarProgress('g')]) {
        final q = confusableQuestionFor(_group, n, progress: p);
        // Input hides the word set: the typed word is one of the two.
        if (q is PracticeInput) {
          expect(q.context, isNot(contains('compliment')), reason: 'n=$n');
          expect(q.context, isNot(contains('complement')), reason: 'n=$n');
        }
      }
    }
  });

  test('a group without quizzes never asks for input', () {
    final bare = ConfusableGroup(id: 'b', words: _group.words, quizzes: []);
    for (var n = 0; n < 8; n++) {
      expect(
        confusableQuestionFor(bare, n, progress: familiarProgress('b')),
        isNot(isA<PracticeInput>()),
      );
    }
  });
}
