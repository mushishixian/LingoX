// AI word info (AI完善 + AI助记）: persisted per word, survives a SQLite
// restart, and cloud-syncs as the word_ai_info entity (delete tombstones).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';

const _cheongsam = AiWordInfo(
  word: 'cheongsam',
  enrich: {
    'phonetic': 'tʃɒŋˈsɑːm',
    'senses': [
      {'pos': 'n.', 'meaning': '旗袍'},
    ],
    'examples': [
      {'en': 'She wore a cheongsam.', 'zh': '她穿着旗袍。'},
    ],
  },
  mnemonics: ['【场景故事】穿着旗袍的女士走过老街。'],
  updatedAt: '2026-12-10T00:00:00.000Z',
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ai_word_info_');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test(
    'AI word info persists across a SQLite restart; delete removes',
    () async {
      final path = '${tmp.path}/lingox.db';
      final store = SqliteLocalStore.open(path)..ensureSchema();
      final repo = LocalFallbackRepository(store: store);
      await repo.init();
      await repo.saveAiWordInfo(_cheongsam);
      expect(
        (await repo.getAiWordInfo('Cheongsam'))?.enrich['phonetic'],
        'tʃɒŋˈsɑːm',
      );
      expect(await repo.getAiWordInfo('cheongsam'), isNotNull);
      store.close();

      final reopened = LocalFallbackRepository(
        store: SqliteLocalStore.open(path)..ensureSchema(),
      );
      await reopened.init();
      final loaded = await reopened.getAiWordInfo('cheongsam');
      expect(loaded?.mnemonics, ['【场景故事】穿着旗袍的女士走过老街。']);
      expect((await reopened.listAiWordInfos()).map((i) => i.word), [
        'cheongsam',
      ]);

      await reopened.deleteAiWordInfo('cheongsam');
      expect(await reopened.getAiWordInfo('cheongsam'), isNull);
      expect(await reopened.listAiWordInfos(), isEmpty);
    },
  );

  test('AI word info syncs as word_ai_info; delete tombstones', () async {
    final source = LocalFallbackRepository.inMemory();
    await source.saveAiWordInfo(_cheongsam);
    await source.saveAiWordInfo(
      const AiWordInfo(
        word: 'qipao',
        mnemonics: ['【谐音】旗袍 qipao。'],
        updatedAt: '2026-12-10T00:00:00.000Z',
      ),
    );

    final state = await source.exportSyncState();
    final items = state.items
        .where((i) => i.entityType == SyncEntityType.wordAiInfo)
        .toList();
    expect(items.map((i) => i.syncKey), containsAll(['cheongsam', 'qipao']));
    expect(SyncEntityType.ordered, contains(SyncEntityType.wordAiInfo));
    expect(SyncEntityType.wordAiInfo, 'word_ai_info');

    final target = LocalFallbackRepository.inMemory();
    final applied = await target.applyRemoteSyncItems(
      items,
      newCursor: 'c1',
      syncSettings: false,
    );
    expect(applied.pulled, 2);
    expect(
      (await target.getAiWordInfo('cheongsam'))?.enrich['senses'],
      isNotNull,
    );
    expect((await target.getAiWordInfo('qipao'))?.mnemonics, ['【谐音】旗袍 qipao。']);

    await source.deleteAiWordInfo('cheongsam');
    final after = await source.exportSyncState();
    final afterItems = after.items
        .where((i) => i.entityType == SyncEntityType.wordAiInfo)
        .toList();
    expect(
      afterItems.any((i) => i.deleted && i.syncKey == 'cheongsam'),
      isTrue,
    );
    expect(
      afterItems.any((i) => !i.deleted && i.syncKey == 'cheongsam'),
      isFalse,
    );
    final removed = await target.applyRemoteSyncItems(
      afterItems.where((i) => i.deleted).toList(),
      newCursor: 'c2',
      syncSettings: false,
    );
    expect(removed.deleted, 1);
    expect(await target.getAiWordInfo('cheongsam'), isNull);
    expect(await target.getAiWordInfo('qipao'), isNotNull);
  });

  test('AiWordInfo.fromJson defaults and normalizes the key', () {
    final info = AiWordInfo.fromJson({'id': ' Cheongsam '});
    expect(info.word, 'cheongsam');
    expect(info.enrich, isEmpty);
    expect(info.mnemonics, isEmpty);
    expect(info.updatedAt, '');
    expect(info.isEmpty, isTrue);
  });

  test('normalizeAiEnrichment keeps known categories, drops junk', () {
    final out = AiClient.normalizeAiEnrichment({
      'phonetic': ' tʃɒŋˈsɑːm ',
      'senses': [
        {'pos': 'n.', 'meaning': '旗袍'},
        {'pos': '', 'meaning': '  '},
        'junk',
        {'meaning': '长衫'},
      ],
      'examples': [
        {'en': 'She wore a cheongsam.', 'zh': '她穿着旗袍。'},
        {'en': ''},
      ],
      'collocations': ['wear a cheongsam', '', 'wear a cheongsam'],
      'synonyms': <String>[],
      'confusables': [
        {'word': 'qunua', 'meaningZh': '裙子'},
        {'meaningZh': '没有词'},
      ],
      'phrases': [
        {
          'phrase': 'wear a cheongsam',
          'meaningZh': '穿旗袍',
          'example_en': 'She wears a cheongsam.',
          'example_zh': '她穿着旗袍。',
        },
      ],
      'irregular': {
        'past': ['went'],
      }, // incomplete: dropped
      'mnemonics': ['should be ignored by enrich'],
      'unknownKey': 'dropped',
    });

    expect(out['phonetic'], 'tʃɒŋˈsɑːm');
    expect(out['senses'], [
      {'pos': 'n.', 'meaning': '旗袍'},
      {'meaning': '长衫'},
    ]);
    expect(out['examples'], [
      {'en': 'She wore a cheongsam.', 'zh': '她穿着旗袍。'},
    ]);
    expect(out['collocations'], ['wear a cheongsam']);
    expect(out.containsKey('synonyms'), isFalse);
    expect(out['confusables'], [
      {'word': 'qunua', 'meaningZh': '裙子'},
    ]);
    expect(out['phrases'], [
      {
        'phrase': 'wear a cheongsam',
        'meaningZh': '穿旗袍',
        'exampleEn': 'She wears a cheongsam.',
        'exampleZh': '她穿着旗袍。',
      },
    ]);
    expect(out.containsKey('irregular'), isFalse);
    expect(out.containsKey('mnemonics'), isFalse);
    expect(out.containsKey('unknownKey'), isFalse);

    expect(AiClient.normalizeAiEnrichment('not a map'), isEmpty);
    expect(AiClient.normalizeAiEnrichment(null), isEmpty);
  });
}
