// 不规则动词 questions: answer checking with spelling variants, the choice
// distractors, which quiz mode a verb gets, the sentence blank, the pattern
// tip and the study card.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/irregular/irregular_card.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/irregular/irregular_question.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';

import 'irregular_fixtures.dart';

/// A verb the learner knows well (familiar: a stability between the levels).
PracticeProgress _known(String id) => PracticeProgress(
  itemId: id,
  schedule: CardSchedule(
    state: CardSrsState.review,
    step: null,
    stability: 10,
    difficulty: 5,
    due: DateTime.now().add(const Duration(days: 1)),
    lastReview: DateTime.now(),
    reps: 2,
    lapses: 0,
  ),
  correct: 2,
  lastResult: 'right',
);

void main() {
  final verbs = fixtureVerbs();
  IrregularVerb verb(String id) => verbs.firstWhere((v) => v.id == id);

  group('answers', () {
    test('normalise: case and surrounding spaces do not count', () {
      expect(normalizeAnswer('  Went '), 'went');
      expect(normalizeAnswer('go   away'), 'go away');
    });

    test('a verb accepts every listed spelling, not others', () {
      final learn = verb('learn');
      expect(learn.accepts(IrregularForm.past, 'learned'), isTrue);
      expect(learn.accepts(IrregularForm.past, 'Learnt '), isTrue);
      expect(learn.accepts(IrregularForm.past, 'learne'), isFalse);
      expect(learn.accepts(IrregularForm.past, ''), isFalse);
      final get = verb('get');
      expect(get.accepts(IrregularForm.participle, 'gotten'), isTrue);
      expect(get.accepts(IrregularForm.past, 'gotten'), isFalse);
    });

    test('a typed question checks each field on its own', () {
      final q = IrregularTypedQuestion(
        verb: verb('go'),
        quizType: 'typing',
        fields: [
          IrregularField(
            label: '过去式',
            answer: 'went',
            accepted: {'went'},
          ),
          IrregularField(
            label: '过去分词',
            answer: 'gone',
            accepted: {'gone'},
          ),
        ],
        explanation: '',
      );
      expect(q, isA<PracticeTypedQuestion>());
      expect(q.answer, 'went gone');
      expect(q.options, isEmpty);
      expect(q.fieldLabels, ['过去式', '过去分词']);
      expect(q.checkFields(['went', 'gone']), [true, true]);
      expect(q.checkFields([' Went ', 'gon']), [true, false]);
      expect(q.checkFields(['', 'gone']), [false, true]);
    });
  });

  group('choice', () {
    test('the wrong forms are the regularised one, the other form, confusions',
        () {
      final go = verb('go');
      final pp = irregularQuestionFor(go, 1, null, verbs);
      expect(pp, isA<IrregularChoiceQuestion>());
      expect(pp.answer, 'gone');
      expect(pp.options, containsAll(['gone', 'goed', 'went']));
      expect(pp.options, hasLength(4));
      expect(pp.quizType, 'choice');
      expect(pp.explanation, startsWith('ABC 型：'));
    });

    test('a same-pattern confusion is offered when the others run out', () {
      final go = verb('go');
      final past = irregularQuestionFor(go, 0, null, verbs);
      expect(past.answer, 'went');
      // goed and gone come first; the rest are same-pattern verbs (fly, get).
      expect(past.options, containsAll(['went', 'goed', 'gone']));
      expect(past.options.any((o) => o == 'flew' || o == 'got'), isTrue);
    });

    test('a verb whose forms are all the base never offers the base again',
        () {
      final cut = verb('cut');
      final q = irregularQuestionFor(cut, 0, null, verbs);
      expect(q.options.first, 'cut');
      expect(q.options.skip(1), everyElement(isNot('cut')));
    });

    test('a learnt spelling is a right answer, never a distractor', () {
      final learn = verb('learn');
      final q = irregularQuestionFor(learn, 0, null, verbs);
      expect(q.answer, 'learned');
      expect(q.options, isNot(contains('learnt')));
    });

    test('regularizedForm follows the -ed rules', () {
      expect(regularizedForm('go'), 'goed');
      expect(regularizedForm('stop'), 'stopped');
      expect(regularizedForm('carry'), 'carried');
      expect(regularizedForm('visit'), 'visited');
      expect(regularizedForm('live'), 'lived');
    });
  });

  group('mode', () {
    test('a verb never answered gets a choice question', () {
      final q = irregularQuestionFor(verb('have'), 0, null, verbs);
      expect(q, isA<IrregularChoiceQuestion>());
    });

    test('a verb answered wrong last time gets a choice question again', () {
      final p = PracticeProgress(
        itemId: 'have',
        correct: 1,
        wrong: 1,
        lastResult: 'wrong',
      );
      expect(
        irregularQuestionFor(verb('have'), 2, p, verbs),
        isA<IrregularChoiceQuestion>(),
      );
    });

    test('a known verb gets typing, and the sentence blank every third try',
        () {
      final p = _known('go');
      final go = verb('go');
      expect(
        irregularQuestionFor(go, 0, p, verbs),
        isA<IrregularTypedQuestion>(),
      );
      final blank = irregularQuestionFor(go, 2, p, verbs);
      expect(blank, isA<IrregularTypedQuestion>());
      expect((blank as IrregularTypedQuestion).quizType, 'sentence');
      expect(blank.sentence.contains('___'), isTrue);
      expect(blank.fieldLabels, ['过去式']);
      expect(blank.checkFields(['went']), [true]);
      expect(blank.checkFields(['wen']), [false]);
    });

    test('a verb without a sentence blank is only typed', () {
      final p = _known('buy');
      final q = irregularQuestionFor(verb('buy'), 2, p, verbs);
      expect((q as IrregularTypedQuestion).quizType, 'typing');
    });
  });

  test('the pattern tip lists the verbs of the same pattern', () {
    expect(
      patternTip(verb('learn'), verbs),
      'ABB 型：have-had-had, buy-bought-bought, bring-brought-brought',
    );
  });

  test('an item without its forms is dropped, the rest stay', () {
    expect(verbs, hasLength(10));
    expect(verbs.map((v) => v.id), isNot(contains('broken')));
  });

  test('the short meaning is the part before the first comma', () {
    expect(shortMeaningOf('去，走'), '去');
    expect(shortMeaningOf('有；拥有'), '有');
    expect(verb('go').shortMeaning, '去');
  });

  test('the study card asks for both forms and answers with them', () {
    final draft = irregularCardDraft(verb('go'));
    expect(draft.front, '不规则动词：go（去）\n\n过去式 / 过去分词？');
    expect(draft.typingAnswer, 'went gone');
    expect(draft.back.split('\n').first, 'go — went — gone');
    expect(draft.tags, ['不规则动词', 'irregular:go']);
    expect(draft.back, contains('> I went to school by bus.'));
  });
}
