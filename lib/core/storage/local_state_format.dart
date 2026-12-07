import 'dart:convert';

import 'local_store.dart';

/// What the 本地存储 card shows about the local data file.
class LocalDataInfo {
  final String path;

  /// Folder that holds [path]; import backups are written there.
  final String dir;

  /// True when [path] is the SQLite database, false for the old JSON file.
  final bool isDatabase;

  /// Null while the file has not been written yet.
  final int? size;
  final DateTime? modified;

  const LocalDataInfo({
    required this.path,
    required this.dir,
    this.isDatabase = true,
    this.size,
    this.modified,
  });
}

/// Returns null when [raw] is a LingoX state backup, otherwise a message for
/// the user. The file is a flat JSON object of string values (one per kv key),
/// each of which is itself JSON. Both the old JSON backups and the exports of
/// the SQLite version use this format.
String? validateLocalStateJson(String raw) {
  const notLingox = '这不是 LingoX 的数据文件';
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return '$notLingox（不是有效的 JSON）';
  }
  if (decoded is! Map) return notLingox;
  final settings = decoded[kLocalStateSettingsKey];
  if (settings is! String) return notLingox;
  try {
    if (jsonDecode(settings) is! Map) return notLingox;
  } catch (_) {
    return notLingox;
  }
  for (final entry in decoded.entries) {
    if (entry.key is! String || !(entry.key as String).startsWith('lingox_')) {
      return notLingox;
    }
    if (entry.value is! String) return notLingox;
    try {
      jsonDecode(entry.value as String);
    } catch (_) {
      return '数据文件已损坏（${entry.key} 无法解析）';
    }
  }
  return null;
}

/// Joins a folder and a file name with the folder's own separator.
String pathJoin(String dir, String name) {
  final sep = dir.contains('\\') && !dir.contains('/') ? '\\' : '/';
  return dir.endsWith(sep) ? '$dir$name' : '$dir$sep$name';
}

String _two(int n) => n.toString().padLeft(2, '0');

String _stamp(DateTime t, {required bool seconds}) =>
    '${t.year}${_two(t.month)}${_two(t.day)}-${_two(t.hour)}${_two(t.minute)}'
    '${seconds ? _two(t.second) : ''}';

/// File name of an export, e.g. `LingoX-backup-20261207-1403.json`. Exports
/// are always the JSON format, so old and new backups are interchangeable.
String exportFileName(DateTime t) =>
    'LingoX-backup-${_stamp(t, seconds: false)}.json';

/// File name of the automatic backup made before an import replaces the data
/// of the old JSON file, e.g. `local_state.backup-20261207-140305.json`.
String importBackupFileName(DateTime t) =>
    'local_state.backup-${_stamp(t, seconds: true)}.json';

/// File name of the automatic backup made before an import replaces the data
/// of the SQLite database, e.g. `lingox.backup-20261207-140305.db`.
String databaseBackupFileName(DateTime t) =>
    'lingox.backup-${_stamp(t, seconds: true)}.db';
