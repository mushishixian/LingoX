import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/phrases/phrase_models.dart';

/// The bundled phrase sets, in merge order. An id that appears in an earlier
/// set wins. A set that is missing (the data is generated separately) or
/// broken is logged and skipped. Add a set by adding its asset here and in
/// pubspec.yaml.
const kPhraseSetAssets = <String>[
  'assets/phrases/phrasal_verbs.json',
  'assets/phrases/oxford_phrases.json',
];

/// Parses one set. Throws [FormatException] when the file is not a set.
/// Items that fail are logged and skipped (see the format at the top of
/// phrase_models.dart).
List<PhraseItem> parsePhraseSetLenient(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map) throw const FormatException('set must be an object');
  final source = decoded['source'] is String
      ? decoded['source'] as String
      : 'custom';
  final items = decoded['items'];
  if (items is! List) throw const FormatException('"items" must be a list');
  final out = <PhraseItem>[];
  for (final raw in items) {
    try {
      if (raw is! Map) throw const FormatException('item must be an object');
      out.add(
        PhraseItem.fromJson(
          Map<String, dynamic>.from(raw),
          defaultSource: source,
        ),
      );
    } catch (e) {
      debugPrint('[phrases] skipping item: $e');
    }
  }
  return out;
}

final _loadedByBundle = Expando<Future<List<PhraseItem>>>('phrase items');

/// Loads every set in [kPhraseSetAssets] and orders them for review (see
/// [interleavePhraseOrder]). Never throws: a missing or broken set is logged
/// and skipped, so the page still opens with the others. Loaded once per
/// bundle (the assets do not change while the app runs).
Future<List<PhraseItem>> loadPhraseItems({AssetBundle? bundle}) {
  final source = bundle ?? rootBundle;
  return _loadedByBundle[source] ??= _loadPhraseItems(source);
}

Future<List<PhraseItem>> _loadPhraseItems(AssetBundle source) async {
  final seen = <String>{};
  final out = <PhraseItem>[];
  for (final asset in kPhraseSetAssets) {
    final List<PhraseItem> items;
    try {
      // Parsed off the UI isolate: a set can be several MB.
      items = await compute(
        parsePhraseSetLenient,
        await source.loadString(asset),
      );
    } catch (e) {
      debugPrint('[phrases] skipping $asset: $e');
      continue;
    }
    for (final item in items) {
      if (seen.add(item.id)) out.add(item);
    }
  }
  return interleavePhraseOrder(out);
}

/// The phrases that [item] lists as related and that the catalog has (by id
/// or by phrase text), without the item itself.
List<PhraseItem> relatedPhrases(PhraseItem item, List<PhraseItem> items) {
  final byId = {for (final i in items) i.id: i};
  final byPhrase = {for (final i in items) i.phrase: i};
  return [
    for (final r in item.related)
      if ((byId[r] ?? byPhrase[r]) case final found?)
        if (found.id != item.id) found,
  ];
}

/// The order new phrases are introduced in: phrasal verbs by rank and
/// Oxford phrases by level (A1 first, unknown last), taken in turns so that
/// both kinds mix.
List<PhraseItem> interleavePhraseOrder(List<PhraseItem> items) {
  const levels = ['A1', 'A2', 'B1', 'B2', 'C1'];
  int levelRank(String level) {
    final i = levels.indexOf(level);
    return i == -1 ? levels.length : i;
  }

  final verbs = [
    for (final i in items)
      if (i.isPhrasal) i,
  ]..sort((a, b) => a.rank.compareTo(b.rank));
  final phrases =
      [
        for (final i in items)
          if (!i.isPhrasal) i,
      ]..sort((a, b) {
        final byLevel = levelRank(a.level).compareTo(levelRank(b.level));
        return byLevel != 0 ? byLevel : a.rank.compareTo(b.rank);
      });
  final out = <PhraseItem>[];
  for (var i = 0; i < verbs.length || i < phrases.length; i++) {
    if (i < verbs.length) out.add(verbs[i]);
    if (i < phrases.length) out.add(phrases[i]);
  }
  return out;
}
