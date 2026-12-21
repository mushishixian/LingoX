import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/dictionary/ai_info_sync.dart';
import 'package:lingox/core/dictionary/dict_example_store.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

AiWordInfo _info({
  List<String> mnemonics = const ['联想钩子'],
  List<String> supplements = const [],
}) => AiWordInfo(
  word: 'testword',
  enrich: {
    'senses': [
      {'pos': 'v.', 'meaning': '新释义'},
    ],
    'examples': [
      {'en': 'Use testword daily.', 'zh': '每天用这个词。'},
    ],
  },
  mnemonics: mnemonics,
  supplements: supplements,
  updatedAt: '2026-12-13T00:00:00Z',
);

const _back = '/testwɜːd/\n\n- *v.* 旧释义';

void main() {
  test('appendAiInfoToCardBack adds missing senses, examples, mnemonics', () {
    final result = appendAiInfoToCardBack(_back, _info());
    expect(result, contains('- *v.* 新释义'));
    expect(result, contains('> Use testword daily.'));
    expect(result, contains('> 每天用这个词。'));
    expect(result, contains('助记：\n- 联想钩子'));
    // Original content preserved.
    expect(result, contains('- *v.* 旧释义'));
  });

  test('appendAiInfoToCardBack is idempotent', () {
    final once = appendAiInfoToCardBack(_back, _info());
    expect(appendAiInfoToCardBack(once, _info()), once);
  });

  test('appendAiInfoToCardBack replaces the mnemonics block on edit', () {
    final withOld = appendAiInfoToCardBack(_back, _info());
    final edited = appendAiInfoToCardBack(withOld, _info(mnemonics: ['新钩子']));
    expect(edited, contains('助记：\n- 新钩子'));
    expect(edited, isNot(contains('联想钩子')));
    // Examples are not duplicated by the edit pass.
    expect('Use testword daily.'.allMatches(edited), hasLength(1));
  });

  test('cardBackWithoutMnemonics drops the synced mnemonic block', () {
    final withMnemonic = appendAiInfoToCardBack(_back, _info());
    final stripped = cardBackWithoutMnemonics(withMnemonic);
    expect(stripped, isNot(contains('助记：')));
    expect(stripped, isNot(contains('联想钩子')));
    expect(stripped, contains('- *v.* 旧释义'));
    expect(stripped, contains('> Use testword daily.'));
    // No mnemonics block: unchanged.
    expect(cardBackWithoutMnemonics(_back), _back);
  });

  test('supplements sync as their own block, replaced and stripped', () {
    final info = _info(supplements: ['第一段补充\n第二行']);
    final withSupplements = appendAiInfoToCardBack(_back, info);
    expect(withSupplements, contains('AI 补充解释：\n- 第一段补充\n第二行'));
    // Idempotent and replaces the block wholesale on update.
    expect(appendAiInfoToCardBack(withSupplements, info), withSupplements);
    final replaced = appendAiInfoToCardBack(
      withSupplements,
      _info(supplements: ['新的补充']),
    );
    expect(replaced, contains('AI 补充解释：\n- 新的补充'));
    expect(replaced, isNot(contains('第一段补充')));
    // Stripping keeps the rest of the back intact.
    final stripped = cardBackWithoutSupplements(withSupplements);
    expect(stripped, isNot(contains('AI 补充解释')));
    expect(stripped, isNot(contains('第一段补充')));
    expect(stripped, contains('- *v.* 旧释义'));
    expect(stripped, contains('助记：\n- 联想钩子'));
    expect(cardBackWithoutSupplements(_back), _back);
  });

  test('new AI助记/补充 with empty data removes the stale synced block', () {
    final withBoth = appendAiInfoToCardBack(
      _back,
      _info(mnemonics: ['旧钩子'], supplements: ['旧补充']),
    );
    expect(withBoth, contains('助记：'));
    expect(withBoth, contains('AI 补充解释：'));
    final cleared = appendAiInfoToCardBack(
      withBoth,
      _info(mnemonics: const [], supplements: const []),
    );
    expect(cleared, isNot(contains('助记：')));
    expect(cleared, isNot(contains('旧钩子')));
    expect(cleared, isNot(contains('AI 补充解释：')));
    expect(cleared, contains('- *v.* 旧释义'));
  });

  test('AI examples are capped at two everywhere', () {
    final info = AiWordInfo(
      word: 'testword',
      enrich: {
        'examples': [
          {'en': 'One testword.', 'zh': '一'},
          {'en': 'Two testword.', 'zh': '二'},
          {'en': 'Three testword.', 'zh': '三'},
        ],
      },
    );
    expect(aiInfoExamples(info), hasLength(2));
    final back = appendAiInfoToCardBack('', info);
    expect(back, contains('One testword.'));
    expect(back, contains('Two testword.'));
    expect(back, isNot(contains('Three testword.')));
  });

  test('normalizeAiSupplementText collapses blank lines', () {
    expect(normalizeAiSupplementText('  第一行\n\n第二行  '), '第一行\n第二行');
  });

  test('parseAiSupplementBlock reads the synced block', () {
    const back = 'vt. 放弃\n\nAI 补充解释：\n- **第一行**\n续行\n- 第二条';
    final parsed = parseAiSupplementBlock(back);
    expect(parsed.found, isTrue);
    expect(parsed.items, ['**第一行**\n续行', '第二条']);
    expect(parseAiSupplementBlock('vt. 放弃').found, isFalse);
    final empty = parseAiSupplementBlock('vt. 放弃\n\nAI 补充解释：');
    expect(empty.found, isTrue);
    expect(empty.items, isEmpty);
  });

  test('dictionary sync is write-once per word', () async {
    final dir = Directory.systemTemp.createTempSync('ai_info_sync_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = DictExampleStore.atPath('${dir.path}/dict_examples.json');

    await syncAiInfoToDictionary(_info(), store: store);
    await syncAiInfoToDictionary(
      AiWordInfo(
        word: 'testword',
        enrich: {
          'examples': [
            {'en': 'A completely different sentence.', 'zh': '另一句。'},
          ],
        },
        mnemonics: const ['别的钩子'],
        updatedAt: '2026-12-14T00:00:00Z',
      ),
      store: store,
    );

    final stored = store.examplesFor('testword');
    expect(stored.map((e) => e.en), ['Use testword daily.']);
  });

  test('mnemonic save syncs the card but not the dictionary', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: 'testword',
      back: _back,
    );
    final dir = Directory.systemTemp.createTempSync('ai_info_sync_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = DictExampleStore.atPath('${dir.path}/dict_examples.json');

    await syncAiInfoAfterSave(repo, _info(), store: store, toDictionary: false);

    expect(store.examplesFor('testword'), isEmpty);
    final card = await repo.findStudyCardByFront('testword');
    expect(card!.back, contains('助记：\n- 联想钩子'));
  });

  test('repairAiInfo backfills dictionary and cards once', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: 'testword',
      back: _back,
    );
    await repo.saveAiWordInfo(_info());

    final dir = Directory.systemTemp.createTempSync('ai_info_sync_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = DictExampleStore.atPath('${dir.path}/dict_examples.json');

    final first = await repairAiInfo(repo, store: store);
    expect(first.dictionaryWords, 1);
    expect(first.cardsUpdated, 1);
    expect(
      store.examplesFor('testword').map((e) => e.en),
      contains('Use testword daily.'),
    );
    final card = await repo.findStudyCardByFront('testword');
    expect(card!.back, contains('助记：\n- 联想钩子'));
    expect(card.back, contains('> Use testword daily.'));

    final second = await repairAiInfo(repo, store: store);
    expect(second.cardsUpdated, 0);
  });
}
