import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:lingox/src/rust/api/storage.dart' as rust_storage;
import 'package:lingox/src/rust/frb_generated.dart';

import 'local_store.dart';

/// [LocalStore] backed by the Rust core (`api/storage.rs`): the same
/// `lingox.db` schema as [SqliteLocalStore], but snapshot diffing and
/// SQLite writes run on the Rust thread pool instead of the UI isolate.
/// The synchronous interface is served from an in-memory mirror (loaded
/// once at open); every write updates the mirror immediately and queues
/// the real write, flushed on background/exit via [flushSaves].
class RustLocalStore extends LocalStore {
  RustLocalStore._(this._mirror);

  LocalSnapshot _mirror;
  Future<void> _queue = Future.value();
  bool _closed = false;

  /// Whether [RustLib.init] has succeeded in this process.
  static bool libraryReady = false;

  /// Opens the database at [path] through Rust, or returns null when the
  /// native library at [libraryPath] cannot be loaded/initialized (the
  /// caller then keeps the Dart SQLite store).
  static Future<RustLocalStore?> tryOpen(
    String path, {
    required String libraryPath,
  }) async {
    try {
      if (!libraryReady) {
        await RustLib.init(
          externalLibrary: ExternalLibrary.open(libraryPath),
        );
        libraryReady = true;
      }
      await rust_storage.storageInit(dbPath: path);
      final data = await rust_storage.storageLoadSnapshot();
      return RustLocalStore._(_decode(data));
    } catch (e) {
      debugPrint('[storage] rust store unavailable, using Dart store: $e');
      return null;
    }
  }

  static LocalSnapshot _decode(rust_storage.StorageSnapshotData data) {
    final collections = <String, List<Map<String, dynamic>>>{
      for (final c in LocalCollection.all) c: <Map<String, dynamic>>[],
    };
    for (final coll in data.collections) {
      final rows = collections.putIfAbsent(
        coll.collection,
        () => <Map<String, dynamic>>[],
      );
      for (final row in coll.rows) {
        try {
          final decoded = jsonDecode(row.json);
          if (decoded is Map) {
            rows.add(Map<String, dynamic>.from(decoded));
          }
        } catch (_) {
          // Rust already filtered unreadable rows; keep this defensive.
        }
      }
    }
    Map<String, dynamic>? settings;
    final rawSettings = data.meta.settings;
    if (rawSettings != null) {
      try {
        final decoded = jsonDecode(rawSettings);
        if (decoded is Map) settings = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    var ankiDeletions = <int>[];
    final rawAnki = data.meta.ankiDeletions;
    if (rawAnki != null) {
      try {
        ankiDeletions = [
          for (final e in jsonDecode(rawAnki) as List) (e as num).toInt(),
        ];
      } catch (_) {}
    }
    Map<String, String> pairs(List<(String, String)> entries) => {
      for (final e in entries) e.$1: e.$2,
    };
    return LocalSnapshot(
      settings: settings,
      nextId: int.tryParse(data.meta.nextId ?? ''),
      collections: collections,
      ankiDeletions: ankiDeletions,
      deviceId: data.meta.deviceId,
      lastRemoteCursor: data.meta.lastRemoteCursor,
      entityKeys: pairs(data.entityKeys),
      entityUpdatedAt: pairs(data.syncEntities),
      tombstones: pairs(data.tombstones),
      syncedVersions: pairs(data.syncedVersions),
    );
  }

  static String? _scalarString(Object? value) {
    if (value == null) return null;
    if (value is String) return value;
    if (value is num) return value.toString();
    return jsonEncode(value);
  }

  static List<String?> _extrasFor(
    String collection,
    Map<String, dynamic> row,
  ) => switch (collection) {
    LocalCollection.messages => [_scalarString(row['sessionId'])],
    LocalCollection.cards => [_scalarString(row['nextReviewAt'])],
    _ => const [],
  };

  static rust_storage.StorageRowInput _rowInput(
    String collection,
    Map<String, dynamic> row,
  ) {
    final updatedAt = row['updatedAt'];
    return rust_storage.StorageRowInput(
      id: '${row['id']}',
      json: jsonEncode(row),
      updatedAt: updatedAt is String ? updatedAt : null,
      extra: _extrasFor(collection, row),
    );
  }

  static rust_storage.StorageSnapshotData _toSnapshotData(
    LocalSnapshot snapshot,
  ) {
    List<(String, String)> pairs(Map<String, String> map) => [
      for (final e in map.entries) (e.key, e.value),
    ];
    return rust_storage.StorageSnapshotData(
      collections: [
        for (final c in LocalCollection.all)
          rust_storage.StorageCollection(
            collection: c,
            rows: [
              for (final row in snapshot.rows(c)) _rowInput(c, row),
            ],
          ),
      ],
      meta: rust_storage.StorageMetaSnapshot(
        settings: snapshot.settings == null
            ? null
            : jsonEncode(snapshot.settings),
        nextId: snapshot.nextId?.toString(),
        ankiDeletions: jsonEncode(snapshot.ankiDeletions),
        deviceId: snapshot.deviceId,
        lastRemoteCursor: snapshot.lastRemoteCursor,
      ),
      entityKeys: pairs(snapshot.entityKeys),
      syncEntities: pairs(snapshot.entityUpdatedAt),
      tombstones: pairs(snapshot.tombstones),
      syncedVersions: pairs(snapshot.syncedVersions),
    );
  }

  void _enqueue(Future<void> Function() task) {
    _queue = _queue.then((_) => task()).catchError((Object e) {
      debugPrint('[storage] rust save failed: $e');
    });
  }

  @override
  Future<void> flushSaves() => _queue;

  @override
  LocalSnapshot loadSnapshot() => _mirror;

  @override
  void writeSnapshot(LocalSnapshot snapshot) {
    _mirror = snapshot;
    _enqueue(
      () => rust_storage.storageWriteSnapshot(data: _toSnapshotData(snapshot)),
    );
  }

  @override
  bool writeRowsIncremental({
    required String collection,
    required List<Map<String, dynamic>> rows,
    Map<String, String> entityKeys = const {},
    Map<String, String> entityUpdatedAt = const {},
    Set<String> tombstoneRemovals = const {},
  }) {
    if (_closed) return false;
    // Mirror first: reads (reloads) must see the write immediately.
    final coll = _mirror.collections.putIfAbsent(
      collection,
      () => <Map<String, dynamic>>[],
    );
    for (final row in rows) {
      final id = '${row['id']}';
      final idx = coll.indexWhere((r) => '${r['id']}' == id);
      if (idx >= 0) {
        coll[idx] = row;
      } else {
        coll.add(row);
      }
    }
    _mirror.entityKeys.addAll(entityKeys);
    _mirror.entityUpdatedAt.addAll(entityUpdatedAt);
    for (final k in tombstoneRemovals) {
      _mirror.tombstones.remove(k);
    }
    _enqueue(
      () async {
        await rust_storage.storageWriteRows(
          collection: collection,
          rows: [for (final r in rows) _rowInput(collection, r)],
          entityKeys: [for (final e in entityKeys.entries) (e.key, e.value)],
          entityUpdatedAt: [
            for (final e in entityUpdatedAt.entries) (e.key, e.value),
          ],
          tombstoneRemovals: tombstoneRemovals.toList(),
        );
      },
    );
    return true;
  }

  @override
  void close() {
    _closed = true;
    _enqueue(() => rust_storage.storageClose());
  }
}
