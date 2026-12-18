// 墨墨难词 (STICKING): a cloud-synced copy. Replacing the stored list persists
// to SQLite and survives a restart; replacing again drops words that are no
// longer sticking.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';

MaiMemoStudyRecord _word(
  String vocId,
  String spelling, {
  int studyCount = 3,
  String? nextStudyDate = '2026-12-10T04:00:00+08:00',
}) => MaiMemoStudyRecord(
  vocId: vocId,
  spelling: spelling,
  studyCount: studyCount,
  lastResponse: 'FORGET',
  nextStudyDate: nextStudyDate,
  addDate: '2026-01-02T00:00:00+08:00',
  firstStudyDate: '2026-01-03T00:00:00+08:00',
  lastStudyDate: '2026-12-01T00:00:00+08:00',
  tags: 'STICKING',
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('maimemo_sticking_store_');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test(
    'sticking words survive a SQLite restart and replace drops old ones',
    () async {
      final fetchedAt = DateTime.utc(2026, 12, 9, 12, 34, 56);
      final stamp = fetchedAt.toUtc().toIso8601String();
      final path = '${tmp.path}/lingox.db';
      final store = SqliteLocalStore.open(path)..ensureSchema();
      expect(kLocalDbSchemaVersion, 10);
      expect(store.schemaVersion, 10);
      final repo = LocalFallbackRepository(store: store);
      await repo.init();
      await repo.replaceMaiMemoStickingWords([
        _word('v1', 'abandon', studyCount: 7),
        _word('v2', 'spring', studyCount: 2),
      ], fetchedAt: fetchedAt);

      final words = await repo.listMaiMemoStickingWords();
      expect(words.map((w) => w.vocId), ['v1', 'v2']);
      expect(words.map((w) => w.fetchedAt), [stamp, stamp]);
      store.close();

      final reopened = SqliteLocalStore.open(path)..ensureSchema();
      final repo2 = LocalFallbackRepository(store: reopened);
      await repo2.init();
      final restored = await repo2.listMaiMemoStickingWords();
      expect(restored.length, 2);
      expect(restored[0].vocId, 'v1');
      expect(restored[0].spelling, 'abandon');
      expect(restored[0].studyCount, 7);
      expect(restored[0].lastResponse, 'FORGET');
      expect(restored[0].nextStudyDate, '2026-12-10T04:00:00+08:00');
      expect(restored[0].addDate, '2026-01-02T00:00:00+08:00');
      expect(restored[0].firstStudyDate, '2026-01-03T00:00:00+08:00');
      expect(restored[0].lastStudyDate, '2026-12-01T00:00:00+08:00');
      expect(restored[0].tags, 'STICKING');
      expect(restored[0].fetchedAt, stamp);
      expect(restored[1].vocId, 'v2');
      expect(restored[1].spelling, 'spring');
      expect(restored[1].studyCount, 2);
      expect(restored[1].fetchedAt, stamp);

      final fetchedAt2 = DateTime.utc(2026, 12, 11, 8);
      await repo2.replaceMaiMemoStickingWords([
        _word('v2', 'spring', studyCount: 4),
      ], fetchedAt: fetchedAt2);
      final remaining = await repo2.listMaiMemoStickingWords();
      expect(remaining.length, 1);
      expect(remaining.single.vocId, 'v2');
      expect(remaining.single.studyCount, 4);
      expect(remaining.single.fetchedAt, fetchedAt2.toUtc().toIso8601String());
      reopened.close();
    },
  );

  test('sticking words export as maimemo_sticking and apply on another repo',
      () async {
    final source = LocalFallbackRepository.inMemory();
    await source.replaceMaiMemoStickingWords([
      _word('v1', 'abandon'),
      _word('v2', 'spring'),
    ], fetchedAt: DateTime.utc(2026, 12, 9, 12));
    final state = await source.exportSyncState();
    final items = state.items
        .where((i) => i.entityType == SyncEntityType.maimemoSticking)
        .toList();
    expect(items, hasLength(2));
    expect(items.map((i) => i.syncKey), containsAll(['v1', 'v2']));
    for (final item in items) {
      expect(item.syncKey, item.payload['vocId']);
    }
    expect(items.firstWhere((i) => i.syncKey == 'v1').payload['spelling'],
        'abandon');
    expect(items.firstWhere((i) => i.syncKey == 'v2').payload['spelling'],
        'spring');
    expect(SyncEntityType.ordered, contains(SyncEntityType.maimemoSticking));
    expect(SyncEntityType.maimemoSticking, 'maimemo_sticking');

    final target = LocalFallbackRepository.inMemory();
    final result = await target.applyRemoteSyncItems(
      items,
      newCursor: 'c1',
      syncSettings: false,
    );
    expect(result.pulled, 2);
    final words = await target.listMaiMemoStickingWords();
    expect(words.map((w) => w.vocId), containsAll(['v1', 'v2']));
    expect(words.firstWhere((w) => w.vocId == 'v1').spelling, 'abandon');
    expect(words.firstWhere((w) => w.vocId == 'v2').spelling, 'spring');
  });

  test('replace only stamps changed/new words and tombstones removed ones',
      () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.replaceMaiMemoStickingWords([
      _word('a', 'alpha'),
      _word('b', 'beta'),
      _word('c', 'gamma'),
    ], fetchedAt: DateTime.utc(2026, 12, 9, 12));
    final first = await repo.exportSyncState();
    final firstTs = {
      for (final i in first.items.where(
        (i) =>
            i.entityType == SyncEntityType.maimemoSticking && !i.deleted,
      ))
        i.syncKey: i.clientUpdatedAt,
    };
    expect(firstTs.keys, containsAll(['a', 'b', 'c']));

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.replaceMaiMemoStickingWords([
      _word('a', 'alpha'),
      _word('b', 'beta', studyCount: 4),
    ], fetchedAt: DateTime.utc(2026, 12, 10, 12));

    final second = await repo.exportSyncState();
    final secondItems = second.items
        .where((i) => i.entityType == SyncEntityType.maimemoSticking)
        .toList();
    final secondTs = {
      for (final i in secondItems.where((i) => !i.deleted))
        i.syncKey: i.clientUpdatedAt,
    };
    expect(secondTs['a'], firstTs['a']);
    expect(secondTs['b'], isNot(firstTs['b']));
    expect(
      DateTime.parse(secondTs['b']!).isAfter(DateTime.parse(firstTs['b']!)),
      isTrue,
    );
    expect(
      secondItems.any((i) => i.deleted && i.syncKey == 'c'),
      isTrue,
    );
    expect(secondTs.containsKey('c'), isFalse);
  });

  test('remote delete removes a sticking word', () async {
    final target = LocalFallbackRepository.inMemory();
    final applied = await target.applyRemoteSyncItems([
      SyncItemRecord(
        entityType: SyncEntityType.maimemoSticking,
        syncKey: 'x',
        clientUpdatedAt: '2026-01-01T00:00:00.000Z',
        deleted: false,
        payload: _word('x', 'xray').toJson(),
      ),
    ], newCursor: 'c1', syncSettings: false);
    expect(applied.pulled, 1);
    expect((await target.listMaiMemoStickingWords()).single.vocId, 'x');

    final result = await target.applyRemoteSyncItems([
      SyncItemRecord(
        entityType: SyncEntityType.maimemoSticking,
        syncKey: 'x',
        clientUpdatedAt: '2026-01-02T00:00:00.000Z',
        deleted: true,
        payload: const {},
      ),
    ], newCursor: 'c2', syncSettings: false);
    expect(result.deleted, 1);
    expect(await target.listMaiMemoStickingWords(), isEmpty);
  });

  test('parked vocIds persist across a SQLite restart', () async {
    final path = '${tmp.path}/lingox.db';
    final store = SqliteLocalStore.open(path)..ensureSchema();
    final repo = LocalFallbackRepository(store: store);
    await repo.init();
    await repo.setMaiMemoParked('v1', true);
    await repo.setMaiMemoParked('v2', true);
    await repo.setMaiMemoParked('v2', false);
    await repo.setMaiMemoParked('', true); // ignored
    expect(await repo.listMaiMemoParkedVocIds(), {'v1'});
    store.close();

    final reopened = LocalFallbackRepository(
      store: SqliteLocalStore.open(path)..ensureSchema(),
    );
    await reopened.init();
    expect(await reopened.listMaiMemoParkedVocIds(), {'v1'});
    await reopened.setMaiMemoParked('v1', false);
    expect(await reopened.listMaiMemoParkedVocIds(), isEmpty);
  });

  test('parked words sync as maimemo_parked; unparking tombstones', () async {
    final source = LocalFallbackRepository.inMemory();
    await source.setMaiMemoParked('v1', true);
    await source.setMaiMemoParked('v2', true);

    final state = await source.exportSyncState();
    final items = state.items
        .where((i) => i.entityType == SyncEntityType.maimemoParked)
        .toList();
    expect(items.map((i) => i.syncKey), containsAll(['v1', 'v2']));
    expect(SyncEntityType.ordered, contains(SyncEntityType.maimemoParked));
    expect(SyncEntityType.maimemoParked, 'maimemo_parked');

    final target = LocalFallbackRepository.inMemory();
    final applied = await target.applyRemoteSyncItems(
      items,
      newCursor: 'c1',
      syncSettings: false,
    );
    expect(applied.pulled, 2);
    expect(await target.listMaiMemoParkedVocIds(), {'v1', 'v2'});

    // Unparking on the source exports a tombstone; applying it on the
    // target removes the parked entry there too.
    await source.setMaiMemoParked('v1', false);
    final after = await source.exportSyncState();
    final afterItems = after.items
        .where((i) => i.entityType == SyncEntityType.maimemoParked)
        .toList();
    expect(afterItems.any((i) => i.deleted && i.syncKey == 'v1'), isTrue);
    expect(
      afterItems.any((i) => !i.deleted && i.syncKey == 'v1'),
      isFalse,
    );
    final unparked = await target.applyRemoteSyncItems(
      afterItems.where((i) => i.deleted).toList(),
      newCursor: 'c2',
      syncSettings: false,
    );
    expect(unparked.deleted, 1);
    expect(await target.listMaiMemoParkedVocIds(), {'v2'});
  });

  test('listMaiMemoStickingWords sorts by nextStudyDate, null last', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.replaceMaiMemoStickingWords([
      _word('v-late', 'zebra', nextStudyDate: '2026-12-20T04:00:00+08:00'),
      _word('v-none', 'apple', nextStudyDate: null),
      _word('v-early', 'yellow', nextStudyDate: '2026-12-10T04:00:00+08:00'),
      _word('v-mid', 'mango', nextStudyDate: '2026-12-15T04:00:00+08:00'),
      _word('v-empty', 'banana', nextStudyDate: ''),
    ], fetchedAt: DateTime.utc(2026, 12, 9, 12));
    final words = await repo.listMaiMemoStickingWords();
    expect(
      words.map((w) => w.vocId),
      ['v-early', 'v-mid', 'v-late', 'v-none', 'v-empty'],
      reason: 'dated ascending, then null/empty last (by spelling)',
    );
  });
}
