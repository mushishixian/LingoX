import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

Map<String, String>? _cache;

/// App-private directory used on Android/iOS (set by [initKvStore]).
Directory? _mobileDir;

/// Resolves where the store lives; call once before the first read.
/// Desktop keeps `~/.lingox/local_state.json`. Android and iOS apps have no
/// usable home directory, so there the store goes in the app's private
/// support directory instead.
Future<void> initKvStore() async {
  if (Platform.isAndroid || Platform.isIOS) {
    _mobileDir = await getApplicationSupportDirectory();
  }
}

File _storeFile() {
  final mobile = _mobileDir;
  if (mobile != null) {
    return File('${mobile.path}${Platform.pathSeparator}local_state.json');
  }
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
