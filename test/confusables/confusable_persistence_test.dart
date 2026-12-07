// Confusable progress: SQLite round trip (and the schema step that adds the
// table), in-memory repository, and sync export / apply.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/storage/local_storage_io.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

ConfusableProgress _progress(String id, {int wrong = 0}) => ConfusableProgress(
  groupId: id,
  schedule: CardSchedule(
    state: CardSrsState.review,
    step: null,
    stability: 25,
    difficulty: 4.5,
    due: DateTime.utc(2027, 1, 2, 3),
    lastReview: DateTime.utc(2026, 12, 7),
    reps: 3,
    lapses: 1,
  ),
  correct: 3,
  wrong: wrong,
  lastResult: 'right',
  starred: true,
  introducedAt: '2026-12-01T00:00:00.000Z',
  updatedAt: '2026-12-07T10:00:00.000Z',
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('confusable_store_');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test(
    'progress survives a SQLite restart and the schema is at version 2',
    () async {
      final path = '${tmp.path}/lingox.db';
      final store = SqliteLocalStore.open(path)..ensureSchema();
      final repo = LocalFallbackRepository(store: store);
      await repo.init();
      await repo.saveConfusableProgress(_progress('affect-effect', wrong: 2));
      store.close();

      final reopened = SqliteLocalStore.open(path)..ensureSchema();
      expect(reopened.schemaVersion, kLocalDbSchemaVersion);
      expect(kLocalDbSchemaVersion, 2);
      final repo2 = LocalFallbackRepository(store: reopened);
      await repo2.init();
      final rows = await repo2.listConfusableProgress();
      expect(rows.single.groupId, 'affect-effect');
      expect(rows.single.wrong, 2);
      expect(rows.single.starred, isTrue);
      expect(rows.single.schedule!.stability, 25);
      expect(rows.single.schedule!.due, DateTime.utc(2027, 1, 2, 3));
      reopened.close();
    },
  );

  test('a version 1 database gets the progress table on open', () async {
    final path = '${tmp.path}/old.db';
    SqliteLocalStore.open(path)
      ..ensureSchema()
      ..close();
    final db = raw.sqlite3.open(path);
    db.execute('DROP TABLE confusable_progress');
    db.execute('PRAGMA user_version = 1');
    db.close();

    final store = SqliteLocalStore.open(path)..ensureSchema();
    expect(store.schemaVersion, 2);
    final repo = LocalFallbackRepository(store: store);
    await repo.init();
    await repo.saveConfusableProgress(_progress('lose-loose'));
    expect((await repo.listConfusableProgress()).map((p) => p.groupId), [
      'lose-loose',
    ]);
    store.close();
  });

  test('the app upgrades a version 1 database when it opens storage', () async {
    final path = '${tmp.path}/${kLocalDbFileName}';
    SqliteLocalStore.open(path)
      ..ensureSchema()
      ..close();
    final db = raw.sqlite3.open(path);
    db.execute('DROP TABLE confusable_progress');
    db.execute('PRAGMA user_version = 1');
    db.close();

    setLocalDataDirectoryForTesting(tmp.path);
    addTearDown(() => setLocalDataDirectoryForTesting(null));
    final opened = openLocalStorage();
    expect(opened.warning, isNull);
    final repo = LocalFallbackRepository(store: opened.store);
    await repo.init();
    await repo.saveConfusableProgress(_progress('rise-raise'));
    expect((await repo.listConfusableProgress()).single.groupId, 'rise-raise');
    (opened.store as SqliteLocalStore).close();
  });

  test('in-memory repository saves, updates and lists progress', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.saveConfusableProgress(_progress('borrow-lend'));
    await repo.saveConfusableProgress(_progress('borrow-lend', wrong: 1));
    final rows = await repo.listConfusableProgress();
    expect(rows, hasLength(1));
    expect(rows.single.wrong, 1);
    expect(rows.single.updatedAt, isNotEmpty);
  });

  test(
    'sync exports confusable_progress and applying it restores the progress',
    () async {
      final source = LocalFallbackRepository.inMemory();
      await source.saveConfusableProgress(_progress('rise-raise', wrong: 4));
      final state = await source.exportSyncState();
      final items = state.items
          .where((i) => i.entityType == SyncEntityType.confusableProgress)
          .toList();
      expect(items, hasLength(1));
      expect(items.single.syncKey, 'rise-raise');
      expect(items.single.deleted, isFalse);
      expect(
        SyncEntityType.ordered,
        contains(SyncEntityType.confusableProgress),
      );

      final target = LocalFallbackRepository.inMemory();
      final result = await target.applyRemoteSyncItems(
        items,
        newCursor: 'c1',
        syncSettings: false,
      );
      expect(result.pulled, 1);
      final rows = await target.listConfusableProgress();
      expect(rows.single.groupId, 'rise-raise');
      expect(rows.single.wrong, 4);
      expect(rows.single.schedule!.lapses, 1);
    },
  );

  test(
    'a newer remote copy replaces local progress, an older one does not',
    () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.saveConfusableProgress(_progress('quite-quiet', wrong: 1));
      final local = (await repo.exportSyncState()).items.single;

      SyncItemRecord remote(String at, int wrong) => SyncItemRecord(
        entityType: SyncEntityType.confusableProgress,
        syncKey: 'quite-quiet',
        clientUpdatedAt: at,
        payload: _progress('quite-quiet', wrong: wrong).toJson(),
      );

      await repo.applyRemoteSyncItems([
        remote('2026-01-01T00:00:00.000Z', 9),
      ], syncSettings: false);
      expect((await repo.listConfusableProgress()).single.wrong, 1);

      await repo.applyRemoteSyncItems([
        remote('2099-01-01T00:00:00.000Z', 9),
      ], syncSettings: false);
      expect((await repo.listConfusableProgress()).single.wrong, 9);
      expect(local.entityType, SyncEntityType.confusableProgress);
    },
  );
}
