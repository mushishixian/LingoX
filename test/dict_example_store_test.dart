import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/dictionary/dict_example_store.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';

({DictExampleStore store, String path}) _tempStore() {
  final dir = Directory.systemTemp.createTempSync('lingox_dict_store_test');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final path = '${dir.path}/dict_examples.json';
  return (store: DictExampleStore.atPath(path), path: path);
}

void main() {
  group('DictExampleStore', () {
    test('add then examplesFor returns them with ai true, deduped', () async {
      final (:store, :path) = _tempStore();
      await store.load();
      await store.add('Abandon ', [
        const DictExample(en: 'I abandon it.', zh: '我放弃它。'),
        const DictExample(en: 'i abandon it.', zh: 'duplicate'),
      ]);

      final examples = store.examplesFor('abandon');
      expect(examples, hasLength(1));
      expect(examples.single.en, 'I abandon it.');
      expect(examples.single.zh, '我放弃它。');
      expect(examples.single.ai, isTrue);
      expect(store.examplesFor(' ABANDON'), hasLength(1));
      expect(File(path).existsSync(), isTrue);
    });

    test('a second store on the same path sees them after load', () async {
      final (:store, :path) = _tempStore();
      await store.add('abandon', [
        const DictExample(en: 'I abandon it.', zh: '我放弃它。'),
      ]);

      final second = DictExampleStore.atPath(path);
      await second.load();
      final examples = second.examplesFor('abandon');
      expect(examples, hasLength(1));
      expect(examples.single.en, 'I abandon it.');
      expect(examples.single.zh, '我放弃它。');
      expect(examples.single.ai, isTrue);
    });

    test('external file change is picked up by examplesFor', () async {
      final (:store, :path) = _tempStore();
      await store.add('abandon', [
        const DictExample(en: 'Stored example.', zh: '存储例句。'),
      ]);
      expect(store.examplesFor('abandon').single.en, 'Stored example.');

      File(path).writeAsStringSync(
        jsonEncode({
          'version': 1,
          'words': {
            'abandon': [
              {'en': 'External example.', 'zh': '外部例句。'},
            ],
          },
        }),
      );
      File(
        path,
      ).setLastModifiedSync(DateTime.now().add(const Duration(seconds: 2)));

      final examples = store.examplesFor('abandon');
      expect(examples, hasLength(1));
      expect(examples.single.en, 'External example.');
      expect(examples.single.zh, '外部例句。');
      expect(examples.single.ai, isTrue);
    });

    test(
      'corrupt file gives empty and does not throw; add still works',
      () async {
        final (:store, :path) = _tempStore();
        File(path).writeAsStringSync('not json{{{');

        await store.load();
        expect(store.examplesFor('abandon'), isEmpty);

        await store.add('abandon', [
          const DictExample(en: 'Recovered example.', zh: '恢复例句。'),
        ]);
        final examples = store.examplesFor('abandon');
        expect(examples, hasLength(1));
        expect(examples.single.en, 'Recovered example.');
        expect(examples.single.ai, isTrue);
      },
    );
  });
}
