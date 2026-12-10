// MaiMemo practice session snapshots: saved per source (today/sticking),
// survive a SQLite restart, and delete clears them. Device-local only —
// they never enter the sync export.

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

    // Device-local: snapshots never appear in the sync export.
    final state = await reopened.exportSyncState();
    expect(state.items.any((i) => i.entityType == 'maimemo_sessions'), isFalse);
    expect(SyncEntityType.ordered, isNot(contains('maimemo_sessions')));

    await reopened.deleteMaiMemoSession('today');
    expect(await reopened.getMaiMemoSession('today'), isNull);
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
