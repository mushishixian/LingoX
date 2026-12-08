/// Supplemental inflection lexicon & acronym helpers for offline TTS.
///
/// sherpa-onnx >= 2.0.0 deprecated `dataDir` (espeak-ng) for Kokoro/Kitten and
/// relies strictly on static `lexicon` files, which omit ~15k everyday English
/// inflections (e.g. `dogs`, `wanted`, `recommendations`, `seasons`). This
/// module derives those missing inflections from the installed base lexicon +
/// `assets/dict/ecdict_forms.tsv` and expands unknown all-caps acronyms.
library;

/// Parses a Kokoro (`word p h o n e s`) or Kitten (`word || p h o n e s`)
/// lexicon file into a lowercase `word -> phonemes` map (first entry wins).
Map<String, String> parseLexiconEntries(String content) {
  final entries = <String, String>{};
  for (final rawLine in content.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final pipeIdx = line.indexOf('||');
    if (pipeIdx > 0) {
      final word = line.substring(0, pipeIdx).trim().toLowerCase();
      final phones = line.substring(pipeIdx + 2).trim();
      if (word.isEmpty || phones.isEmpty || word.contains(' ')) continue;
      entries.putIfAbsent(word, () => phones);
      continue;
    }
    final spaceIdx = line.indexOf(RegExp(r'\s+'));
    if (spaceIdx <= 0) continue;
    final word = line.substring(0, spaceIdx).toLowerCase();
    final phones = line.substring(spaceIdx).trim();
    if (word.isEmpty || phones.isEmpty) continue;
    entries.putIfAbsent(word, () => phones);
  }
  return entries;
}

const _sibilantEndings = {'s', 'z', 'ʃ', 'ʒ', 'ʧ', 'ʤ', 'tʃ', 'dʒ'};
const _voicelessPluralEndings = {'p', 't', 'k', 'f', 'θ'};
const _alveolarStops = {'t', 'd', 'ɾ'};
const _voicelessPastEndings = {'p', 'k', 'f', 'θ', 's', 'ʃ', 'ʧ', 'tʃ'};

/// Derives inflected Kokoro/Kitten phonemes from [basePhones] and an ECDICT
/// inflection [tag] (`s`, `3`, `d`, `p`, `i`, `r`, `t`). Returns `null` for
/// unsupported tags or empty input.
String? deriveInflectionPhones(
  String basePhones,
  String tag, {
  required bool isBritish,
}) {
  final trimmed = basePhones.trim();
  if (trimmed.isEmpty) return null;
  final tokens = trimmed.split(RegExp(r'\s+'));
  final last = tokens.last;

  switch (tag) {
    case 's':
    case '3':
      if (_sibilantEndings.contains(last)) {
        return '$trimmed ${isBritish ? 'ɪ z' : 'ᵻ z'}';
      }
      if (_voicelessPluralEndings.contains(last)) return '$trimmed s';
      return '$trimmed z';
    case 'd':
    case 'p':
      if (_alveolarStops.contains(last)) {
        return '$trimmed ${isBritish ? 'ɪ d' : 'ᵻ d'}';
      }
      if (_voicelessPastEndings.contains(last)) return '$trimmed t';
      return '$trimmed d';
    case 'i':
      return '$trimmed ɪ ŋ';
    case 'r':
      return '$trimmed ${isBritish ? 'ə' : 'ə ɹ'}';
    case 't':
      return '$trimmed ${isBritish ? 'ɪ s t' : 'ᵻ s t'}';
    default:
      return null;
  }
}

final _validWord = RegExp(r"^[a-z']+$");

/// Builds supplemental lexicon text for inflected forms in [ecdictFormsTsv]
/// missing from [baseLexicon] whose lemmas exist in [baseLexicon].
String buildExtraLexiconContent({
  required Map<String, String> baseLexicon,
  required String ecdictFormsTsv,
  required bool isBritish,
  required bool pipeSeparated,
}) {
  final out = StringBuffer('# lingox-extra-v1\n');
  final emitted = <String>{};

  for (final rawLine in ecdictFormsTsv.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final parts = line.split('\t');
    if (parts.length < 3) continue;
    final form = parts[0].trim().toLowerCase();
    final lemma = parts[1].trim().toLowerCase();
    final tag = parts[2].trim();
    if (!_validWord.hasMatch(form) ||
        baseLexicon.containsKey(form) ||
        emitted.contains(form)) {
      continue;
    }
    final basePhones = baseLexicon[lemma];
    if (basePhones == null) continue;
    final derived = deriveInflectionPhones(
      basePhones,
      tag,
      isBritish: isBritish,
    );
    if (derived == null) continue;
    emitted.add(form);
    if (pipeSeparated) {
      out.write('$form || $derived\n');
    } else {
      out.write('$form $derived\n');
    }
  }
  return out.toString();
}

final _acronymPattern = RegExp(r'\b[A-Z]{2,6}\b');

/// Expands standalone 2–6 letter all-caps acronyms (e.g. `NFS` -> `N F S`)
/// when the acronym itself is missing from [keys] and each letter is known.
String expandUnknownAcronyms(String text, Set<String> keys) {
  return text.replaceAllMapped(_acronymPattern, (m) {
    final raw = m[0]!;
    if (keys.contains(raw.toLowerCase())) return raw;
    final letters = raw.split('');
    for (final ch in letters) {
      if (!keys.contains(ch.toLowerCase())) return raw;
    }
    return letters.join(' ');
  });
}

final _contractionPattern = RegExp(r"\b([A-Za-z]+)['’](s|re|ve|ll|d|m)\b");

/// Words whose `'s` means `is` ("what's" → "what is"). Other words are left
/// alone: there `'s` is usually a possessive ("John's").
const _isContractionBases = {
  'what',
  'that',
  'how',
  'where',
  'here',
  'when',
  'why',
  'who',
  'there',
  'it',
  'he',
  'she',
  'this',
  'everything',
  'nothing',
  'something',
  'everyone',
  'someone',
  'nobody',
  'somebody',
  'everybody',
};

/// Spells out contractions missing from [keys] whose base word is known, so
/// the offline voice can read them: `what's` → `what is`, `there're` →
/// `there are`, `could've` → `could have`, and `'ll` / `'d` / `'m` likewise.
/// Contractions in [keys] are kept as they are.
String expandUnknownContractions(String text, Set<String> keys) {
  return text.replaceAllMapped(_contractionPattern, (m) {
    final whole = m[0]!;
    final base = m[1]!;
    final lowerBase = base.toLowerCase();
    if (keys.contains(whole.toLowerCase().replaceAll('’', "'"))) return whole;
    if (!keys.contains(lowerBase)) return whole;
    final full = switch (m[2]!.toLowerCase()) {
      's' => _isContractionBases.contains(lowerBase) ? 'is' : null,
      're' => 'are',
      've' => 'have',
      'll' => 'will',
      'd' => 'would',
      'm' => 'am',
      _ => null,
    };
    return full == null ? whole : '$base $full';
  });
}
