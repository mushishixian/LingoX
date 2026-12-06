import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/pocketbase_client.dart';
import 'package:lingox/core/services/pocketbase_sync_service.dart';

class _FakePocketBaseServer {
  final Map<String, ({String id, String email, String password})> users = {};
  final Map<String, String> tokens = {};
  final Map<String, Map<String, dynamic>> syncItems = {};
  int _seq = 1;
  int _clockMs = DateTime.utc(2026, 12, 4, 6, 0, 0).millisecondsSinceEpoch;

  String _nextTimestamp() {
    _clockMs += 1000;
    final dt = DateTime.fromMillisecondsSinceEpoch(_clockMs, isUtc: true);
    return dt.toIso8601String().replaceFirst('T', ' ');
  }

  MockClient buildClient() => MockClient(_handle);

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    final method = request.method;

    if (method == 'GET' && path == '/api/health') {
      return _json(200, {'code': 200, 'message': 'API is healthy.'});
    }

    if (method == 'POST' && path == '/api/collections/users/records') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final email = (body['email'] as String).trim();
      final password = body['password'] as String;
      if (users.containsKey(email)) {
        return _json(400, {'message': 'Email already exists'});
      }
      final id = 'usr_${_seq++}';
      users[email] = (id: id, email: email, password: password);
      return _json(200, {'id': id, 'email': email});
    }

    if (method == 'POST' &&
        path == '/api/collections/users/auth-with-password') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final email = (body['identity'] as String).trim();
      final password = body['password'] as String;
      final user = users[email];
      if (user == null || user.password != password) {
        return _json(400, {'message': 'Failed to authenticate.'});
      }
      final token = 'tok_${user.id}_${_seq++}';
      tokens[token] = user.id;
      return _json(200, {
        'token': token,
        'record': {'id': user.id, 'email': user.email},
      });
    }

    final authToken = request.headers['Authorization'];
    final userId = authToken != null ? tokens[authToken] : null;
    if (userId == null) {
      return _json(401, {'message': 'Unauthorized'});
    }

    if (method == 'GET' && path == '/api/collections/sync_items/records') {
      final filter = request.url.queryParameters['filter'] ?? '';
      var items = syncItems.values
          .where((r) => r['owner'] == userId)
          .toList();

      final updatedMatch = RegExp(r'updated>"([^"]+)"').firstMatch(filter);
      if (updatedMatch != null) {
        final cursor = updatedMatch.group(1)!;
        items = items
            .where((r) => (r['updated'] as String).compareTo(cursor) > 0)
            .toList();
      }

      final typeMatch = RegExp(r'entity_type="([^"]+)"').firstMatch(filter);
      final keyMatch = RegExp(r'sync_key="([^"]+)"').firstMatch(filter);
      if (typeMatch != null && keyMatch != null) {
        final et = typeMatch.group(1)!;
        final sk = keyMatch.group(1)!;
        items = items
            .where((r) => r['entity_type'] == et && r['sync_key'] == sk)
            .toList();
      }

      items.sort(
        (a, b) => (a['updated'] as String).compareTo(b['updated'] as String),
      );
      return _json(200, {
        'page': 1,
        'perPage': 200,
        'totalItems': items.length,
        'totalPages': 1,
        'items': items,
      });
    }

    if (method == 'POST' && path == '/api/collections/sync_items/records') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final dup = syncItems.values.any(
        (r) =>
            r['owner'] == userId &&
            r['entity_type'] == body['entity_type'] &&
            r['sync_key'] == body['sync_key'],
      );
      if (dup) {
        return _json(400, {'message': 'Duplicate sync_key'});
      }
      final id = 'rec_${_seq++}';
      final now = _nextTimestamp();
      final rec = {
        ...body,
        'id': id,
        'owner': userId,
        'created': now,
        'updated': now,
      };
      syncItems[id] = rec;
      return _json(200, rec);
    }

    if (method == 'PATCH' &&
        path.startsWith('/api/collections/sync_items/records/')) {
      final id = path.split('/').last;
      final existing = syncItems[id];
      if (existing == null || existing['owner'] != userId) {
        return _json(404, {'message': 'Not found'});
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final updated = {
        ...existing,
        ...body,
        'updated': _nextTimestamp(),
      };
      syncItems[id] = updated;
      return _json(200, updated);
    }

    return _json(404, {'message': 'Unknown endpoint: $method $path'});
  }

  http.Response _json(int status, Map<String, dynamic> data) => http.Response(
    jsonEncode(data),
    status,
    headers: {'content-type': 'application/json'},
  );
}

void main() {
  test('PocketBaseClient health, register, login, and 401 handling', () async {
    final server = _FakePocketBaseServer();
    final client = PocketBaseClient(httpClient: server.buildClient());
    const baseUrl = 'https://pb.mushishixian.space';

    expect(await client.health(baseUrl), 'API is healthy.');

    final reg = await client.registerAndAuth(
      baseUrl,
      email: 'alice@lingox.local',
      password: 'password123',
    );
    expect(reg.userId, isNotEmpty);
    expect(reg.token, isNotEmpty);

    final login = await client.authWithPassword(
      baseUrl,
      email: 'alice@lingox.local',
      password: 'password123',
    );
    expect(login.userId, reg.userId);

    await expectLater(
      client.listSyncItems(baseUrl, 'invalid-token'),
      throwsA(
        isA<PocketBaseException>().having((e) => e.isAuthError, 'isAuthError', true),
      ),
    );
  });

  test('Bidirectional sync across two devices: all entities, remapping, LWW, and tombstones', () async {
    final server = _FakePocketBaseServer();
    final client = PocketBaseClient(httpClient: server.buildClient());
    const baseUrl = 'https://pb.mushishixian.space';

    final auth = await client.registerAndAuth(
      baseUrl,
      email: 'sync@lingox.local',
      password: 'password123',
    );

    // Device A creates local data
    final repoA = LocalFallbackRepository.inMemory();
    await repoA.init();
    var settingsA = (await repoA.getSettings()).copyWith(
      pbUrl: baseUrl,
      pbEmail: auth.email,
      pbToken: auth.token,
      pbUserId: auth.userId,
      pbSyncSettings: true,
      themeColor: 'blue',
      ankiConnectUrl: 'http://device-a-anki:8765',
    );
    settingsA = await repoA.updateSettings(settingsA);

    final sessionA = await repoA.createChatSession('Airport Check-in', 'travel');
    await repoA.addChatMessage(
      sessionId: sessionA.id,
      role: 'user',
      content: 'Where is gate B12?',
    );
    await repoA.saveTranslationRecord(
      direction: 'zh2en',
      sourceText: '请问登机口在哪里？',
      userTranslation: 'Where is the boarding gate?',
      referenceTranslation: 'Excuse me, where is the boarding gate?',
      feedback: '表达准确',
    );
    final cardA = await repoA.addStudyCard(
      source: 'translation',
      sourceLabel: '翻译练习',
      category: WritingIssueCategory.grammar,
      front: '请问登机口在哪里？',
      back: 'Where is the boarding gate?',
      ankiNoteId: 999111,
    );
    final wordsA = await repoA.listVocabWords(query: 'articulate');
    await repoA.submitVocabReview(wordsA.first.id, ReviewRating.known);

    final syncA = PocketBaseSyncService(repository: repoA, client: client);
    final reportA1 = await syncA.sync(settingsA);
    expect(reportA1.ok, isTrue);
    expect(reportA1.pushed, greaterThanOrEqualTo(6));

    // Incremental sync with no changes should push 0 & pull 0
    final reportA2 = await syncA.sync(settingsA);
    expect(reportA2.ok, isTrue);
    expect(reportA2.pushed, 0);
    expect(reportA2.pulled, 0);

    // Device B starts fresh and pulls from PocketBase
    final repoB = LocalFallbackRepository.inMemory();
    await repoB.init();
    var settingsB = (await repoB.getSettings()).copyWith(
      pbUrl: baseUrl,
      pbEmail: auth.email,
      pbToken: auth.token,
      pbUserId: auth.userId,
      pbSyncSettings: true,
      ankiConnectUrl: 'http://device-b-anki:8765',
    );
    settingsB = await repoB.updateSettings(settingsB);

    final syncB = PocketBaseSyncService(repository: repoB, client: client);
    final reportB1 = await syncB.sync(settingsB);
    expect(reportB1.ok, isTrue);
    expect(reportB1.pulled, greaterThanOrEqualTo(6));

    // Verify all entities arrived on Device B
    final sessionsB = await repoB.listChatSessions();
    expect(sessionsB.map((s) => s.title), contains('Airport Check-in'));
    final msgsB = await repoB.getChatMessages(sessionsB.first.id);
    expect(msgsB.length, 1);
    expect(msgsB.first.content, 'Where is gate B12?');

    final translationsB = await repoB.listTranslationRecords();
    expect(translationsB.length, 1);
    expect(translationsB.first.sourceText, '请问登机口在哪里？');

    final cardsB = await repoB.listStudyCards();
    expect(cardsB.length, 1);
    expect(cardsB.first.front, '请问登机口在哪里？');
    // Device-local Anki note id must NOT be copied from Device A
    expect(cardsB.first.ankiNoteId, isNull);

    // Vocab deduplication: 'articulate' should not be duplicated, and familiarity updated
    final wordsB = await repoB.listVocabWords(query: 'articulate');
    expect(wordsB.length, 1);
    expect(wordsB.first.familiarity, 1);

    // Settings synced, but Device B's local AnkiConnect URL preserved
    final mergedSettingsB = await repoB.getSettings();
    expect(mergedSettingsB.themeColor, 'blue');
    expect(mergedSettingsB.ankiConnectUrl, 'http://device-b-anki:8765');

    // Device B deletes the study card and syncs tombstone
    await repoB.deleteStudyCard(cardsB.first.id);
    final reportB2 = await syncB.sync(mergedSettingsB);
    expect(reportB2.ok, isTrue);
    expect(reportB2.pushed, 1);

    // Device A syncs and observes deletion
    final reportA3 = await syncA.sync(settingsA);
    expect(reportA3.ok, isTrue);
    expect(reportA3.deleted, 1);
    final cardsA = await repoA.listStudyCards();
    expect(cardsA.where((c) => c.id == cardA.id), isEmpty);
  });

  test('a new device with no keys cannot wipe the AI key and MaiMemo token', () async {
    final server = _FakePocketBaseServer();
    final client = PocketBaseClient(httpClient: server.buildClient());
    const baseUrl = 'https://pb.mushishixian.space';
    final auth = await client.registerAndAuth(
      baseUrl,
      email: 'keys@lingox.local',
      password: 'password123',
    );
    Future<(LocalFallbackRepository, PocketBaseSyncService, AppSettings)>
    device(AppSettings Function(AppSettings s) setup) async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final base = (await repo.getSettings()).copyWith(
        pbUrl: baseUrl,
        pbEmail: auth.email,
        pbToken: auth.token,
        pbUserId: auth.userId,
        pbSyncSettings: true,
      );
      final s = await repo.updateSettings(setup(base));
      return (repo, PocketBaseSyncService(repository: repo, client: client), s);
    }

    // Desktop: has the keys, syncs first.
    final (repoA, syncA, settingsA) = await device((s) {
      final profile = s.activeProfile.copyWith(apiKey: 'sk-desktop');
      return s.copyWith(
        aiProfiles: [profile],
        activeProfileId: profile.id,
        aiApiKey: 'sk-desktop',
        maimemoToken: 'momo-token',
      );
    });
    expect((await syncA.sync(settingsA)).ok, isTrue);

    // Phone: fresh install, changes the theme before its first sync, so its
    // (key-less) settings are newer than the cloud copy.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final (repoB, syncB, settingsB) = await device(
      (s) => s.copyWith(themeMode: 'dark'),
    );
    expect((await syncB.sync(settingsB)).ok, isTrue);

    final phone = await repoB.getSettings();
    expect(phone.themeMode, 'dark', reason: 'newer phone setting wins');
    expect(phone.aiApiKey, 'sk-desktop', reason: 'phone receives the key');
    expect(phone.activeProfile.apiKey, 'sk-desktop');
    expect(phone.maimemoToken, 'momo-token');

    final cloud = server.syncItems.values
        .map((r) => r['payload'])
        .whereType<Map>()
        .firstWhere((p) => p.containsKey('themeMode'));
    expect(cloud['aiApiKey'], 'sk-desktop', reason: 'cloud keeps the key');
    expect(cloud['maimemoToken'], 'momo-token');

    // Desktop pulls the phone's newer settings and keeps its keys.
    expect((await syncA.sync(await repoA.getSettings())).ok, isTrue);
    final desktop = await repoA.getSettings();
    expect(desktop.themeMode, 'dark');
    expect(desktop.aiApiKey, 'sk-desktop');
    expect(desktop.maimemoToken, 'momo-token');
  });

  test('settings merge treats an empty remote key as not set', () {
    const profile = AiProfile(
      id: 'p1',
      name: 'n',
      baseUrl: 'u',
      apiKey: 'sk-local',
      model: 'm',
    );
    const local = AppSettings(
      aiProfiles: [profile],
      activeProfileId: 'p1',
      aiApiKey: 'sk-local',
      maimemoToken: 'tok',
    );
    final remote = local.copyWith(
      aiProfiles: [profile.copyWith(apiKey: '')],
      aiApiKey: '',
      maimemoToken: '',
      themeMode: 'dark',
    );
    final merged = local.mergeFromSyncJson(remote.toSyncJson());
    expect(merged.themeMode, 'dark');
    expect(merged.aiApiKey, 'sk-local');
    expect(merged.activeProfile.apiKey, 'sk-local');
    expect(merged.maimemoToken, 'tok');

    // A real new key from another device still replaces the old one.
    final rotated = local.mergeFromSyncJson(
      local.copyWith(aiApiKey: 'sk-new', maimemoToken: 'tok2').toSyncJson(),
    );
    expect(rotated.aiApiKey, 'sk-new');
    expect(rotated.maimemoToken, 'tok2');
  });
}
