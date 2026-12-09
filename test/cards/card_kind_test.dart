// Card kind (word / phrase / sentence / ...): inference from the front text
// and source, the stored `kind` field, the JSON round-trip of the card
// origin fields, and the `word` rule: only a single pure English word is a
// word card, everything else term-like is a phrase — for new cards, for
// stored cards on load, and on sync.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/local_storage_io.dart';
import 'package:lingox/core/storage/local_store.dart';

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
      'Abandon',
      "don't",
      "o'clock",
      'well-known',
      'slow-burn',
      '**abandon**',
      '【查词】apple',
      '「abandon」',
    ];
    for (final front in words) {
      test('"$front" is a word', () {
        expect(textCardKind(front), 'word');
      });
    }

    const phrases = [
      'give up',
      'to give up',
      'to abandon',
      'an apple',
      'the sun',
      'a lot of',
      'in spite of the fact',
      'COVID-19',
      '放弃',
      '「放弃」的意思',
      '弹窗广告',
      '“永久封号”用英文怎么说？',
      '“弹窗广告”最常用的英语说法是？',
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
      '这是一个比较长的中文句子没有标点符号',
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

  group('markedCardExamples', () {
    test('a blockquote pair becomes one en — zh example', () {
      final back =
          '/trəˈdʒektəri/\n\n- *n.* 轨迹\n\n'
          '> The rocket followed a curved trajectory.\n'
          '> 火箭沿着一条曲线轨迹飞行。';
      expect(markedCardExamples(back), [
        'The rocket followed a curved trajectory. — 火箭沿着一条曲线轨迹飞行。',
      ]);
    });

    test('two blockquote examples stay apart', () {
      const back = '> First one.\n> 第一句。\n\n> Second one.\n> 第二句。';
      expect(markedCardExamples(back), [
        'First one. — 第一句。',
        'Second one. — 第二句。',
      ]);
    });

    test('English-only blockquote lines are separate examples', () {
      expect(markedCardExamples('> First example.\n> Second example.'), [
        'First example.',
        'Second example.',
      ]);
    });

    test('例： lines from the practice generators are taken as-is', () {
      final back =
          '答案：up\n\n例：They arrived at the hotel. — 他们抵达了酒店。\n'
          '例：Go on with your work.';
      expect(markedCardExamples(back), [
        'They arrived at the hotel. — 他们抵达了酒店。',
        'Go on with your work.',
      ]);
    });

    test('backs without markers have no marked examples', () {
      expect(markedCardExamples('/klɒ:z/\n\n- *n.* 子句, 条款'), isEmpty);
      expect(markedCardExamples(''), isEmpty);
      expect(markedCardExamples('a permanent ban'), isEmpty);
    });
  });

  group('isPureEnglishWord / normalizeCardKind', () {
    test('a single ASCII letter token (with marks/wrappers) is pure', () {
      for (final front in [
        'abandon',
        'Abandon',
        "don't",
        'well-known',
        '**abandon**',
        '【查词】apple',
        '「abandon」',
      ]) {
        expect(isPureEnglishWord(front), isTrue, reason: front);
      }
    });

    test('multi-word, Chinese, numeric and accented fronts are not pure', () {
      for (final front in [
        '',
        'to abandon',
        'an apple',
        'give up',
        '放弃',
        '“弹窗广告”最常用的英语说法是？',
        'COVID-19',
        'café',
        'word1',
      ]) {
        expect(isPureEnglishWord(front), isFalse, reason: front);
      }
    });

    test('normalizeCardKind demotes only word on a non-pure front', () {
      expect(normalizeCardKind('word', 'abandon'), 'word');
      expect(normalizeCardKind('word', 'give up'), 'phrase');
      expect(normalizeCardKind('word', '弹窗广告'), 'phrase');
      expect(normalizeCardKind('word', '“永久封号”用英文怎么说？'), 'phrase');
      expect(normalizeCardKind('phrase', 'abandon'), 'phrase');
      expect(normalizeCardKind('sentence', 'abandon'), 'sentence');
      expect(normalizeCardKind('grammar', 'give up'), 'grammar');
      expect(normalizeCardKind(null, 'abandon'), isNull);
      expect(normalizeCardKind(null, 'give up'), isNull);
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

    test('a stored word kind on a non-pure front reads as phrase', () {
      expect(_card(front: 'give up', kind: 'word').effectiveKind, 'phrase');
      expect(_card(front: '弹窗广告', kind: 'word').effectiveKind, 'phrase');
      expect(
        _card(front: '“永久封号”用英文怎么说？', kind: 'word').effectiveKind,
        'phrase',
      );
      // A pure word stored as word, and any other stored kind, is untouched.
      expect(_card(front: 'clause', kind: 'word').effectiveKind, 'word');
      expect(_card(front: 'abandon', kind: 'phrase').effectiveKind, 'phrase');
    });

    test('a Chinese query prompt infers phrase, not word', () {
      expect(
        inferCardKind(
          _card(front: '“弹窗广告”最常用的英语说法是？', source: 'query'),
        ),
        'phrase',
      );
      expect(inferCardKind(_card(front: '放弃')), 'phrase');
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

  group('repository guard and load migration', () {
    Future<StudyCard> add(
      LingoRepository repo,
      String front, {
      String? kind,
    }) => repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: front,
      back: 'back of $front',
      kind: kind,
    );

    test('add and update demote word for a non-pure front', () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();

      final zh = await add(repo, '弹窗广告', kind: 'word');
      expect(zh.kind, 'phrase');
      expect(zh.effectiveKind, 'phrase');

      final en = await add(repo, 'abandon', kind: 'word');
      expect(en.kind, 'word');

      final edited = await repo.updateStudyCard(
        en.copyWith(front: 'give up'),
      );
      expect(edited.kind, 'phrase');

      final grammar = await add(repo, 'Which is correct?', kind: 'grammar');
      expect(grammar.kind, 'grammar');
    });

    test('a hand-picked word kind on a two-token front is demoted', () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final card = await add(repo, 'to abandon', kind: 'word');
      expect(card.kind, 'phrase');
    });

    test('stored word kinds are demoted on load, persist, and sync', () async {
      final tmp = Directory.systemTemp.createTempSync('lingox_kind_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final path = '${tmp.path}/local_state.json';

      StudyCard legacy(int id, String front) => StudyCard(
        id: id,
        source: 'query',
        sourceLabel: 'AI查询',
        category: WritingIssueCategory.vocabulary,
        front: front,
        back: 'back of $front',
        createdAt: '2026-01-01T00:00:00Z',
        updatedAt: '2026-01-01T00:00:00Z',
        kind: 'word',
        ankiNoteId: id == 7 ? 424242 : null,
        ankiSyncStatus: id == 7 ? 'synced' : 'pending',
      );
      final zh = legacy(7, '“永久封号”用英文怎么说？');
      final en = legacy(8, 'clause');
      JsonLocalStore(path).writeSnapshot(
        LocalSnapshot(
          nextId: 100,
          collections: {
            LocalCollection.cards: [zh.toJson(), en.toJson()],
          },
          entityKeys: {
            '${SyncEntityType.studyCard}:7': 'sc_legacy7',
            '${SyncEntityType.studyCard}:8': 'sc_legacy8',
          },
          entityUpdatedAt: {
            '${SyncEntityType.studyCard}|sc_legacy7':
                '2026-01-01T00:00:00Z',
            '${SyncEntityType.studyCard}|sc_legacy8':
                '2026-01-01T00:00:00Z',
          },
        ),
      );

      final repo = LocalFallbackRepository(store: JsonLocalStore(path));
      await repo.init();
      final cards = await repo.listStudyCards();
      final migrated = cards.firstWhere((c) => c.id == 7);
      expect(migrated.kind, 'phrase');
      expect(migrated.effectiveKind, 'phrase');
      // Content and Anki state are untouched: no Anki re-upload.
      expect(migrated.updatedAt, zh.updatedAt);
      expect(migrated.ankiSyncStatus, 'synced');
      expect(cards.firstWhere((c) => c.id == 8).kind, 'word');

      // The corrected kind goes out on sync with a newer timestamp.
      final state = await repo.exportSyncState();
      final item = state.items.firstWhere((i) => i.syncKey == 'sc_legacy7');
      expect(item.payload['kind'], 'phrase');
      expect(
        DateTime.parse(item.clientUpdatedAt).isAfter(
          DateTime.parse('2026-01-01T00:00:00Z'),
        ),
        isTrue,
      );

      // And the correction was persisted, not just shown.
      final reopened = LocalFallbackRepository(store: JsonLocalStore(path));
      await reopened.init();
      final reloaded = (await reopened.listStudyCards()).firstWhere(
        (c) => c.id == 7,
      );
      expect(reloaded.kind, 'phrase');
    });
  });
}
