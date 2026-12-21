// MaiMemo practice session snapshots: saved per source (today/sticking),
// survive a SQLite restart, delete clears them, and they sync across devices
// as maimemo_session.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/maimemo_session_record.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';

const _snapshot = MaiMemoSessionSnapshot(
  source: 'today',
  dayKey: '2026-12-10T04:00:00.000',
  queueKeys: ['v2', 'spelling:beta'],
  latestRatings: {'v1': 'FAMILIAR', 'v2': 'FORGET'},
  repeats: {'v2': 1},
  finishedKeys: ['v1'],
  total: 3,
  dictation: true,
  practiceMode: 'dictation',
  updatedAt: '2026-12-10T05:00:00.000Z',
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('maimemo_session_store_');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test('session snapshot survives a SQLite restart; delete removes', () async {
    final path = '${tmp.path}/lingox.db';
    final store = SqliteLocalStore.open(path)..ensureSchema();
    final repo = LocalFallbackRepository(store: store);
    await repo.init();
    await repo.saveMaiMemoSession(_snapshot);

    final loaded = await repo.getMaiMemoSession('today');
    expect(loaded?.queueKeys, ['v2', 'spelling:beta']);
    expect(loaded?.latestRatings, {'v1': 'FAMILIAR', 'v2': 'FORGET'});
    expect(loaded?.finishedKeys, ['v1']);
    expect(loaded?.dictation, isTrue);
    store.close();

    final reopened = LocalFallbackRepository(
      store: SqliteLocalStore.open(path)..ensureSchema(),
    );
    await reopened.init();
    final restored = await reopened.getMaiMemoSession('today');
    expect(restored?.total, 3);
    expect(restored?.repeats, {'v2': 1});
    expect(await reopened.getMaiMemoSession('sticking'), isNull);

    // Cloud-synced: the snapshot exports under maimemo_session.
    final state = await reopened.exportSyncState();
    final item = state.items.singleWhere(
      (i) => i.entityType == SyncEntityType.maimemoSession,
    );
    expect(item.syncKey, 'today');
    expect(item.payload['queueKeys'], ['v2', 'spelling:beta']);
    expect(SyncEntityType.ordered, contains(SyncEntityType.maimemoSession));
    expect(SyncEntityType.maimemoSession, 'maimemo_session');

    await reopened.deleteMaiMemoSession('today');
    expect(await reopened.getMaiMemoSession('today'), isNull);
    final afterDelete = await reopened.exportSyncState();
    final tombstone = afterDelete.items.singleWhere(
      (i) => i.entityType == SyncEntityType.maimemoSession && i.deleted,
    );
    expect(tombstone.syncKey, 'today');
  });

  test('session snapshot syncs to another repo and remote delete clears it',
      () async {
    final source = LocalFallbackRepository.inMemory();
    await source.init();
    await source.saveMaiMemoSession(_snapshot);
    final state = await source.exportSyncState();
    final items = state.items
        .where((i) => i.entityType == SyncEntityType.maimemoSession)
        .toList();
    expect(items, hasLength(1));

    final target = LocalFallbackRepository.inMemory();
    await target.init();
    final applied = await target.applyRemoteSyncItems(
      items,
      newCursor: 'c1',
      syncSettings: false,
    );
    expect(applied.pulled, 1);
    final restored = await target.getMaiMemoSession('today');
    expect(restored?.queueKeys, ['v2', 'spelling:beta']);
    expect(restored?.latestRatings, {'v1': 'FAMILIAR', 'v2': 'FORGET'});
    expect(restored?.finishedKeys, ['v1']);
    expect(restored?.practiceMode, 'dictation');

    final deleted = await target.applyRemoteSyncItems([
      SyncItemRecord(
        entityType: SyncEntityType.maimemoSession,
        syncKey: 'today',
        clientUpdatedAt: '2099-01-01T00:00:00.000Z',
        deleted: true,
        payload: const {},
      ),
    ], newCursor: 'c2', syncSettings: false);
    expect(deleted.deleted, 1);
    expect(await target.getMaiMemoSession('today'), isNull);
  });

  test('older remote snapshot does not overwrite newer local progress',
      () async {
    final target = LocalFallbackRepository.inMemory();
    await target.init();
    await target.saveMaiMemoSession(_snapshot);

    final applied = await target.applyRemoteSyncItems([
      SyncItemRecord(
        entityType: SyncEntityType.maimemoSession,
        syncKey: 'today',
        clientUpdatedAt: '2000-01-01T00:00:00.000Z',
        deleted: false,
        payload: const MaiMemoSessionSnapshot(
          source: 'today',
          dayKey: '2026-12-10T04:00:00.000',
          queueKeys: ['spelling:beta'],
          finishedKeys: ['v1', 'v2'],
          total: 3,
          updatedAt: '2000-01-01T00:00:00.000Z',
        ).toJson(),
      ),
    ], newCursor: 'c1', syncSettings: false);
    expect(applied.pulled, 0);
    expect(
      (await target.getMaiMemoSession('today'))?.queueKeys,
      ['v2', 'spelling:beta'],
    );
  });

  test('saving again replaces the snapshot for the same source', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await repo.saveMaiMemoSession(_snapshot);
    await repo.saveMaiMemoSession(
      const MaiMemoSessionSnapshot(
        source: 'today',
        dayKey: '2026-12-10T04:00:00.000',
        queueKeys: ['spelling:beta'],
        latestRatings: {'v1': 'FAMILIAR', 'v2': 'FORGET'},
        repeats: {'v2': 1},
        finishedKeys: ['v1'],
        total: 3,
        dictation: true,
        updatedAt: '2026-12-10T06:00:00.000Z',
      ),
    );
    final loaded = await repo.getMaiMemoSession('today');
    expect(loaded?.queueKeys, ['spelling:beta']);
  });
}
