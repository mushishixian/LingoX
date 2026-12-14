import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'offline_dictionary.dart';

/// On-device store for user/AI-generated dictionary examples.
///
/// Persisted as `dict_examples.json` with shape
/// `{"version":1,"words":{"<key>":[{"en":"...","zh":"..."}]}}` where
/// `<key>` is the word trimmed and lower-cased. Reads never throw: a
/// missing or corrupt file gives an empty store.
class DictExampleStore {
  DictExampleStore.atPath(String path) : _path = path;

  DictExampleStore._default();

  static DictExampleStore? _instance;

  /// Lazily created singleton using the default file location.
  static DictExampleStore get instance =>
      _instance ??= DictExampleStore._default();

  /// Test seam: replaces the shared singleton.
  @visibleForTesting
  static set instance(DictExampleStore value) => _instance = value;

  String? _path;
  Future<String>? _pathFuture;

  final Map<String, List<DictExample>> _words = {};
  DateTime? _lastModified;

  static String _key(String w) => w.trim().toLowerCase();

  static String _dedupeKey(DictExample e) => e.en.trim().toLowerCase();

  Future<String> _resolvePath() {
    final existing = _path;
    if (existing != null) return Future.value(existing);
    final pending = _pathFuture;
    if (pending != null) return pending;
    final future = _resolvePathUncached();
    _pathFuture = future;
    return future;
  }

  Future<String> _resolvePathUncached() async {
    try {
      final String resolved;
      if (Platform.isAndroid || Platform.isIOS) {
        final dir = await getApplicationSupportDirectory();
        resolved = p.join(dir.path, 'dict_examples.json');
      } else {
        final home =
            Platform.environment['USERPROFILE'] ??
            Platform.environment['HOME'] ??
            Directory.systemTemp.path;
        resolved = p.join(home, '.lingox', 'dict_examples.json');
      }
      _path = resolved;
      return resolved;
    } catch (_) {
      final fallback = p.join(Directory.systemTemp.path, 'dict_examples.json');
      _path = fallback;
      return fallback;
    }
  }

  /// Reads the store file at [path]. Never throws; a missing or corrupt
  /// file gives an empty map.
  (Map<String, List<DictExample>>, DateTime?) _readFromDisk(String path) {
    DateTime? mtime;
    try {
      final file = File(path);
      try {
        mtime = file.statSync().modified;
      } catch (_) {
        mtime = null;
      }
      if (!file.existsSync()) {
        return (<String, List<DictExample>>{}, null);
      }
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) {
        return (<String, List<DictExample>>{}, mtime);
      }
      final wordsRaw = decoded['words'];
      if (wordsRaw is! Map) {
        return (<String, List<DictExample>>{}, mtime);
      }
      final result = <String, List<DictExample>>{};
      for (final entry in wordsRaw.entries) {
        final rawKey = entry.key;
        if (rawKey is! String) continue;
        final value = entry.value;
        if (value is! List) continue;
        final examples = <DictExample>[];
        for (final item in value) {
          if (item is! Map) continue;
          final en = item['en'];
          final zh = item['zh'];
          if (en is! String || zh is! String) continue;
          if (en.trim().isEmpty || zh.trim().isEmpty) continue;
          examples.add(DictExample(en: en, zh: zh, ai: true));
        }
        if (examples.isNotEmpty) {
          _mergeIntoList(result, _key(rawKey), examples);
        }
      }
      return (result, mtime);
    } catch (_) {
      return (<String, List<DictExample>>{}, mtime);
    }
  }

  static void _mergeIntoList(
    Map<String, List<DictExample>> target,
    String key,
    Iterable<DictExample> examples,
  ) {
    final k = _key(key);
    if (k.isEmpty) return;
    final list = target.putIfAbsent(k, () => <DictExample>[]);
    final seen = <String>{for (final e in list) _dedupeKey(e)};
    for (final e in examples) {
      if (e.en.trim().isEmpty || e.zh.trim().isEmpty) continue;
      if (seen.add(_dedupeKey(e))) {
        list.add(DictExample(en: e.en, zh: e.zh, ai: true));
      }
    }
    if (list.isEmpty) target.remove(k);
  }

  static void _mergeInto(
    Map<String, List<DictExample>> target,
    Map<String, List<DictExample>> source,
  ) {
    for (final entry in source.entries) {
      _mergeIntoList(target, entry.key, entry.value);
    }
  }

  /// Reads the file into memory. A missing or corrupt file gives an empty
  /// store. Never throws.
  Future<void> load() async {
    try {
      final path = await _resolvePath();
      final (map, mtime) = _readFromDisk(path);
      _words
        ..clear()
        ..addAll(map);
      _lastModified = mtime;
    } catch (_) {
      // Keep whatever is already in memory.
    }
  }

  /// Stored examples for [word] (key is trimmed/lower-cased). Returned
  /// examples have `ai: true`. Picks up external file changes.
  List<DictExample> examplesFor(String word) {
    final path = _path;
    if (path != null) {
      try {
        final mt = File(path).statSync().modified;
        if (_lastModified == null || mt != _lastModified) {
          final (map, mtime) = _readFromDisk(path);
          _words
            ..clear()
            ..addAll(map);
          _lastModified = mtime;
        }
      } catch (_) {}
    }
    final list = _words[_key(word)];
    if (list == null || list.isEmpty) return const [];
    return List.unmodifiable([
      for (final e in list) DictExample(en: e.en, zh: e.zh, ai: true),
    ]);
  }

  /// Merges [examples] for [word] (deduped by lower-cased English),
  /// updates memory, and persists to disk. Never throws; a failed write
  /// keeps the in-memory data.
  Future<void> add(String word, List<DictExample> examples) =>
      addMany({word: examples});

  /// Like [add] for many words at once, with a single disk write.
  Future<void> addMany(Map<String, List<DictExample>> byWord) async {
    try {
      String? path;
      try {
        path = await _resolvePath();
      } catch (_) {
        path = _path;
      }

      final merged = <String, List<DictExample>>{};
      if (path != null) {
        try {
          final (diskMap, _) = _readFromDisk(path);
          _mergeInto(merged, diskMap);
        } catch (_) {}
      }
      _mergeInto(merged, _words);
      for (final entry in byWord.entries) {
        final normalized = <DictExample>[
          for (final e in entry.value)
            if (e.en.trim().isNotEmpty && e.zh.trim().isNotEmpty)
              DictExample(en: e.en, zh: e.zh, ai: true),
        ];
        if (normalized.isNotEmpty) _mergeIntoList(merged, entry.key, normalized);
      }
      _words
        ..clear()
        ..addAll(merged);

      if (path == null) return;
      try {
        final file = File(path);
        file.parent.createSync(recursive: true);
        final tmp = File('$path.tmp');
        tmp.writeAsStringSync(
          jsonEncode({
            'version': 1,
            'words': {
              for (final entry in _words.entries)
                entry.key: [
                  for (final e in entry.value) {'en': e.en, 'zh': e.zh},
                ],
            },
          }),
          flush: true,
        );
        tmp.renameSync(path);
        try {
          _lastModified = file.statSync().modified;
        } catch (_) {
          _lastModified = null;
        }
      } catch (_) {}
    } catch (_) {}
  }
}
