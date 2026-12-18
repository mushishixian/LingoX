import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_inbox.dart';

void main() {
  group('CaptureCardDraft JSON', () {
    test('round trips with a typing answer', () {
      const draft = CaptureCardDraft(
        front: 'take off',
        back: '起飞',
        typingAnswer: '起飞',
        category: WritingIssueCategory.vocabulary,
      );
      final back = CaptureCardDraft.fromJson(
        jsonDecode(jsonEncode(draft.toJson())) as Map<String, dynamic>,
      );
      expect(back.front, 'take off');
      expect(back.back, '起飞');
      expect(back.typingAnswer, '起飞');
      expect(back.category, WritingIssueCategory.vocabulary);
    });

    test('keeps a null typing answer null, and category other', () {
      const draft = CaptureCardDraft(
        front: 'Hello there.',
        back: '你好。',
        category: WritingIssueCategory.other,
      );
      final json = jsonDecode(jsonEncode(draft.toJson())) as Map<String, dynamic>;
      expect(json['typingAnswer'], isNull);
      final back = CaptureCardDraft.fromJson(json);
      expect(back.typingAnswer, isNull);
      expect(back.category, WritingIssueCategory.other);
    });

    test('an empty typing answer reads back as null', () {
      final back = CaptureCardDraft.fromJson({
        'front': 'a',
        'back': 'b',
        'typingAnswer': '',
        'category': 'vocabulary',
      });
      expect(back.typingAnswer, isNull);
    });
  });

  group('capture inbox file', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('capture_inbox_test');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    const first = CaptureCardDraft(
      front: 'take off',
      back: '起飞',
      typingAnswer: '起飞',
      category: WritingIssueCategory.vocabulary,
    );
    const second = CaptureCardDraft(
      front: 'Hello there.',
      back: '你好。',
      category: WritingIssueCategory.other,
    );

    test('append twice, import adds two capture cards, then nothing', () async {
      await appendCaptureInbox(first, dirPath: dir.path);
      await appendCaptureInbox(second, dirPath: dir.path);
      final inbox = File('${dir.path}/capture_inbox.json');
      expect(inbox.existsSync(), isTrue);

      final repo = LocalFallbackRepository.inMemory();
      await repo.init();

      final count = await importCaptureInbox(
        repo,
        dirPath: dir.path,
        force: true,
      );
      expect(count, 2);
      expect(inbox.existsSync(), isFalse);

      final cards = (await repo.listStudyCards())
          .where((c) => c.source == 'capture')
          .toList();
      expect(cards, hasLength(2));
      expect(cards.map((c) => c.front), containsAll(['take off', 'Hello there.']));
      expect(cards.every((c) => c.sourceLabel == '划词翻译'), isTrue);
      final takeOff = cards.firstWhere((c) => c.front == 'take off');
      expect(takeOff.typingAnswer, '起飞');
      expect(takeOff.category, WritingIssueCategory.vocabulary);

      final again = await importCaptureInbox(
        repo,
        dirPath: dir.path,
        force: true,
      );
      expect(again, 0);
      expect(await repo.listStudyCards(), hasLength(2));
    });

    test('skips malformed entries and keeps the good ones', () async {
      File('${dir.path}/capture_inbox.json').writeAsStringSync(
        jsonEncode([
          'not a map',
          {'front': 'ok', 'back': 'fine', 'category': 'vocabulary'},
          {'front': '  ', 'back': 'blank front', 'category': 'other'},
          {'front': 42, 'back': 'wrong type', 'category': 'other'},
        ]),
      );
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();

      final count = await importCaptureInbox(
        repo,
        dirPath: dir.path,
        force: true,
      );
      expect(count, 1);
      final cards = await repo.listStudyCards();
      expect(cards.single.front, 'ok');
    });

    test('entries whose front already exists are skipped', () async {
      await appendCaptureInbox(first, dirPath: dir.path);
      await appendCaptureInbox(second, dirPath: dir.path);
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      await repo.addStudyCard(
        source: 'manual',
        sourceLabel: '手动创建',
        category: WritingIssueCategory.vocabulary,
        front: '  Take   OFF ',
        back: 'existing',
      );

      final count = await importCaptureInbox(
        repo,
        dirPath: dir.path,
        force: true,
      );
      expect(count, 1);
      expect(File('${dir.path}/capture_inbox.json').existsSync(), isFalse);
      final cards = await repo.listStudyCards();
      expect(cards, hasLength(2));
      expect(cards.map((c) => c.front), containsAll(['  Take   OFF ', 'Hello there.']));
    });

    test('no inbox file gives 0 cards', () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      expect(
        await importCaptureInbox(repo, dirPath: dir.path, force: true),
        0,
      );
    });
  });

  test('AI inbox stores and applies the three AI kinds separately', () async {
    final dir = Directory.systemTemp.createTempSync('capture_ai_inbox_test');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await appendCaptureAiInbox(
      AiWordInfo(
        word: 'cheongsam',
        enrich: {
          'senses': [
            {'pos': 'n.', 'meaning': '旗袍'},
          ],
        },
        updatedAt: '2026-01-01T00:00:00.000Z',
      ),
      AiInfoKind.enrich,
      dirPath: dir.path,
    );
    await appendCaptureAiInbox(
      AiWordInfo(
        word: 'cheongsam',
        mnemonics: const ['旧助记'],
        updatedAt: '2026-01-02T00:00:00.000Z',
      ),
      AiInfoKind.mnemonic,
      dirPath: dir.path,
    );
    await appendCaptureAiInbox(
      AiWordInfo(
        word: 'cheongsam',
        mnemonics: const ['新助记'],
        updatedAt: '2026-01-03T00:00:00.000Z',
      ),
      AiInfoKind.mnemonic,
      dirPath: dir.path,
    );
    await appendCaptureAiInbox(
      AiWordInfo(
        word: 'cheongsam',
        supplements: const ['补充'],
        updatedAt: '2026-01-04T00:00:00.000Z',
      ),
      AiInfoKind.supplement,
      dirPath: dir.path,
    );
    final count = await importCaptureAiInbox(
      repo,
      dirPath: dir.path,
      force: true,
    );
    expect(count, 4);
    final info = await repo.getAiWordInfo('cheongsam');
    expect(info, isNotNull);
    expect((info!.enrich['senses'] as List).single['meaning'], '旗袍');
    expect(info.mnemonics, ['新助记']);
    expect(info.supplements, ['补充']);
  });
}
