import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/pocketbase_client.dart';
import 'package:lingox/core/services/pocketbase_sync_service.dart';
import 'support/fake_pocketbase_server.dart';
import 'support/sqlite_repo.dart';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Builds an unsigned JWT-shaped token carrying only an `exp` claim, the
/// way PocketBase auth tokens look to the client's expiry check.
String _jwtToken(String userId, DateTime exp) {
  String seg(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return [
    seg({'alg': 'HS256', 'typ': 'JWT'}),
    seg({
      'id': userId,
      'collectionId': '_pb_users_auth_',
      'type': 'auth',
      'exp': exp.millisecondsSinceEpoch ~/ 1000,
    }),
    'sig',
  ].join('.');
}

late Future<LocalFallbackRepository> Function() makeRepo;

void main() {
  test('PocketBaseClient health, register, login, and 401 handling', () async {
    final server = FakePocketBaseServer();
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
        isA<PocketBaseException>().having(
          (e) => e.isAuthError,
          'isAuthError',
          true,
        ),
      ),
    );
  });

  test('tokenExpiry decodes JWT exp and ignores non-JWT tokens', () {
    final exp = DateTime.utc(2026, 12, 20, 1, 2, 3);
    expect(
      PocketBaseClient.tokenExpiry(_jwtToken('usr_1', exp))?.toIso8601String(),
      exp.toIso8601String(),
    );
    expect(PocketBaseClient.tokenExpiry('tok_usr_1_2'), isNull);
    expect(PocketBaseClient.tokenExpiry('not.a.jwt'), isNull);
    expect(PocketBaseClient.tokenExpiry(''), isNull);
  });

  test(
    'expired token fails as auth-expired before any request is pushed',
    () async {
      final server = FakePocketBaseServer();
      final client = PocketBaseClient(httpClient: server.buildClient());
      const baseUrl = 'https://pb.mushishixian.space';
      final auth = await client.registerAndAuth(
        baseUrl,
        email: 'expired@lingox.local',
        password: 'password123',
      );

      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final expired = _jwtToken(
        auth.userId,
        DateTime.now().toUtc().subtract(const Duration(hours: 1)),
      );
      server.tokens[expired] = auth.userId;
      final settings = await repo.updateSettings(
        (await repo.getSettings()).copyWith(
          pbUrl: baseUrl,
          pbEmail: auth.email,
          pbToken: expired,
          pbUserId: auth.userId,
          pbSyncSettings: true,
        ),
      );
      await repo.createChatSession('Never Pushed', 'travel');

      final report = await PocketBaseSyncService(
        repository: repo,
        client: client,
      ).sync(settings, fullResync: true);
      expect(report.ok, isFalse);
      expect(report.authExpired, isTrue);
      expect(report.message, contains('重新登录'));
      expect(server.syncItems, isEmpty, reason: 'nothing is pushed');
    },
  );

  test('token near expiry is refreshed and the new token persisted', () async {
    final server = FakePocketBaseServer();
    final client = PocketBaseClient(httpClient: server.buildClient());
    const baseUrl = 'https://pb.mushishixian.space';
    final auth = await client.registerAndAuth(
      baseUrl,
      email: 'refresh@lingox.local',
      password: 'password123',
    );

    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    final soon = _jwtToken(
      auth.userId,
      DateTime.now().toUtc().add(const Duration(hours: 1)),
    );
    server.tokens[soon] = auth.userId;
    final settings = await repo.updateSettings(
      (await repo.getSettings()).copyWith(
        pbUrl: baseUrl,
        pbEmail: auth.email,
        pbToken: soon,
        pbUserId: auth.userId,
        pbSyncSettings: true,
      ),
    );
    await repo.createChatSession('Refresh Me', 'travel');

    final report = await PocketBaseSyncService(
      repository: repo,
      client: client,
    ).sync(settings);
    expect(report.ok, isTrue, reason: report.message);
    expect(server.syncItems, isNotEmpty);
    final persisted = (await repo.getSettings()).pbToken;
    expect(persisted, isNot(soon));
    expect(persisted, startsWith('tok_refresh_'));
  });

  test('bare Failed-to-create-record 400 is treated as auth-expired', () async {
    // Real PocketBase downgrades an invalid token to guest on the records
    // endpoints: list returns empty, create fails the rule with this exact
    // generic 400 and no field detail.
    final guestClient = PocketBaseClient(
      httpClient: MockClient((request) async {
        http.Response json(int status, Map<String, dynamic> body) =>
            http.Response(
              jsonEncode(body),
              status,
              headers: {'content-type': 'application/json'},
            );
        if (request.method == 'GET') {
          return json(200, {
            'page': 1,
            'perPage': 200,
            'totalItems': 0,
            'totalPages': 0,
            'items': [],
          });
        }
        return json(400, {
          'data': <String, dynamic>{},
          'message': 'Failed to create record.',
          'status': 400,
        });
      }),
    );
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    final settings = await repo.updateSettings(
      (await repo.getSettings()).copyWith(
        pbUrl: 'https://pb.mushishixian.space',
        pbToken: 'tok',
        pbUserId: 'usr',
        pbSyncSettings: true,
      ),
    );
    await repo.createChatSession('Guest Push', 'travel');

    final report = await PocketBaseSyncService(
      repository: repo,
      client: guestClient,
    ).sync(settings);
    expect(report.ok, isFalse);
    expect(report.authExpired, isTrue);
    expect(report.message, contains('重新登录'));
  });

  for (final backend in ['in-memory', 'sqlite']) {
    group('sync on the $backend store', () {
      late Directory tmp;
      late SqliteTestRepos sqlite;
      setUp(() {
        tmp = Directory.systemTemp.createTempSync('lingox_sync_');
        sqlite = SqliteTestRepos(tmp);
        makeRepo = backend == 'in-memory'
            ? () async => LocalFallbackRepository.inMemory()
            : () async => sqlite.create();
      });
      tearDown(() {
        sqlite.closeAll();
        tmp.deleteSync(recursive: true);
      });

      test(
        'Bidirectional sync across two devices: all entities, remapping, LWW, and tombstones',
        () async {
          final server = FakePocketBaseServer();
          final client = PocketBaseClient(httpClient: server.buildClient());
          const baseUrl = 'https://pb.mushishixian.space';

          final auth = await client.registerAndAuth(
            baseUrl,
            email: 'sync@lingox.local',
            password: 'password123',
          );

          // Device A creates local data
          final repoA = await makeRepo();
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

          final sessionA = await repoA.createChatSession(
            'Airport Check-in',
            'travel',
          );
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

          final syncA = PocketBaseSyncService(
            repository: repoA,
            client: client,
          );
          final reportA1 = await syncA.sync(settingsA);
          expect(reportA1.ok, isTrue);
          expect(reportA1.pushed, greaterThanOrEqualTo(6));

          // Incremental sync with no changes should push 0 & pull 0
          final reportA2 = await syncA.sync(settingsA);
          expect(reportA2.ok, isTrue);
          expect(reportA2.pushed, 0);
          expect(reportA2.pulled, 0);

          // Device B starts fresh and pulls from PocketBase
          final repoB = await makeRepo();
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

          final syncB = PocketBaseSyncService(
            repository: repoB,
            client: client,
          );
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
        },
      );

      test(
        'incremental cursor re-fetches the boundary second (no same-second skip)',
        () async {
          final server = FakePocketBaseServer();
          final client = PocketBaseClient(httpClient: server.buildClient());
          const baseUrl = 'https://pb.mushishixian.space';
          final auth = await client.registerAndAuth(
            baseUrl,
            email: 'cursor@lingox.local',
            password: 'password123',
          );
          Future<(LocalFallbackRepository, PocketBaseSyncService, AppSettings)>
          device() async {
            final repo = await makeRepo();
            await repo.init();
            final settings = await repo.updateSettings(
              (await repo.getSettings()).copyWith(
                pbUrl: baseUrl,
                pbEmail: auth.email,
                pbToken: auth.token,
                pbUserId: auth.userId,
                pbSyncSettings: true,
              ),
            );
            return (
              repo,
              PocketBaseSyncService(repository: repo, client: client),
              settings,
            );
          }

          final (repoA, syncA, settingsA) = await device();
          final (repoB, syncB, settingsB) = await device();
          await repoA.createChatSession('Cursor First', 'travel');
          final first = await syncA.sync(settingsA);
          expect(first.ok, isTrue, reason: first.message);
          final pulledFirst = await syncB.sync(settingsB);
          expect(pulledFirst.ok, isTrue, reason: pulledFirst.message);

          // Two more records land in the same server second as B's cursor:
          // push them, then rewrite their remote `updated` back to B's cursor
          // value, exactly what a fast second sync on a real (second-precision)
          // PocketBase does. With a strict `>` filter B would never see them.
          await repoA.createChatSession('Cursor Same Second 1', 'travel');
          await repoA.createChatSession('Cursor Same Second 2', 'travel');
          final pushed = await syncA.sync(settingsA);
          expect(pushed.ok, isTrue, reason: pushed.message);
          final cursorB = (await repoB.exportSyncState()).lastRemoteCursor;
          expect(cursorB, isNotEmpty);
          for (final id in server.syncItems.keys.toList()) {
            final rec = server.syncItems[id]!;
            final rawPayload = rec['payload'];
            final payload = rawPayload is String
                ? jsonDecode(rawPayload) as Map<String, dynamic>
                : rawPayload as Map<String, dynamic>;
            if (payload['title'] == 'Cursor Same Second 1' ||
                payload['title'] == 'Cursor Same Second 2') {
              server.syncItems[id] = {...rec, 'updated': cursorB};
            }
          }

          final pulledSecond = await syncB.sync(settingsB);
          expect(pulledSecond.ok, isTrue, reason: pulledSecond.message);
          final titles = (await repoB.listChatSessions()).map((s) => s.title);
          expect(
            titles,
            containsAll(['Cursor Same Second 1', 'Cursor Same Second 2']),
          );
        },
      );

      test(
        'a new device with no keys cannot wipe the AI key and MaiMemo token',
        () async {
          final server = FakePocketBaseServer();
          final client = PocketBaseClient(httpClient: server.buildClient());
          const baseUrl = 'https://pb.mushishixian.space';
          final auth = await client.registerAndAuth(
            baseUrl,
            email: 'keys@lingox.local',
            password: 'password123',
          );
          Future<(LocalFallbackRepository, PocketBaseSyncService, AppSettings)>
          device(AppSettings Function(AppSettings s) setup) async {
            final repo = await makeRepo();
            await repo.init();
            final base = (await repo.getSettings()).copyWith(
              pbUrl: baseUrl,
              pbEmail: auth.email,
              pbToken: auth.token,
              pbUserId: auth.userId,
              pbSyncSettings: true,
            );
            final s = await repo.updateSettings(setup(base));
            return (
              repo,
              PocketBaseSyncService(repository: repo, client: client),
              s,
            );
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
          expect(
            phone.aiApiKey,
            'sk-desktop',
            reason: 'phone receives the key',
          );
          expect(phone.activeProfile.apiKey, 'sk-desktop');
          expect(phone.maimemoToken, 'momo-token');

          final cloud = server.syncItems.values
              .map((r) => r['payload'])
              .whereType<Map>()
              .firstWhere((p) => p.containsKey('themeMode'));
          expect(
            cloud['aiApiKey'],
            'sk-desktop',
            reason: 'cloud keeps the key',
          );
          expect(cloud['maimemoToken'], 'momo-token');

          // Desktop pulls the phone's newer settings and keeps its keys.
          expect((await syncA.sync(await repoA.getSettings())).ok, isTrue);
          final desktop = await repoA.getSettings();
          expect(desktop.themeMode, 'dark');
          expect(desktop.aiApiKey, 'sk-desktop');
          expect(desktop.maimemoToken, 'momo-token');
        },
      );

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
    });
  }
}
