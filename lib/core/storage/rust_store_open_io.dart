import 'dart:io';

import 'package:flutter/foundation.dart';

import 'local_store.dart';
import 'rust_local_store.dart';
import 'sqlite_local_store.dart';

/// Replaces a Dart SQLite [store] with the Rust-backed store when the
/// native library is available; returns the original store otherwise.
/// The Dart store is closed only after the Rust one opened successfully.
Future<LocalStore> preferRustStore(LocalStore store) async {
  if (store is! SqliteLocalStore) return store;
  final libraryPath = _findLibrary();
  if (libraryPath == null) return store;
  final rustStore = await RustLocalStore.tryOpen(
    store.path,
    libraryPath: libraryPath,
  );
  if (rustStore == null) return store;
  store.close();
  debugPrint('[storage] using rust store for ${store.path}');
  return rustStore;
}

String? _findLibrary() {
  final String stem;
  final String ext;
  switch (Platform.operatingSystem) {
    case 'windows':
      stem = 'lingox_core';
      ext = '.dll';
    case 'macos':
      stem = 'liblingox_core';
      ext = '.dylib';
    case 'linux' || 'android':
      stem = 'liblingox_core';
      ext = '.so';
    default:
      return null;
  }
  final fileName = '$stem$ext';
  final candidates = <String>[
    // Beside the executable (release builds copy it there, see the
    // windows/linux runner CMake post-build steps).
    '${File(Platform.resolvedExecutable).parent.path}/$fileName',
    // Dev runs from the project root: this repo's cargo output.
    'rust/target/release/$fileName',
    'rust/target/debug/$fileName',
  ];
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  // Android: the library is packaged in the APK's native lib directory,
  // which dlopen finds by bare file name.
  if (Platform.operatingSystem == 'android') return fileName;
  return null;
}
