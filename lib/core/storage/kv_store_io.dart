import 'dart:convert';
import 'dart:io';

Map<String, String>? _cache;

File _storeFile() {
  final home =
      Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      Directory.systemTemp.path;
  final sep = Platform.pathSeparator;
  return File('$home$sep.lingox${sep}local_state.json');
}

Map<String, String> _ensureLoaded() {
  if (_cache != null) return _cache!;
  try {
    final file = _storeFile();
    if (file.existsSync()) {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map) {
        _cache = {
          for (final entry in decoded.entries)
            entry.key.toString(): entry.value.toString(),
        };
        return _cache!;
      }
    }
  } catch (_) {}
  _cache = <String, String>{};
  return _cache!;
}

String? readKv(String key) => _ensureLoaded()[key];

void writeKv(String key, String value) {
  final map = _ensureLoaded();
  map[key] = value;
  try {
    final file = _storeFile();
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(jsonEncode(map));
  } catch (_) {}
}
