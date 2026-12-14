import 'package:flutter/foundation.dart';

import 'offline_dictionary.dart';

/// In-memory-only example store for platforms without dart:io.
///
/// Same public API as dict_example_store_io.dart; [path] is stored but
/// unused and nothing is persisted.
class DictExampleStore {
  DictExampleStore.atPath(String path) : _path = path;

  DictExampleStore._default() : _path = null;

  static DictExampleStore? _instance;

  /// Lazily created singleton.
  static DictExampleStore get instance =>
      _instance ??= DictExampleStore._default();

  /// Test seam: replaces the shared singleton.
  @visibleForTesting
  static set instance(DictExampleStore value) => _instance = value;

  final String? _path;

  final Map<String, List<DictExample>> _words = {};

  static String _key(String w) => w.trim().toLowerCase();

  static String _dedupeKey(DictExample e) => e.en.trim().toLowerCase();

  /// No-op: memory is already the store on this platform. Never throws.
  Future<void> load() async {
    // The path is kept for API symmetry but unused without dart:io.
    if (_path == null) return;
  }

  /// Stored examples for [word] (key is trimmed/lower-cased). Returned
  /// examples have `ai: true`.
  List<DictExample> examplesFor(String word) {
    final list = _words[_key(word)];
    if (list == null || list.isEmpty) return const [];
    return List.unmodifiable([
      for (final e in list) DictExample(en: e.en, zh: e.zh, ai: true),
    ]);
  }

  /// Merges [examples] for [word] (deduped by lower-cased English) into
  /// memory. Never throws.
  Future<void> add(String word, List<DictExample> examples) =>
      addMany({word: examples});

  /// Like [add] for many words at once.
  Future<void> addMany(Map<String, List<DictExample>> byWord) async {
    try {
      for (final entry in byWord.entries) {
        final key = _key(entry.key);
        if (key.isEmpty) continue;
        final list = _words.putIfAbsent(key, () => <DictExample>[]);
        final seen = <String>{for (final e in list) _dedupeKey(e)};
        for (final e in entry.value) {
          if (e.en.trim().isEmpty || e.zh.trim().isEmpty) continue;
          if (seen.add(_dedupeKey(e))) {
            list.add(DictExample(en: e.en, zh: e.zh, ai: true));
          }
        }
        if (list.isEmpty) _words.remove(key);
      }
    } catch (_) {}
  }
}
