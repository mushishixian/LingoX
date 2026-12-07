// Fixtures for the 不规则动词 tests: a small verb set (fixtures/
// irregular_verbs.json, with one broken item that the parser must drop) and
// an asset bundle that serves it under the real asset key.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:lingox/core/irregular/irregular_catalog.dart';
import 'package:lingox/core/irregular/irregular_models.dart';

const _fixtureFile = 'test/irregular/fixtures/irregular_verbs.json';

String fixtureRaw() => File(_fixtureFile).readAsStringSync();

/// The fixture verbs as the app parses them (the broken item is dropped).
List<IrregularVerb> fixtureVerbs() => parseIrregularSetLenient(fixtureRaw());

/// Serves the fixture set under the verb set's asset key; every other key
/// comes from the real bundle.
class FixtureIrregularBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) => rootBundle.load(key);

  @override
  Future<String> loadString(String key, {bool cache = true}) {
    if (key == kIrregularVerbsAsset) return Future.value(fixtureRaw());
    return rootBundle.loadString(key, cache: cache);
  }
}
