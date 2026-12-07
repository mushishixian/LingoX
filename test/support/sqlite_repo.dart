import 'dart:io';

import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/storage/local_store.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';

/// Opens repositories on fresh SQLite databases under a temp folder, for
/// tests that must run against the real store. Call [closeAll] in tearDown.
class SqliteTestRepos {
  SqliteTestRepos(this.root);

  final Directory root;
  final List<LocalStore> _stores = [];
  int _count = 0;

  /// A new database in its own folder, with the schema created.
  LocalFallbackRepository create() {
    final dir = Directory('${root.path}/repo_${_count++}')
      ..createSync(recursive: true);
    final store = SqliteLocalStore.open('${dir.path}/lingox.db');
    store.ensureSchema();
    _stores.add(store);
    return LocalFallbackRepository(store: store);
  }

  /// A new repository on the database file at [dbPath] (an existing one is
  /// reopened: this is how persistence is tested).
  LocalFallbackRepository reopen(String dbPath) {
    final store = SqliteLocalStore.open(dbPath);
    store.ensureSchema();
    _stores.add(store);
    return LocalFallbackRepository(store: store);
  }

  void closeAll() {
    for (final s in _stores) {
      s.close();
    }
    _stores.clear();
  }
}
