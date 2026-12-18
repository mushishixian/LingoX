// 不规则动词 progress: SQLite round trip and the schema step that adds the
// table, the upgrade from schema version 3 through openLocalStorage, the sync
// export and apply, and the daily new-verb limit in the settings.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
    tmp = Directory.systemTemp.createTempSync('irregular_store_');
  });

  tearDown(() {
    setLocalDataDirectoryForTesting(null);
    tmp.deleteSync(recursive: true);
  });

  test('verb progress survives a SQLite restart; the schema is at version 5',
      () async {
    final path = '${tmp.path}/lingox.db';
    final store = SqliteLocalStore.open(path)..ensureSchema();
    final repo = LocalFallbackRepository(store: store);
    await repo.init();
    await repo.saveIrregularProgress(_progress('go', wrong: 2));
    store.close();

    final reopened = SqliteLocalStore.open(path)..ensureSchema();
    expect(kLocalDbSchemaVersion, 10);
    expect(reopened.schemaVersion, kLocalDbSchemaVersion);
    final repo2 = LocalFallbackRepository(store: reopened);
    await repo2.init();
    final rows = await repo2.listIrregularProgress();
    expect(rows.single.itemId, 'go');
    expect(rows.single.wrong, 2);
    expect(rows.single.starred, isTrue);
    expect(rows.single.schedule!.stability, 25);
    expect(rows.single.schedule!.due, DateTime.utc(2027, 1, 2, 3));
    reopened.close();
  });

  test('the app upgrades a version 3 database when it opens storage', () async {
    final path = '${tmp.path}/$kLocalDbFileName';
    SqliteLocalStore.open(path)
      ..ensureSchema()
      ..close();
    final db = raw.sqlite3.open(path);
    db.execute('DROP TABLE irregular_progress');
    db.execute('PRAGMA user_version = 3');
    db.close();

    setLocalDataDirectoryForTesting(tmp.path);
    final opened = openLocalStorage();
    expect(opened.warning, isNull);
    final store = opened.store as SqliteLocalStore;
    expect(store.schemaVersion, 10);
    final repo = LocalFallbackRepository(store: store);
    await repo.init();
    await repo.saveIrregularProgress(_progress('have'));
    expect((await repo.listIrregularProgress()).single.itemId, 'have');
    store.close();
  });

  test('verb and phrase progress with the same id stay apart', () async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.savePhraseProgress(_progress('same', wrong: 1));
    await repo.saveIrregularProgress(_progress('same', wrong: 5));
    expect((await repo.listPhraseProgress()).single.wrong, 1);
    expect((await repo.listIrregularProgress()).single.wrong, 5);
  });

  test('sync exports irregular_progress and applying it restores the progress',
      () async {
    final source = LocalFallbackRepository.inMemory();
    await source.saveIrregularProgress(_progress('come', wrong: 4));
    final state = await source.exportSyncState();
    final items = state.items
        .where((i) => i.entityType == SyncEntityType.irregularProgress)
        .toList();
    expect(items, hasLength(1));
    expect(items.single.syncKey, 'come');
    expect(items.single.payload['itemId'], 'come');
    expect(SyncEntityType.ordered, contains(SyncEntityType.irregularProgress));
    expect(SyncEntityType.irregularProgress, 'irregular_progress');

    final target = LocalFallbackRepository.inMemory();
    final result = await target.applyRemoteSyncItems(
      items,
      newCursor: 'c1',
      syncSettings: false,
    );
    expect(result.pulled, 1);
    final rows = await target.listIrregularProgress();
    expect(rows.single.itemId, 'come');
    expect(rows.single.wrong, 4);
    expect(rows.single.schedule!.lapses, 1);
    expect(await target.listPhraseProgress(), isEmpty);
  });

  test('the settings keep the irregular daily limit (default 10)', () async {
    expect(const AppSettings().irregularNewPerDay, 10);
    final s = const AppSettings().copyWith(irregularNewPerDay: 20);
    expect(s.irregularNewPerDay, 20);
    final back = AppSettings.fromJson(s.toJson());
    expect(back.irregularNewPerDay, 20);
    expect(
      AppSettings.fromJson({'irregularNewPerDay': 7}).irregularNewPerDay,
      10,
      reason: 'an unknown choice falls back to 10',
    );
  });

  test('the settings keep the question kind per module (default auto)', () {
    const defaults = AppSettings();
    expect(defaults.confusableQuizKind, 'auto');
    expect(defaults.phraseQuizKind, 'auto');
    expect(defaults.irregularQuizKind, 'auto');

    final s = defaults.copyWith(
      confusableQuizKind: 'trueFalse',
      phraseQuizKind: 'input',
      irregularQuizKind: 'choice',
    );
    expect(s.confusableQuizKind, 'trueFalse');
    expect(s.phraseQuizKind, 'input');
    expect(s.irregularQuizKind, 'choice');
    expect(s.copyWith().irregularQuizKind, 'choice');

    final back = AppSettings.fromJson(s.toJson());
    expect(back.confusableQuizKind, 'trueFalse');
    expect(back.phraseQuizKind, 'input');
    expect(back.irregularQuizKind, 'choice');

    final sync = s.toSyncJson();
    expect(sync['confusableQuizKind'], 'trueFalse');
    expect(sync['phraseQuizKind'], 'input');
    expect(sync['irregularQuizKind'], 'choice');
    final fromSync = AppSettings.fromJson(sync);
    expect(fromSync.phraseQuizKind, 'input');
  });

  test('an old or invalid question kind falls back to auto', () {
    final old = AppSettings.fromJson({'irregularNewPerDay': 20});
    expect(old.confusableQuizKind, 'auto');
    expect(old.phraseQuizKind, 'auto');
    expect(old.irregularQuizKind, 'auto');

    final bad = AppSettings.fromJson({
      'confusableQuizKind': 'essay',
      'phraseQuizKind': 3,
      'irregularQuizKind': '',
    });
    expect(bad.confusableQuizKind, 'auto');
    expect(bad.phraseQuizKind, 'auto');
    expect(bad.irregularQuizKind, 'auto');
  });
}
