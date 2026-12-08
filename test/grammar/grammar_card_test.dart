import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/grammar/grammar_card.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';

final _catalog = GrammarCatalog(
  topics: [
    GrammarTopic(id: 'sva', nameZh: '主谓一致', summaryZh: '主谓要一致。'),
  ],
);

const _blankItem = GrammarItem(
  id: 'languagetool-1',
  topic: 'sva',
  wrong: 'Mary give her all.',
  right: 'Mary gives her all.',
  blank: 'Mary ___ her all.',
  answer: 'gives',
  wrongSpan: 'give',
  options: ['give', 'gives', 'giving'],
  note: 'The verb agrees with a third person singular subject.',
);

const _plainItem = GrammarItem(
  id: 'plain-1',
  topic: 'unknown',
  wrong: 'She is a honest woman.',
  right: 'She is an honest woman.',
);

void main() {
  group('grammarCardDraft', () {
    test('a blank item asks for the blank with its options', () {
      final d = grammarCardDraft(_blankItem, _catalog);
      expect(d.front, '语法 · 主谓一致\n\nMary ___ her all.（give / gives / giving）');
      expect(
        d.back,
        '答案：gives\n'
        '正确：Mary gives her all.\n'
        '错误：Mary give her all.\n'
        'The verb agrees with a third person singular subject.\n'
        '\n'
        '主谓一致：主谓要一致。',
      );
      expect(d.typingAnswer, 'gives');
      expect(d.tags, ['语法', 'grammar:languagetool-1']);
      expect(d.kind, 'grammar');
      expect(d.originContext, 'Mary gives her all.');
    });

    test('an item without a blank asks for the correction of the sentence', () {
      final d = grammarCardDraft(_plainItem, _catalog);
      expect(d.front, '语法\n\n改正这个句子：\nShe is a honest woman.');
      expect(
        d.back,
        '答案：She is an honest woman.\n'
        '正确：She is an honest woman.\n'
        '错误：She is a honest woman.',
      );
      expect(d.typingAnswer, 'She is an honest woman.');
      expect(d.tags, ['语法', 'grammar:plain-1']);
      expect(d.kind, 'grammar');
    });

    test('an unknown topic gives the plain header and no summary line', () {
      final d = grammarCardDraft(_plainItem, _catalog);
      expect(d.front.startsWith('语法\n\n'), isTrue);
      expect(d.back.endsWith('错误：She is a honest woman.'), isTrue);
    });
  });

  test('a grammar: tag makes the card kind grammar', () {
    expect(
      inferCardKindFrom(
        source: 'manual',
        category: WritingIssueCategory.vocabulary,
        front: 'anything',
        tags: const ['语法', 'grammar:x'],
      ),
      'grammar',
    );
  });
}
