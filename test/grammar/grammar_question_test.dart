import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/grammar/grammar_question.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';

const _sva = GrammarTopic(id: 'sva', nameZh: '主谓一致', summaryZh: '主谓要一致。');
const _articles = GrammarTopic(id: 'articles', nameZh: '冠词');

final _catalog = GrammarCatalog(
  topics: [_sva, _articles],
  items: const [],
);

const _blankItem = GrammarItem(
  id: 'blank',
  topic: 'sva',
  wrong: 'Mary give her all.',
  right: 'Mary gives her all.',
  blank: 'Mary ___ her all.',
  answer: 'gives',
  wrongSpan: 'give',
  alternatives: ['gives it'],
  options: ['give', 'gives', 'giving'],
  note: 'The verb agrees with a third person singular subject.',
);

const _noBlankItem = GrammarItem(
  id: 'plain',
  topic: 'articles',
  wrong: 'She is a honest woman.',
  right: 'She is an honest woman.',
  note: 'Use an before a vowel sound.',
);

const _longItem = GrammarItem(
  id: 'long',
  topic: 'unknown',
  wrong: 'He was going out with her for years.',
  right: 'He had been going out with her for years.',
  blank: 'He ___ for years.',
  answer: 'had been going out with her',
  wrongSpan: 'was going',
);

PracticeProgress _progress({String? manualLevel}) => PracticeProgress(
  itemId: 'blank',
  schedule: null,
  correct: 0,
  wrong: 0,
  lastResult: null,
  starred: false,
  introducedAt: null,
  updatedAt: '2026-12-07T10:00:00.000Z',
  manualLevel: manualLevel,
);

void main() {
  group('kinds', () {
    test('a new item is asked as a choice for every attempt', () {
      for (var n = 0; n < 12; n++) {
        final q = grammarQuestionFor(_blankItem, n, _catalog);
        expect(q, isA<GrammarQuestion>(), reason: 'n=$n');
      }
    });

    test('a mastered item is asked as input, with a choice every fourth try',
        () {
      final progress = _progress(manualLevel: 'mastered');
      for (var n = 0; n < 12; n++) {
        final q = grammarQuestionFor(
          _blankItem,
          n,
          _catalog,
          progress: progress,
        );
        if (n % 4 == 3) {
          expect(q, isA<GrammarQuestion>(), reason: 'n=$n');
        } else {
          expect(q, isA<PracticeInput>(), reason: 'n=$n');
        }
      }
    });

    test('a wrong last answer forces a choice', () {
      final progress = PracticeProgress(
        itemId: 'blank',
        schedule: null,
        correct: 0,
        wrong: 1,
        lastResult: 'wrong',
        starred: false,
        introducedAt: null,
        updatedAt: '2026-12-07T10:00:00.000Z',
        manualLevel: 'mastered',
      );
      for (var n = 0; n < 12; n++) {
        expect(
          grammarQuestionFor(_blankItem, n, _catalog, progress: progress),
          isA<GrammarQuestion>(),
          reason: 'n=$n',
        );
      }
    });
  });

  group('choice', () {
    test('a blank item gives the blank, with the answer once in the options',
        () {
      for (var n = 0; n < 12; n++) {
        final q = grammarQuestionFor(_blankItem, n, _catalog)
            as GrammarQuestion;
        expect(q.options.where((o) => o == q.answer), hasLength(1));
        if (n % 3 == 2) {
          expect(q.type, GrammarQuizType.sentence, reason: 'n=$n');
          expect(q.answer, _blankItem.right);
          expect(q.options, [_blankItem.right, _blankItem.wrong]);
        } else {
          expect(q.type, GrammarQuizType.blank, reason: 'n=$n');
          expect(q.answer, 'gives');
          expect(q.sentence, _blankItem.blank);
          expect(q.options, ['give', 'gives', 'giving']);
        }
      }
    });

    test('an item without a blank asks the whole sentence', () {
      for (var n = 0; n < 12; n++) {
        final q = grammarQuestionFor(_noBlankItem, n, _catalog)
            as GrammarQuestion;
        expect(q.type, GrammarQuizType.sentence, reason: 'n=$n');
        expect(q.answer, _noBlankItem.right);
        expect(q.options, [_noBlankItem.right, _noBlankItem.wrong]);
        expect(q.quizType, 'sentence');
      }
    });

    test('a blank with a long answer is still asked as a blank choice', () {
      final q = grammarQuestionFor(_longItem, 0, _catalog) as GrammarQuestion;
      expect(q.type, GrammarQuizType.blank);
      expect(q.options, ['had been going out with her', 'was going']);
    });
  });

  group('true or false', () {
    test('the truth is the hash of id and attempt and matches the statement', () {
      final truths = <bool>[];
      for (var n = 0; n < 12; n++) {
        final q = grammarQuestionFor(
          _blankItem,
          n,
          _catalog,
          quizKind: 'trueFalse',
        );
        expect(q, isA<PracticeTrueFalseQuestion>(), reason: 'n=$n');
        final tf = q as PracticeTrueFalseQuestion;
        expect(
          tf.isTrue,
          practiceStatementIsTrue(_blankItem.id, n),
          reason: 'n=$n',
        );
        expect(
          tf.statement,
          tf.isTrue ? _blankItem.right : _blankItem.wrong,
          reason: 'n=$n',
        );
        expect(tf.quizType, 'judge');
        expect(tf.label, '这句话语法正确吗？');
        truths.add(tf.isTrue);
      }
      expect(truths, contains(true));
      expect(truths, contains(false));
    });

    test('a learning item alternates choice and true or false', () {
      final progress = PracticeProgress(
        itemId: 'blank',
        schedule: CardSchedule(
          state: CardSrsState.review,
          step: null,
          stability: 1,
          difficulty: 4.5,
          due: DateTime.utc(2027, 1, 2),
          lastReview: DateTime.utc(2026, 12, 7),
          reps: 1,
          lapses: 0,
        ),
        correct: 1,
        wrong: 0,
        lastResult: 'right',
        starred: false,
        introducedAt: null,
        updatedAt: '2026-12-07T10:00:00.000Z',
      );
      for (var n = 0; n < 12; n++) {
        final q = grammarQuestionFor(_blankItem, n, _catalog, progress: progress);
        expect(
          q,
          n.isEven ? isA<GrammarQuestion>() : isA<PracticeTrueFalse>(),
          reason: 'n=$n',
        );
      }
    });
  });

  group('input', () {
    test('typed answers match the answer or an alternative, ignoring case', () {
      final q = grammarQuestionFor(
        _blankItem,
        1,
        _catalog,
        quizKind: 'input',
      ) as PracticeInput;
      expect(q.accepts('gives'), isTrue);
      expect(q.accepts(' GIVES '), isTrue);
      expect(q.accepts('gives it'), isTrue);
      expect(q.accepts('give'), isFalse);
      expect(q.accepts(''), isFalse);
      expect(q.quizType, 'correct');
      expect(q.sentence, _blankItem.blank);
      expect(q.hint, '原句：${_blankItem.wrong}');
    });

    test('an input on an item without a blank falls back to a choice', () {
      final q = grammarQuestionFor(
        _noBlankItem,
        1,
        _catalog,
        quizKind: 'input',
      );
      expect(q, isA<GrammarQuestion>());
    });

    test('an item with a long answer does not take input', () {
      final q = grammarQuestionFor(
        _longItem,
        1,
        _catalog,
        quizKind: 'input',
      );
      expect(q, isA<GrammarQuestion>());
    });
  });

  group('context and explanation', () {
    test('the context names the topic and never gives the answer', () {
      for (final item in [_blankItem, _noBlankItem]) {
        for (final progress in [null, _progress(manualLevel: 'mastered')]) {
          for (var n = 0; n < 12; n++) {
            for (final kind in kQuizKinds) {
              final q = grammarQuestionFor(
                item,
                n,
                _catalog,
                progress: progress,
                quizKind: kind,
              );
              expect(q.context, isNot(contains(item.right)));
              if (item.answer.isNotEmpty) {
                expect(q.context, isNot(contains(item.answer)));
              }
              expect(q.context, startsWith('语法'));
            }
          }
        }
      }
      expect(grammarContext(_blankItem, _catalog), '语法 · 主谓一致');
    });

    test('an unknown topic gives the plain 语法 header', () {
      expect(grammarContext(_longItem, _catalog), '语法');
    });

    test('the explanation gives the correction, the error and the note', () {
      expect(
        grammarExplanation(_blankItem, _catalog),
        '正确：Mary gives her all.\n'
        '错误：Mary give her all.\n'
        'The verb agrees with a third person singular subject.',
      );
      expect(
        grammarExplanation(_longItem, _catalog),
        '正确：He had been going out with her for years.\n'
        '错误：He was going out with her for years.',
      );
    });
  });
}
