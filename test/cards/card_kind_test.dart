// Card kind (word / phrase / sentence / ...): inference from the front text
// and source, the stored `kind` field, and the JSON round-trip of the card
// origin fields.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';

StudyCard _card({
  String front = 'front',
  String source = 'manual',
  WritingIssueCategory category = WritingIssueCategory.vocabulary,
  List<String> tags = const [],
  String? kind,
}) => StudyCard(
  id: 1,
  source: source,
  sourceLabel: 'test',
  category: category,
  front: front,
  back: 'back',
  tags: tags,
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  kind: kind,
);

void main() {
  group('textCardKind (front text)', () {
    const words = [
      'abandon',
      'to abandon',
      'an apple',
      'the sun',
      "don't",
      'well-known',
      'COVID-19',
      '「放弃」的意思',
      '**abandon**',
      '【查词】apple',
      '放弃',
    ];
    for (final front in words) {
      test('"$front" is a word', () {
        expect(textCardKind(front), 'word');
      });
    }

    const phrases = [
      'give up',
      'to give up',
      'a lot of',
      'in spite of the fact',
    ];
    for (final front in phrases) {
      test('"$front" is a phrase', () {
        expect(textCardKind(front), 'phrase');
      });
    }

    const sentences = [
      'How are you?',
      'I went home.',
      'in spite of the fact that',
      'e.g. this one',
      '哪个词表示「放弃」？（易混词）',
      'line one\n\nline two',
      'Some text; more',
    ];
    for (final front in sentences) {
      test('"$front" is a sentence', () {
        expect(textCardKind(front), 'sentence');
      });
    }

    test('empty front is other', () {
      expect(textCardKind('   '), 'other');
    });
  });

  group('inferCardKindFrom / inferCardKind', () {
    test('practice prefixes decide the practice kinds', () {
      expect(
        inferCardKind(_card(front: '辨析：affect\n\n哪个词…')),
        'confusable',
      );
      expect(
        inferCardKind(_card(front: '不规则动词：go（去）\n过去式？')),
        'irregular',
      );
      expect(inferCardKind(_card(front: '短语：give up\n\n…')), 'phrase');
    });

    test('practice tags decide the practice kinds', () {
      expect(
        inferCardKind(_card(front: 'Hi', tags: const ['confusable:a-b'])),
        'confusable',
      );
      expect(
        inferCardKind(_card(front: 'Hi', tags: const ['irregular:go'])),
        'irregular',
      );
      expect(
        inferCardKind(_card(front: 'Hi', tags: const ['phrase:give-up'])),
        'phrase',
      );
    });

    test('grammar categories decide grammar, whatever the front', () {
      for (final cat in [
        WritingIssueCategory.grammar,
        WritingIssueCategory.preposition,
        WritingIssueCategory.tense,
      ]) {
        expect(
          inferCardKind(
            _card(front: 'Which is correct?', source: 'chat', category: cat),
          ),
          'grammar',
        );
      }
    });

    test('style and other from chat or translation are sentences', () {
      expect(
        inferCardKind(
          _card(
            front: 'abandon',
            source: 'chat',
            category: WritingIssueCategory.style,
          ),
        ),
        'sentence',
      );
      expect(
        inferCardKind(
          _card(
            front: 'abandon',
            source: 'translation',
            category: WritingIssueCategory.other,
          ),
        ),
        'sentence',
      );
    });

    test('other sources fall through to the front text', () {
      expect(
        inferCardKind(
          _card(
            front: 'abandon',
            source: 'query',
            category: WritingIssueCategory.other,
          ),
        ),
        'word',
      );
      expect(
        inferCardKind(_card(front: 'give up', source: 'capture')),
        'phrase',
      );
    });

    test('effectiveKind prefers the stored kind', () {
      expect(_card(front: 'abandon').effectiveKind, 'word');
      expect(_card(front: 'abandon', kind: 'sentence').effectiveKind, 'sentence');
    });
  });

  group('kind labels and feature label', () {
    test('every kind has a Chinese label', () {
      expect(kCardKinds, hasLength(7));
      expect(cardKindLabel('word'), '单词');
      expect(cardKindLabel('phrase'), '短语');
      expect(cardKindLabel('sentence'), '句子');
      expect(cardKindLabel('grammar'), '语法');
      expect(cardKindLabel('confusable'), '易混词');
      expect(cardKindLabel('irregular'), '不规则动词');
      expect(cardKindLabel('other'), '其他');
    });

    test('feature label follows the source and practice tags', () {
      expect(cardFeatureLabel(_card(source: 'capture')), '划词翻译');
      expect(cardFeatureLabel(_card(source: 'query')), 'AI查询');
      expect(cardFeatureLabel(_card(source: 'chat')), 'AI对话');
      expect(cardFeatureLabel(_card(source: 'translation')), '翻译练习');
      expect(
        cardFeatureLabel(_card(tags: const ['phrase:x'])),
        '英语练习·短语',
      );
      expect(cardFeatureLabel(_card()), '手动添加');
    });
  });

  group('JSON', () {
    test('kind and origin fields round-trip', () {
      final card = _card(front: 'give up', kind: 'phrase').copyWith(
        originApp: 'Microsoft Edge',
        originTitle: 'Example page',
        originContext: 'They never gave up.',
        originUrl: 'https://example.com/a',
      );
      final json = card.toJson();
      expect(json['kind'], 'phrase');
      expect(json['originApp'], 'Microsoft Edge');
      expect(json['originUrl'], 'https://example.com/a');

      final back = StudyCard.fromJson(json);
      expect(back.kind, 'phrase');
      expect(back.originApp, 'Microsoft Edge');
      expect(back.originTitle, 'Example page');
      expect(back.originContext, 'They never gave up.');
      expect(back.originUrl, 'https://example.com/a');
    });

    test('old JSON without kind or origin fields loads with defaults', () {
      final old = <String, dynamic>{
        'id': 7,
        'source': 'chat',
        'sourceLabel': 'AI对话',
        'category': 'vocabulary',
        'front': 'abandon',
        'back': 'to leave',
        'createdAt': '2025-01-01T00:00:00Z',
        'updatedAt': '2025-01-01T00:00:00Z',
      };
      final card = StudyCard.fromJson(old);
      expect(card.kind, isNull);
      expect(card.originApp, '');
      expect(card.originTitle, '');
      expect(card.originContext, '');
      expect(card.originUrl, '');
      expect(card.effectiveKind, 'word');
    });

    test('an unknown stored kind is ignored', () {
      final json = _card(front: 'abandon').toJson()..['kind'] = 'nonsense';
      expect(StudyCard.fromJson(json).kind, isNull);
    });
  });
}
