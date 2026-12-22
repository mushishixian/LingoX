import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The app's local data as the repository sees it, independent of where it
/// is kept (SQLite file, the old JSON file, or browser localStorage).
///
/// Collections are lists of JSON objects, each with a unique `id`, kept in
/// the order the repository holds them.
abstract final class LocalCollection {
  static const sessions = 'sessions';
  static const messages = 'messages';
  static const translations = 'translations';
  static const translationPrompts = 'translation_prompts';
  static const aiQueries = 'ai_queries';
  static const vocab = 'vocab';
  static const cards = 'cards';
  static const confusableProgress = 'confusable_progress';
  static const phraseProgress = 'phrase_progress';
  static const irregularProgress = 'irregular_progress';
  static const grammarProgress = 'grammar_progress';
  static const maimemoSticking = 'maimemo_sticking';
  static const maimemoParked = 'maimemo_parked';

  /// Legacy combined AI word info collection (migrated on load into the
  /// three per-kind collections below).
  static const wordAiInfo = 'word_ai_info';
  static const wordAiEnrich = 'word_ai_enrich';
  static const wordAiMnemonic = 'word_ai_mnemonic';
  static const wordAiSupplement = 'word_ai_supplement';
  static const maimemoSessions = 'maimemo_sessions';

  static const all = <String>[
    sessions,
    messages,
    translations,
    translationPrompts,
    aiQueries,
    vocab,
    cards,
    confusableProgress,
    phraseProgress,
    irregularProgress,
    grammarProgress,
    maimemoSticking,
    maimemoParked,
    wordAiInfo,
    wordAiEnrich,
    wordAiMnemonic,
    wordAiSupplement,
    maimemoSessions,
  ];

  /// The kv key the JSON file (and web localStorage) stores a collection under.
  static String kvKey(String collection) => 'lingox_${collection}_v1';
}

/// kv keys of the JSON file format (also the web localStorage keys).
const kLocalStateSettingsKey = 'lingox_settings_v1';
const kLocalStateNextIdKey = 'lingox_next_id_v1';
const kLocalStateAnkiDeletionsKey = 'lingox_anki_deletions_v1';
const kLocalStateSyncMetaKey = 'lingox_sync_meta_v1';

/// Every kv key the JSON format can hold.
final List<String> kLocalStateKvKeys = [
  kLocalStateNextIdKey,
  kLocalStateSettingsKey,
  for (final c in LocalCollection.all) LocalCollection.kvKey(c),
  kLocalStateAnkiDeletionsKey,
  kLocalStateSyncMetaKey,
];

/// Everything the repository persists. Parts that were never written are
/// null or empty.
class LocalSnapshot {
  const LocalSnapshot({
    this.settings,
    this.nextId,
    this.collections = const {},
    this.ankiDeletions = const [],
    this.deviceId = '',
    this.lastRemoteCursor = '',
    this.entityKeys = const {},
    this.entityUpdatedAt = const {},
    this.tombstones = const {},
    this.syncedVersions = const {},
  });

  static const empty = LocalSnapshot();

  /// `AppSettings.toJson()`.
  final Map<String, dynamic>? settings;
  final int? nextId;

  /// Rows per [LocalCollection] name, each row a JSON object with an `id`.
  final Map<String, List<Map<String, dynamic>>> collections;
  final List<int> ankiDeletions;

  // Sync metadata (the repository's `_entityKeys` and friends).
  final String deviceId;
  final String lastRemoteCursor;
  final Map<String, String> entityKeys;
  final Map<String, String> entityUpdatedAt;
  final Map<String, String> tombstones;
  final Map<String, String> syncedVersions;

  List<Map<String, dynamic>> rows(String collection) =>
      collections[collection] ?? const [];

  int get rowCount =>
      collections.values.fold(0, (sum, rows) => sum + rows.length);
}

/// Storage backend for [LocalSnapshot]. Implementations keep the previous
/// state if a write fails.
abstract class LocalStore {
  /// The stored state. Unreadable parts come back empty; this never throws
  /// for bad data.
  LocalSnapshot loadSnapshot();

  /// Makes [snapshot] the stored state. Throws if the write fails.
  void writeSnapshot(LocalSnapshot snapshot);

  /// Like [writeSnapshot], but a failure is only logged, so a save from the
  /// UI never crashes. The next save writes the change again.
  void saveSnapshot(LocalSnapshot snapshot) {
    try {
      writeSnapshot(snapshot);
    } catch (e) {
      debugPrint('[storage] save failed: $e');
    }
  }

  /// Persists only [rows] of [collection] (upserts keyed by `id`) plus the
  /// given sync-meta entries, without diffing a full snapshot — the fast
  /// path for one-row writes on the answer path. [tombstoneRemovals] drop
  /// those keys from the tombstones map. Returns false when the backend
  /// does not support incremental writes; callers then fall back to
  /// [saveSnapshot].
  bool writeRowsIncremental({
    required String collection,
    required List<Map<String, dynamic>> rows,
    Map<String, String> entityKeys = const {},
    Map<String, String> entityUpdatedAt = const {},
    Set<String> tombstoneRemovals = const {},
  }) => false;

  /// Resolves once every queued save has landed. Synchronous stores are
  /// always durable and keep the default no-op.
  Future<void> flushSaves() async {}

  void close() {}
}

/// Result of opening the app's local data.
class LocalStorageOpen {
  const LocalStorageOpen({
    required this.store,
    this.warning,
    this.migratedRows,
  });

  final LocalStore store;

  /// Set when the move to SQLite failed and the old file is still in use. The
  /// UI shows it once.
  final String? warning;

  /// Rows written by a migration that ran during this start, else null.
  final int? migratedRows;
}

/// Encodes [s] as the kv map the JSON file has always used: every value is a
/// JSON string, and collections are JSON arrays.
Map<String, String> encodeLocalStateKv(LocalSnapshot s) {
  return {
    if (s.nextId != null) kLocalStateNextIdKey: '${s.nextId}',
    if (s.settings != null) kLocalStateSettingsKey: jsonEncode(s.settings),
    for (final c in LocalCollection.all)
      LocalCollection.kvKey(c): jsonEncode(s.rows(c)),
    kLocalStateAnkiDeletionsKey: jsonEncode(s.ankiDeletions),
    kLocalStateSyncMetaKey: jsonEncode({
      'deviceId': s.deviceId,
      'lastRemoteCursor': s.lastRemoteCursor,
      'entityKeys': s.entityKeys,
      'entityUpdatedAt': s.entityUpdatedAt,
      'tombstones': s.tombstones,
      'syncedVersions': s.syncedVersions,
    }),
  };
}

/// Decodes the kv map of the JSON format.
///
/// [strict] is for migration, import and verification, where dropping data
/// is never acceptable: any unreadable part throws a [FormatException].
/// Without it, an unreadable part is treated as absent, the way the app
/// always loaded its file at startup.
LocalSnapshot decodeLocalStateKv(
  Map<String, String> kv, {
  bool strict = false,
}) {
  T guard<T>(String key, T Function() read, T fallback) {
    try {
      return read();
    } catch (e) {
      if (strict) throw FormatException('$key: $e');
      return fallback;
    }
  }

  int? nextId;
  final nextRaw = kv[kLocalStateNextIdKey];
  if (nextRaw != null && nextRaw.isNotEmpty) {
    nextId = guard(kLocalStateNextIdKey, () {
      final parsed = int.tryParse(nextRaw);
      if (parsed == null) throw const FormatException('not an integer');
      return parsed;
    }, null);
  }

  final settings = guard<Map<String, dynamic>?>(
    kLocalStateSettingsKey,
    () => _objectOrNull(kv[kLocalStateSettingsKey]),
    null,
  );

  final collections = <String, List<Map<String, dynamic>>>{};
  for (final c in LocalCollection.all) {
    final key = LocalCollection.kvKey(c);
    final raw = kv[key];
    if (raw == null || raw.isEmpty) continue;
    final rows = guard<List<Map<String, dynamic>>?>(
      key,
      () => _rowsOf(raw),
      null,
    );
    if (rows != null) collections[c] = rows;
  }

  final ankiDeletions = guard<List<int>>(
    kLocalStateAnkiDeletionsKey,
    () => _intListOrEmpty(kv[kLocalStateAnkiDeletionsKey]),
    const [],
  );

  final meta = guard<Map<String, dynamic>?>(
    kLocalStateSyncMetaKey,
    () => _objectOrNull(kv[kLocalStateSyncMetaKey]),
    null,
  );
  String text(String name) {
    final value = meta?[name];
    if (value == null) return '';
    if (value is String) return value;
    if (strict) throw FormatException('sync meta $name is not a string');
    return '';
  }

  Map<String, String> stringMap(String name) {
    final value = meta?[name];
    if (value == null) return {};
    if (value is Map) {
      return {for (final e in value.entries) e.key.toString(): '${e.value}'};
    }
    if (strict) throw FormatException('sync meta $name is not an object');
    return {};
  }

  return LocalSnapshot(
    settings: settings,
    nextId: nextId,
    collections: collections,
    ankiDeletions: ankiDeletions,
    deviceId: text('deviceId'),
    lastRemoteCursor: text('lastRemoteCursor'),
    entityKeys: stringMap('entityKeys'),
    entityUpdatedAt: stringMap('entityUpdatedAt'),
    tombstones: stringMap('tombstones'),
    syncedVersions: stringMap('syncedVersions'),
  );
}

Map<String, dynamic>? _objectOrNull(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw);
  if (decoded is! Map) throw const FormatException('not an object');
  return Map<String, dynamic>.from(decoded);
}

List<int> _intListOrEmpty(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  final decoded = jsonDecode(raw);
  if (decoded is! List) throw const FormatException('not a list');
  return [for (final e in decoded) (e as num).toInt()];
}

/// The rows of one collection. Each must be an object with a unique `id`.
List<Map<String, dynamic>> _rowsOf(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! List) throw const FormatException('not a list');
  final rows = <Map<String, dynamic>>[];
  final ids = <String>{};
  for (final e in decoded) {
    if (e is! Map) throw const FormatException('row is not an object');
    final id = e['id'];
    if (id is! num && id is! String) {
      throw const FormatException('row without an id');
    }
    if (!ids.add('$id')) throw FormatException('duplicate id $id');
    rows.add(Map<String, dynamic>.from(e));
  }
  return rows;
}

/// The differences between two snapshots, as short labels. Empty when they
/// hold the same data in the same order. Used to verify a migration.
List<String> localSnapshotDifferences(LocalSnapshot a, LocalSnapshot b) {
  final out = <String>[];
  String enc(Object? v) => jsonEncode(v);
  if (enc(a.settings) != enc(b.settings)) out.add('settings');
  if (a.nextId != b.nextId) out.add('next_id');
  if (a.deviceId != b.deviceId) out.add('device_id');
  if (a.lastRemoteCursor != b.lastRemoteCursor) out.add('last_remote_cursor');
  if (enc(a.ankiDeletions) != enc(b.ankiDeletions)) out.add('anki_deletions');
  for (final c in LocalCollection.all) {
    final ra = a.rows(c);
    final rb = b.rows(c);
    if (ra.length != rb.length) {
      out.add('$c: ${ra.length} rows vs ${rb.length}');
      continue;
    }
    for (var i = 0; i < ra.length; i++) {
      if (enc(ra[i]) != enc(rb[i])) {
        out.add('$c[$i] (id ${ra[i]['id']})');
        break;
      }
    }
  }
  void mapDiff(String name, Map<String, String> x, Map<String, String> y) {
    final keys = {...x.keys, ...y.keys}.toList()..sort();
    for (final k in keys) {
      if (x[k] != y[k]) {
        out.add('$name[$k]');
        return;
      }
    }
  }

  mapDiff('entity_keys', a.entityKeys, b.entityKeys);
  mapDiff('entity_updated_at', a.entityUpdatedAt, b.entityUpdatedAt);
  mapDiff('tombstones', a.tombstones, b.tombstones);
  mapDiff('synced_versions', a.syncedVersions, b.syncedVersions);
  return out;
}
