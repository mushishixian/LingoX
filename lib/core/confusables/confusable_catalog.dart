import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/models/confusable_models.dart';

/// The bundled content sets, in merge order. A group id that appears in an
/// earlier set wins; later duplicates are dropped. Add a set by adding its
/// asset here (and in pubspec.yaml).
const kConfusableSetAssets = <String>['assets/confusables/starter.json'];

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

/// Loads every set in [kConfusableSetAssets]. A set that fails to load is
/// logged and skipped, so one bad file never empties the page.
Future<List<ConfusableGroup>> loadConfusableGroups({
  AssetBundle? bundle,
}) async {
  final source = bundle ?? rootBundle;
  final seen = <String>{};
  final out = <ConfusableGroup>[];
  for (final asset in kConfusableSetAssets) {
    try {
      final raw = await source.loadString(asset);
      for (final g in parseConfusableSet(raw)) {
        if (seen.add(g.id)) out.add(g);
      }
    } catch (e) {
      debugPrint('[confusables] skipping $asset: $e');
    }
  }
  return out;
}
