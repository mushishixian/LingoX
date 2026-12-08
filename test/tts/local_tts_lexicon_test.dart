import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/tts/local_tts_lexicon.dart';

void main() {
  group('parseLexiconEntries', () {
    test('parses Kokoro space-separated and Kitten pipe-separated lines', () {
      const content = '''
# comment
cat k ˈ æ t
dog || d ˈ ɔ ɡ
cat k ˈ æ t 2
justaword
''';
      final entries = parseLexiconEntries(content);
      expect(entries, {'cat': 'k ˈ æ t', 'dog': 'd ˈ ɔ ɡ'});
    });
  });

  group('deriveInflectionPhones', () {
    test('plurals and 3rd-person singular follow US/GB phonological rules', () {
      expect(
        deriveInflectionPhones('k ˈ æ t', 's', isBritish: false),
        'k ˈ æ t s',
      );
      expect(
        deriveInflectionPhones('d ˈ ɔ ɡ', 's', isBritish: false),
        'd ˈ ɔ ɡ z',
      );
      expect(
        deriveInflectionPhones('s ˈ i z ᵻ n', 's', isBritish: false),
        's ˈ i z ᵻ n z',
      );
      expect(
        deriveInflectionPhones('ɹ ˌ ɛ k ə m ə n d ˈ A ʃ ə n', 's', isBritish: false),
        'ɹ ˌ ɛ k ə m ə n d ˈ A ʃ ə n z',
      );
      expect(
        deriveInflectionPhones('b ˈ ʌ s', 's', isBritish: false),
        'b ˈ ʌ s ᵻ z',
      );
      expect(
        deriveInflectionPhones('b ˈ ʌ s', 's', isBritish: true),
        'b ˈ ʌ s ɪ z',
      );
    });

    test('past tense follows US/GB phonological rules', () {
      expect(
        deriveInflectionPhones('w ˈ ɔ k', 'd', isBritish: false),
        'w ˈ ɔ k t',
      );
      expect(
        deriveInflectionPhones('p l ˈ A', 'p', isBritish: false),
        'p l ˈ A d',
      );
      expect(
        deriveInflectionPhones('w ˈ ɑ n t', 'd', isBritish: false),
        'w ˈ ɑ n t ᵻ d',
      );
      expect(
        deriveInflectionPhones('w ˈ ɒ n t', 'd', isBritish: true),
        'w ˈ ɒ n t ɪ d',
      );
    });

    test('ing, er, and est inflections', () {
      expect(
        deriveInflectionPhones('p l ˈ A', 'i', isBritish: false),
        'p l ˈ A ɪ ŋ',
      );
      expect(
        deriveInflectionPhones('f ˈ æ s t', 'r', isBritish: false),
        'f ˈ æ s t ə ɹ',
      );
      expect(
        deriveInflectionPhones('f ˈ ɑ ː s t', 'r', isBritish: true),
        'f ˈ ɑ ː s t ə',
      );
      expect(
        deriveInflectionPhones('f ˈ æ s t', 't', isBritish: false),
        'f ˈ æ s t ᵻ s t',
      );
      expect(
        deriveInflectionPhones('f ˈ ɑ ː s t', 't', isBritish: true),
        'f ˈ ɑ ː s t ɪ s t',
      );
    });
  });

  group('buildExtraLexiconContent', () {
    test('skips existing entries and generates missing inflections', () {
      final base = {
        'cat': 'k ˈ æ t',
        'cats': 'k ˈ æ t s',
        'recommendation': 'ɹ ˌ ɛ k ə m ə n d ˈ A ʃ ə n',
        'season': 's ˈ i z ᵻ n',
      };
      const tsv = '''
cats\tcat\ts
recommendations\trecommendation\ts
seasons\tseason\t3
seasons\tseason\ts
missing_word\tunknown_lemma\ts
''';
      final kokoroOut = buildExtraLexiconContent(
        baseLexicon: base,
        ecdictFormsTsv: tsv,
        isBritish: false,
        pipeSeparated: false,
      );
      expect(kokoroOut, contains('recommendations ɹ ˌ ɛ k ə m ə n d ˈ A ʃ ə n z\n'));
      expect(kokoroOut, contains('seasons s ˈ i z ᵻ n z\n'));
      expect(kokoroOut, isNot(contains('cats ')));
      expect(kokoroOut, isNot(contains('missing_word')));

      final kittenOut = buildExtraLexiconContent(
        baseLexicon: base,
        ecdictFormsTsv: tsv,
        isBritish: false,
        pipeSeparated: true,
      );
      expect(
        kittenOut,
        contains('recommendations || ɹ ˌ ɛ k ə m ə n d ˈ A ʃ ə n z\n'),
      );
    });
  });

  group('expandUnknownAcronyms', () {
    test('expands unknown all-caps acronyms when letters are known', () {
      const keys = {'n', 'f', 's', 'the', 'usa'};
      expect(
        expandUnknownAcronyms('THE NFS and USA guide', keys),
        'THE N F S and USA guide',
      );
      expect(expandUnknownAcronyms('XYZ', {'x', 'y'}), 'XYZ');
    });
  });

  group('expandUnknownContractions', () {
    const keys = {
      'what',
      'is',
      'that',
      'there',
      'are',
      'john',
      'could',
      'have',
      "it's",
      'we',
      'will',
    };

    test('spells out contractions missing from the lexicon', () {
      expect(
        expandUnknownContractions("What's that? There're two.", keys),
        'What is that? There are two.',
      );
      expect(
        expandUnknownContractions("could've, we'll", keys),
        'could have, we will',
      );
    });

    test('keeps known contractions, possessives and unknown bases', () {
      expect(
        expandUnknownContractions("it's John's zork's", keys),
        "it's John's zork's",
      );
    });
  });
}
