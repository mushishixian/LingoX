import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/models/confusable_models.dart';

/// The bundled content sets, in merge order. A group id, or a word set, that
/// appears in an earlier set wins; later duplicates are dropped. Add a set by
/// adding its asset here (and in pubspec.yaml).
const kConfusableSetAssets = <String>[
  'assets/confusables/starter.json',
  'assets/confusables/languagetool.json',
  'assets/confusables/lexkite.json',
];

/// Parses one set (the JSON format is documented in
/// lib/core/models/confusable_models.dart). Throws [FormatException] when the
/// file or any group in it is invalid.
List<ConfusableGroup> parseConfusableSet(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map) throw const FormatException('set must be an object');
  final source = decoded['source'] is String
      ? decoded['source'] as String
      : 'custom';
  final groups = decoded['groups'];
  if (groups is! List) throw const FormatException('"groups" must be a list');
  return [
    for (final g in groups)
      ConfusableGroup.fromJson(
        Map<String, dynamic>.from(g as Map),
        defaultSource: source,
      ),
  ];
}

/// Like [parseConfusableSet], but a group that fails to parse is logged and
/// skipped, so one bad generated group does not drop the whole set. Still
/// throws when the file itself is not a set.
List<ConfusableGroup> parseConfusableSetLenient(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map) throw const FormatException('set must be an object');
  final source = decoded['source'] is String
      ? decoded['source'] as String
      : 'custom';
  final groups = decoded['groups'];
  if (groups is! List) throw const FormatException('"groups" must be a list');
  final out = <ConfusableGroup>[];
  for (final g in groups) {
    try {
      out.add(
        ConfusableGroup.fromJson(
          Map<String, dynamic>.from(g as Map),
          defaultSource: source,
        ),
      );
    } catch (e) {
      debugPrint('[confusables] skipping group: $e');
    }
  }
  return out;
}

/// The word-set key of a group: sorted lowercase words joined with `|`.
/// Two groups with the same key teach the same words, whatever their id.
String confusableWordSetKey(ConfusableGroup g) =>
    (g.wordStrings.map((w) => w.toLowerCase()).toList()..sort()).join('|');

/// Loads every set in [kConfusableSetAssets]. A set that is missing or fails
/// to parse is logged and skipped, so one bad file never empties the page.
/// Duplicates by id or by word set are dropped (the earlier set wins).
Future<List<ConfusableGroup>> loadConfusableGroups({
  AssetBundle? bundle,
}) async {
  final source = bundle ?? rootBundle;
  final seenIds = <String>{};
  final seenWordSets = <String>{};
  final out = <ConfusableGroup>[];
  for (final asset in kConfusableSetAssets) {
    final List<ConfusableGroup> groups;
    try {
      final raw = await source.loadString(asset);
      groups = parseConfusableSetLenient(raw);
    } catch (e) {
      debugPrint('[confusables] skipping $asset: $e');
      continue;
    }
    for (final g in groups) {
      if (!seenIds.contains(g.id) &&
          seenWordSets.add(confusableWordSetKey(g))) {
        seenIds.add(g.id);
        out.add(g);
      }
    }
  }
  return out;
}
