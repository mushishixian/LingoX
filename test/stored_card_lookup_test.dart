// findStoredCardByFront: the Android 划词翻译 popup's duplicate check. It reads
// the cards table and the capture inbox without writing anything.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/local_storage_io.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';

late Directory _tmp;

void main() {
  setUp(() {
    _tmp = Directory.systemTemp.createTempSync('lingox_stored_card_');
    setLocalDataDirectoryForTesting(_tmp.path);
  });

  tearDown(() {
    setLocalDataDirectoryForTesting(null);
    _tmp.deleteSync(recursive: true);
  });

  test('finds a card in the database by normalized front', () async {
    final store = SqliteLocalStore.open('${_tmp.path}/lingox.db')
      ..ensureSchema();
    final repo = LocalFallbackRepository(store: store);
    final card = await repo.addStudyCard(
      source: 'capture',
      sourceLabel: '划词翻译',
      category: WritingIssueCategory.vocabulary,
      front: 'take off',
      back: '起飞',
    );
    store.close();

    final found = await findStoredCardByFront('  Take   OFF ');
    expect(found, isNotNull);
    expect(found!.id, card.id);
    expect(found.front, 'take off');
    expect(found.createdAt, card.createdAt);

    expect(await findStoredCardByFront('abandon'), isNull);
    expect(await findStoredCardByFront('   '), isNull);
  });

  test('finds a card still waiting in the capture inbox', () async {
    const savedAt = '2026-12-06T08:00:00.000Z';
    File('${_tmp.path}/capture_inbox.json').writeAsStringSync(
      jsonEncode([
        {
          'front': 'abandon',
          'back': '放弃',
          'category': 'vocabulary',
          'savedAt': savedAt,
        },
      ]),
    );

    final found = await findStoredCardByFront('Abandon');
    expect(found, isNotNull);
    expect(found!.id, isNull);
    expect(found.front, 'abandon');
    expect(found.createdAt, savedAt);
  });

  test('no database and no inbox gives null', () async {
    expect(await findStoredCardByFront('abandon'), isNull);
  });
}
