// 短语 data: the catalog (parsing, a missing or broken set, the review order),
// the questions (particle, phrase and meaning) and the study card draft.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/phrases/phrase_card.dart';
import 'package:lingox/core/phrases/phrase_catalog.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/phrases/phrase_question.dart';

const _dir = 'test/phrases/fixtures';

String _fixture(String name) => File('$_dir/$name').readAsStringSync();

/// Serves the given asset keys; any other key is missing.
class _MapBundle extends AssetBundle {
  _MapBundle(this.files);

  final Map<String, String> files;

  @override
  Future<ByteData> load(String key) => throw UnimplementedError();

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final raw = files[key];
    if (raw == null) throw Exception('Unable to load asset: $key');
    return raw;
  }
}

final _verbsKey = 'assets/phrases/phrasal_verbs.json';
final _oxfordKey = 'assets/phrases/oxford_phrases.json';

void main() {
  group('catalog', () {
    test('a set parses; a bad quiz is dropped, the item stays', () {
      final oxford = parsePhraseSetLenient(_fixture('oxford_phrases.json'));
      expect(oxford.map((i) => i.id), [
        'a-lot-of',
        'by-the-way',
        'in-charge-of',
        'as-well',
      ]);
      final lot = oxford.first;
      expect(
        lot.quizzes,
        hasLength(1),
        reason: 'the quiz with no answer in its options is dropped',
      );
      expect(lot.source, 'oxford_phrases');
      expect(oxford.every((i) => i.kind == PhraseKind.phrase), isTrue);

      final verbs = parsePhraseSetLenient(_fixture('phrasal_verbs.json'));
      expect(verbs, hasLength(5));
      final giveUp = verbs.first;
      expect(giveUp.isPhrasal, isTrue);
      expect(giveUp.quizzes.map((q) => q.type), [
        PhraseQuizType.particle,
        PhraseQuizType.phrase,
      ]);
      expect(
        giveUp.examples,
        hasLength(3),
        reason: 'examples are kept as data',
      );
      expect(giveUp.related, ['give in', 'give out']);
    });

    test('a broken item is skipped; a file that is not a set throws', () {
      final items = parsePhraseSetLenient(
        '{"source": "x", "items": ['
        '{"id": "ok", "phrase": "ok now", "kind": "phrase", "meaningZh": "好"},'
        '{"id": "bad", "phrase": "x", "kind": "noun", "meaningZh": "x"}'
        ']}',
      );
      expect(items.map((i) => i.id), ['ok']);
      expect(
        () => parsePhraseSetLenient(_fixture('not_a_set.json')),
        throwsFormatException,
      );
      expect(
        () => parsePhraseSetLenient(_fixture('broken.json')),
        throwsFormatException,
      );
    });

    test('a missing or broken set is skipped, the others still load', () async {
      final oxfordOnly = await loadPhraseItems(
        bundle: _MapBundle({_oxfordKey: _fixture('oxford_phrases.json')}),
      );
      expect(oxfordOnly, hasLength(4));

      final brokenVerbs = await loadPhraseItems(
        bundle: _MapBundle({
          _verbsKey: _fixture('broken.json'),
          _oxfordKey: _fixture('oxford_phrases.json'),
        }),
      );
      expect(brokenVerbs, hasLength(4));

      final none = await loadPhraseItems(bundle: _MapBundle({}));
      expect(none, isEmpty, reason: 'no set at all is not an error');
    });

    test(
      'the review order mixes phrasal verbs by rank with phrases by level',
      () async {
        final items = await loadPhraseItems(
          bundle: _MapBundle({
            _verbsKey: _fixture('phrasal_verbs.json'),
            _oxfordKey: _fixture('oxford_phrases.json'),
          }),
        );
        expect(items.map((i) => i.id), [
          'give-up', // verb rank 12
          'a-lot-of', // phrase A1
          'look-after', // verb rank 25
          'by-the-way', // phrase A2
          'look-for', // verb rank 30
          'in-charge-of', // phrase B1
          'give-in', // verb rank 40
          'as-well', // phrase, no level: last
          'look-into', // verb rank 90
        ]);
      },
    );
  });

  group('questions', () {
    late List<PhraseItem> catalog;
    late PhraseItem giveUp;
    late PhraseItem lookAfter;

    setUpAll(() async {
      catalog = await loadPhraseItems(
        bundle: _MapBundle({
          _verbsKey: _fixture('phrasal_verbs.json'),
          _oxfordKey: _fixture('oxford_phrases.json'),
        }),
      );
      giveUp = catalog.firstWhere((i) => i.id == 'give-up');
      lookAfter = catalog.firstWhere((i) => i.id == 'look-after');
    });

    test('a particle quiz shows its sentence with the particle options', () {
      final q = (phraseQuestionFor(giveUp, 0, catalog) as PhraseQuestion);
      expect(q.type, PhraseQuizType.particle);
      expect(q.quizType, 'particle');
      expect(q.sentence, 'He gave ___ smoking last year.');
      expect(q.answer, 'up');
      expect(q.options, ['up', 'in', 'out', 'away']);
      expect(q.explanation, isNotEmpty);
    });

    test('a phrase quiz blanks the whole phrase', () {
      final q = (phraseQuestionFor(giveUp, 1, catalog) as PhraseQuestion);
      expect(q.type, PhraseQuizType.phrase);
      expect(q.answer, 'give up');
      expect(q.options, contains('give up'));
    });

    test(
      'a meaning question matches the phrase to its meaning, related first',
      () {
        final q = (phraseQuestionFor(giveUp, 2, catalog) as PhraseQuestion);
        expect(q.type, PhraseQuizType.meaning);
        expect(q.meaning, '放弃');
        expect(q.answer, 'give up');
        expect(q.options, hasLength(4));
        expect(q.options.toSet(), hasLength(4), reason: 'no repeats');
        // related: 'give in' is a catalog item, 'give out' is only text.
        expect(q.options.sublist(1, 3), ['give in', 'give out']);
      },
    );

    test('a meaning question is the same on every call', () {
      final a = (phraseQuestionFor(giveUp, 2, catalog) as PhraseQuestion);
      final b = (phraseQuestionFor(giveUp, 2, catalog) as PhraseQuestion);
      expect(a.options, b.options);
    });

    test('an item without quizzes only has meaning questions', () {
      for (var n = 0; n < 4; n++) {
        expect(
          (phraseQuestionFor(lookAfter, n, catalog) as PhraseQuestion).type,
          PhraseQuizType.meaning,
        );
      }
    });

    test('a meaning question falls back to the English meaning', () {
      final item = PhraseItem.fromJson({
        'id': 'carry-on',
        'phrase': 'carry on',
        'kind': 'phrasal',
        'meaningEn': 'continue',
      }, defaultSource: 'phrasal_verbs');
      expect(item.meaningForQuiz, 'continue');
      final q = (phraseQuestionFor(item, 0, [item]) as PhraseQuestion);
      expect(q.meaning, 'continue');
      expect(q.options, ['carry on']);
    });
  });

  group('study card', () {
    late PhraseItem giveUp;
    late PhraseItem lookAfter;

    setUpAll(() async {
      final items = await loadPhraseItems(
        bundle: _MapBundle({
          _verbsKey: _fixture('phrasal_verbs.json'),
          _oxfordKey: _fixture('oxford_phrases.json'),
        }),
      );
      giveUp = items.firstWhere((i) => i.id == 'give-up');
      lookAfter = items.firstWhere((i) => i.id == 'look-after');
    });

    test(
      'the front shows the phrase and its particle quiz with the options',
      () {
        final draft = phraseCardDraft(giveUp);
        expect(
          draft.front,
          '短语：give up\n\nHe gave ___ smoking last year.（up / in / out / away）',
        );
        expect(draft.typingAnswer, 'up');
        expect(draft.tags, ['短语', 'phrase:give-up']);
      },
    );

    test(
      'the back has the answer, the meanings, two examples and the forms',
      () {
        final back = phraseCardDraft(giveUp).back;
        expect(back.split('\n').first, '答案：up');
        expect(back, contains('give up — 放弃'));
        expect(back, contains('stop trying or stop doing something'));
        expect(back, contains('> She gave up smoking last year.\n> 她去年戒了烟。'));
        expect(back, contains('> Never give up on your dreams.'));
        expect(back, isNot(contains('A third example')), reason: 'at most two');
        expect(back, contains('形式：gives up, gave up, given up, giving up'));
        expect(back, contains('近义：quit, stop'));
      },
    );

    test('without a quiz the front asks for the phrase by its meaning', () {
      final draft = phraseCardDraft(lookAfter);
      expect(draft.front, '短语：look after\n\n「照顾」用哪个短语表达？');
      expect(draft.typingAnswer, 'look after');
    });
  });
}
