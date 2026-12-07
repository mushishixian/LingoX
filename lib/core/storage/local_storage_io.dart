import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import 'local_state_format.dart';
import 'local_store.dart';
import 'sqlite_local_store.dart';

/// The database, in the folder the JSON file always lived in.
const kLocalDbFileName = 'lingox.db';

/// The old JSON file. It is kept only until its data is verified in the
/// database, and as the fallback when the migration fails.
const kLegacyStateFileName = 'local_state.json';

/// How many automatic database backups (before imports) are kept.
const kKeepDatabaseBackups = 3;

/// Shown once when the move to SQLite failed and the old file is in use.
const kMigrationFailedWarning = '数据迁移到 SQLite 失败，已继续使用旧数据文件';

/// App-private directory on Android/iOS (set by [initLocalStorage]).
Directory? _mobileDir;

/// Test seam: replaces the data folder (see [setLocalDataDirectoryForTesting]).
String? _dirOverride;

enum _ActiveKind { database, json }

/// Which file the running app keeps its data in, set by [openLocalStorage].
_ActiveKind? _activeKind;
String? _activePath;

/// Test seam: points the data folder at [dir] (null restores the default).
@visibleForTesting
void setLocalDataDirectoryForTesting(String? dir) {
  _dirOverride = dir;
  _activeKind = null;
  _activePath = null;
}

/// Test seam: runs on the migrated data before it is compared with the JSON
/// file. Returning something different makes the verification fail.
@visibleForTesting
LocalSnapshot Function(LocalSnapshot loaded)? migrationVerifyHook;

/// Resolves the data folder. Call once before the first open. Desktop keeps
/// it in `~/.lingox`; Android and iOS have no usable home folder, so they use
/// the app's support directory.
Future<void> initLocalStorage() async {
  if (Platform.isAndroid || Platform.isIOS) {
    _mobileDir = await getApplicationSupportDirectory();
  }
}

String localDataDirectory() {
  final override = _dirOverride;
  if (override != null) return override;
  final mobile = _mobileDir;
  if (mobile != null) return mobile.path;
  final home =
      Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      Directory.systemTemp.path;
  return p.join(home, '.lingox');
}

/// The file the app keeps its data in: the database, or the old JSON file
/// after a failed migration. Before the first open, the database path.
String localDataFilePath() =>
    _activePath ?? p.join(localDataDirectory(), kLocalDbFileName);

/// False only while the app runs on the old JSON file.
bool localDataIsDatabase() => _activeKind != _ActiveKind.json;

/// Opens the app's local data: `lingox.db`, migrating `local_state.json` into
/// it on the first start. Never throws. When the migration cannot be
/// completed, the JSON file stays in use and [LocalStorageOpen.warning] says
/// so.
///
/// Migration steps, so a crash at any point is safe:
/// 1. Read and strictly decode the JSON file. Unreadable data keeps the JSON
///    in use. The JSON is never modified.
/// 2. Write everything into a fresh database in one transaction, together
///    with the schema version. Before that transaction the database has no
///    version, so a crash leaves a database that is discarded next start.
/// 3. Load the database back and compare it with the decoded JSON. Only on a
///    full match is the JSON deleted. On a mismatch the database is deleted
///    and the JSON stays in use.
LocalStorageOpen openLocalStorage() {
  final dir = localDataDirectory();
  final dbPath = p.join(dir, kLocalDbFileName);
  final jsonPath = p.join(dir, kLegacyStateFileName);
  final hasJson = File(jsonPath).existsSync();

  if (File(dbPath).existsSync()) {
    SqliteLocalStore? db;
    try {
      db = SqliteLocalStore.open(dbPath);
      if (db.schemaVersion > 0) {
        _removeLeftoversIfMigrated(dir, jsonPath, db.migrationSourceSha256);
        return _useDatabase(db, dbPath);
      }
      // A file with no committed schema: a migration never finished. Its
      // data is still in the JSON file, so it is replaced below.
      db.close();
    } catch (e) {
      db?.close();
      debugPrint('[storage] cannot open $dbPath: $e');
      if (hasJson) {
        return _useJson(jsonPath, warning: kMigrationFailedWarning);
      }
      // No JSON to fall back on: keep the unreadable file aside, start fresh.
      _moveAside(dbPath, dir);
      return _openFresh(dbPath, jsonPath);
    }
  }

  if (!hasJson) return _openFresh(dbPath, jsonPath);
  return _migrate(dir, dbPath, jsonPath);
}

LocalStorageOpen _openFresh(String dbPath, String jsonPath) {
  try {
    final db = SqliteLocalStore.open(dbPath);
    db.ensureSchema();
    return _useDatabase(db, dbPath);
  } catch (e) {
    debugPrint('[storage] cannot create $dbPath: $e');
    return _useJson(jsonPath, warning: kMigrationFailedWarning);
  }
}

LocalStorageOpen _migrate(String dir, String dbPath, String jsonPath) {
  final LocalSnapshot snapshot;
  final String sha;
  try {
    final bytes = File(jsonPath).readAsBytesSync();
    sha = sha256.convert(bytes).toString();
    snapshot = _decodeStrictJson(utf8.decode(bytes));
  } catch (e) {
    debugPrint('[storage] $jsonPath cannot be migrated: $e');
    _copyAside(jsonPath, dir, 'local_state.unreadable');
    return _useJson(jsonPath, warning: kMigrationFailedWarning);
  }

  final int rows;
  final SqliteLocalStore store;
  try {
    _deleteDatabaseFiles(dbPath);
    final db = SqliteLocalStore.open(dbPath);
    try {
      db.writeMigration(snapshot, sourceSha256: sha);
    } finally {
      db.close();
    }

    final check = SqliteLocalStore.open(dbPath);
    final LocalSnapshot loaded;
    try {
      final read = check.loadSnapshot();
      final hook = migrationVerifyHook;
      loaded = hook == null ? read : hook(read);
    } finally {
      check.close();
    }
    final differences = localSnapshotDifferences(snapshot, loaded);
    if (differences.isNotEmpty) {
      throw StateError(
        'verification found ${differences.length} difference(s): '
        '${differences.take(5).join(', ')}',
      );
    }
    rows = snapshot.rowCount;
    store = SqliteLocalStore.open(dbPath);
  } catch (e) {
    debugPrint('[storage] migration failed; $jsonPath is kept: $e');
    _deleteDatabaseFiles(dbPath);
    return _useJson(jsonPath, warning: kMigrationFailedWarning);
  }

  // Verified. The JSON is now redundant and goes, with its leftovers.
  _removeLegacyFiles(dir);
  debugPrint('[storage] migrated $rows rows to lingox.db');
  debugPrint('[storage] per collection: ${_countsLabel(snapshot)}');
  return _useDatabase(store, dbPath, migratedRows: rows);
}

String _countsLabel(LocalSnapshot s) => [
  for (final c in LocalCollection.all) '$c=${s.rows(c).length}',
  'anki_deletions=${s.ankiDeletions.length}',
  'tombstones=${s.tombstones.length}',
  'synced_versions=${s.syncedVersions.length}',
].join(', ');

/// Strict decoding for the JSON file: every key must be one the app writes,
/// every value a JSON string, and every part readable. Anything else would be
/// lost by a migration, so the migration refuses it.
LocalSnapshot _decodeStrictJson(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map) throw const FormatException('not a JSON object');
  final kv = <String, String>{};
  for (final e in decoded.entries) {
    final key = e.key;
    if (key is! String || !kLocalStateKvKeys.contains(key)) {
      throw FormatException('unknown key $key');
    }
    final value = e.value;
    if (value is! String) throw FormatException('$key is not a string');
    kv[key] = value;
  }
  return decodeLocalStateKv(kv, strict: true);
}

LocalStorageOpen _useDatabase(
  SqliteLocalStore db,
  String dbPath, {
  String? warning,
  int? migratedRows,
}) {
  _activeKind = _ActiveKind.database;
  _activePath = dbPath;
  return LocalStorageOpen(
    store: db,
    warning: warning,
    migratedRows: migratedRows,
  );
}

LocalStorageOpen _useJson(String jsonPath, {String? warning}) {
  _activeKind = _ActiveKind.json;
  _activePath = jsonPath;
  return LocalStorageOpen(store: JsonLocalStore(jsonPath), warning: warning);
}

/// Removes the JSON file and its leftovers once a verified database is in use.
void _removeLeftoversIfMigrated(String dir, String jsonPath, String? sha) {
  if (sha == null) return;
  try {
    final json = File(jsonPath);
    if (json.existsSync() &&
        sha256.convert(json.readAsBytesSync()).toString() != sha) {
      // Changed since the migration (not written by this app): keep it.
      debugPrint('[storage] $jsonPath differs from the migrated copy; kept');
      return;
    }
    _removeLegacyFiles(dir);
  } catch (e) {
    debugPrint('[storage] could not clean up $jsonPath: $e');
  }
}

/// Deletes the old JSON file, its temp files, and the import backups made
/// while it was in use.
void _removeLegacyFiles(String dir) {
  final List<FileSystemEntity> entities;
  try {
    entities = Directory(dir).listSync();
  } catch (e) {
    debugPrint('[storage] cannot list $dir: $e');
    return;
  }
  for (final entity in entities) {
    if (entity is! File) continue;
    final name = p.basename(entity.path);
    final legacy =
        name == kLegacyStateFileName ||
        (name.startsWith('local_state') && name.endsWith('.tmp')) ||
        (name.startsWith('local_state.backup-') && name.endsWith('.json'));
    if (!legacy) continue;
    try {
      entity.deleteSync();
    } catch (e) {
      debugPrint('[storage] could not delete $name: $e');
    }
  }
}

void _deleteDatabaseFiles(String dbPath) {
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final f = File('$dbPath$suffix');
    try {
      if (f.existsSync()) f.deleteSync();
    } catch (e) {
      // Still open elsewhere (e.g. the capture engine). Verification catches
      // any leftover rows, so this never reaches the user's data.
      debugPrint('[storage] could not delete ${f.path}: $e');
    }
  }
}

/// Moves an unreadable database and its WAL aside, so nothing is lost.
void _moveAside(String dbPath, String dir) {
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final target = p.join(dir, 'lingox.damaged-$stamp.db');
  for (final suffix in const ['', '-wal', '-shm']) {
    final f = File('$dbPath$suffix');
    if (f.existsSync()) {
      try {
        f.renameSync('$target$suffix');
      } catch (e) {
        debugPrint('[storage] could not move ${f.path} aside: $e');
      }
    }
  }
}

/// Copies an unreadable file aside, so the fallback never overwrites it.
void _copyAside(String path, String dir, String label) {
  try {
    final file = File(path);
    if (!file.existsSync()) return;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    file.copySync(p.join(dir, '$label-$stamp.json'));
  } catch (e) {
    debugPrint('[storage] could not copy $path aside: $e');
  }
}

/// The old JSON file as a store. Used when the migration cannot complete.
class JsonLocalStore extends LocalStore {
  JsonLocalStore(this.path);

  final String path;

  @override
  LocalSnapshot loadSnapshot() {
    try {
      final file = File(path);
      if (!file.existsSync()) return LocalSnapshot.empty;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return LocalSnapshot.empty;
      return decodeLocalStateKv({
        for (final e in decoded.entries) e.key.toString(): '${e.value}',
      });
    } catch (e) {
      debugPrint('[storage] $path unreadable: $e');
      return LocalSnapshot.empty;
    }
  }

  @override
  void writeSnapshot(LocalSnapshot snapshot) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    final tmp = File('$path.tmp');
    tmp.writeAsStringSync(
      jsonEncode(encodeLocalStateKv(snapshot)),
      flush: true,
    );
    tmp.renameSync(path);
  }
}

/// Reads the settings JSON for the Android 划词翻译 engine, a separate Flutter
/// engine that only reads. Uses the database when it has a schema, else the
/// old JSON file. Null when neither exists.
Future<String?> readStoredSettingsJson() async {
  final dir = localDataDirectory();
  final dbPath = p.join(dir, kLocalDbFileName);
  if (File(dbPath).existsSync()) {
    try {
      final db = SqliteLocalStore.open(dbPath, readOnly: true);
      try {
        if (db.schemaVersion > 0) return db.metaValue('settings');
      } finally {
        db.close();
      }
    } catch (e) {
      debugPrint('[storage] settings unreadable from $dbPath: $e');
    }
  }
  try {
    final file = File(p.join(dir, kLegacyStateFileName));
    if (!file.existsSync()) return null;
    final decoded = jsonDecode(file.readAsStringSync());
    final raw = decoded is Map ? decoded[kLocalStateSettingsKey] : null;
    return raw is String ? raw : null;
  } catch (_) {
    return null;
  }
}

/// The Android capture inbox file, in the same folder as the database (see
/// lib/features/capture/capture_inbox_io.dart, which writes it).
const _captureInboxName = 'capture_inbox.json';

/// A card with the same front as a 划词翻译 draft, for the Android popup's
/// duplicate check. [id] is null for a card still waiting in the inbox.
typedef StoredCardMatch = ({int? id, String front, String createdAt});

/// Finds the card whose front matches [front] (see [studyCardFrontKey]). The
/// cards table is read first, then the capture inbox, so a card the popup
/// saved a moment ago counts too. Read only; null when there is none or
/// nothing can be read.
Future<StoredCardMatch?> findStoredCardByFront(String front) async {
  final key = studyCardFrontKey(front);
  if (key.isEmpty) return null;
  final dir = localDataDirectory();
  final dbPath = p.join(dir, kLocalDbFileName);
  if (File(dbPath).existsSync()) {
    try {
      final db = raw.sqlite3.open(dbPath, mode: raw.OpenMode.readOnly);
      try {
        for (final row in db.select('SELECT json FROM cards')) {
          final card = jsonDecode(row['json'] as String);
          if (card is! Map) continue;
          final cardFront = card['front'];
          if (cardFront is! String || studyCardFrontKey(cardFront) != key) {
            continue;
          }
          return (
            id: (card['id'] as num?)?.toInt(),
            front: cardFront,
            createdAt: card['createdAt'] as String? ?? '',
          );
        }
      } finally {
        db.close();
      }
    } catch (e) {
      debugPrint('[storage] cards unreadable from $dbPath: $e');
    }
  }
  for (final name in [_captureInboxName, '$_captureInboxName.importing']) {
    try {
      final file = File(p.join(dir, name));
      if (!file.existsSync()) continue;
      final entries = jsonDecode(file.readAsStringSync());
      if (entries is! List) continue;
      for (final entry in entries) {
        if (entry is! Map) continue;
        final entryFront = entry['front'];
        if (entryFront is! String || studyCardFrontKey(entryFront) != key) {
          continue;
        }
        return (
          id: null,
          front: entryFront,
          createdAt: entry['savedAt'] as String? ?? '',
        );
      }
    } catch (_) {
      // Unreadable inbox: nothing to match.
    }
  }
  return null;
}

/// The export of all local data in the JSON backup format, so old and new
/// backups are interchangeable.
String exportLocalStateJson() {
  if (_activeKind == _ActiveKind.json) {
    return File(_activePath!).readAsStringSync();
  }
  final path = localDataFilePath();
  if (!File(path).existsSync()) {
    return jsonEncode(encodeLocalStateKv(LocalSnapshot.empty));
  }
  final db = SqliteLocalStore.open(path, readOnly: true);
  try {
    return jsonEncode(encodeLocalStateKv(db.loadSnapshot()));
  } finally {
    db.close();
  }
}

/// Replaces all local data with the backup [raw] (the JSON backup format, old
/// or new). The current data is saved first: a VACUUM INTO copy of the
/// database, or a copy of the JSON file. Returns that backup's path.
String replaceLocalStateFromJson(String raw, DateTime now) {
  final decoded = jsonDecode(raw) as Map;
  final kv = {
    for (final e in decoded.entries) e.key as String: e.value as String,
  };
  final snapshot = decodeLocalStateKv(kv, strict: true);
  final path = localDataFilePath();
  final dir = p.dirname(path);

  if (_activeKind == _ActiveKind.json) {
    final backup = p.join(dir, importBackupFileName(now));
    final current = File(path);
    if (current.existsSync()) current.copySync(backup);
    current.writeAsStringSync(raw, flush: true);
    return backup;
  }

  final backup = p.join(dir, databaseBackupFileName(now));
  final db = SqliteLocalStore.open(path);
  try {
    db.ensureSchema();
    db.backupTo(backup);
    db.writeSnapshot(snapshot);
  } finally {
    db.close();
  }
  _pruneDatabaseBackups(dir);
  return backup;
}

/// Keeps only the newest [kKeepDatabaseBackups] `lingox.backup-*.db` files.
/// The names sort by time, so the newest come last.
void _pruneDatabaseBackups(String dir) {
  final backups =
      Directory(dir)
          .listSync()
          .whereType<File>()
          .map((f) => p.basename(f.path))
          .where((n) => n.startsWith('lingox.backup-') && n.endsWith('.db'))
          .toList()
        ..sort();
  if (backups.length <= kKeepDatabaseBackups) return;
  for (final name in backups.take(backups.length - kKeepDatabaseBackups)) {
    try {
      File(p.join(dir, name)).deleteSync();
    } catch (e) {
      debugPrint('[storage] could not prune $name: $e');
    }
  }
}
