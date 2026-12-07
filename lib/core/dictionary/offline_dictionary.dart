import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

const String _entriesAsset = 'assets/dict/ecdict_lite.tsv';
const String _formsAsset = 'assets/dict/ecdict_forms.tsv';
const String _extrasAsset = 'assets/dict/dict_extras.tsv';
const String _phrasalFormsAsset = 'assets/dict/phrasal_forms.tsv';

/// Characters trimmed from both ends of a lookup, including spaces.
const String _edgePunctuation = ' .,;:!?"\'()[]';

const int _tab = 9;
const int _newline = 10;
const int _carriageReturn = 13;

/// One sense of an entry, e.g. pos 'vt.' and meaning '放弃, 抛弃'.
class DictSense {
  const DictSense({required this.pos, required this.meaning});

  /// Part of speech such as 'vt.', 'n.' or 'adj.'; '' when none.
  final String pos;

  /// Chinese meaning; domain tags such as '[计]' stay inside this text.
  final String meaning;
}

/// A confusable word paired with an optional short English hint and an
/// optional Chinese meaning resolved from the offline dictionary.
class DictConfusable {
  const DictConfusable({required this.word, this.hint = '', this.zh = ''});

  final String word;
  final String hint;
  final String zh;

  /// Preferred short gloss for display: Chinese meaning when available,
  /// falling back to the English [hint].
  String get displayHint => zh.isNotEmpty ? zh : hint;
}

/// A bilingual example sentence for a dictionary entry.
class DictExample {
  const DictExample({required this.en, required this.zh});

  final String en;
  final String zh;
}

/// Supplementary learning metadata attached to a [DictEntry] from
/// `dict_extras.tsv`.
class DictExtras {
  const DictExtras({
    this.countability = '',
    this.cefr = '',
    this.variantType = '',
    this.variantWord = '',
    this.confusables = const [],
    this.collocations = const [],
    this.synonyms = const [],
    this.antonyms = const [],
    this.family = const [],
    this.example,
    this.phrasalMeaning = '',
    this.phrasalExample = '',
  });

  /// 'U' (uncountable), 'CU' (partly countable), or ''.
  final String countability;

  /// CEFR level ('A1'..'C2') or ''.
  final String cefr;

  /// 'US' or 'UK' when [variantWord] is populated, else ''.
  final String variantType;

  /// Equivalent US or UK spelling, or ''.
  final String variantWord;

  final List<DictConfusable> confusables;
  final List<String> collocations;
  final List<String> synonyms;
  final List<String> antonyms;
  final List<String> family;
  final DictExample? example;
  final String phrasalMeaning;
  final String phrasalExample;

  bool get isEmpty =>
      countability.isEmpty &&
      cefr.isEmpty &&
      variantWord.isEmpty &&
      confusables.isEmpty &&
      collocations.isEmpty &&
      synonyms.isEmpty &&
      antonyms.isEmpty &&
      family.isEmpty &&
      example == null &&
      phrasalMeaning.isEmpty &&
      phrasalExample.isEmpty;
}

/// A dictionary entry as shown to the user.
class DictEntry {
  const DictEntry({
    required this.word,
    required this.phonetic,
    required this.senses,
    required this.tags,
    required this.collins,
    required this.oxford3000,
    required this.rank,
    required this.forms,
    this.extras,
  });

  final String word;

  /// Phonetic as stored (already normalised); display code wraps it in slashes.
  final String phonetic;
  final List<DictSense> senses;

  /// Display labels in fixed order: 中考 高考 四级 六级 考研 托福 雅思 GRE.
  final List<String> tags;
  final int collins;
  final bool oxford3000;

  /// Frequency rank; 0 when unknown.
  final int rank;

  /// Display label to inflected form, e.g. '过去式' to 'went'.
  final Map<String, String> forms;

  /// Optional supplementary metadata (countability, CEFR, confusables, etc.).
  final DictExtras? extras;

  DictEntry copyWith({DictExtras? extras}) => DictEntry(
        word: word,
        phonetic: phonetic,
        senses: senses,
        tags: tags,
        collins: collins,
        oxford3000: oxford3000,
        rank: rank,
        forms: forms,
        extras: extras ?? this.extras,
      );
}

/// Result of a lookup.
class DictLookup {
  const DictLookup({
    required this.entry,
    required this.query,
    this.inflectionNote,
  });

  final DictEntry entry;

  /// What the user asked for (trimmed, whitespace collapsed).
  final String query;

  /// E.g. 'went 是 go 的过去式' when found via the forms index, else null.
  final String? inflectionNote;
}

/// Offline English to Chinese dictionary backed by the ECDICT lite assets.
///
/// The TSV files are kept as bytes. Line start offsets are indexed once and
/// lookups binary-search the sorted key bytes; only the matched line is decoded.
class OfflineDictionary {
  OfflineDictionary._(
    this._entries,
    this._forms, [
    this._extras,
    this._phrasalForms,
  ]);

  static Future<OfflineDictionary>? _instanceFuture;

  final _LineIndex _entries;
  final _LineIndex _forms;
  final _LineIndex? _extras;
  final _LineIndex? _phrasalForms;

  /// Shared dictionary for this isolate/engine, loaded from [rootBundle] once.
  static Future<OfflineDictionary> instance() {
    return _instanceFuture ??=
        load(rootBundle).catchError((Object error, StackTrace stack) {
      _instanceFuture = null;
      throw error;
    });
  }

  /// Loads the dictionary assets from [bundle]. Useful for tests.
  static Future<OfflineDictionary> load(AssetBundle bundle) async {
    final entriesData = await bundle.load(_entriesAsset);
    final formsData = await bundle.load(_formsAsset);
    final extrasIndex = await _tryLoadIndex(bundle, _extrasAsset);
    final phrasalFormsIndex = await _tryLoadIndex(bundle, _phrasalFormsAsset);
    return OfflineDictionary._(
      _LineIndex(_bytesOf(entriesData)),
      _LineIndex(_bytesOf(formsData)),
      extrasIndex,
      phrasalFormsIndex,
    );
  }

  static Future<_LineIndex?> _tryLoadIndex(
    AssetBundle bundle,
    String asset,
  ) async {
    try {
      final data = await bundle.load(asset);
      final bytes = _bytesOf(data);
      return bytes.isEmpty ? null : _LineIndex(bytes);
    } catch (_) {
      return null;
    }
  }

  /// Builds a dictionary from TSV text. Entries must be sorted by key and the
  /// forms by form, as the build script writes them.
  factory OfflineDictionary.fromStrings(
    String entriesTsv,
    String formsTsv, {
    String extrasTsv = '',
    String phrasalFormsTsv = '',
  }) {
    return OfflineDictionary._(
      _LineIndex(Uint8List.fromList(utf8.encode(entriesTsv))),
      _LineIndex(Uint8List.fromList(utf8.encode(formsTsv))),
      extrasTsv.isEmpty
          ? null
          : _LineIndex(Uint8List.fromList(utf8.encode(extrasTsv))),
      phrasalFormsTsv.isEmpty
          ? null
          : _LineIndex(Uint8List.fromList(utf8.encode(phrasalFormsTsv))),
    );
  }

  static final RegExp _englishTerm = RegExp(r"^[A-Za-z][A-Za-z'\-. ]{0,40}$");
  static final RegExp _whitespace = RegExp(r'\s+');

  /// True when [text] looks like an English word or phrase worth a lookup.
  static bool looksLikeEnglishTerm(String text) {
    final trimmed = text.trim();
    if (!_englishTerm.hasMatch(trimmed)) return false;
    return trimmed.split(_whitespace).length <= 4;
  }

  /// Looks up [text]: exact entry, inflected form, possessive "'s",
  /// US/UK spelling variant, then phrasal verb (or its derivative).
  DictLookup? lookup(String text) {
    final query = _collapse(text);
    final key = _stripEdges(query).toLowerCase();
    if (key.isEmpty || !looksLikeEnglishTerm(key)) return null;

    final direct = _entryWithExtras(key);
    if (direct != null) {
      return DictLookup(entry: direct, query: query);
    }

    final form = _formOf(key);
    if (form != null) {
      final lemmaEntry = _entryWithExtras(form.lemma);
      if (lemmaEntry != null) {
        final label = _formLabels[form.type] ?? '变形';
        return DictLookup(
          entry: lemmaEntry,
          query: query,
          inflectionNote: '$key 是 ${form.lemma} 的$label',
        );
      }
    }

    if (key.length > 2 && key.endsWith("'s")) {
      final base = _entryWithExtras(key.substring(0, key.length - 2));
      if (base != null) {
        return DictLookup(entry: base, query: query);
      }
    }

    final keyExtras = _extrasOf(key);
    if (keyExtras != null && keyExtras.variantWord.isNotEmpty) {
      final variantEntry = _entryWithExtras(keyExtras.variantWord);
      if (variantEntry != null) {
        final label = keyExtras.variantType == 'US' ? '英式拼写' : '美式拼写';
        return DictLookup(
          entry: variantEntry,
          query: query,
          inflectionNote: '$key 为 ${keyExtras.variantWord} 的$label',
        );
      }
    }

    final phrasalLemma = _phrasalLemmaOf(key);
    if (phrasalLemma != null) {
      final note = '$key 是 $phrasalLemma 的变形';
      final lemmaEntry = _entryWithExtras(phrasalLemma);
      if (lemmaEntry != null) {
        return DictLookup(
          entry: lemmaEntry,
          query: query,
          inflectionNote: note,
        );
      }
      final lemmaExtras = _extrasOf(phrasalLemma);
      final synthetic = _syntheticPhrasalEntry(phrasalLemma, lemmaExtras);
      if (synthetic != null) {
        return DictLookup(
          entry: synthetic,
          query: query,
          inflectionNote: note,
        );
      }
    }

    final syntheticDirect = _syntheticPhrasalEntry(key, keyExtras);
    if (syntheticDirect != null) {
      return DictLookup(entry: syntheticDirect, query: query);
    }
    return null;
  }

  DictEntry? _entryWithExtras(String key) {
    final entry = _entry(key);
    if (entry == null) return null;
    final extras = _extrasOf(key);
    return (extras == null || extras.isEmpty)
        ? entry
        : entry.copyWith(extras: extras);
  }

  DictEntry? _syntheticPhrasalEntry(String lemma, DictExtras? extras) {
    if (extras == null || extras.phrasalMeaning.isEmpty) return null;
    return DictEntry(
      word: lemma,
      phonetic: '',
      senses: [DictSense(pos: 'phr. v.', meaning: extras.phrasalMeaning)],
      tags: const [],
      collins: 0,
      oxford3000: false,
      rank: 0,
      forms: const {},
      extras: extras,
    );
  }

  DictExtras? _extrasOf(String key) {
    final index = _extras?.find(utf8.encode(key)) ?? -1;
    if (index < 0) return null;
    final parsed = _parseExtras(_extras!.lineAt(index));
    if (parsed == null || parsed.confusables.isEmpty) return parsed;
    final enriched = <DictConfusable>[
      for (final c in parsed.confusables)
        DictConfusable(
          word: c.word,
          hint: c.hint,
          zh: c.zh.isNotEmpty ? c.zh : _confusableZh(c.word),
        ),
    ];
    return DictExtras(
      countability: parsed.countability,
      cefr: parsed.cefr,
      variantType: parsed.variantType,
      variantWord: parsed.variantWord,
      confusables: enriched,
      collocations: parsed.collocations,
      synonyms: parsed.synonyms,
      antonyms: parsed.antonyms,
      family: parsed.family,
      example: parsed.example,
      phrasalMeaning: parsed.phrasalMeaning,
      phrasalExample: parsed.phrasalExample,
    );
  }

  /// Resolves a concise Chinese meaning for a confusable word from the local
  /// dictionary index (falling back to its lemma when inflected).
  String _confusableZh(String word) {
    final key = word.trim().toLowerCase();
    if (key.isEmpty) return '';
    var entry = _entry(key);
    if (entry == null) {
      final form = _formOf(key);
      if (form != null) entry = _entry(form.lemma);
    }
    if (entry == null || entry.senses.isEmpty) return '';
    return _briefChinese(entry.senses);
  }

  String? _phrasalLemmaOf(String key) {
    final index = _phrasalForms?.find(utf8.encode(key)) ?? -1;
    if (index < 0) return null;
    final fields = _phrasalForms!.lineAt(index).split('\t');
    if (fields.length < 2 || fields[1].isEmpty) return null;
    return fields[1];
  }

  DictEntry? _entry(String key) {
    final index = _entries.find(utf8.encode(key));
    if (index < 0) return null;
    return _parseEntry(_entries.lineAt(index));
  }

  _FormMatch? _formOf(String key) {
    final index = _forms.find(utf8.encode(key));
    if (index < 0) return null;
    final fields = _forms.lineAt(index).split('\t');
    if (fields.length < 3) return null;
    return _FormMatch(lemma: fields[1], type: fields[2]);
  }
}

class _FormMatch {
  const _FormMatch({required this.lemma, required this.type});

  final String lemma;
  final String type;
}

/// Form codes from ECDICT's exchange field and their display labels.
const Map<String, String> _formLabels = {
  'p': '过去式',
  'd': '过去分词',
  'i': '现在分词',
  '3': '第三人称单数',
  'r': '比较级',
  't': '最高级',
  's': '复数',
};

/// ECDICT tag codes and their display labels, in display order.
const Map<String, String> _tagLabels = {
  'zk': '中考',
  'gk': '高考',
  'cet4': '四级',
  'cet6': '六级',
  'ky': '考研',
  'toefl': '托福',
  'ielts': '雅思',
  'gre': 'GRE',
};

final RegExp _posPrefix = RegExp(r'^([a-z]+\.)\s*');
final RegExp _meaningSplit = RegExp(r'[,，;；]');

/// Extracts a concise Chinese gloss (at most two short meanings) from the
/// first non-empty sense of a dictionary entry.
String _briefChinese(List<DictSense> senses) {
  for (final s in senses) {
    final raw = s.meaning.trim();
    if (raw.isEmpty) continue;
    final parts = raw
        .split(_meaningSplit)
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .take(2)
        .toList();
    if (parts.isNotEmpty) return parts.join('、');
  }
  return '';
}

DictEntry? _parseEntry(String line) {
  final fields = line.split('\t');
  if (fields.length < 9) return null;
  final tagCodes = fields[4].split(' ').where((t) => t.isNotEmpty).toSet();
  final exchange = _parseExchange(fields[5]);
  return DictEntry(
    word: fields[1],
    phonetic: fields[2],
    senses: _parseSenses(fields[3]),
    tags: [
      for (final e in _tagLabels.entries)
        if (tagCodes.contains(e.key)) e.value,
    ],
    collins: int.tryParse(fields[6]) ?? 0,
    oxford3000: fields[7] == '1',
    rank: int.tryParse(fields[8]) ?? 0,
    forms: exchange,
  );
}

Map<String, String> _parseExchange(String exchange) {
  final byCode = <String, String>{};
  for (final item in exchange.split('/')) {
    final colon = item.indexOf(':');
    if (colon <= 0) continue;
    byCode[item.substring(0, colon)] = item.substring(colon + 1);
  }
  final forms = <String, String>{};
  for (final e in _formLabels.entries) {
    final value = byCode[e.key];
    if (value != null && value.isNotEmpty) {
      forms[e.value] = value;
    }
  }
  return forms;
}

List<DictSense> _parseSenses(String translation) {
  final senses = <DictSense>[];
  for (final raw in translation.split('\\n')) {
    var line = raw.trim();
    if (line.isEmpty) continue;
    var pos = '';
    final match = _posPrefix.firstMatch(line);
    if (match != null) {
      pos = match.group(1)!;
      if (pos == 'a.') pos = 'adj.';
      line = line.substring(match.end);
    }
    final meaning = line.trim();
    if (meaning.isEmpty) continue;
    senses.add(DictSense(pos: pos, meaning: meaning));
  }
  return senses;
}

List<String> _splitPipe(String raw) {
  if (raw.isEmpty) return const [];
  return raw.split('|').where((s) => s.isNotEmpty).toList();
}

DictExtras? _parseExtras(String line) {
  final fields = line.split('\t');
  if (fields.length < 11) return null;
  final variantRaw = fields[3];
  var variantType = '';
  var variantWord = '';
  final colon = variantRaw.indexOf(':');
  if (colon > 0 && colon < variantRaw.length - 1) {
    variantType = variantRaw.substring(0, colon);
    variantWord = variantRaw.substring(colon + 1);
  }

  final confusables = <DictConfusable>[];
  for (final item in _splitPipe(fields[4])) {
    final sep = item.indexOf(':');
    if (sep > 0) {
      confusables.add(
        DictConfusable(
          word: item.substring(0, sep),
          hint: item.substring(sep + 1),
        ),
      );
    } else {
      confusables.add(DictConfusable(word: item));
    }
  }

  DictExample? example;
  final exRaw = fields[9];
  if (exRaw.isNotEmpty) {
    final sep = exRaw.indexOf('||');
    if (sep > 0 && sep + 2 < exRaw.length) {
      example = DictExample(
        en: exRaw.substring(0, sep),
        zh: exRaw.substring(sep + 2),
      );
    }
  }

  var phrasalMeaning = '';
  var phrasalExample = '';
  final phrRaw = fields[10];
  if (phrRaw.isNotEmpty) {
    final sep = phrRaw.indexOf('||');
    if (sep >= 0) {
      phrasalMeaning = phrRaw.substring(0, sep);
      phrasalExample = phrRaw.substring(sep + 2);
    } else {
      phrasalMeaning = phrRaw;
    }
  }

  return DictExtras(
    countability: fields[1],
    cefr: fields[2],
    variantType: variantType,
    variantWord: variantWord,
    confusables: confusables,
    collocations: _splitPipe(fields[5]),
    synonyms: _splitPipe(fields[6]),
    antonyms: _splitPipe(fields[7]),
    family: _splitPipe(fields[8]),
    example: example,
    phrasalMeaning: phrasalMeaning,
    phrasalExample: phrasalExample,
  );
}

String _collapse(String text) {
  return text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
}

String _stripEdges(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && _edgePunctuation.contains(text[start])) {
    start++;
  }
  while (end > start && _edgePunctuation.contains(text[end - 1])) {
    end--;
  }
  return text.substring(start, end);
}

Uint8List _bytesOf(ByteData data) {
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

/// Line start offsets over a TSV byte buffer, sorted by the first field.
class _LineIndex {
  _LineIndex(this._bytes) : _starts = _buildStarts(_bytes);

  final Uint8List _bytes;
  final Int32List _starts;

  static Int32List _buildStarts(Uint8List bytes) {
    var count = 0;
    _forEachLine(bytes, (_) => count++);
    final starts = Int32List(count);
    var next = 0;
    _forEachLine(bytes, (start) => starts[next++] = start);
    return starts;
  }

  static void _forEachLine(Uint8List bytes, void Function(int start) onLine) {
    var pos = 0;
    while (pos < bytes.length) {
      final nl = bytes.indexOf(_newline, pos);
      final end = nl < 0 ? bytes.length : nl;
      if (end > pos) onLine(pos);
      pos = end + 1;
    }
  }

  /// Index of the first line whose key equals [key], or -1.
  int find(Uint8List key) {
    var lo = 0;
    var hi = _starts.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_compareKey(_starts[mid], key) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo < _starts.length && _compareKey(_starts[lo], key) == 0) {
      return lo;
    }
    return -1;
  }

  /// Compares the key of the line at [start] with [key] by unsigned bytes.
  int _compareKey(int start, Uint8List key) {
    var keyEnd = start;
    while (keyEnd < _bytes.length &&
        _bytes[keyEnd] != _tab &&
        _bytes[keyEnd] != _newline) {
      keyEnd++;
    }
    final keyLength = keyEnd - start;
    final shared = keyLength < key.length ? keyLength : key.length;
    for (var i = 0; i < shared; i++) {
      final diff = _bytes[start + i] - key[i];
      if (diff != 0) return diff;
    }
    return keyLength - key.length;
  }

  String lineAt(int index) {
    final start = _starts[index];
    var end = start;
    while (end < _bytes.length && _bytes[end] != _newline) {
      end++;
    }
    if (end > start && _bytes[end - 1] == _carriageReturn) end--;
    return utf8.decode(_bytes.sublist(start, end), allowMalformed: true);
  }
}
