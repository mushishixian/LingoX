// AI word info: the three AI kinds (AI完善 / AI助记 / AI补充) are stored and
// synced separately, survive a SQLite restart, and delete with tombstones.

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

  test('three AI kinds are stored and overwritten separately', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await repo.saveAiEnrich('word', {
      'senses': [
        {'pos': 'n.', 'meaning': '旧释义'},
      ],
    }, updatedAt: '2026-01-01T00:00:00.000Z');
    await repo.saveAiMnemonic('word', [
      '旧助记',
    ], updatedAt: '2026-01-02T00:00:00.000Z');
    await repo.saveAiSupplement(
      'word',
      '旧补充',
      updatedAt: '2026-01-03T00:00:00.000Z',
    );
    // New data within a kind replaces the old data, without touching the
    // other two kinds.
    await repo.saveAiEnrich('word', {
      'senses': [
        {'pos': 'n.', 'meaning': '新释义'},
      ],
    }, updatedAt: '2026-01-04T00:00:00.000Z');
    await repo.saveAiMnemonic('word', [
      '新助记',
    ], updatedAt: '2026-01-05T00:00:00.000Z');
    await repo.saveAiSupplement(
      'word',
      '新补充',
      updatedAt: '2026-01-06T00:00:00.000Z',
    );
    final info = await repo.getAiWordInfo('word');
    expect(info, isNotNull);
    expect((info!.enrich['senses'] as List).single['meaning'], '新释义');
    expect(info.mnemonics, ['新助记']);
    expect(info.supplements, ['新补充']);

    final state = await repo.exportSyncState();
    expect(
      state.items
          .where((i) => i.entityType == SyncEntityType.wordAiEnrich)
          .map((i) => i.syncKey),
      ['word'],
    );
    expect(
      state.items
          .where((i) => i.entityType == SyncEntityType.wordAiMnemonic)
          .map((i) => i.syncKey),
      ['word'],
    );
    expect(
      state.items
          .where((i) => i.entityType == SyncEntityType.wordAiSupplement)
          .map((i) => i.syncKey),
      ['word'],
    );
    expect(
      state.items.where((i) => i.entityType == SyncEntityType.wordAiInfo),
      isEmpty,
    );
  });

  test('AI kinds sync separately; delete tombstones', () async {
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
    final enrichItems = state.items
        .where((i) => i.entityType == SyncEntityType.wordAiEnrich)
        .toList();
    final mnemonicItems = state.items
        .where((i) => i.entityType == SyncEntityType.wordAiMnemonic)
        .toList();
    expect(enrichItems.map((i) => i.syncKey), ['cheongsam']);
    expect(
      mnemonicItems.map((i) => i.syncKey),
      containsAll(['cheongsam', 'qipao']),
    );
    expect(SyncEntityType.ordered, contains(SyncEntityType.wordAiEnrich));
    expect(SyncEntityType.ordered, contains(SyncEntityType.wordAiMnemonic));
    expect(SyncEntityType.ordered, contains(SyncEntityType.wordAiSupplement));
    expect(SyncEntityType.wordAiEnrich, 'word_ai_enrich');

    final target = LocalFallbackRepository.inMemory();
    final applied = await target.applyRemoteSyncItems(
      state.items.where((i) => !i.deleted).toList(),
      newCursor: 'c1',
      syncSettings: false,
    );
    expect(applied.pulled, 3);
    expect(
      (await target.getAiWordInfo('cheongsam'))?.enrich['senses'],
      isNotNull,
    );
    expect((await target.getAiWordInfo('qipao'))?.mnemonics, ['【谐音】旗袍 qipao。']);

    await source.deleteAiWordInfo('cheongsam');
    final after = await source.exportSyncState();
    for (final type in [
      SyncEntityType.wordAiEnrich,
      SyncEntityType.wordAiMnemonic,
      SyncEntityType.wordAiSupplement,
      SyncEntityType.wordAiInfo,
    ]) {
      expect(
        after.items.any(
          (i) => i.entityType == type && i.deleted && i.syncKey == 'cheongsam',
        ),
        isTrue,
        reason: type,
      );
      expect(
        after.items.any(
          (i) => i.entityType == type && !i.deleted && i.syncKey == 'cheongsam',
        ),
        isFalse,
        reason: type,
      );
    }
    final removed = await target.applyRemoteSyncItems(
      after.items.where((i) => i.deleted).toList(),
      newCursor: 'c2',
      syncSettings: false,
    );
    expect(removed.deleted, 2);
    expect(await target.getAiWordInfo('cheongsam'), isNull);
    expect(await target.getAiWordInfo('qipao'), isNotNull);
  });

  test(
    'legacy combined word_ai_info rows migrate into separate kinds',
    () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final legacy = const AiWordInfo(
        word: 'legacy',
        enrich: {
          'senses': [
            {'meaning': '旧'},
          ],
        },
        mnemonics: ['旧助记'],
        supplements: ['旧补充'],
        updatedAt: '2026-01-01T00:00:00.000Z',
      );
      await repo.applyRemoteSyncItems(
        [
          SyncItemRecord(
            entityType: SyncEntityType.wordAiInfo,
            syncKey: 'legacy',
            clientUpdatedAt: '2026-01-01T00:00:00.000Z',
            deleted: false,
            payload: legacy.toJson(),
          ),
        ],
        newCursor: 'c0',
        syncSettings: false,
      );
      final info = await repo.getAiWordInfo('legacy');
      expect(info!.enrich['senses'], isNotEmpty);
      expect(info.mnemonics, ['旧助记']);
      expect(info.supplements, ['旧补充']);
    },
  );

  test(
    'auto attempt timestamps persist per kind and respect cooldown',
    () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final at = DateTime.now().toUtc().subtract(const Duration(hours: 1));
      await repo.recordAiAttempt('word', enrich: true, at: at);
      var info = await repo.getAiWordInfo('word');
      expect(info, isNotNull);
      expect(info!.enrichAttemptedWithin(const Duration(hours: 24)), isTrue);
      expect(info.mnemonicAttemptedWithin(const Duration(hours: 24)), isFalse);
      // A successful save clears the attempt marker for that kind.
      await repo.saveAiEnrich('word', {
        'senses': [
          {'meaning': '义'},
        ],
      });
      info = await repo.getAiWordInfo('word');
      expect(info!.enrichAttemptedAt, isEmpty);
      // Recording a mnemonic attempt keeps the enrich data intact.
      await repo.recordAiAttempt('word', mnemonic: true, at: at);
      info = await repo.getAiWordInfo('word');
      expect(info!.enrich['senses'], isNotEmpty);
      expect(info.mnemonicAttemptedAt, isNotEmpty);
    },
  );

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
