// SQLite store on its own: schema, persistence across instances, incremental
// writes (only the changed rows are written), list order, and failures.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/local_store.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

late Directory _tmp;
String _dbPath(String name) => '${_tmp.path}/$name/lingox.db';

/// Opens a read-write store on [path] with the schema, and a repository on it.
(SqliteLocalStore, LocalFallbackRepository) _open(String path) {
  final store = SqliteLocalStore.open(path)..ensureSchema();
  return (store, LocalFallbackRepository(store: store));
}

Future<StudyCard> _addCard(LocalFallbackRepository repo, String front) =>
    repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.grammar,
      front: front,
      back: 'back of $front',
    );

/// Labels of rows written to a collection table by the last save.
List<String> _collectionWrites(SqliteLocalStore store) => [
  for (final label in store.lastWrites)
    if (LocalCollection.all.contains(label.split(':').first)) label,
];

void main() {
  setUp(() {
    _tmp = Directory.systemTemp.createTempSync('lingox_sqlite_store_');
    Directory('${_tmp.path}/a').createSync();
  });

  tearDown(() {
    _tmp.deleteSync(recursive: true);
  });

  test('schema is created at user_version 1 with a table per collection', () {
    final (store, _) = _open(_dbPath('a'));
    expect(store.schemaVersion, kLocalDbSchemaVersion);
    store.close();

    final raw.Database db = raw.sqlite3.open(
      _dbPath('a'),
      mode: raw.OpenMode.readOnly,
    );
    final tables = {
      for (final r in db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      ))
        r['name'] as String,
    };
    db.close();
    expect(
      tables,
      containsAll([
        'sessions',
        'messages',
        'translations',
        'translation_prompts',
        'ai_queries',
        'vocab',
        'cards',
        'meta',
        'entity_keys',
        'sync_entities',
        'tombstones',
        'synced_versions',
      ]),
    );
  });

  test('a fresh repository on the same file sees identical data', () async {
    final (store1, repo1) = _open(_dbPath('a'));
    await repo1.init();
    final session = await repo1.createChatSession('Trip', '旅游出行');
    await repo1.addChatMessage(
      sessionId: session.id,
      role: 'user',
      content: 'Where is the station?',
    );
    await _addCard(repo1, 'first card');
    await _addCard(repo1, 'second card');
    await repo1.updateSettings(
      (await repo1.getSettings()).copyWith(themeColor: 'blue'),
    );
    final before = _dump(await repo1.listStudyCards(), await repo1.listChatSessions());
    store1.close();

    final (store2, repo2) = _open(_dbPath('a'));
    await repo2.init();
    expect(_dump(await repo2.listStudyCards(), await repo2.listChatSessions()),
        before);
    expect((await repo2.getSettings()).themeColor, 'blue');
    final messages = await repo2.getChatMessages(session.id);
    expect(messages.map((m) => m.content), ['Where is the station?']);
    store2.close();
  });

  test('editing one card writes only that card row', () async {
    final (store, repo) = _open(_dbPath('a'));
    await repo.init();
    final a = await _addCard(repo, 'alpha');
    final b = await _addCard(repo, 'beta');
    await _addCard(repo, 'gamma');

    final current = (await repo.listStudyCards()).firstWhere(
      (c) => c.id == a.id,
    );
    await repo.updateStudyCard(current.copyWith(back: 'edited back'));

    expect(_collectionWrites(store), ['cards:${a.id}']);
    expect(store.lastWrites, contains('cards:${a.id}'));
    expect(store.lastWrites.any((l) => l == 'cards:${b.id}'), isFalse);
    store.close();
  });

  test('deleting a card deletes only its row; list order survives reopen',
      () async {
    final (store, repo) = _open(_dbPath('a'));
    await repo.init();
    final first = await _addCard(repo, 'one');
    await _addCard(repo, 'two');
    final three = await _addCard(repo, 'three');
    await repo.deleteStudyCard(first.id, deleteInAnki: false);

    expect(_collectionWrites(store), ['cards:${first.id}']);
    final order = (await repo.listStudyCards()).map((c) => c.front).toList();
    store.close();

    final (store2, repo2) = _open(_dbPath('a'));
    await repo2.init();
    expect((await repo2.listStudyCards()).map((c) => c.front), order);
    expect(three.front, 'three');
    store2.close();
  });

  test('a new chat session is written alone and listed first', () async {
    final (store, repo) = _open(_dbPath('a'));
    await repo.init();
    final older = await repo.createChatSession('older', '日常');
    final newer = await repo.createChatSession('newer', '日常');

    // The older session is not rewritten; only its list position is updated.
    expect(_collectionWrites(store), ['sessions:${newer.id}']);
    expect(store.lastWrites, contains('pos:sessions:${older.id}'));
    final list = await repo.listChatSessions();
    expect(list.map((s) => s.id), [newer.id, older.id]);
    store.close();

    final (store2, repo2) = _open(_dbPath('a'));
    await repo2.init();
    expect((await repo2.listChatSessions()).map((s) => s.id),
        [newer.id, older.id]);
    store2.close();
  });

  test('an unchanged save writes nothing', () async {
    final (store, repo) = _open(_dbPath('a'));
    await repo.init();
    await _addCard(repo, 'steady');
    expect(store.lastWrites, isNotEmpty);
    // Saves the current state again without any change.
    await repo.markSyncResult();
    expect(store.lastWrites, isEmpty);
    store.close();
  });

  test('a failed write throws from writeSnapshot and is only logged by saveSnapshot',
      () async {
    final (store, repo) = _open(_dbPath('a'));
    await repo.init();
    await _addCard(repo, 'before');
    store.close();

    final readOnly = SqliteLocalStore.open(_dbPath('a'), readOnly: true);
    expect(
      () => readOnly.writeSnapshot(LocalSnapshot.empty),
      throwsA(isA<Exception>()),
    );
    // The UI path never throws; the data is unchanged.
    readOnly.saveSnapshot(LocalSnapshot.empty);
    expect(readOnly.loadSnapshot().rows(LocalCollection.cards), hasLength(1));
    readOnly.close();
  });

  test('a store that writes before it reads still replaces stale rows',
      () async {
    final (store, repo) = _open(_dbPath('a'));
    await repo.init();
    await _addCard(repo, 'stale');
    store.close();

    // A fresh store has no cache: writeSnapshot must read the database first.
    final fresh = SqliteLocalStore.open(_dbPath('a'));
    fresh.writeSnapshot(
      const LocalSnapshot(collections: {LocalCollection.cards: []}),
    );
    expect(fresh.loadSnapshot().rows(LocalCollection.cards), isEmpty);
    fresh.close();
  });
}

/// A canonical dump for comparing two repositories' lists.
String _dump(List<StudyCard> cards, List<ChatSession> sessions) => jsonEncode({
  'cards': [for (final c in cards) c.toJson()],
  'sessions': [for (final s in sessions) s.toJson()],
});
