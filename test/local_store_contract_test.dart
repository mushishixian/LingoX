// Repository behaviour that must be identical on the in-memory store and on
// the SQLite store. Each scenario runs once per backend.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

import 'support/sqlite_repo.dart';

void main() {
  late Directory tmp;
  late SqliteTestRepos sqlite;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lingox_contract_');
    sqlite = SqliteTestRepos(tmp);
  });

  tearDown(() {
    sqlite.closeAll();
    tmp.deleteSync(recursive: true);
  });

  final backends = <String, LocalFallbackRepository Function()>{
    'in-memory': () => LocalFallbackRepository.inMemory(),
    'sqlite': () => sqlite.create(),
  };

  for (final entry in backends.entries) {
    group('${entry.key} store', () {
      test('chat sessions and messages', () async {
        final repo = entry.value();
        await repo.init();
        final first = await repo.createChatSession('First', '日常');
        final second = await repo.createChatSession('Second', '旅游出行');
        final message = await repo.addChatMessage(
          sessionId: second.id,
          role: 'user',
          content: 'Hello there',
        );
        await repo.updateChatSession(
          second.copyWith(title: 'Second renamed'),
        );

        final sessions = await repo.listChatSessions();
        expect(sessions.map((s) => s.id), [second.id, first.id]);
        expect(sessions.first.title, 'Second renamed');
        final messages = await repo.getChatMessages(second.id);
        expect(messages.map((m) => m.id), [message.id]);
        expect(messages.first.content, 'Hello there');

        await repo.deleteChatSession(first.id);
        expect((await repo.listChatSessions()).map((s) => s.id), [second.id]);
      });

      test('translation records: save, favourite, delete', () async {
        final repo = entry.value();
        await repo.init();
        final record = await repo.saveTranslationRecord(
          direction: 'zh2en',
          sourceText: '请问登机口在哪里？',
          userTranslation: 'Where is the gate?',
          referenceTranslation: 'Where is the boarding gate?',
          feedback: '基本准确',
        );
        expect(await repo.toggleFavoriteTranslation(record.id), isTrue);
        final listed = await repo.listTranslationRecords();
        expect(listed.single.isFavorite, isTrue);
        expect(listed.single.sourceText, '请问登机口在哪里？');

        await repo.deleteTranslationRecord(record.id);
        expect(await repo.listTranslationRecords(), isEmpty);
      });

      test('vocabulary: seeded words, review and a new word', () async {
        final repo = entry.value();
        await repo.init();
        final seeded = (await repo.listVocabWords(query: 'articulate')).single;
        await repo.submitVocabReview(seeded.id, ReviewRating.known);
        final reviewed = (await repo.listVocabWords(query: 'articulate')).single;
        expect(reviewed.familiarity, 1);

        final added = await repo.addVocabWord(
          word: 'lucid',
          phonetic: '/ˈluːsɪd/',
          partOfSpeech: 'adj.',
          meaningZh: '清楚的',
          exampleEn: 'A lucid explanation.',
          exampleZh: '一个清楚的解释。',
        );
        expect(added.word, 'lucid');
        expect(
          (await repo.listVocabWords(query: 'lucid')).map((w) => w.id),
          [added.id],
        );
      });

      test('study cards: add, edit, delete, and the Anki delete queue', () async {
        final repo = entry.value();
        await repo.init();
        final card = await repo.addStudyCard(
          source: 'manual',
          sourceLabel: 'test',
          category: WritingIssueCategory.grammar,
          front: 'front side',
          back: 'back side',
          ankiNoteId: 4242,
        );
        final edited = await repo.updateStudyCard(
          card.copyWith(back: 'edited back'),
        );
        expect(edited.back, 'edited back');
        expect((await repo.listStudyCards()).single.back, 'edited back');

        await repo.deleteStudyCard(card.id, deleteInAnki: true);
        expect(await repo.listStudyCards(), isEmpty);
        expect(await repo.listPendingAnkiDeletions(), contains(4242));
        await repo.clearPendingAnkiDeletions([4242]);
        expect(await repo.listPendingAnkiDeletions(), isEmpty);
      });

      test('AI query history: newest first, replace by id, delete, clear',
          () async {
        final repo = entry.value();
        await repo.init();
        AiQueryRecord record(int id, String question) => AiQueryRecord(
          id: id,
          modeId: 'word',
          modeName: '查词',
          question: question,
          answer: 'answer $id',
          mnemonics: const [
            AiQueryMnemonic(text: 'lu-cid', source: 'ai'),
          ],
          createdAt: '2026-12-07T10:0$id:00Z',
        );
        await repo.saveAiQuery(record(1, 'first'));
        await repo.saveAiQuery(record(2, 'second'));
        expect((await repo.listAiQueries()).map((r) => r.id), [2, 1]);

        await repo.saveAiQuery(record(1, 'first, edited'));
        final listed = await repo.listAiQueries();
        expect(listed.map((r) => r.id), [2, 1]);
        expect(listed.last.question, 'first, edited');
        expect(listed.last.mnemonics.single.text, 'lu-cid');

        await repo.deleteAiQuery(2);
        expect((await repo.listAiQueries()).map((r) => r.id), [1]);
        await repo.clearAiQueries();
        expect(await repo.listAiQueries(), isEmpty);
      });

      test('generated translation prompts: add, delete', () async {
        final repo = entry.value();
        await repo.init();
        await repo.addGeneratedPrompts([
          const TranslationPrompt(
            id: 'gen-1',
            level: 'B1',
            direction: 'zh2en',
            source: '我们明天见。',
            reference: 'See you tomorrow.',
            topic: '问候',
            generated: true,
          ),
          const TranslationPrompt(
            id: 'gen-2',
            level: 'B2',
            direction: 'en2zh',
            source: 'Let us begin.',
            reference: '我们开始吧。',
            generated: true,
          ),
        ]);
        final ids = (await repo.listGeneratedPrompts()).map((p) => p.id);
        expect(ids, containsAll(['gen-1', 'gen-2']));

        await repo.deleteGeneratedPrompt('gen-1');
        expect(
          (await repo.listGeneratedPrompts()).map((p) => p.id),
          isNot(contains('gen-1')),
        );
      });

      test('settings round-trip through updateSettings and getSettings',
          () async {
        final repo = entry.value();
        await repo.init();
        final settings = (await repo.getSettings()).copyWith(
          themeColor: 'teal',
          ankiConnectUrl: 'http://anki.test:8765',
        );
        await repo.updateSettings(settings);
        final read = await repo.getSettings();
        expect(read.themeColor, 'teal');
        expect(read.ankiConnectUrl, 'http://anki.test:8765');
      });

      test('sync state: cursor, pushed versions, tombstones, reset', () async {
        final repo = entry.value();
        await repo.init();
        final card = await repo.addStudyCard(
          source: 'manual',
          sourceLabel: 'test',
          category: WritingIssueCategory.grammar,
          front: 'synced front',
          back: 'synced back',
        );
        await repo.markSyncResult(
          cursor: 'cursor-1',
          pushedVersions: {'study_card|k1': '2026-12-07T10:00:00Z'},
        );
        final before = await repo.exportSyncState();
        expect(before.lastRemoteCursor, 'cursor-1');
        expect(before.syncedVersions, {
          'study_card|k1': '2026-12-07T10:00:00Z',
        });
        expect(before.deviceId, isNotEmpty);

        await repo.deleteStudyCard(card.id, deleteInAnki: false);
        final afterDelete = await repo.exportSyncState();
        expect(
          afterDelete.items.where((i) => i.deleted).map((i) => i.entityType),
          contains(SyncEntityType.studyCard),
        );

        await repo.resetSyncState();
        final reset = await repo.exportSyncState();
        expect(reset.lastRemoteCursor, isEmpty);
        expect(reset.syncedVersions, isEmpty);
      });
    });
  }
}
