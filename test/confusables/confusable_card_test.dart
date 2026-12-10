import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/confusables/confusable_card.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

const _words = [
  ConfusableWord(
    word: 'a',
    pos: 'n.',
    phonetic: '/ˈeɪ/',
    meaningZh: '甲',
    example: 'a is first',
    exampleZh: '甲排第一',
  ),
  ConfusableWord(
    word: 'b',
    pos: 'v.',
    meaningZh: '乙',
    example: 'b bites',
    exampleZh: '',
  ),
];

void main() {
  const quizGroup = ConfusableGroup(
    id: 'ab',
    words: _words,
    note: ['a 是名词', 'b 是动词'],
    tip: '名词a，动词b',
    quizzes: [
      ConfusableQuiz(
        sentence: 'The ___ is here.',
        answer: 'a',
        explanationZh: '这里指名词。',
      ),
    ],
  );

  const meaningGroup = ConfusableGroup(
    id: 'ab-meaning',
    words: _words,
    quizzes: [],
  );

  test('a sentence draft has the 辨析 line, blank line and blanked sentence', () {
    final d = confusableCardDraft(quizGroup);
    expect(d.front, '辨析：a / b\n\nThe ___ is here.（a / b）');
    expect(d.typingAnswer, 'a');
    expect(d.back, startsWith('答案：a\n这里指名词。\n\n'));
    expect(d.back, contains('a /ˈeɪ/ n. 甲'));
    expect(d.back, contains('b v. 乙'));
    expect(d.back, contains('> a is first\n> 甲排第一'));
    expect(d.back, contains('辨析：\n· a 是名词\n· b 是动词'));
    expect(d.back, endsWith('口诀：名词a，动词b'));
    expect(d.tags, contains('易混词'));
    expect(d.tags, contains('confusable:ab'));
  });

  test('a quiz-less draft asks for the meaning of the first word', () {
    final d = confusableCardDraft(meaningGroup);
    expect(d.front, startsWith('辨析：a / b\n\n哪个词表示'));
    expect(d.front, contains('「甲（n.）」'));
    expect(d.front, endsWith('（a / b）'));
    expect(d.typingAnswer, 'a');
    expect(d.back, startsWith('答案：a\n\na'));
    expect(d.back, isNot(contains('口诀')));
    expect(d.back, isNot(contains('辨析：')));
  });

  test('adding a card twice returns added, then exists', () async {
    final repo = LocalFallbackRepository.inMemory();
    expect(await confusableCardGroupIds(repo), isEmpty);

    expect(
      await addConfusableCard(repo, quizGroup),
      ConfusableCardResult.added,
    );
    expect(
      await addConfusableCard(repo, quizGroup),
      ConfusableCardResult.exists,
    );
    expect(await confusableCardGroupIds(repo), {'ab'});

    expect(
      await addConfusableCard(repo, meaningGroup),
      ConfusableCardResult.added,
    );
    expect(await confusableCardGroupIds(repo), {'ab', 'ab-meaning'});
  });
}
