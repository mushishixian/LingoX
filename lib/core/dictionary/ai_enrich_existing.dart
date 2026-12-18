import 'offline_dictionary.dart';

/// The AI完善 categories, in display order. AI完善 only fills the ones the
/// dictionary entry does not already provide (see [missingAiEnrichCategories]).
const List<String> kAiEnrichCategories = [
  'phonetic',
  'senses',
  'examples',
  'collocations',
  'synonyms',
  'antonyms',
  'family',
  'decomposition',
  'confusables',
  'phrases',
  'irregular',
];

String _norm(String s) =>
    s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// What the dictionary already provides for [entry], keyed by the AI完善
/// category names and shaped like the AI reply, so it can go into the AI
/// prompt as the no-repeat list. Only non-empty categories are present.
Map<String, dynamic> aiEnrichExistingContext(DictEntry? entry) {
  if (entry == null) return const {};
  final out = <String, dynamic>{};
  final extras = entry.extras;
  final resources = entry.resources;

  if (entry.phonetic.trim().isNotEmpty) out['phonetic'] = entry.phonetic;
  if (entry.senses.isNotEmpty) {
    out['senses'] = [
      for (final s in entry.senses.take(5))
        {'pos': s.pos, 'meaning': s.meaning},
    ];
  }
  final exampleEns = <String>[
    for (final e in (extras?.examples ?? const <DictExample>[]).take(2)) e.en,
    if (extras != null && extras.phrasalExample.isNotEmpty)
      extras.phrasalExample,
  ];
  if (exampleEns.isNotEmpty) out['examples'] = exampleEns;
  if (extras != null && extras.collocations.isNotEmpty) {
    out['collocations'] = extras.collocations;
  }
  if (extras != null && extras.synonyms.isNotEmpty) {
    out['synonyms'] = extras.synonyms;
  }
  if (extras != null && extras.antonyms.isNotEmpty) {
    out['antonyms'] = extras.antonyms;
  }
  if (extras != null && extras.family.isNotEmpty) {
    out['family'] = extras.family;
  }
  final confusableWords = <String>{
    for (final c in extras?.confusables ?? const <DictConfusable>[]) c.word,
    for (final g in resources.confusableGroups) ...g.others,
  };
  if (confusableWords.isNotEmpty) {
    out['confusables'] = confusableWords.toList();
  }
  if (resources.phrases.isNotEmpty) {
    out['phrases'] = [for (final p in resources.phrases) p.phrase];
  }
  final irregular = _existingIrregular(entry);
  if (irregular != null) out['irregular'] = irregular;
  return out;
}

Map<String, dynamic>? _existingIrregular(DictEntry entry) {
  final fromResources = entry.resources.irregular;
  if (fromResources != null &&
      (fromResources.pastForms.isNotEmpty ||
          fromResources.participleForms.isNotEmpty)) {
    return {
      'past': fromResources.pastForms,
      'participle': fromResources.participleForms,
    };
  }
  final past = entry.forms['过去式'];
  final participle = entry.forms['过去分词'];
  if ((past?.isNotEmpty ?? false) || (participle?.isNotEmpty ?? false)) {
    return {
      'past': [if (past != null && past.isNotEmpty) past],
      'participle': [
        if (participle != null && participle.isNotEmpty) participle,
      ],
    };
  }
  return null;
}

/// The AI完善 categories [entry] does not provide yet. When this is empty the
/// dictionary detail is already complete and AI完善 should not run at all.
List<String> missingAiEnrichCategories(DictEntry? entry) {
  if (entry == null) return List.of(kAiEnrichCategories);
  final present = aiEnrichExistingContext(entry).keys.toSet();
  return [
    for (final c in kAiEnrichCategories)
      if (!present.contains(c)) c,
  ];
}

/// Drops every part of an AI完善 [enrich] map that the dictionary entry
/// already shows, so generated AI info never duplicates the dictionary part
/// of the detail:
///
/// * phonetic / senses / irregular are all-or-nothing per category (the
///   dictionary either has the category or not);
/// * the list categories (collocations, synonyms, antonyms, family,
///   confusables, phrases, examples) are filtered item by item, keeping only
///   entries the dictionary does not already list (for family/confusables/
///   synonyms/antonyms the headword itself is dropped too).
///
/// With no [entry] (dictionary miss) the map is returned unchanged.
Map<String, dynamic> pruneAiEnrichAgainstEntry(
  Map<String, dynamic> enrich,
  DictEntry? entry, {
  bool replaceExamples = false,
}) {
  if (entry == null || enrich.isEmpty) return enrich;
  final existing = aiEnrichExistingContext(entry);
  bool has(String key) => existing.containsKey(key);

  Set<String> existingWords(String key) {
    final v = existing[key];
    if (v is! List) return const {};
    return {for (final e in v) _norm(e.toString())};
  }

  final headword = _norm(entry.word);
  final out = <String, dynamic>{};

  final phonetic = enrich['phonetic']?.toString().trim() ?? '';
  if (!has('phonetic') && phonetic.isNotEmpty) out['phonetic'] = phonetic;

  if (!has('senses') && enrich['senses'] is List) {
    final senses = enrich['senses'] as List;
    if (senses.isNotEmpty) out['senses'] = senses;
  }

  if (enrich['examples'] is List) {
    final seen = existingWords('examples');
    final kept = <dynamic>[];
    for (final e in enrich['examples'] as List) {
      if (kept.length >= 2) break;
      if (e is! Map) continue;
      // Forced-example regeneration (spelling practice) explicitly replaces
      // the examples even when the dictionary/store already has some.
      if (replaceExamples || !seen.contains(_norm(e['en']?.toString() ?? ''))) {
        kept.add(e);
      }
    }
    if (kept.isNotEmpty) out['examples'] = kept;
  }

  void putFilteredStrings(String key, {bool dropHeadword = false}) {
    final v = enrich[key];
    if (v is! List) return;
    final seen = existingWords(key);
    final kept = [
      for (final e in v)
        if (!seen.contains(_norm(e.toString())) &&
            !(dropHeadword && _norm(e.toString()) == headword))
          e,
    ];
    if (kept.isNotEmpty) out[key] = kept;
  }

  putFilteredStrings('collocations');
  putFilteredStrings('synonyms', dropHeadword: true);
  putFilteredStrings('antonyms', dropHeadword: true);
  putFilteredStrings('family', dropHeadword: true);

  if (enrich['confusables'] is List) {
    final seen = existingWords('confusables');
    final kept = [
      for (final e in enrich['confusables'] as List)
        if (e is Map &&
            !seen.contains(_norm(e['word']?.toString() ?? '')) &&
            _norm(e['word']?.toString() ?? '') != headword)
          e,
    ];
    if (kept.isNotEmpty) out['confusables'] = kept;
  }

  if (enrich['phrases'] is List) {
    final seen = existingWords('phrases');
    final kept = [
      for (final e in enrich['phrases'] as List)
        if (e is Map && !seen.contains(_norm(e['phrase']?.toString() ?? ''))) e,
    ];
    if (kept.isNotEmpty) out['phrases'] = kept;
  }

  // Decomposition (word breakdown): the dictionary never provides it, so
  // a valid AI breakdown always passes through.
  final decomposition = enrich['decomposition'];
  if (decomposition is Map) {
    final parts = decomposition['parts'];
    if (parts is List &&
        parts.any(
          (p) => p is Map && (p['text']?.toString().trim().isNotEmpty ?? false),
        )) {
      out['decomposition'] = decomposition;
    }
  }

  if (!has('irregular') && enrich['irregular'] is Map) {
    out['irregular'] = enrich['irregular'];
  }

  return out;
}
