import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/dictionary/dict_example_store.dart';

// Keys must stay sorted by byte order, and forms sorted by form, as the build writes them.
const String _entriesFixture =
    'abandon\tabandon\tə\'bændən\tvt. 放弃, 抛弃\\nn. 放任\tgk cet4 ky\t'
    'd:abandoned/p:abandoned/i:abandoning/3:abandons\t1\t1\t2057\n'
    'able\table\t\'eibl\ta. 能够的, 有能力的\\n[计] 可用的\t\t\t0\t0\t500\n'
    'give up\tgive up\t\t放弃, 停止\\n[法] 放弃\t\t\t0\t0\t0\n'
    'go\tgo\tgou\tvi. 去, 走\\nvt. 对付\\nn. 去\tzk gk ielts\ti:going/p:went/d:gone/3:goes\t5\t1\t35\n'
    'in spite of\tin spite of\t\t不管\ttoefl\t\t0\t0\t0\n'
    'take off\ttake off\t\t拿掉, 起飞\\n[经] 取消\t\t\t0\t0\t0\n';

const String _formsFixture =
    'abandoned\tabandon\td\n'
    'abandoned\tabandon\tp\n'
    'abandoning\tabandon\ti\n'
    'abandons\tabandon\t3\n'
    'gone\tgo\td\n'
    'went\tgo\tp\n';

OfflineDictionary _fixture() =>
    OfflineDictionary.fromStrings(_entriesFixture, _formsFixture);

DictExampleStore _tempExampleStore() {
  final dir = Directory.systemTemp.createTempSync('lingox_dict_test');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return DictExampleStore.atPath('${dir.path}/dict_examples.json');
}

String _extrasRow(String word, String examplesField) {
  final fields = List<String>.filled(11, '');
  fields[0] = word;
  fields[9] = examplesField;
  return '${fields.join('\t')}\n';
}

void _expectSense(DictSense sense, String pos, String meaning) {
  expect(sense.pos, pos);
  expect(sense.meaning, meaning);
}

void main() {
  group('OfflineDictionary on a small fixture', () {
    test('exact lookup returns the entry with its fields', () {
      final result = _fixture().lookup('abandon');
      expect(result, isNotNull);
      expect(result!.query, 'abandon');
      expect(result.inflectionNote, isNull);
      final entry = result.entry;
      expect(entry.word, 'abandon');
      expect(entry.phonetic, 'ə\'bændən');
      expect(entry.collins, 1);
      expect(entry.oxford3000, isTrue);
      expect(entry.rank, 2057);
    });

    test('case, punctuation and whitespace are normalised', () {
      final dict = _fixture();
      expect(dict.lookup('  Abandon!  ')!.entry.word, 'abandon');
      expect(dict.lookup('(GO)')!.entry.word, 'go');
      final phrase = dict.lookup('  Take   OFF ')!;
      expect(phrase.entry.word, 'take off');
      expect(phrase.query, 'Take OFF');
    });

    test('inflected forms resolve to the lemma with a note', () {
      final dict = _fixture();

      final went = dict.lookup('went');
      expect(went, isNotNull);
      expect(went!.entry.word, 'go');
      expect(went.inflectionNote, 'went 是 go 的过去式');

      final gone = dict.lookup('gone');
      expect(gone!.entry.word, 'go');
      expect(gone.inflectionNote, 'gone 是 go 的过去分词');
    });

    test('phrases are found by their full text', () {
      final dict = _fixture();
      expect(dict.lookup('take off')!.entry.word, 'take off');
      expect(dict.lookup('in spite of')!.entry.word, 'in spite of');
      expect(dict.lookup('give up')!.entry.word, 'give up');
    });

    test('possessive "s falls back to the base word', () {
      final result = _fixture().lookup("abandon's");
      expect(result!.entry.word, 'abandon');
    });

    test('unknown, non-English and overlong input returns null', () {
      final dict = _fixture();
      expect(dict.lookup('xyzzyqq'), isNull);
      expect(dict.lookup('中文'), isNull);
      expect(dict.lookup('   '), isNull);
      expect(dict.lookup('one two three four five'), isNull);
    });

    test('senses split on the literal \\n and map pos', () {
      final dict = _fixture();

      final abandon = dict.lookup('abandon')!.entry.senses;
      expect(abandon, hasLength(2));
      _expectSense(abandon[0], 'vt.', '放弃, 抛弃');
      _expectSense(abandon[1], 'n.', '放任');

      final able = dict.lookup('able')!.entry.senses;
      expect(able, hasLength(2));
      _expectSense(able[0], 'adj.', '能够的, 有能力的');
      _expectSense(able[1], '', '[计] 可用的');
    });

    test('tags and forms map to display labels', () {
      final dict = _fixture();

      final abandon = dict.lookup('abandon')!.entry;
      expect(abandon.tags, ['高考', '四级', '考研']);
      expect(abandon.forms, {
        '过去式': 'abandoned',
        '过去分词': 'abandoned',
        '现在分词': 'abandoning',
        '第三人称单数': 'abandons',
      });

      final go = dict.lookup('go')!.entry;
      expect(go.tags, ['中考', '高考', '雅思']);
      expect(go.forms, {
        '过去式': 'went',
        '过去分词': 'gone',
        '现在分词': 'going',
        '第三人称单数': 'goes',
      });
      expect(go.collins, 5);
      expect(go.oxford3000, isTrue);
    });

    test('looksLikeEnglishTerm accepts words and short phrases only', () {
      expect(OfflineDictionary.looksLikeEnglishTerm('abandon'), isTrue);
      expect(OfflineDictionary.looksLikeEnglishTerm(' take off '), isTrue);
      expect(OfflineDictionary.looksLikeEnglishTerm("don't-stop."), isTrue);
      expect(
        OfflineDictionary.looksLikeEnglishTerm('one two three four five'),
        isFalse,
      );
      expect(OfflineDictionary.looksLikeEnglishTerm('中文'), isFalse);
      expect(OfflineDictionary.looksLikeEnglishTerm('1abc'), isFalse);
      expect(OfflineDictionary.looksLikeEnglishTerm(''), isFalse);
    });

    test(
      'extras attach countability, cefr, confusables, collocations, family, and example',
      () {
        const extrasTsv =
            'abandon\tU\tB2\t\taffect:influence|except:exclude\tabandon a plan|abandon ship\tdesert|leave\tsupport|keep\tabandonment\tI will not abandon you.||我不会放弃你的。\t\n'
            'color\tCU\tA1\tUK:colour\t\t\t\t\t\t\t\n'
            'colour\t\t\tUS:color\t\t\t\t\t\t\t\n'
            'put off\t\t\t\t\t\t\t\t\t\tto delay until later||The rain put us off.\n';
        const phrasalFormsTsv = 'putting off\tput off\n';
        const entriesWithColor =
            '$_entriesFixture'
            'color\tcolor\t\'kʌlər\tn. 颜色\tzk\t\t3\t1\t200\n';

        // Sort entriesWithColor by key so binary search works on fixture.
        final sortedEntries =
            '${(entriesWithColor.trimRight().split('\n')..sort((a, b) => a.split('\t')[0].compareTo(b.split('\t')[0]))).join('\n')}\n';

        final dict = OfflineDictionary.fromStrings(
          sortedEntries,
          _formsFixture,
          extrasTsv: extrasTsv,
          phrasalFormsTsv: phrasalFormsTsv,
        );

        final abandon = dict.lookup('abandon')!;
        final ex = abandon.entry.extras!;
        expect(ex.countability, 'U');
        expect(ex.cefr, 'B2');
        expect(ex.confusables.map((c) => c.word), ['affect', 'except']);
        expect(ex.collocations, ['abandon a plan', 'abandon ship']);
        expect(ex.synonyms, ['desert', 'leave']);
        expect(ex.antonyms, ['support', 'keep']);
        expect(ex.family, ['abandonment']);
        expect(ex.example?.en, 'I will not abandon you.');
        expect(ex.example?.zh, '我不会放弃你的。');
        expect(ex.examples, hasLength(1));

        final back = dictCardBack(abandon);
        expect(back, contains('n. 不可数 [U]'));
        expect(back, contains('易混淆：affect (influence)'));
        expect(back, contains('我不会放弃你的。'));

        // US/UK spelling fallback: colour -> color.
        final colour = dict.lookup('colour')!;
        expect(colour.entry.word, 'color');
        expect(colour.inflectionNote, 'colour 为 color 的英式拼写');

        // Phrasal verb & derivative fallback.
        final putOff = dict.lookup('put off')!;
        expect(putOff.entry.word, 'put off');
        expect(putOff.entry.senses.first.pos, 'phr. v.');
        expect(putOff.entry.senses.first.meaning, 'to delay until later');

        final puttingOff = dict.lookup('putting off')!;
        expect(puttingOff.entry.word, 'put off');
        expect(puttingOff.inflectionNote, 'putting off 是 put off 的变形');
      },
    );

    test('two examples parse from the ||| separated field', () {
      final store = _tempExampleStore();
      final extrasTsv = _extrasRow(
        'abandon',
        'I will not abandon you.||我不会放弃你的。|||They abandoned the plan.||他们放弃了计划。',
      );
      final dict = OfflineDictionary.fromStrings(
        _entriesFixture,
        _formsFixture,
        extrasTsv: extrasTsv,
        exampleStore: store,
      );

      final ex = dict.lookup('abandon')!.entry.extras!;
      expect(ex.examples, hasLength(2));
      expect(ex.examples[0].en, 'I will not abandon you.');
      expect(ex.examples[0].zh, '我不会放弃你的。');
      expect(ex.examples[0].ai, isFalse);
      expect(ex.examples[1].en, 'They abandoned the plan.');
      expect(ex.examples[1].zh, '他们放弃了计划。');
      expect(ex.example?.en, ex.examples.first.en);
      expect(ex.example?.zh, ex.examples.first.zh);
    });

    test('one example still parses without |||', () {
      final store = _tempExampleStore();
      final extrasTsv = _extrasRow(
        'abandon',
        'I will not abandon you.||我不会放弃你的。',
      );
      final dict = OfflineDictionary.fromStrings(
        _entriesFixture,
        _formsFixture,
        extrasTsv: extrasTsv,
        exampleStore: store,
      );

      final ex = dict.lookup('abandon')!.entry.extras!;
      expect(ex.examples, hasLength(1));
      expect(ex.examples.single.en, 'I will not abandon you.');
      expect(ex.examples.single.zh, '我不会放弃你的。');
    });

    test('malformed example parts are skipped', () {
      final store = _tempExampleStore();
      final extrasTsv = _extrasRow(
        'abandon',
        'Good example.||好例句。|||malformed part|||Another good one.||另一个好例句。',
      );
      final dict = OfflineDictionary.fromStrings(
        _entriesFixture,
        _formsFixture,
        extrasTsv: extrasTsv,
        exampleStore: store,
      );

      final ex = dict.lookup('abandon')!.entry.extras!;
      expect(ex.examples.map((e) => e.en), [
        'Good example.',
        'Another good one.',
      ]);
      expect(ex.examples.map((e) => e.zh), ['好例句。', '另一个好例句。']);
    });

    test('stored examples merge after built-in ones and dedupe', () async {
      final store = _tempExampleStore();
      await store.add('abandon', [
        const DictExample(en: 'I will not abandon you.', zh: 'duplicate'),
        const DictExample(en: 'Stored new example.', zh: '存储例句。', ai: true),
      ]);
      final extrasTsv = _extrasRow(
        'abandon',
        'I will not abandon you.||我不会放弃你的。',
      );
      final dict = OfflineDictionary.fromStrings(
        _entriesFixture,
        _formsFixture,
        extrasTsv: extrasTsv,
        exampleStore: store,
      );

      final ex = dict.lookup('abandon')!.entry.extras!;
      expect(ex.examples, hasLength(2));
      expect(ex.examples[0].en, 'I will not abandon you.');
      expect(ex.examples[0].zh, '我不会放弃你的。');
      expect(ex.examples[0].ai, isFalse);
      expect(ex.examples[1].en, 'Stored new example.');
      expect(ex.examples[1].zh, '存储例句。');
      expect(ex.examples[1].ai, isTrue);
    });

    test('stored examples attach when there is no extras row', () async {
      final store = _tempExampleStore();
      await store.add('able', [
        const DictExample(en: 'She is able to swim.', zh: '她会游泳。'),
      ]);
      final dict = OfflineDictionary.fromStrings(
        _entriesFixture,
        _formsFixture,
        exampleStore: store,
      );

      final ex = dict.lookup('able')!.entry.extras;
      expect(ex, isNotNull);
      expect(ex!.examples, hasLength(1));
      expect(ex.examples.single.en, 'She is able to swim.');
      expect(ex.examples.single.zh, '她会游泳。');
      expect(ex.examples.single.ai, isTrue);
    });
  });

  group('OfflineDictionary on the bundled assets', () {
    test('loads the real assets and answers common lookups', () async {
      TestWidgetsFlutterBinding.ensureInitialized();

      final stopwatch = Stopwatch()..start();
      final dict = await OfflineDictionary.load(rootBundle);
      stopwatch.stop();
      // ignore: avoid_print
      print('OfflineDictionary load time: ${stopwatch.elapsedMilliseconds} ms');

      final abandon = dict.lookup('abandon');
      expect(abandon, isNotNull);
      expect(abandon!.entry.phonetic, contains('bænd'));
      expect(abandon.entry.senses.any((s) => s.pos == 'vt.'), isTrue);
      expect(abandon.entry.tags, contains('四级'));

      final went = dict.lookup('went');
      expect(went, isNotNull);
      expect(went!.entry.word, 'go');
      expect(went.inflectionNote, isNotNull);
      expect(went.inflectionNote, contains('went 是 go 的'));

      expect(dict.lookup('take off'), isNotNull);

      final children = dict.lookup('children');
      expect(children, isNotNull);
      expect(['child', 'children'], contains(children!.entry.word));

      expect(dict.lookup('xyzzyqq'), isNull);
    });

    test('bundled dict_extras enriches real lookups', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final dict = await OfflineDictionary.load(rootBundle);

      final advice = dict.lookup('advice');
      expect(advice, isNotNull);
      expect(advice!.entry.extras, isNotNull);
      expect(advice.entry.extras!.countability, anyOf('U', 'CU'));
      expect(advice.entry.extras!.collocations, isNotEmpty);

      final affect = dict.lookup('affect');
      expect(
        affect?.entry.extras?.confusables.any((c) => c.word == 'effect'),
        isTrue,
      );

      final colour = dict.lookup('colour');
      expect(colour, isNotNull);
      expect(colour!.entry.extras?.variantWord, 'color');

      final abandon = dict.lookup('abandon');
      expect(abandon?.entry.extras?.collocations, isNotEmpty);
      expect(abandon?.entry.extras?.synonyms, isNotEmpty);

      final decide = dict.lookup('decide');
      expect(decide?.entry.extras?.family, isNotEmpty);

      final puttingOff = dict.lookup('putting off');
      expect(puttingOff, isNotNull);
      expect(puttingOff!.entry.word, 'put off');
      expect(puttingOff.inflectionNote, 'putting off 是 put off 的变形');
    });

    test('instance() caches one shared dictionary', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final first = OfflineDictionary.instance();
      final second = OfflineDictionary.instance();
      expect(identical(first, second), isTrue);
      expect((await first).lookup('abandon')!.entry.word, 'abandon');
    });
  });
}
