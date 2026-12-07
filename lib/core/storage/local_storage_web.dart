import 'package:web/web.dart' as web;

import 'local_store.dart';

/// Web keeps its data in browser localStorage, under the same keys the JSON
/// format uses. There is no file to show, back up or migrate.
Future<void> initLocalStorage() async {}

LocalStorageOpen openLocalStorage() =>
    LocalStorageOpen(store: WebLocalStore());

Future<String?> readStoredSettingsJson() async =>
    _getItem(kLocalStateSettingsKey);

String? _getItem(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

class WebLocalStore extends LocalStore {
  @override
  LocalSnapshot loadSnapshot() {
    final kv = <String, String>{};
    for (final key in kLocalStateKvKeys) {
      final value = _getItem(key);
      if (value != null) kv[key] = value;
    }
    return decodeLocalStateKv(kv);
  }

  @override
  void writeSnapshot(LocalSnapshot snapshot) {
    for (final e in encodeLocalStateKv(snapshot).entries) {
      web.window.localStorage.setItem(e.key, e.value);
    }
  }
}
