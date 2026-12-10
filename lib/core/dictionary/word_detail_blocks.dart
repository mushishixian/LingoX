/// The reorderable blocks of the word detail (`DictEntryView`), in their
/// default order, as (key, label) pairs. One entry per category: a block
/// merges its dictionary part and its AI part (e.g. 易混词 covers the
/// dictionary confusable line, the 易混词 groups and the AI confusables),
/// so AI and dictionary data are never separate settings entries. The
/// headword header (word, phonetic, speaker, inflection note) and the AI
/// action row stay fixed; everything between them is one of these blocks
/// and can be rearranged by dragging in 设置 → 卡片设置
/// (`AppSettings.wordDetailOrder`).
const List<(String, String)> kWordDetailBlocks = [
  ('pills', '标签'),
  ('senses', '释义'),
  ('confusables', '易混词'),
  ('forms', '词形'),
  ('collocations', '搭配'),
  ('synonyms', '近义'),
  ('antonyms', '反义'),
  ('family', '词族'),
  ('examples', '例句'),
  ('phrases', '短语'),
  ('irregular', '不规则动词'),
  ('mnemonics', 'AI 助记'),
];

/// Block keys whose rows render inside the shared soft extra panel when they
/// appear consecutively in the order （词形/搭配/近义/反义/词族）.
const Set<String> kWordDetailExtraRowKeys = {
  'forms',
  'collocations',
  'synonyms',
  'antonyms',
  'family',
};

/// Pre-merge saved keys (AI blocks used to be separate settings entries)
/// mapped onto their merged category block.
const Map<String, String> _legacyBlockAliases = {
  'confusableGroups': 'confusables',
  'aiSenses': 'senses',
  'aiExamples': 'examples',
  'aiRelated': 'collocations',
  'aiConfusables': 'confusables',
  'aiPhrases': 'phrases',
  'aiIrregular': 'irregular',
  'aiMnemonics': 'mnemonics',
};

/// The default block order (see [kWordDetailBlocks]).
List<String> get kDefaultWordDetailOrder => [
  for (final (key, _) in kWordDetailBlocks) key,
];

/// Display label for a (possibly legacy) block [key]; the key itself when
/// unknown.
String wordDetailBlockLabel(String key) {
  final resolved = _legacyBlockAliases[key] ?? key;
  for (final (k, label) in kWordDetailBlocks) {
    if (k == resolved) return label;
  }
  return key;
}

/// Resolves a saved order against the known blocks: known keys (legacy AI
/// keys mapped to their merged block) in saved order first (duplicates
/// dropped), then any missing blocks in default order appended.
/// Null/empty saved order means the default order.
List<String> resolveWordDetailOrder(List<String>? saved) {
  final known = {for (final (key, _) in kWordDetailBlocks) key};
  final seen = <String>{};
  final out = <String>[];
  for (final raw in saved ?? const <String>[]) {
    final key = _legacyBlockAliases[raw] ?? raw;
    if (known.contains(key) && seen.add(key)) out.add(key);
  }
  for (final (key, _) in kWordDetailBlocks) {
    if (seen.add(key)) out.add(key);
  }
  return out;
}
