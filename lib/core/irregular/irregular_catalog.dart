import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/irregular/irregular_models.dart';

/// The bundled verb set (built by tools/build_irregular_verbs.py), in review
/// order: CEFR level, then frequency. Add a set by adding its asset here and
/// in pubspec.yaml.
const kIrregularVerbsAsset = 'assets/irregular/irregular_verbs.json';

final _loadedByBundle = Expando<Future<List<IrregularVerb>>>('irregular verbs');

/// Loads the verb set. Never throws: a missing or broken file is logged and
/// the list is empty, so the page still opens. Loaded once per bundle.
Future<List<IrregularVerb>> loadIrregularVerbs({AssetBundle? bundle}) {
  final source = bundle ?? rootBundle;
  return _loadedByBundle[source] ??= _load(source);
}

Future<List<IrregularVerb>> _load(AssetBundle source) async {
  try {
    // Parsed off the UI isolate.
    return await compute(
      parseIrregularSetLenient,
      await source.loadString(kIrregularVerbsAsset),
    );
  } catch (e) {
    debugPrint('[irregular] skipping $kIrregularVerbsAsset: $e');
    return const [];
  }
}

/// The other verbs with the same pattern, in catalog order.
List<IrregularVerb> patternPeers(IrregularVerb verb, List<IrregularVerb> catalog) =>
    [
      for (final v in catalog)
        if (v.id != verb.id && v.pattern == verb.pattern) v,
    ];
