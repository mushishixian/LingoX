// Platform storage entry. Native builds use the SQLite database (lingox.db);
// web builds use browser localStorage.
export 'local_storage_io.dart' if (dart.library.js_interop) 'local_storage_web.dart';
