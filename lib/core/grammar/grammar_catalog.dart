import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/grammar/grammar_models.dart';

/// The bundled grammar set (built by tools/). Add a set by adding its asset
/// here and in pubspec.yaml.
const kGrammarAsset = 'assets/grammar/grammar.json';

final _loadedByBundle = Expando<Future<GrammarCatalog>>('grammar catalog');

/// Loads the grammar set. Never throws: a missing or broken file is logged and
/// the catalog is empty, so the page still opens. Loaded once per bundle.
Future<GrammarCatalog> loadGrammarCatalog({AssetBundle? bundle}) {
  final source = bundle ?? rootBundle;
  return _loadedByBundle[source] ??= _load(source);
}

Future<GrammarCatalog> _load(AssetBundle source) async {
  try {
    // Parsed off the UI isolate.
    return await compute(
      parseGrammarSetLenient,
      await source.loadString(kGrammarAsset),
    );
  } catch (e) {
    debugPrint('[grammar] skipping $kGrammarAsset: $e');
    return GrammarCatalog.empty;
  }
}
