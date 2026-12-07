import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/confusables/confusable_question.dart';
import 'package:lingox/core/models/confusable_models.dart';

const _words = [
  ConfusableWord(
    word: 'a',
    pos: 'n.',
    meaningZh: '甲',
    example: 'a',
    exampleZh: '甲',
  ),
  ConfusableWord(
    word: 'b',
    pos: 'v.',
    meaningZh: '乙',
    example: 'b',
    exampleZh: '乙',
  ),
  ConfusableWord(
    word: 'c',
    pos: '',
    meaningZh: '丙',
    example: 'c',
    exampleZh: '丙',
  ),
];

void main() {
  test('a group without quizzes yields meaning questions only', () {
    const group = ConfusableGroup(id: 'g', words: _words, quizzes: []);
    for (var n = 0; n < 9; n++) {
      final q = confusableChoiceFor(group, n);
      expect(q.type, ConfusableQuizType.meaning, reason: 'n=$n');
      expect(group.wordStrings, contains(q.answer), reason: 'n=$n');
      expect(q.answer, _words[n % _words.length].word, reason: 'n=$n');
      expect(q.meaningZh, _words[n % _words.length].meaningZh);
      expect(q.explanationZh, isEmpty);
      expect(q.sentence, isEmpty);
    }
  });

  test('a group with quizzes asks a meaning question every third attempt', () {
    const group = ConfusableGroup(
      id: 'g',
      words: _words,
      quizzes: [
        ConfusableQuiz(sentence: 'x ___ y', answer: 'a', explanationZh: '因为a'),
        ConfusableQuiz(sentence: 'p ___', answer: 'b', explanationZh: '因为b'),
      ],
    );
    final types = [
      for (var n = 0; n < 6; n++) confusableChoiceFor(group, n).type,
    ];
    expect(types, [
      ConfusableQuizType.sentence,
      ConfusableQuizType.sentence,
      ConfusableQuizType.meaning,
      ConfusableQuizType.sentence,
      ConfusableQuizType.sentence,
      ConfusableQuizType.meaning,
    ]);

    final first = confusableChoiceFor(group, 0);
    expect(first.sentence, 'x ___ y');
    expect(first.answer, 'a');
    expect(first.explanationZh, '因为a');
    expect(confusableChoiceFor(group, 1).answer, 'b');

    // Meaning questions use the words in turn: (n ~/ 3) % words.length.
    expect(confusableChoiceFor(group, 2).answer, 'a');
    expect(confusableChoiceFor(group, 5).answer, 'b');
    expect(confusableChoiceFor(group, 8).answer, 'c');
    expect(confusableChoiceFor(group, 8).meaningZh, '丙');
    expect(confusableChoiceFor(group, 8).pos, '');
  });
}
