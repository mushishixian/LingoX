import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';

// Keys must stay sorted by byte order, and forms sorted by form, as the build writes them.
const String _entriesFixture = 'abandon\tabandon\tə\'bændən\tvt. 放弃, 抛弃\\nn. 放任\tgk cet4 ky\t'
    'd:abandoned/p:abandoned/i:abandoning/3:abandons\t1\t1\t2057\n'
    'able\table\t\'eibl\ta. 能够的, 有能力的\\n[计] 可用的\t\t\t0\t0\t500\n'
    'give up\tgive up\t\t放弃, 停止\\n[法] 放弃\t\t\t0\t0\t0\n'
    'go\tgo\tgou\tvi. 去, 走\\nvt. 对付\\nn. 去\tzk gk ielts\ti:going/p:went/d:gone/3:goes\t5\t1\t35\n'
    'in spite of\tin spite of\t\t不管\ttoefl\t\t0\t0\t0\n'
    'take off\ttake off\t\t拿掉, 起飞\\n[经] 取消\t\t\t0\t0\t0\n';

const String _formsFixture = 'abandoned\tabandon\td\n'
    'abandoned\tabandon\tp\n'
    'abandoning\tabandon\ti\n'
    'abandons\tabandon\t3\n'
    'gone\tgo\td\n'
    'went\tgo\tp\n';

OfflineDictionary _fixture() => OfflineDictionary.fromStrings(_entriesFixture, _formsFixture);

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
      expect(OfflineDictionary.looksLikeEnglishTerm('one two three four five'), isFalse);
      expect(OfflineDictionary.looksLikeEnglishTerm('中文'), isFalse);
      expect(OfflineDictionary.looksLikeEnglishTerm('1abc'), isFalse);
      expect(OfflineDictionary.looksLikeEnglishTerm(''), isFalse);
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

    test('instance() caches one shared dictionary', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final first = OfflineDictionary.instance();
      final second = OfflineDictionary.instance();
      expect(identical(first, second), isTrue);
      expect((await first).lookup('abandon')!.entry.word, 'abandon');
    });
  });
}
