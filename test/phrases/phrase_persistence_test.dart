// 短语 progress: SQLite round trip and the schema step that adds the table,
// the upgrade from schema version 2 through openLocalStorage, sync export and
// apply, and unknown sync types being ignored.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/local_storage_io.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

PracticeProgress _progress(String id, {int wrong = 0}) => PracticeProgress(
  itemId: id,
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
    tmp = Directory.systemTemp.createTempSync('phrase_store_');
  });

  tearDown(() {
    setLocalDataDirectoryForTesting(null);
    tmp.deleteSync(recursive: true);
  });

  test(
    'phrase progress survives a SQLite restart; the schema is at version 4',
    () async {
      final path = '${tmp.path}/lingox.db';
      final store = SqliteLocalStore.open(path)..ensureSchema();
      final repo = LocalFallbackRepository(store: store);
      await repo.init();
      await repo.savePhraseProgress(_progress('give-up', wrong: 2));
      store.close();

      final reopened = SqliteLocalStore.open(path)..ensureSchema();
      expect(reopened.schemaVersion, kLocalDbSchemaVersion);
      expect(kLocalDbSchemaVersion, 10);
      final repo2 = LocalFallbackRepository(store: reopened);
      await repo2.init();
      final rows = await repo2.listPhraseProgress();
      expect(rows.single.itemId, 'give-up');
      expect(rows.single.wrong, 2);
      expect(rows.single.starred, isTrue);
      expect(rows.single.schedule!.stability, 25);
      expect(rows.single.schedule!.due, DateTime.utc(2027, 1, 2, 3));
      reopened.close();
    },
  );

  test('the app upgrades a version 2 database when it opens storage', () async {
    final path = '${tmp.path}/$kLocalDbFileName';
    SqliteLocalStore.open(path)
      ..ensureSchema()
      ..close();
    final db = raw.sqlite3.open(path);
    db.execute('DROP TABLE phrase_progress');
    db.execute('PRAGMA user_version = 2');
    db.close();

    setLocalDataDirectoryForTesting(tmp.path);
    final opened = openLocalStorage();
    expect(opened.warning, isNull);
    final store = opened.store as SqliteLocalStore;
    expect(store.schemaVersion, 10);
    final repo = LocalFallbackRepository(store: store);
    await repo.init();
    await repo.savePhraseProgress(_progress('look-after'));
    expect((await repo.listPhraseProgress()).single.itemId, 'look-after');
    store.close();
  });

  test('phrase and 易混词 progress with the same id stay apart', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.saveConfusableProgress(
      ConfusableProgress(groupId: 'same', wrong: 1),
    );
    await repo.savePhraseProgress(_progress('same', wrong: 5));
    expect((await repo.listConfusableProgress()).single.wrong, 1);
    expect((await repo.listPhraseProgress()).single.wrong, 5);
  });

  test(
    'sync exports phrase_progress and applying it restores the progress',
    () async {
      final source = LocalFallbackRepository.inMemory();
      await source.savePhraseProgress(_progress('in-charge-of', wrong: 4));
      final state = await source.exportSyncState();
      final items = state.items
          .where((i) => i.entityType == SyncEntityType.phraseProgress)
          .toList();
      expect(items, hasLength(1));
      expect(items.single.syncKey, 'in-charge-of');
      expect(items.single.payload['itemId'], 'in-charge-of');
      expect(SyncEntityType.ordered, contains(SyncEntityType.phraseProgress));

      final target = LocalFallbackRepository.inMemory();
      final result = await target.applyRemoteSyncItems(
        items,
        newCursor: 'c1',
        syncSettings: false,
      );
      expect(result.pulled, 1);
      final rows = await target.listPhraseProgress();
      expect(rows.single.itemId, 'in-charge-of');
      expect(rows.single.wrong, 4);
      expect(rows.single.schedule!.lapses, 1);
    },
  );

  test(
    'a newer remote phrase copy replaces local progress, an older one does not',
    () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.savePhraseProgress(_progress('as-well', wrong: 1));

      SyncItemRecord remote(String at, int wrong) => SyncItemRecord(
        entityType: SyncEntityType.phraseProgress,
        syncKey: 'as-well',
        clientUpdatedAt: at,
        payload: _progress('as-well', wrong: wrong).toJson(),
      );

      await repo.applyRemoteSyncItems([
        remote('2026-01-01T00:00:00.000Z', 9),
      ], syncSettings: false);
      expect((await repo.listPhraseProgress()).single.wrong, 1);

      await repo.applyRemoteSyncItems([
        remote('2099-01-01T00:00:00.000Z', 9),
      ], syncSettings: false);
      expect((await repo.listPhraseProgress()).single.wrong, 9);
    },
  );

  test('a sync item of a type this client does not know is ignored', () async {
    final repo = LocalFallbackRepository.inMemory();
    final result = await repo.applyRemoteSyncItems([
      const SyncItemRecord(
        entityType: 'future_progress',
        syncKey: 'x',
        clientUpdatedAt: '2026-12-07T10:00:00.000Z',
        payload: {'itemId': 'x'},
      ),
    ], syncSettings: false);
    expect(result.pulled, 0);
    expect(await repo.listPhraseProgress(), isEmpty);
    expect(await repo.listConfusableProgress(), isEmpty);
  });

  test('the app settings keep the phrase daily limit', () {
    final s = const AppSettings().copyWith(phraseNewPerDay: 20);
    expect(s.phraseNewPerDay, 20);
    expect(s.toJson()['phraseNewPerDay'], 20);
    expect(const AppSettings().phraseNewPerDay, 10);
  });
}
