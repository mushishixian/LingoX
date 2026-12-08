/// Text preparation for the offline engines. They read words from a
/// pronunciation lexicon and silently skip any word that is not in it, digits
/// included, so numbers are spelled out before synthesis.
library;

const _ones = [
  'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight',
  'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen',
  'sixteen', 'seventeen', 'eighteen', 'nineteen',
];
const _tens = [
  '', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty',
  'ninety',
];
const _scales = [
  (1000000000, 'billion'),
  (1000000, 'million'),
  (1000, 'thousand'),
];
const _maxSpelled = 999999999999;

const _ordinalWords = {
  'one': 'first',
  'two': 'second',
  'three': 'third',
  'five': 'fifth',
  'eight': 'eighth',
  'nine': 'ninth',
  'twelve': 'twelfth',
};

/// Matches a number with optional thousands commas and decimals, with an
/// optional leading `$`, and an optional ordinal suffix or `%`. The lookbehind
/// skips digits inside words and decimals; the lookahead skips `5x` and such.
final _numberPattern = RegExp(
  r'(?<![\w.])(\$)?(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d+))?(st|nd|rd|th|%)?(?!\w)',
);

/// Spells out numbers so the engines can say them, and normalizes curly
/// apostrophes so contractions match ASCII lexicon entries.
String normalizeForLocalTts(String text) => text
    .replaceAll('\u2019', "'")
    .replaceAll('\u2018', "'")
    .replaceAllMapped(_numberPattern, (m) => _replaceNumber(m) ?? m[0]!);

/// The replacement for one number match, or null to leave it as written.
String? _replaceNumber(Match m) {
  final dollar = m[1] != null;
  final grouped = m[2]!.contains(',');
  final n = int.tryParse(m[2]!.replaceAll(',', ''));
  final decimals = m[3];
  final suffix = m[4];
  if (n == null || n > _maxSpelled) return null;

  if (suffix == '%') {
    return '${_withDecimals(n, decimals)} percent';
  }
  if (suffix != null) {
    if (dollar || decimals != null || !_isOrdinalSuffix(n, suffix)) {
      return null;
    }
    return ordinalWords(n);
  }
  if (dollar) {
    final unit = n == 1 && decimals == null ? 'dollar' : 'dollars';
    return '${_withDecimals(n, decimals)} $unit';
  }
  if (decimals == null && !grouped && m[2]!.length == 4 && isYear(n)) {
    return yearWords(n);
  }
  return _withDecimals(n, decimals);
}

String _withDecimals(int n, String? decimals) {
  if (decimals == null) return integerWords(n);
  final digits = [for (final d in decimals.split('')) _ones[int.parse(d)]];
  return '${integerWords(n)} point ${digits.join(' ')}';
}

/// Spells an integer from 0 to 999,999,999,999, e.g. 1234 ->
/// "one thousand two hundred thirty-four".
String integerWords(int n) {
  if (n == 0) return 'zero';
  final parts = <String>[];
  var rest = n;
  for (final (value, name) in _scales) {
    final chunk = rest ~/ value;
    if (chunk > 0) {
      parts.add('${_belowThousand(chunk)} $name');
      rest %= value;
    }
  }
  if (rest > 0) parts.add(_belowThousand(rest));
  return parts.join(' ');
}

String _belowThousand(int n) {
  final hundreds = n ~/ 100;
  final remainder = n % 100;
  if (hundreds == 0) return _belowHundred(remainder);
  final head = '${_ones[hundreds]} hundred';
  return remainder == 0 ? head : '$head ${_belowHundred(remainder)}';
}

String _belowHundred(int n) {
  if (n < 20) return _ones[n];
  final ones = n % 10;
  return ones == 0 ? _tens[n ~/ 10] : '${_tens[n ~/ 10]}-${_ones[ones]}';
}

/// Spells an ordinal, e.g. 21 -> "twenty-first", 100 -> "one hundredth".
String ordinalWords(int n) {
  final words = integerWords(n);
  final cut = words.lastIndexOf(RegExp(r'[ -]'));
  final head = words.substring(0, cut + 1);
  final last = words.substring(cut + 1);
  final special = _ordinalWords[last];
  if (special != null) return '$head$special';
  if (last.endsWith('y')) {
    return '$head${last.substring(0, last.length - 1)}ieth';
  }
  return '$head${last}th';
}

bool _isOrdinalSuffix(int n, String suffix) {
  final tens = n % 100;
  if (tens >= 11 && tens <= 13) return suffix == 'th';
  return switch (n % 10) {
    1 => suffix == 'st',
    2 => suffix == 'nd',
    3 => suffix == 'rd',
    _ => suffix == 'th',
  };
}

/// Whether a plain four-digit number is read as a year: 1100-1999 and
/// 2000-2099. The 2000s are spelled by [yearWords] as "two thousand ...".
bool isYear(int n) => (n >= 1100 && n <= 1999) || (n >= 2000 && n <= 2099);

/// Reads a year: 1990 -> "nineteen ninety", 1905 -> "nineteen oh five",
/// 2025 -> "twenty twenty-five", 2005 -> "two thousand five".
String yearWords(int n) {
  if (n >= 2000 && n <= 2009) {
    final last = n % 10;
    return last == 0 ? 'two thousand' : 'two thousand ${_ones[last]}';
  }
  final hi = n ~/ 100;
  final lo = n % 100;
  if (lo == 0) return '${_belowHundred(hi)} hundred';
  if (lo < 10) return '${_belowHundred(hi)} oh ${_ones[lo]}';
  return '${_belowHundred(hi)} ${_belowHundred(lo)}';
}

/// The lexicon keys: the first whitespace-separated token of every line that
/// is not blank and not a `#` comment, lowercased.
Set<String> parseLexiconKeys(String content) {
  final keys = <String>{};
  for (final line in content.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    keys.add(trimmed.split(RegExp(r'\s+')).first.toLowerCase());
  }
  return keys;
}

final _splitPiece = RegExp(r'[-–—/]+');
final _leadingJunk = RegExp(r"^[^\p{L}']+", unicode: true);
final _trailingJunk = RegExp(r"[^\p{L}']+$", unicode: true);
final _hasLetter = RegExp(r'\p{L}', unicode: true);

/// The words of [normalizedText] that are not in [keys], in order of first
/// appearance. Tokenises the way the engines do: whitespace, then hyphens,
/// dashes and slashes; leading and trailing non-letters are dropped. A trailing
/// `.` is kept so abbreviations like `Mr.` can match `mr`. Tokens without
/// letters are ignored.
List<String> unknownLexiconWords(String normalizedText, Set<String> keys) {
  final seen = <String>{};
  final unknown = <String>[];
  final lowered = normalizedText.toLowerCase().replaceAll('’', "'");
  for (final piece in lowered.split(RegExp(r'\s+'))) {
    for (final part in piece.split(_splitPiece)) {
      final word = _token(part);
      if (word.isEmpty || !_hasLetter.hasMatch(word)) continue;
      if (_isKnown(word, keys) || !seen.add(word)) continue;
      unknown.add(word);
    }
  }
  return unknown;
}

String _token(String raw) {
  var word = raw.replaceFirst(_leadingJunk, '');
  final dotted = word.endsWith('.');
  word = word.replaceFirst(_trailingJunk, '');
  if (dotted && word.isNotEmpty) word = '$word.';
  return word;
}

bool _isKnown(String word, Set<String> keys) {
  final noDots = word.replaceFirst(RegExp(r'\.+$'), '');
  return keys.contains(word) ||
      keys.contains(noDots) ||
      keys.contains('$noDots.') ||
      keys.contains(word.replaceAll('.', ''));
}

/// A sentence end: `.` `!` `?` `;` (or a full-width one) followed by space,
/// unless the `.` ends a common abbreviation; or a line break.
final _sentenceBreak = RegExp(
  r'(?<=[.!?;。！？；])(?<!\b(?:Mr|Mrs|Ms|Dr|Prof|St|Sr|Jr|vs|etc|e\.g|i\.e|No|[ap]\.m)\.)\s+|\s*\n+\s*',
  caseSensitive: false,
);
final _speakable = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Pieces after the first with fewer words than this join the next piece, so
/// speech is not chopped into scraps ("Wait..." "what?!").
const _minPieceWords = 3;

/// Splits [text] into sentences for the offline voice, so the first one can
/// play while the next is generated. The first sentence stays as it is (short
/// is good: it plays sooner); a later one with fewer than [_minPieceWords]
/// words joins the next, and a piece without letters or digits joins the one
/// before it. Never empty for text with something speakable.
List<String> splitForLocalTts(String text) {
  final pieces = <String>[];
  for (final raw in text.split(_sentenceBreak)) {
    final piece = raw.trim();
    if (piece.isEmpty) continue;
    if (pieces.isNotEmpty && !_speakable.hasMatch(piece)) {
      pieces[pieces.length - 1] = '${pieces.last} $piece';
    } else {
      pieces.add(piece);
    }
  }
  final parts = <String>[];
  String? carry;
  for (final piece in pieces) {
    final joined = carry == null ? piece : '$carry $piece';
    carry = null;
    if (parts.isNotEmpty && _wordCount(joined) < _minPieceWords) {
      carry = joined;
    } else {
      parts.add(joined);
    }
  }
  if (carry != null) {
    if (parts.isEmpty) {
      parts.add(carry);
    } else {
      parts[parts.length - 1] = '${parts.last} $carry';
    }
  }
  if (parts.isNotEmpty) {
    final head = _splitFirstClause(parts.first);
    if (head != null) parts.replaceRange(0, 1, head);
  }
  return parts;
}

/// First sentences longer than this many words are split at a comma (see
/// [_splitFirstClause]).
const _longFirstWords = 8;

final _clauseBreak = RegExp(r'(?<=[,，])\s+|\s+(?=[—–]\s)');

/// A long first sentence split at its first comma (or dash) that leaves at
/// least [_minPieceWords] words on each side, so the first clip is short and
/// speech starts sooner; the pause falls where a comma pauses anyway. Null
/// when the sentence is short or has no such break.
List<String>? _splitFirstClause(String sentence) {
  if (_wordCount(sentence) <= _longFirstWords) return null;
  for (final m in _clauseBreak.allMatches(sentence)) {
    final head = sentence.substring(0, m.start).trim();
    final tail = sentence.substring(m.end).trim();
    if (_wordCount(head) >= _minPieceWords &&
        _wordCount(tail) >= _minPieceWords) {
      return [head, tail];
    }
  }
  return null;
}

int _wordCount(String s) =>
    s.split(RegExp(r'\s+')).where(_speakable.hasMatch).length;
