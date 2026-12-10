// Pure helpers for the 指针取词 (capture-at-cursor) path: turning a raw
// native capture (word under the cursor plus its surrounding text) into
// the word to translate and the sentence it came from. No Flutter imports.

final RegExp _leadingNonWord = RegExp(r'^[^\p{L}\p{N}]+', unicode: true);
final RegExp _trailingNonWord = RegExp(r'[^\p{L}\p{N}]+$', unicode: true);
final RegExp _letter = RegExp(r'\p{L}', unicode: true);
final RegExp _whitespace = RegExp(r'\s+', unicode: true);

/// The word to translate from a raw cursor capture: trims whitespace and
/// leading/trailing punctuation (keeps inner ' ’ - like "don't", "well-known"),
/// drops a trailing possessive 's / ’s when the rest has >= 2 letters,
/// returns '' when the result is empty or longer than 60 characters.
String cleanCursorWord(String raw) {
  var word = raw.trim();
  word = word.replaceFirst(_leadingNonWord, '');
  word = word.replaceFirst(_trailingNonWord, '');
  // Trailing possessive: Japan's / Japan’s -> Japan. Only when what is left
  // has at least two letters, so a one-letter stem keeps its 's.
  final lower = word.toLowerCase();
  for (final suffix in const ["'s", '’s']) {
    if (lower.endsWith(suffix)) {
      final stem = word.substring(0, word.length - suffix.length);
      if (_letter.allMatches(stem).length >= 2) {
        word = stem.replaceFirst(_trailingNonWord, '');
      }
      break;
    }
  }
  if (word.isEmpty || word.runes.length > 60) return '';
  return word;
}

/// The sentence of [context] that contains [word] (case-insensitive), split
/// on . ! ? 。！？ and newlines (keep the terminator), whitespace collapsed,
/// trimmed, capped at 300 chars (cut at a word boundary + '…'). '' when
/// context is empty or does not contain the word.
String sentenceAround(String context, String word) {
  if (context.trim().isEmpty || word.trim().isEmpty) return '';
  final needle = word.trim().toLowerCase();
  for (final sentence in _splitSentences(context)) {
    final collapsed = sentence.replaceAll(_whitespace, ' ').trim();
    if (collapsed.isEmpty) continue;
    if (!collapsed.toLowerCase().contains(needle)) continue;
    return _capSentence(collapsed);
  }
  return '';
}

/// The context sentence to show for captured [text]: '' unless [text] is a
/// word or short phrase (at most 5 whitespace-separated words, or at most
/// 8 characters when it has no spaces, e.g. CJK; and no sentence
/// terminator . ! ? 。！？ anywhere in it). Otherwise [sentenceAround]
/// of [context], but '' when that sentence equals [text] (ignoring case
/// and surrounding whitespace/punctuation).
String contextSentenceFor(String text, String context) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return '';
  // A trailing terminator alone ("engaging.") still counts as a short term,
  // so strip trailing punctuation before the terminator/length checks.
  final term = trimmed.replaceFirst(_trailingNonWord, '');
  if (term.isEmpty) return '';
  if (term.runes.any((r) => _terminators.contains(String.fromCharCode(r)))) {
    return '';
  }
  if (term.contains(_whitespace)) {
    final words = term.split(_whitespace).where((w) => w.isNotEmpty);
    if (words.length > 5) return '';
  } else if (_cjk.hasMatch(term) && term.runes.length > 8) {
    // Only CJK runs without spaces are length-capped; a long single
    // English word ("favourite") is still a word.
    return '';
  }
  final sentence = sentenceAround(context, term);
  if (sentence.isEmpty) return '';
  if (_normalizeForEquality(sentence) == _normalizeForEquality(text)) {
    return '';
  }
  return sentence;
}

/// Lowercases, collapses whitespace, and strips surrounding
/// whitespace/punctuation, for comparing a captured [text] against the
/// sentence it came from.
String _normalizeForEquality(String value) {
  var normalized = value.trim().toLowerCase().replaceAll(_whitespace, ' ');
  normalized = normalized.replaceFirst(_leadingNonWord, '');
  normalized = normalized.replaceFirst(_trailingNonWord, '');
  return normalized.trim();
}

final RegExp _cjk = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]',
  unicode: true,
);

const Set<String> _terminators = {'.', '!', '?', '。', '！', '？'};

/// Splits [context] into sentences, keeping the terminator (a run of
/// terminators stays with its sentence) and splitting on newlines too.
List<String> _splitSentences(String context) {
  final runes = context.runes.toList();
  final sentences = <String>[];
  final buffer = StringBuffer();

  void flush() {
    if (buffer.isEmpty) return;
    sentences.add(buffer.toString());
    buffer.clear();
  }

  var i = 0;
  while (i < runes.length) {
    final ch = String.fromCharCode(runes[i]);
    buffer.write(ch);
    i++;
    if (ch == '\n') {
      flush();
    } else if (_terminators.contains(ch)) {
      // Keep a run of terminators ("…?!", "...") with this sentence.
      while (i < runes.length) {
        final next = String.fromCharCode(runes[i]);
        if (!_terminators.contains(next)) break;
        buffer.write(next);
        i++;
      }
      flush();
    }
  }
  flush();
  return sentences;
}

/// Caps [sentence] at 300 characters: cut at the last word boundary within
/// the first 300 runes and append '…'; a single over-long word is hard-cut.
String _capSentence(String sentence) {
  final runes = sentence.runes.toList();
  if (runes.length <= 300) return sentence;
  final head = String.fromCharCodes(runes.take(300));
  final lastSpace = head.lastIndexOf(' ');
  if (lastSpace > 0) return '${head.substring(0, lastSpace)}…';
  return '$head…';
}
