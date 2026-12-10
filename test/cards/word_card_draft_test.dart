// The shared word-card template: one builder for every term-card creator
// (capture, 墨墨错词, AI对话收词, 练习模块), one saver, one example format.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/features/capture/capture_card.dart';

DictLookup _lookup({
  List<DictExample> examples = const [],
  String? inflectionNote,
}) => DictLookup(
  query: 'abandon',
  inflectionNote: inflectionNote,
  entry: DictEntry(
    word: 'abandon',
    phonetic: "ə'bændən",
    senses: const [DictSense(pos: 'vt.', meaning: '放弃, 抛弃')],
    tags: const [],
    collins: 0,
    oxford3000: false,
    rank: 0,
    forms: const {},
    extras: DictExtras(examples: examples),
  ),
);

void main() {
  group('buildWordCardDraft', () {
    test('context example first, then dict examples, capped at two', () {
      final draft = buildWordCardDraft(
        front: 'abandon',
        dict: _lookup(
          examples: const [
            DictExample(en: 'I will not abandon you.', zh: '我不会放弃你的。'),
            DictExample(en: 'Never abandon your dreams.', zh: '永远不要放弃你的梦想。'),
          ],
        ),
        contextExample: const WordCardExample(
          en: 'He abandoned the plan yesterday.',
          zh: '他昨天放弃了计划。',
        ),
        source: 'chat',
        sourceLabel: '日常对话',
      );
      expect(draft.back, startsWith("/ə'bændən/"));
      expect(draft.back, contains('- *vt.* 放弃, 抛弃'));
      expect(
        draft.back,
        contains('> He abandoned the plan yesterday.\n> 他昨天放弃了计划。'),
      );
      expect(
        draft.back.indexOf('He abandoned the plan'),
        lessThan(draft.back.indexOf('I will not abandon you')),
      );
      expect(draft.back, contains('> I will not abandon you.'));
      expect(draft.back, isNot(contains('Never abandon your dreams')));
      expect(draft.kind, 'word');
    });

    test('duplicate examples are de-duplicated by English text', () {
      final draft = buildWordCardDraft(
        front: 'abandon',
        dict: _lookup(
          examples: const [
            DictExample(en: 'I will not abandon you.', zh: '我不会放弃你的。'),
          ],
        ),
        contextExample: const WordCardExample(
          en: 'I will not abandon you.',
          zh: '上下文里的译法。',
        ),
        source: 'chat',
        sourceLabel: '日常对话',
      );
      // The context example wins; the identical dictionary one is dropped.
      expect('> I will not abandon you.'.allMatches(draft.back), hasLength(1));
      expect(draft.back, contains('> 上下文里的译法。'));
      expect(draft.back, isNot(contains('> 我不会放弃你的。')));
    });

    test('inflection note from the lookup lands under the phonetic', () {
      final draft = buildWordCardDraft(
        front: 'abandon',
        dict: _lookup(inflectionNote: 'abandoned 是 abandon 的过去式'),
        source: 'maimemo',
        sourceLabel: '墨墨错词',
      );
      expect(draft.back.split('\n'), contains('abandoned 是 abandon 的过去式'));
    });

    test('fallback meaning only fills in when there are no senses', () {
      final withDict = buildWordCardDraft(
        front: 'abandon',
        dict: _lookup(),
        fallbackMeaning: '自己填的意思',
        source: 'chat',
        sourceLabel: '日常对话',
      );
      expect(withDict.back, contains('- *vt.* 放弃, 抛弃'));
      expect(withDict.back, isNot(contains('自己填的意思')));

      final preferred = buildWordCardDraft(
        front: 'abandon',
        dict: _lookup(),
        fallbackMeaning: '自己填的意思',
        preferFallbackMeaning: true,
        source: 'chat',
        sourceLabel: '日常对话',
      );
      expect(preferred.back, contains('自己填的意思'));
      expect(preferred.back, isNot(contains('- *vt.*')));

      final noDict = buildWordCardDraft(
        front: 'take off',
        fallbackMeaning: '起飞',
        contextExample: const WordCardExample(
          en: 'The plane took off on time.',
        ),
        source: 'chat',
        sourceLabel: '日常对话',
      );
      expect(noDict.back, '起飞\n\n> The plane took off on time.');
      expect(noDict.kind, 'phrase');
    });
  });

  group('addWordCard', () {
    test('saves once, then reports exists for the same front', () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final draft = buildWordCardDraft(
        front: 'abandon',
        dict: _lookup(),
        source: 'maimemo',
        sourceLabel: '墨墨错词',
        tags: const ['墨墨错词'],
      );
      expect(await addWordCard(repo, draft), WordCardAddResult.added);
      expect(await addWordCard(repo, draft), WordCardAddResult.exists);
      final card = (await repo.listStudyCards()).single;
      expect(card.source, 'maimemo');
      expect(card.sourceLabel, '墨墨错词');
      expect(card.tags, ['墨墨错词']);
      expect(card.kind, 'word');
    });
  });

  test('CaptureCardDraft round-trips tags and origin through JSON', () {
    const draft = CaptureCardDraft(
      front: 'abandon',
      back: 'b',
      category: WritingIssueCategory.vocabulary,
      source: 'query',
      sourceLabel: 'AI查询',
      tags: ['AI查询', '查词'],
      originApp: 'LingoX',
      originTitle: 'AI查询',
      originContext: 'what does abandon mean',
    );
    final restored = CaptureCardDraft.fromJson(draft.toJson());
    expect(restored.tags, ['AI查询', '查词']);
    expect(restored.sourceLabel, 'AI查询');
    expect(restored.originApp, 'LingoX');
    expect(restored.originTitle, 'AI查询');
    final saved = restored.toWordCardDraft();
    expect(saved.tags, ['AI查询', '查词']);
    expect(saved.sourceLabel, 'AI查询');
  });
}
