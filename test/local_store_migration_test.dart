// Moving local_state.json into lingox.db, and the paths around it: failed
// verification and corrupt files fall back to the JSON, an unfinished database
// is replaced, a second start does not migrate again, old backups import, the
// Android capture engine reads settings, and migrated data syncs cleanly.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/services/pocketbase_client.dart';
import 'package:lingox/core/services/pocketbase_sync_service.dart';
import 'package:lingox/core/storage/local_state_format.dart';
import 'package:lingox/core/storage/local_storage.dart';
import 'package:lingox/core/storage/local_store.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import 'support/fake_pocketbase_server.dart';

late Directory _tmp;
late String _dir;
String get _json => '$_dir/local_state.json';
String get _db => '$_dir/lingox.db';

/// Builds the JSON file the way the app wrote it before SQLite, by running the
/// repository on the JSON store with realistic data. Returns the file text.
Future<String> _buildOldFixture(String path) async {
  final repo = LocalFallbackRepository(store: JsonLocalStore(path));
  await repo.init();
  await repo.updateSettings(
    (await repo.getSettings()).copyWith(
      themeColor: 'amber',
      ankiConnectUrl: 'http://anki.fixture:8765',
    ),
  );
  final session = await repo.createChatSession('机场值机', '旅游出行');
  await repo.addChatMessage(
    sessionId: session.id,
    role: 'user',
    content: 'Where is gate B12?',
  );
  await repo.addChatMessage(
    sessionId: session.id,
    role: 'assistant',
    content: 'Gate B12 is down the hall on the left.',
  );
  await repo.saveTranslationRecord(
    direction: 'zh2en',
    sourceText: '请问登机口在哪里？',
    userTranslation: 'Where is the gate?',
    referenceTranslation: 'Where is the boarding gate?',
    feedback: '基本准确',
  );
  await repo.saveAiQuery(
    AiQueryRecord(
      id: 1001,
      modeId: 'word',
      modeName: '查词',
      question: 'resilient',
      answer: '有韧性的',
      mnemonics: const [
        AiQueryMnemonic(text: 're-silent: 有韧性的人不会沉默放弃', source: 'ai'),
      ],
      createdAt: '2026-12-06T09:30:00Z',
    ),
  );
  await repo.addGeneratedPrompts([
    const TranslationPrompt(
      id: 'gen-fixture-1',
      level: 'B1',
      direction: 'zh2en',
      source: '我们明天见。',
      reference: 'See you tomorrow.',
      topic: '问候',
      generated: true,
    ),
  ]);
  await repo.submitVocabReview(1, ReviewRating.known);
  final kept = await repo.addStudyCard(
    source: 'translation',
    sourceLabel: '翻译练习',
    category: WritingIssueCategory.grammar,
    front: 'kept card',
    back: 'kept back',
  );
  final gone = await repo.addStudyCard(
    source: 'manual',
    sourceLabel: 'test',
    category: WritingIssueCategory.vocabulary,
    front: 'deleted card',
    back: 'deleted back',
    ankiNoteId: 555111,
  );
  await repo.deleteStudyCard(gone.id, deleteInAnki: true);
  await repo.markSyncResult(
    cursor: 'cursor-fixture-7',
    pushedVersions: {'study_card|sk_${kept.id}': '2026-12-06T10:00:00Z'},
  );
  return File(path).readAsStringSync();
}

/// The strict snapshot of a JSON text, for comparisons.
LocalSnapshot _snapshotOfJson(String text) {
  final decoded = jsonDecode(text) as Map;
  return decodeLocalStateKv({
    for (final e in decoded.entries) e.key as String: e.value as String,
  }, strict: true);
}

void main() {
  setUp(() {
    _tmp = Directory.systemTemp.createTempSync('lingox_migration_');
    _dir = '${_tmp.path}/data';
    Directory(_dir).createSync(recursive: true);
    setLocalDataDirectoryForTesting(_dir);
    migrationVerifyHook = null;
  });

  tearDown(() {
    migrationVerifyHook = null;
    setLocalDataDirectoryForTesting(null);
    _tmp.deleteSync(recursive: true);
  });

  test('migrates the JSON file, verifies it, and removes the JSON and its '
      'leftovers', () async {
    final text = await _buildOldFixture(_json);
    final expected = _snapshotOfJson(text);
    File('$_dir/local_state.backup-20261207-140305.json').writeAsStringSync(text);
    File('$_dir/local_state.json.tmp').writeAsStringSync('partial');

    final opened = openLocalStorage();
    expect(opened.warning, isNull);
    expect(opened.migratedRows, expected.rowCount);
    expect(File(_db).existsSync(), isTrue);
    expect(File(_json).existsSync(), isFalse);
    expect(File('$_dir/local_state.backup-20261207-140305.json').existsSync(),
        isFalse);
    expect(File('$_dir/local_state.json.tmp').existsSync(), isFalse);

    final actual = opened.store.loadSnapshot();
    expect(localSnapshotDifferences(expected, actual), isEmpty);
    expect(actual.lastRemoteCursor, 'cursor-fixture-7');
    expect(actual.tombstones, isNotEmpty);
    expect(actual.ankiDeletions, contains(555111));
    expect(actual.rows(LocalCollection.aiQueries).single['mnemonics'], isNotEmpty);
    expect(actual.rows(LocalCollection.sessions), hasLength(1));
    expect(actual.rows(LocalCollection.messages), hasLength(2));

    final repo = LocalFallbackRepository(store: opened.store);
    await repo.init();
    expect((await repo.listStudyCards()).map((c) => c.front), ['kept card']);
    expect((await repo.getSettings()).themeColor, 'amber');
    expect((await repo.listAiQueries()).single.mnemonics, isNotEmpty);
    opened.store.close();
  });

  test('a second start does not migrate again', () async {
    await _buildOldFixture(_json);
    openLocalStorage().store.close();

    final second = openLocalStorage();
    expect(second.migratedRows, isNull);
    expect(second.warning, isNull);
    second.store.close();
  });

  test('a corrupt JSON file is kept, nothing is deleted, and a warning is set',
      () async {
    File(_json).writeAsStringSync('{"lingox_settings_v1": "{broken');
    final opened = openLocalStorage();

    expect(opened.warning, kMigrationFailedWarning);
    expect(opened.migratedRows, isNull);
    expect(File(_json).readAsStringSync(), '{"lingox_settings_v1": "{broken');
    expect(File(_db).existsSync(), isFalse);
    expect(
      Directory(_dir).listSync().whereType<File>().where(
        (f) => f.path.contains('local_state.unreadable-'),
      ),
      hasLength(1),
    );

    // The fallback keeps working on the JSON file.
    final repo = LocalFallbackRepository(store: opened.store);
    await repo.init();
    await repo.createChatSession('fallback session', '日常');
    expect(File(_json).existsSync(), isTrue);
    expect((await repo.listChatSessions()).single.title, 'fallback session');
    opened.store.close();
  });

  test('a JSON key the app does not write keeps the JSON (nothing is lost)',
      () async {
    final text = await _buildOldFixture(_json);
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    decoded['lingox_from_a_newer_build_v9'] = '[]';
    File(_json).writeAsStringSync(jsonEncode(decoded));

    final opened = openLocalStorage();
    expect(opened.warning, kMigrationFailedWarning);
    expect(File(_json).existsSync(), isTrue);
    expect(File(_db).existsSync(), isFalse);
    opened.store.close();
  });

  test('a mismatch found after the database write keeps the JSON and removes '
      'the partial database', () async {
    final text = await _buildOldFixture(_json);
    final before = File(_json).readAsBytesSync();
    migrationVerifyHook = (loaded) => LocalSnapshot(
      settings: loaded.settings,
      nextId: loaded.nextId,
      collections: {...loaded.collections, LocalCollection.cards: const []},
      ankiDeletions: loaded.ankiDeletions,
      deviceId: loaded.deviceId,
      lastRemoteCursor: loaded.lastRemoteCursor,
      entityKeys: loaded.entityKeys,
      entityUpdatedAt: loaded.entityUpdatedAt,
      tombstones: loaded.tombstones,
      syncedVersions: loaded.syncedVersions,
    );

    final opened = openLocalStorage();
    expect(opened.warning, kMigrationFailedWarning);
    expect(opened.migratedRows, isNull);
    expect(File(_json).readAsBytesSync(), before);
    expect(File(_db).existsSync(), isFalse);
    expect(File('$_db-wal').existsSync(), isFalse);
    expect(text, isNotEmpty);
    opened.store.close();
  });

  test('an unfinished database (no schema version) is replaced by a clean '
      'migration', () async {
    await _buildOldFixture(_json);
    // A crash after some tables were created, before the commit: user_version 0.
    final partial = raw.sqlite3.open(_db);
    partial.execute('CREATE TABLE cards (id TEXT PRIMARY KEY, json TEXT)');
    partial.execute("INSERT INTO cards VALUES ('stale', '{}')");
    partial.close();

    final opened = openLocalStorage();
    expect(opened.migratedRows, greaterThan(0));
    final cards = opened.store.loadSnapshot().rows(LocalCollection.cards);
    expect(cards.map((c) => c['front']), ['kept card']);
    expect(File(_json).existsSync(), isFalse);
    opened.store.close();
  });

  test('migrate then sync: no duplicates, no re-upload, a remote change '
      'arrives once', () async {
    final server = FakePocketBaseServer();
    final client = PocketBaseClient(httpClient: server.buildClient());
    const baseUrl = 'https://pb.lingox.test';
    final auth = await client.registerAndAuth(
      baseUrl,
      email: 'migrate@lingox.local',
      password: 'password123',
    );

    // Device A synced while it still used the JSON file.
    final jsonRepo = LocalFallbackRepository(store: JsonLocalStore(_json));
    await jsonRepo.init();
    final settings = await jsonRepo.updateSettings(
      (await jsonRepo.getSettings()).copyWith(
        pbUrl: baseUrl,
        pbEmail: auth.email,
        pbToken: auth.token,
        pbUserId: auth.userId,
        pbSyncSettings: true,
      ),
    );
    final session = await jsonRepo.createChatSession('Before', '日常');
    await jsonRepo.addChatMessage(
      sessionId: session.id,
      role: 'user',
      content: 'hello before',
    );
    await jsonRepo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.grammar,
      front: 'card before',
      back: 'back before',
    );
    final first = await PocketBaseSyncService(
      repository: jsonRepo,
      client: client,
    ).sync(settings);
    expect(first.ok, isTrue);
    expect(first.pushed, greaterThan(0));

    // Start on the database. The synced state must come along.
    final opened = openLocalStorage();
    expect(opened.migratedRows, greaterThan(0));
    final repoA = LocalFallbackRepository(store: opened.store);
    await repoA.init();
    final syncA = PocketBaseSyncService(repository: repoA, client: client);

    final unchanged = await syncA.sync(settings);
    expect(unchanged.ok, isTrue);
    expect(unchanged.pushed, 0);
    expect(unchanged.pulled, 0);

    // Device B adds a card, which Device A must pull exactly once.
    final repoB = LocalFallbackRepository.inMemory();
    await repoB.init();
    final settingsB = await repoB.updateSettings(
      (await repoB.getSettings()).copyWith(
        pbUrl: baseUrl,
        pbEmail: auth.email,
        pbToken: auth.token,
        pbUserId: auth.userId,
        pbSyncSettings: true,
      ),
    );
    await repoB.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.grammar,
      front: 'card from B',
      back: 'back from B',
    );
    final pushB = await PocketBaseSyncService(
      repository: repoB,
      client: client,
    ).sync(settingsB);
    expect(pushB.ok, isTrue);

    final pulled = await syncA.sync(settings);
    expect(pulled.ok, isTrue);
    expect(pulled.pulled, greaterThanOrEqualTo(1));
    final fronts = (await repoA.listStudyCards()).map((c) => c.front).toList();
    expect(fronts.where((f) => f == 'card from B'), hasLength(1));
    expect(fronts.where((f) => f == 'card before'), hasLength(1));

    final again = await syncA.sync(settings);
    expect(again.pulled, 0);
    expect(again.pushed, 0);
    expect((await repoA.listStudyCards()).map((c) => c.front).toList(), fronts);
    expect((await repoA.listChatSessions()).map((s) => s.title), ['Before']);
    opened.store.close();
  });

  test('an old JSON backup imports into the database; the export is the same '
      'format and holds the same data', () async {
    final oldBackup = await _buildOldFixture(_json);
    File(_json).deleteSync();

    final opened = openLocalStorage();
    opened.store.close();
    final backup = replaceLocalStateFromJson(oldBackup, DateTime(2026, 12, 7));
    expect(backup, endsWith('lingox.backup-20261207-000000.db'));
    expect(File(backup).existsSync(), isTrue);

    final exported = exportLocalStateJson();
    expect(validateLocalStateJson(exported), isNull);
    expect(
      localSnapshotDifferences(_snapshotOfJson(oldBackup), _snapshotOfJson(exported)),
      isEmpty,
    );
  });

  test('export then import on another database round-trips the data',
      () async {
    final oldBackup = await _buildOldFixture(_json);
    File(_json).deleteSync();
    final first = openLocalStorage();
    first.store.close();
    replaceLocalStateFromJson(oldBackup, DateTime(2026, 12, 7, 9));
    final exported = exportLocalStateJson();

    final other = '${_tmp.path}/other';
    Directory(other).createSync();
    setLocalDataDirectoryForTesting(other);
    final second = openLocalStorage();
    second.store.close();
    replaceLocalStateFromJson(exported, DateTime(2026, 12, 7, 10));
    expect(
      localSnapshotDifferences(
        _snapshotOfJson(exported),
        _snapshotOfJson(exportLocalStateJson()),
      ),
      isEmpty,
    );
  });

  test('only the newest three database backups are kept', () async {
    final oldBackup = await _buildOldFixture(_json);
    File(_json).deleteSync();
    openLocalStorage().store.close();

    final names = <String>[];
    for (var hour = 1; hour <= 5; hour++) {
      names.add(
        replaceLocalStateFromJson(
          oldBackup,
          DateTime(2026, 12, 7, hour),
        ).split(RegExp(r'[/\\]')).last,
      );
    }
    final kept = Directory(_dir)
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.startsWith('lingox.backup-'))
        .toList()
      ..sort();
    expect(kept, names.sublist(2));
  });

  test('the storage warning is handed to the shell once', () {
    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    controller.storageWarning = kMigrationFailedWarning;
    expect(controller.takeStorageWarning(), kMigrationFailedWarning);
    expect(controller.takeStorageWarning(), isNull);
  });

  test('the Android capture engine reads settings from the database, the JSON '
      'file, or defaults', () async {
    // Nothing yet: no settings to read.
    expect(await readStoredSettingsJson(), isNull);

    // JSON only (never migrated): its settings are read.
    await _buildOldFixture(_json);
    final fromJson = jsonDecode((await readStoredSettingsJson())!);
    expect(fromJson['themeColor'], 'amber');

    // Migrated: the database is read, and a later save is seen at once.
    final opened = openLocalStorage();
    final repo = LocalFallbackRepository(store: opened.store);
    await repo.init();
    await repo.updateSettings(
      (await repo.getSettings()).copyWith(themeColor: 'teal'),
    );
    final fromDb = jsonDecode((await readStoredSettingsJson())!);
    expect(fromDb['themeColor'], 'teal');
    expect(File(_json).existsSync(), isFalse);
    opened.store.close();
  });
}
