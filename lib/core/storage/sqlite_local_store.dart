import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'local_store.dart';

/// Schema version, kept in `PRAGMA user_version`. Each schema change appends
/// one step to [_schemaSteps]; a database is brought up to date step by step.
const kLocalDbSchemaVersion = 10;

const _schemaSteps = <List<String>>[
  [
    'CREATE TABLE IF NOT EXISTS sessions ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS messages ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'session_id INTEGER, json TEXT NOT NULL)',
    'CREATE INDEX IF NOT EXISTS messages_session ON messages (session_id, pos)',
    'CREATE TABLE IF NOT EXISTS translations ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS translation_prompts ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS ai_queries ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS vocab ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS cards ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'next_review_at TEXT, json TEXT NOT NULL)',
    'CREATE INDEX IF NOT EXISTS cards_next_review ON cards (next_review_at)',
    'CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)',
    'CREATE TABLE IF NOT EXISTS entity_keys ('
        'local_key TEXT PRIMARY KEY, sync_key TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS sync_entities ('
        'composite TEXT PRIMARY KEY, entity_key TEXT NOT NULL, '
        'updated_at TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS tombstones ('
        'composite TEXT PRIMARY KEY, deleted_at TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS synced_versions ('
        'composite TEXT PRIMARY KEY, client_updated_at TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS confusable_progress ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS phrase_progress ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS irregular_progress ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS grammar_progress ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS maimemo_sticking ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS maimemo_parked ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS word_ai_info ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS maimemo_sessions ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
  [
    'CREATE TABLE IF NOT EXISTS word_ai_enrich ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS word_ai_mnemonic ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS word_ai_supplement ('
        'id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, '
        'json TEXT NOT NULL)',
  ],
];

/// Meta key holding the SHA-256 of the JSON file this database was migrated
/// from. Written in the migration transaction.
const _kMigratedFrom = 'migrated_from_json_sha256';

/// One collection's table. Rows are keyed by `id`; `pos` keeps the
/// repository's list order; `json` is the row. [extra] maps indexed columns
/// to the JSON key they copy.
class _RowTable {
  const _RowTable(this.name, {this.extra = const {}});

  final String name;
  final Map<String, String> extra;

  String get upsertSql {
    final columns = ['id', 'pos', 'updated_at', ...extra.keys, 'json'];
    final marks = List.filled(columns.length, '?').join(', ');
    return 'INSERT OR REPLACE INTO $name (${columns.join(', ')}) '
        'VALUES ($marks)';
  }
}

/// A key/value table for the sync maps and meta-like maps. [columns] holds
/// the key column first and the value column last.
class _MapTable {
  const _MapTable(this.name, this.columns, this.params);

  final String name;
  final List<String> columns;

  /// Builds the row's values from one map entry.
  final List<Object?> Function(String key, String value) params;

  String get upsertSql =>
      'INSERT OR REPLACE INTO $name (${columns.join(', ')}) '
      'VALUES (${List.filled(columns.length, '?').join(', ')})';

  String get deleteSql => 'DELETE FROM $name WHERE ${columns.first} = ?';

  String get selectSql =>
      'SELECT ${columns.first} AS k, ${columns.last} AS v FROM $name';
}

const _rowTables = <String, _RowTable>{
  LocalCollection.sessions: _RowTable('sessions'),
  LocalCollection.messages: _RowTable(
    'messages',
    extra: {'session_id': 'sessionId'},
  ),
  LocalCollection.translations: _RowTable('translations'),
  LocalCollection.translationPrompts: _RowTable('translation_prompts'),
  LocalCollection.aiQueries: _RowTable('ai_queries'),
  LocalCollection.vocab: _RowTable('vocab'),
  LocalCollection.cards: _RowTable(
    'cards',
    extra: {'next_review_at': 'nextReviewAt'},
  ),
  LocalCollection.confusableProgress: _RowTable('confusable_progress'),
  LocalCollection.phraseProgress: _RowTable('phrase_progress'),
  LocalCollection.irregularProgress: _RowTable('irregular_progress'),
  LocalCollection.grammarProgress: _RowTable('grammar_progress'),
  LocalCollection.maimemoSticking: _RowTable('maimemo_sticking'),
  LocalCollection.maimemoParked: _RowTable('maimemo_parked'),
  LocalCollection.wordAiInfo: _RowTable('word_ai_info'),
  LocalCollection.wordAiEnrich: _RowTable('word_ai_enrich'),
  LocalCollection.wordAiMnemonic: _RowTable('word_ai_mnemonic'),
  LocalCollection.wordAiSupplement: _RowTable('word_ai_supplement'),
  LocalCollection.maimemoSessions: _RowTable('maimemo_sessions'),
};

String _afterBar(String composite) {
  final i = composite.indexOf('|');
  return i < 0 ? composite : composite.substring(i + 1);
}

final _mapTables = <String, _MapTable>{
  'entity_keys': _MapTable(
    'entity_keys',
    ['local_key', 'sync_key'],
    (k, v) => [k, v],
  ),
  'sync_entities': _MapTable(
    'sync_entities',
    ['composite', 'entity_key', 'updated_at'],
    (k, v) => [k, _afterBar(k), v],
  ),
  'tombstones': _MapTable(
    'tombstones',
    ['composite', 'deleted_at'],
    (k, v) => [k, v],
  ),
  'synced_versions': _MapTable(
    'synced_versions',
    ['composite', 'client_updated_at'],
    (k, v) => [k, v],
  ),
};

class _RowState {
  const _RowState(this.pos, this.json);

  final int pos;

  /// The row as last written, so an unchanged row is never rewritten.
  final String json;
}

/// What the store last wrote, kept in memory to diff the next save against.
class _Caches {
  const _Caches(this.rows, this.meta, this.maps);

  factory _Caches.empty() => _Caches(
    {for (final c in LocalCollection.all) c: {}},
    {},
    {for (final m in _mapTables.keys) m: {}},
  );

  final Map<String, Map<String, _RowState>> rows;
  final Map<String, String> meta;
  final Map<String, Map<String, String>> maps;
}

class _Op {
  const _Op(this.sql, this.params, this.label);

  final String sql;
  final List<Object?> params;
  final String label;
}

class _Plan {
  const _Plan(this.ops, this.next);

  final List<_Op> ops;
  final _Caches next;
}

/// SQLite implementation of [LocalStore] (`lingox.db`).
///
/// Every save diffs the snapshot against the previous one and writes only
/// what changed, in one transaction: a changed row is upserted, a removed row
/// deleted, a row that only moved is updated in `pos`. Nothing else is
/// rewritten.
///
/// The FFI API is synchronous, like the store it replaces. A read-only
/// connection (the Android 划词翻译 engine) reads while the app writes, as WAL
/// allows.
class SqliteLocalStore extends LocalStore {
  SqliteLocalStore._(this._db, this.path);

  final Database _db;
  final String path;
  final Map<String, PreparedStatement> _statements = {};
  _Caches? _caches;

  /// Labels ("cards:101", "meta:next_id") of the rows the last save wrote.
  /// Tests use it to check that a save is incremental.
  List<String> lastWrites = const [];

  /// Opens the database at [path]. A read-write open creates the file if it
  /// is missing; the schema is created by [ensureSchema] or a migration.
  static SqliteLocalStore open(String path, {bool readOnly = false}) {
    final db = sqlite3.open(
      path,
      mode: readOnly ? OpenMode.readOnly : OpenMode.readWriteCreate,
    );
    try {
      db.execute('PRAGMA busy_timeout = 3000');
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA synchronous = NORMAL');
      if (!readOnly) db.execute('PRAGMA journal_mode = WAL');
    } catch (_) {
      db.close();
      rethrow;
    }
    return SqliteLocalStore._(db, path);
  }

  /// `PRAGMA user_version`: 0 for a database that has no schema yet.
  int get schemaVersion => _db.userVersion;

  /// The SHA-256 of the JSON file this database was migrated from, or null.
  String? get migrationSourceSha256 => metaValue(_kMigratedFrom);

  /// Creates the schema when the database has none yet.
  void ensureSchema() {
    if (_db.userVersion == kLocalDbSchemaVersion) return;
    _transaction(_applySchema);
  }

  /// Writes [snapshot] into this (empty) database in a single transaction
  /// together with the schema version and [sourceSha256], so a crash leaves
  /// either nothing or a complete database.
  void writeMigration(LocalSnapshot snapshot, {required String sourceSha256}) {
    final plan = _plan(snapshot, _Caches.empty());
    _transaction(() {
      _applySchema();
      _run(plan.ops);
      _db.execute(
        'INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)',
        [_kMigratedFrom, sourceSha256],
      );
    });
    _caches = plan.next;
    lastWrites = [for (final op in plan.ops) op.label];
  }

  /// Copies the database to [destPath] with VACUUM INTO (a consistent copy).
  void backupTo(String destPath) {
    _db.execute('VACUUM INTO ?', [destPath]);
  }

  /// The value of one meta key, or null.
  String? metaValue(String key) {
    final rows = _db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  @override
  LocalSnapshot loadSnapshot() {
    final caches = _readCaches();
    final collections = <String, List<Map<String, dynamic>>>{};
    for (final c in LocalCollection.all) {
      final rows = caches.rows[c]!;
      final decoded = <Map<String, dynamic>>[];
      final readable = <String, _RowState>{};
      final ordered = rows.entries.toList()
        ..sort((a, b) => a.value.pos.compareTo(b.value.pos));
      for (final e in ordered) {
        try {
          decoded.add(Map<String, dynamic>.from(jsonDecode(e.value.json) as Map));
          readable[e.key] = e.value;
        } catch (err) {
          // Left in the database and out of the cache, so a later save does
          // not delete a row it could not read.
          debugPrint('[storage] skipping unreadable $c row ${e.key}: $err');
        }
      }
      caches.rows[c] = readable;
      collections[c] = decoded;
    }
    _caches = caches;

    final meta = caches.meta;
    Map<String, dynamic>? settings;
    final rawSettings = meta['settings'];
    if (rawSettings != null) {
      try {
        settings = Map<String, dynamic>.from(jsonDecode(rawSettings) as Map);
      } catch (err) {
        debugPrint('[storage] settings unreadable: $err');
      }
    }
    final ankiRaw = meta['anki_deletions'];
    var ankiDeletions = const <int>[];
    if (ankiRaw != null) {
      try {
        ankiDeletions = [
          for (final e in jsonDecode(ankiRaw) as List) (e as num).toInt(),
        ];
      } catch (err) {
        debugPrint('[storage] anki deletions unreadable: $err');
      }
    }
    return LocalSnapshot(
      settings: settings,
      nextId: int.tryParse(meta['next_id'] ?? ''),
      collections: collections,
      ankiDeletions: ankiDeletions,
      deviceId: meta['device_id'] ?? '',
      lastRemoteCursor: meta['last_remote_cursor'] ?? '',
      entityKeys: caches.maps['entity_keys']!,
      entityUpdatedAt: caches.maps['sync_entities']!,
      tombstones: caches.maps['tombstones']!,
      syncedVersions: caches.maps['synced_versions']!,
    );
  }

  @override
  void writeSnapshot(LocalSnapshot snapshot) {
    final plan = _plan(snapshot, _caches ?? _readCaches());
    if (plan.ops.isNotEmpty) {
      _transaction(() => _run(plan.ops));
    }
    _caches = plan.next;
    lastWrites = [for (final op in plan.ops) op.label];
  }

  @override
  bool writeRowsIncremental({
    required String collection,
    required List<Map<String, dynamic>> rows,
    Map<String, String> entityKeys = const {},
    Map<String, String> entityUpdatedAt = const {},
    Set<String> tombstoneRemovals = const {},
  }) {
    final spec = _rowTables[collection];
    if (spec == null) return false;
    final caches = _caches ?? _readCaches();
    final rowsCache = caches.rows.putIfAbsent(collection, () => {});
    var maxPos = -1;
    for (final state in rowsCache.values) {
      if (state.pos > maxPos) maxPos = state.pos;
    }
    final ops = <_Op>[];
    // Cache updates are applied only after the transaction commits, so a
    // failed write leaves the caches describing what is actually stored.
    final pendingRows = <String, _RowState>{};
    for (final row in rows) {
      final id = '${row['id']}';
      final json = jsonEncode(row);
      final old = pendingRows[id] ?? rowsCache[id];
      if (old != null && old.json == json) continue;
      final pos = old?.pos ?? ++maxPos;
      ops.add(
        _Op(
          spec.upsertSql,
          _rowParams(spec, id, pos, row, json),
          '$collection:$id',
        ),
      );
      pendingRows[id] = _RowState(pos, json);
    }
    final pendingMaps = <String, Map<String, String>>{};
    void planMap(String table, Map<String, String> entries) {
      final spec2 = _mapTables[table]!;
      final before = caches.maps[table] ?? const {};
      final pending = pendingMaps.putIfAbsent(table, () => {});
      for (final e in entries.entries) {
        if ((pending[e.key] ?? before[e.key]) != e.value) {
          ops.add(
            _Op(
              spec2.upsertSql,
              spec2.params(e.key, e.value),
              '$table:${e.key}',
            ),
          );
          pending[e.key] = e.value;
        }
      }
    }

    planMap('entity_keys', entityKeys);
    planMap('sync_entities', entityUpdatedAt);
    final tombSpec = _mapTables['tombstones']!;
    final pendingTombstones = <String, String>{};
    for (final k in tombstoneRemovals) {
      final before =
          pendingMaps['tombstones'] ?? caches.maps['tombstones'] ?? const {};
      if (before.containsKey(k) && !pendingTombstones.containsKey(k)) {
        ops.add(_Op(tombSpec.deleteSql, [k], 'tombstones:$k'));
        pendingTombstones[k] = '';
      }
    }
    if (ops.isNotEmpty) {
      _transaction(() => _run(ops));
    }
    rowsCache.addAll(pendingRows);
    pendingMaps.forEach((table, entries) {
      caches.maps.putIfAbsent(table, () => {}).addAll(entries);
    });
    if (pendingTombstones.isNotEmpty) {
      final tombCache = caches.maps.putIfAbsent('tombstones', () => {});
      for (final k in pendingTombstones.keys) {
        tombCache.remove(k);
      }
    }
    _caches = caches;
    lastWrites = [for (final op in ops) op.label];
    return true;
  }

  @override
  void close() {
    for (final s in _statements.values) {
      s.close();
    }
    _statements.clear();
    _db.close();
  }

  void _applySchema() {
    final from = _db.userVersion;
    final to = _schemaSteps.length;
    if (from > to) {
      throw StateError('database schema $from is newer than $to');
    }
    if (from == to) return;
    for (var v = from; v < to; v++) {
      for (final sql in _schemaSteps[v]) {
        _db.execute(sql);
      }
    }
    _db.userVersion = to;
  }

  void _transaction(void Function() body) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      body();
      _db.execute('COMMIT');
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _run(List<_Op> ops) {
    for (final op in ops) {
      final stmt = _statements.putIfAbsent(op.sql, () => _db.prepare(op.sql));
      stmt.execute(op.params);
    }
  }

  _Caches _readCaches() {
    final rows = <String, Map<String, _RowState>>{};
    for (final spec in _rowTables.entries) {
      final cache = <String, _RowState>{};
      for (final r in _db.select(
        'SELECT id, pos, json FROM ${spec.value.name}',
      )) {
        cache[r['id'] as String] = _RowState(
          r['pos'] as int,
          r['json'] as String,
        );
      }
      rows[spec.key] = cache;
    }
    final meta = <String, String>{
      for (final r in _db.select('SELECT key, value FROM meta'))
        if (r['key'] != _kMigratedFrom) r['key'] as String: r['value'] as String,
    };
    final maps = <String, Map<String, String>>{};
    for (final t in _mapTables.values) {
      maps[t.name] = {
        for (final r in _db.select(t.selectSql))
          r['k'] as String: r['v'] as String,
      };
    }
    return _Caches(rows, meta, maps);
  }

  /// The writes that turn the stored state (per [prev]) into [s].
  _Plan _plan(LocalSnapshot s, _Caches prev) {
    final deletes = <_Op>[];
    final writes = <_Op>[];
    final nextRows = <String, Map<String, _RowState>>{};

    for (final c in LocalCollection.all) {
      final spec = _rowTables[c]!;
      final before = prev.rows[c] ?? const {};
      final after = <String, _RowState>{};
      var pos = 0;
      for (final row in s.rows(c)) {
        final id = '${row['id']}';
        if (after.containsKey(id)) {
          debugPrint('[storage] duplicate $c id $id; keeping the first');
          continue;
        }
        final json = jsonEncode(row);
        final old = before[id];
        if (old == null || old.json != json) {
          writes.add(
            _Op(spec.upsertSql, _rowParams(spec, id, pos, row, json), '$c:$id'),
          );
        } else if (old.pos != pos) {
          writes.add(_Op('UPDATE $c SET pos = ? WHERE id = ?', [pos, id], 'pos:$c:$id'));
        }
        after[id] = _RowState(pos, json);
        pos++;
      }
      for (final id in before.keys) {
        if (!after.containsKey(id)) {
          deletes.add(_Op('DELETE FROM $c WHERE id = ?', [id], '$c:$id'));
        }
      }
      nextRows[c] = after;
    }

    final nextMeta = <String, String>{
      if (s.nextId != null) 'next_id': '${s.nextId}',
      if (s.settings != null) 'settings': jsonEncode(s.settings),
      'anki_deletions': jsonEncode(s.ankiDeletions),
      'device_id': s.deviceId,
      'last_remote_cursor': s.lastRemoteCursor,
    };
    _diffMeta(prev.meta, nextMeta, deletes, writes);

    final nextMaps = <String, Map<String, String>>{
      'entity_keys': s.entityKeys,
      'sync_entities': s.entityUpdatedAt,
      'tombstones': s.tombstones,
      'synced_versions': s.syncedVersions,
    };
    final mapsCopy = <String, Map<String, String>>{};
    for (final t in _mapTables.values) {
      final before = prev.maps[t.name] ?? const {};
      final after = Map<String, String>.of(nextMaps[t.name]!);
      mapsCopy[t.name] = after;
      for (final k in before.keys) {
        if (!after.containsKey(k)) {
          deletes.add(_Op(t.deleteSql, [k], '${t.name}:$k'));
        }
      }
      for (final e in after.entries) {
        if (before[e.key] != e.value) {
          writes.add(
            _Op(t.upsertSql, t.params(e.key, e.value), '${t.name}:${e.key}'),
          );
        }
      }
    }

    return _Plan(
      [...deletes, ...writes],
      _Caches(nextRows, nextMeta, mapsCopy),
    );
  }

  void _diffMeta(
    Map<String, String> before,
    Map<String, String> after,
    List<_Op> deletes,
    List<_Op> writes,
  ) {
    for (final k in before.keys) {
      if (!after.containsKey(k)) {
        deletes.add(_Op('DELETE FROM meta WHERE key = ?', [k], 'meta:$k'));
      }
    }
    for (final e in after.entries) {
      if (before[e.key] != e.value) {
        writes.add(
          _Op(
            'INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)',
            [e.key, e.value],
            'meta:${e.key}',
          ),
        );
      }
    }
  }

  List<Object?> _rowParams(
    _RowTable spec,
    String id,
    int pos,
    Map<String, dynamic> row,
    String json,
  ) {
    final updatedAt = row['updatedAt'];
    return [
      id,
      pos,
      updatedAt is String ? updatedAt : null,
      for (final jsonKey in spec.extra.values) _scalar(row[jsonKey]),
      json,
    ];
  }

  static Object? _scalar(Object? value) {
    if (value == null || value is num || value is String) return value;
    return jsonEncode(value);
  }
}
