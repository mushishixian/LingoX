import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/grammar/grammar_models.dart';

// An inline set: two topics (one bad), one source (one bad), five items of
// which one is bad (no right) and one has an unknown topic.
const _fixture = r'''
{"source":"grammar","version":1,
 "sources":[
   {"id":"languagetool","name":"LanguageTool","license":"LGPL-2.1-or-later","url":"https://example.test"},
   {"name":"no id"}
 ],
 "topics":[
   {"id":"sva","nameZh":"主谓一致","summaryZh":"主语与谓语动词要一致。","tipsZh":["看主语的单复数"]},
   {"id":"articles","nameZh":"冠词","summaryZh":"a 与 an 的选择。"},
   {"id":"bad","summaryZh":"no name"}
 ],
 "items":[
   {"id":"g1","topic":"sva","source":"languagetool",
    "wrong":"Mary give her all.","right":"Mary gives her all.",
    "blank":"Mary ___ her all.","answer":"gives","wrongSpan":"give",
    "alternatives":["gives it"],"options":["give","gives","giving"],
    "note":"The verb agrees with a third person singular subject."},
   {"id":"g2","topic":"articles",
    "wrong":"She is a honest woman.","right":"She is an honest woman.",
    "note":"Use an before a vowel sound."},
   {"id":"g3","topic":"sva","wrong":"Only wrong here."},
   {"id":"g4","topic":"nope",
    "wrong":"I has a cat.","right":"I have a cat.",
    "blank":"I ___ a cat.","answer":"have","wrongSpan":"has"},
   {"id":"g5","topic":"sva",
    "wrong":"He was going out with her for years.",
    "right":"He had been going out with her for years.",
    "blank":"He ___ for years.","answer":"had been going out with her",
    "wrongSpan":"was going"}
 ]}
''';

void main() {
  late GrammarCatalog catalog;

  setUp(() => catalog = parseGrammarSetLenient(_fixture));

  group('parseGrammarSetLenient', () {
    test('skips bad sources, topics and items and keeps the file order', () {
      expect(catalog.sources.map((s) => s.id), ['languagetool']);
      expect(catalog.topics.map((t) => t.id), ['sva', 'articles']);
      expect(catalog.items.map((i) => i.id), ['g1', 'g2', 'g4', 'g5']);
    });

    test('a set that is not an object or has no item list throws', () {
      expect(
        () => parseGrammarSetLenient('[]'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseGrammarSetLenient('{"items":{}}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseGrammarSetLenient('{"topics":[]}'),
        throwsA(isA<FormatException>()),
      );
    });

    test('the first of two items with the same id is kept', () {
      final set = parseGrammarSetLenient('''
{"items":[
  {"id":"x","topic":"sva","wrong":"A b.","right":"A c."},
  {"id":"x","topic":"sva","wrong":"D e.","right":"D f."}
]}''');
      expect(set.items.single.right, 'A c.');
    });

    test('an item whose wrong equals its right is skipped', () {
      expect(
        () => GrammarItem.fromJson({
          'id': 'same',
          'topic': 'sva',
          'wrong': 'Same.',
          'right': 'Same.',
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('the empty catalog has no items and no topics', () {
      expect(GrammarCatalog.empty.items, isEmpty);
      expect(GrammarCatalog.empty.topics, isEmpty);
      expect(GrammarCatalog.empty.countIn('sva'), 0);
    });
  });

  group('lookups', () {
    test('topicOf and sourceOf find the item\'s topic and source', () {
      final g1 = catalog.items[0];
      expect(catalog.topicOf(g1)?.nameZh, '主谓一致');
      expect(catalog.sourceOf(g1)?.name, 'LanguageTool');
      expect(catalog.sourceOf(g1)?.label, 'LanguageTool（LGPL-2.1-or-later）');
    });

    test('an unknown topic or source gives null', () {
      final g4 = catalog.items[2];
      expect(catalog.topicOf(g4), isNull);
      expect(catalog.sourceOf(g4), isNull);
    });

    test('countIn counts the items of a topic', () {
      expect(catalog.countIn('sva'), 2);
      expect(catalog.countIn('articles'), 1);
      expect(catalog.countIn('missing'), 0);
    });

    test('a source without a license has the plain name as its label', () {
      const source = GrammarSource(id: 'x', name: 'Plain');
      expect(source.label, 'Plain');
    });
  });

  group('blank, options and input', () {
    test('an item with one ___ and an answer has a blank', () {
      expect(catalog.items[0].hasBlank, isTrue);
      expect(catalog.items[2].hasBlank, isTrue);
    });

    test('an item without a blank, or with two ___, has none', () {
      expect(catalog.items[1].hasBlank, isFalse);
      const twice = GrammarItem(
        id: 'twice',
        topic: 'sva',
        wrong: 'a',
        right: 'b',
        blank: '___ and ___',
        answer: 'x',
        wrongSpan: 'y',
      );
      expect(twice.hasBlank, isFalse);
    });

    test('choiceOptions uses the options with the answer included', () {
      expect(catalog.items[0].choiceOptions, ['give', 'gives', 'giving']);

      const missing = GrammarItem(
        id: 'm',
        topic: 'sva',
        wrong: 'a',
        right: 'b',
        blank: 'x ___',
        answer: 'gives',
        wrongSpan: 'give',
        options: ['give', 'giving', 'give'],
      );
      expect(missing.choiceOptions, ['give', 'giving', 'gives']);
    });

    test('choiceOptions without options is the answer and the wrong span', () {
      expect(catalog.items[2].choiceOptions, ['have', 'has']);
    });

    test('canInput is true for a blank of at most four words', () {
      expect(catalog.items[0].canInput, isTrue);
      expect(catalog.items[1].canInput, isFalse, reason: 'no blank');
      expect(catalog.items[3].canInput, isFalse, reason: 'six words');
    });
  });
}
