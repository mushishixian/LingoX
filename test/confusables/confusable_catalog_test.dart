import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/confusables/confusable_catalog.dart';

/// Serves the given assets; any other key is missing (throws).
class _FakeBundle extends AssetBundle {
  _FakeBundle(this.files);

  final Map<String, String> files;

  @override
  Future<ByteData> load(String key) async {
    throw FlutterError('missing asset: $key');
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final v = files[key];
    if (v == null) throw FlutterError('missing asset: $key');
    return v;
  }
}

Map<String, Object> _g(String id, List<String> words) => {
  'id': id,
  'words': [
    for (final w in words)
      {
        'word': w,
        'pos': 'n.',
        'meaningZh': '义$w',
        'example': '$w example',
        'exampleZh': '例$w',
      },
  ],
  'quizzes': <Object>[],
};

String _set(List<Map<String, Object>> groups) =>
    jsonEncode({'source': 'custom', 'groups': groups});

void main() {
  final starter = File('assets/confusables/starter.json').readAsStringSync();
  final starterGroups = parseConfusableSet(starter);

  test('the language tool asset is listed after starter', () {
    expect(kConfusableSetAssets, [
      'assets/confusables/starter.json',
      'assets/confusables/languagetool.json',
      'assets/confusables/lexkite.json',
    ]);
  });

  test('a missing asset is skipped and the starter set still loads', () async {
    final loaded = await loadConfusableGroups(
      bundle: _FakeBundle({'assets/confusables/starter.json': starter}),
    );
    expect(loaded.length, greaterThanOrEqualTo(20));
    expect(loaded.first.id, starterGroups.first.id);
  });

  test(
    'a duplicate id and a duplicate word set are dropped, starter wins',
    () async {
      final first = starterGroups.first;
      final reversedUpper = [
        for (final w in first.wordStrings.reversed) w.toUpperCase(),
      ];
      final lt = _set([
        _g(first.id, ['zz1', 'zz2']),
        _g('lt-same-words', reversedUpper),
        _g('lt-new', ['alpha', 'beta']),
      ]);
      final loaded = await loadConfusableGroups(
        bundle: _FakeBundle({
          'assets/confusables/starter.json': starter,
          'assets/confusables/languagetool.json': lt,
        }),
      );
      final byId = {for (final g in loaded) g.id: g};
      expect(byId[first.id]!.title, first.title);
      expect(byId.containsKey('lt-same-words'), isFalse);
      expect(byId.containsKey('lt-new'), isTrue);
      expect(loaded.where((g) => g.id == first.id).length, 1);
    },
  );

  test('a bad group inside a set is skipped while good ones load', () async {
    final lt = _set([
      _g('lt-bad', ['only-one']),
      _g('lt-good', ['alpha', 'beta']),
    ]);
    final loaded = await loadConfusableGroups(
      bundle: _FakeBundle({'assets/confusables/languagetool.json': lt}),
    );
    expect(loaded.map((g) => g.id), ['lt-good']);
    expect(loaded.single.source, 'custom');
  });

  test('a group with empty quizzes is valid', () {
    final groups = parseConfusableSet(
      _set([
        _g('lt-meaning', ['x', 'y']),
      ]),
    );
    expect(groups.single.quizzes, isEmpty);
    expect(groups.single.tip, isNull);
  });

  test('the strict parser still throws on a bad group', () {
    expect(
      () => parseConfusableSet(
        _set([
          _g('lt-bad', ['only-one']),
        ]),
      ),
      throwsFormatException,
    );
  });
}
