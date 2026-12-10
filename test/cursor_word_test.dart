import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/features/capture/cursor_word.dart';

void main() {
  group('cleanCursorWord', () {
    test('strips trailing punctuation', () {
      expect(cleanCursorWord('engaging,'), 'engaging');
    });

    test('strips leading quote and a trailing possessive', () {
      expect(cleanCursorWord('“Japan’s'), 'Japan');
    });

    test('keeps an inner apostrophe', () {
      expect(cleanCursorWord("don't"), "don't");
    });

    test('keeps an inner hyphen and strips the trailing period', () {
      expect(cleanCursorWord('well-known.'), 'well-known');
    });

    test('whitespace only is empty', () {
      expect(cleanCursorWord('  '), '');
    });

    test('punctuation only is empty', () {
      expect(cleanCursorWord('...'), '');
    });

    test('longer than 60 characters is empty', () {
      expect(cleanCursorWord('a' * 61), '');
      expect(cleanCursorWord('a' * 60), 'a' * 60);
    });

    test('keeps CJK text as is', () {
      expect(cleanCursorWord('翻译'), '翻译');
    });
  });

  group('sentenceAround', () {
    const context =
        'Japan’s trance boom gave us gems. '
        'What are your favourite tracks from that era?';

    test('picks the sentence containing the word', () {
      expect(
        sentenceAround(context, 'favourite'),
        'What are your favourite tracks from that era?',
      );
    });

    test('is case-insensitive', () {
      expect(
        sentenceAround(context, 'FAVOURITE'),
        'What are your favourite tracks from that era?',
      );
    });

    test('returns empty for a word not present', () {
      expect(sentenceAround(context, 'abandon'), '');
    });

    test('returns empty for an empty context', () {
      expect(sentenceAround('', 'favourite'), '');
    });

    test('splits on newlines and CJK terminators', () {
      expect(
        sentenceAround(
          'First line\nWhat are your favourite tracks?',
          'favourite',
        ),
        'What are your favourite tracks?',
      );
      expect(sentenceAround('第一句。他最喜欢翻译这个词。第二句。', '翻译'), '他最喜欢翻译这个词。');
    });

    test('collapses whitespace', () {
      expect(
        sentenceAround('What   are your\tfavourite tracks?', 'favourite'),
        'What are your favourite tracks?',
      );
    });

    test('caps a very long sentence at 300 chars plus the ellipsis', () {
      final longContext = 'favourite ${'word ' * 100}end.';
      final result = sentenceAround(longContext, 'favourite');
      expect(result.runes.length, lessThanOrEqualTo(301));
      expect(result, endsWith('…'));
      expect(result, startsWith('favourite word'));
    });
  });

  group('contextSentenceFor', () {
    test('a long single English word still gets its sentence', () {
      expect(
        contextSentenceFor(
          'favourite',
          'Great era. What are your favourite tracks from that era?',
        ),
        'What are your favourite tracks from that era?',
      );
    });

    const context = 'Some text. The game is becoming more engaging. More text.';
    const sentence = 'The game is becoming more engaging.';

    test('a word returns its sentence', () {
      expect(contextSentenceFor('engaging', context), sentence);
    });

    test('a short phrase returns its sentence', () {
      expect(contextSentenceFor('more engaging', context), sentence);
    });

    test('a 7-word selection returns empty', () {
      expect(
        contextSentenceFor('one two three four five six seven', context),
        '',
      );
    });

    test('a whole sentence returns empty', () {
      expect(
        contextSentenceFor('The game is fun.', 'The game is fun. Really.'),
        '',
      );
    });

    test('a selection equal to its context sentence returns empty', () {
      expect(
        contextSentenceFor('the game is fun', 'The game is fun. Really.'),
        '',
      );
    });

    test('a trailing terminator alone still returns the sentence', () {
      expect(contextSentenceFor('engaging.', context), sentence);
    });

    test('a short CJK term returns its sentence', () {
      expect(contextSentenceFor('吸引人', '这个游戏变得更加吸引人了。真的很好玩。'), '这个游戏变得更加吸引人了。');
    });

    test('a 12-character CJK selection returns empty', () {
      // 一二三四五六七八九十百千 is twelve characters.
      expect(contextSentenceFor('一二三四五六七八九十百千', '前文一二三四五六七八九十百千后文。后句。'), '');
    });
  });
}
