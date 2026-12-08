import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/tts/tts_text.dart';

void main() {
  group('normalizeForLocalTts numbers', () {
    test('integers', () {
      expect(normalizeForLocalTts('15'), 'fifteen');
      expect(normalizeForLocalTts('105'), 'one hundred five');
      expect(normalizeForLocalTts('2,000'), 'two thousand');
      expect(normalizeForLocalTts('1,234'), 'one thousand two hundred thirty-four');
      expect(normalizeForLocalTts('0'), 'zero');
      expect(
        normalizeForLocalTts('999,999,999,999'),
        'nine hundred ninety-nine billion nine hundred ninety-nine million '
        'nine hundred ninety-nine thousand nine hundred ninety-nine',
      );
    });

    test('numbers above the limit are left alone', () {
      expect(normalizeForLocalTts('1,000,000,000,000'), '1,000,000,000,000');
    });

    test('decimals', () {
      expect(normalizeForLocalTts('3.14'), 'three point one four');
    });

    test('ordinals', () {
      expect(normalizeForLocalTts('1st'), 'first');
      expect(normalizeForLocalTts('2nd'), 'second');
      expect(normalizeForLocalTts('3rd'), 'third');
      expect(normalizeForLocalTts('4th'), 'fourth');
      expect(normalizeForLocalTts('21st'), 'twenty-first');
      expect(normalizeForLocalTts('100th'), 'one hundredth');
    });

    test('a wrong ordinal suffix is left alone', () {
      expect(normalizeForLocalTts('2th'), '2th');
    });

    test('percent', () {
      expect(normalizeForLocalTts('50%'), 'fifty percent');
    });

    test('dollars', () {
      expect(normalizeForLocalTts(r'$5'), 'five dollars');
      expect(normalizeForLocalTts(r'$1'), 'one dollar');
    });

    test('years', () {
      expect(normalizeForLocalTts('1990'), 'nineteen ninety');
      expect(normalizeForLocalTts('1905'), 'nineteen oh five');
      expect(normalizeForLocalTts('2025'), 'twenty twenty-five');
      expect(normalizeForLocalTts('2010'), 'twenty ten');
      expect(normalizeForLocalTts('1900'), 'nineteen hundred');
      expect(normalizeForLocalTts('2000'), 'two thousand');
      expect(normalizeForLocalTts('2005'), 'two thousand five');
    });

    test('a grouped four-digit number is not a year', () {
      expect(normalizeForLocalTts('1,990'), 'one thousand nine hundred ninety');
    });

    test('numbers inside words and codes are left alone', () {
      expect(normalizeForLocalTts('LingoX v2 is out'), 'LingoX v2 is out');
      expect(normalizeForLocalTts('e-mail'), 'e-mail');
      expect(normalizeForLocalTts('10am'), '10am');
    });

    test('sentences mixing numbers and words', () {
      expect(
        normalizeForLocalTts('I have 3 cats and 2 dogs.'),
        'I have three cats and two dogs.',
      );
      expect(
        normalizeForLocalTts(r'It costs $5 in 2025, 50% off.'),
        'It costs five dollars in twenty twenty-five, fifty percent off.',
      );
      expect(
        normalizeForLocalTts('He came 1st, pi is 3.14.'),
        'He came first, pi is three point one four.',
      );
    });
  });

  group('parseLexiconKeys', () {
    test('takes the first token of each entry, lowercased, skipping comments',
        () {
      const content = '# header comment\n'
          'HELLO\th ə l oʊ\n'
          '\n'
          '  world  w ɝ l d\n'
          '#hidden  nope\n';
      expect(parseLexiconKeys(content), {'hello', 'world'});
    });
  });

  group('unknownLexiconWords', () {
    const keys = {
      'mr',
      "smith's",
      'e',
      'says',
      'lingox',
      'costs',
      'five',
      'dollars',
    };

    test('reports only the words missing from the lexicon', () {
      final text = normalizeForLocalTts(
        "Mr. Smith's e-mail says LingoX costs \$5.",
      );
      expect(unknownLexiconWords(text, keys), ['mail']);
    });

    test('digits are ignored, so un-normalized text gives the same answer', () {
      expect(
        unknownLexiconWords("Mr. Smith's e-mail says LingoX costs \$5.", keys),
        ['mail'],
      );
    });

    test('distinct words, in order of first appearance', () {
      expect(
        unknownLexiconWords('zeta alpha zeta beta alpha', {'alpha'}),
        ['zeta', 'beta'],
      );
    });

    test('hyphens, dashes and slashes split tokens', () {
      expect(
        unknownLexiconWords('rock-and–roll/jazz—blues', {'rock', 'and'}),
        ['roll', 'jazz', 'blues'],
      );
    });

    test('apostrophes, including the curly one, are part of words', () {
      const lexicon = {'i', "don't", 'know', 'fine'};
      expect(
        unknownLexiconWords('I don’t know, it’s fine', lexicon),
        ["it's"],
      );
      expect(unknownLexiconWords("I don't know", lexicon), isEmpty);
    });

    test('tokens without letters are ignored', () {
      expect(unknownLexiconWords('5 + 3 ... --', <String>{}), isEmpty);
    });

    test('a trailing dot can match an abbreviation key either way', () {
      expect(unknownLexiconWords('Dr. Who', {'dr', 'who'}), isEmpty);
      expect(unknownLexiconWords('Dr. Who', {'dr.', 'who'}), isEmpty);
    });

    test('normalizeForLocalTts converts curly apostrophes to ASCII', () {
      expect(normalizeForLocalTts('It’s ‘fine’'), "It's 'fine'");
    });
  });

  group('splitForLocalTts', () {
    test('splits sentences and line breaks', () {
      expect(
        splitForLocalTts('Hello! This is how I will read English for you.'),
        ['Hello!', 'This is how I will read English for you.'],
      );
      expect(splitForLocalTts('Line one here\nLine two here'), [
        'Line one here',
        'Line two here',
      ]);
    });

    test('keeps abbreviations, decimals and colons inside a sentence', () {
      expect(
        splitForLocalTts(
          'Mr. Smith came at 3.5 p.m. today. He said: hi there.',
        ),
        ['Mr. Smith came at 3.5 p.m. today.', 'He said: hi there.'],
      );
    });

    test('a short later piece joins the next one', () {
      expect(splitForLocalTts('Okay then. Wait... what?! Really now.'), [
        'Okay then.',
        'Wait... what?! Really now.',
      ]);
    });

    test('a single word stays as it is', () {
      expect(splitForLocalTts('apple'), ['apple']);
      expect(splitForLocalTts('  '), isEmpty);
    });
  
    test('a long first sentence is split at a comma, a short one is not', () {
      expect(
        splitForLocalTts(
          'When I got home last night, the whole family was already asleep. '
          'Then I went to bed.',
        ),
        [
          'When I got home last night,',
          'the whole family was already asleep.',
          'Then I went to bed.',
        ],
      );
      expect(splitForLocalTts('Yes, I will be there by noon tomorrow.'), [
        'Yes, I will be there by noon tomorrow.',
      ]);
      expect(
        splitForLocalTts('I would like a cup of coffee, please, if you can.'),
        ['I would like a cup of coffee,', 'please, if you can.'],
      );
    });
  });
}
