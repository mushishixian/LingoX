// Rust + SQLite Repository Adapter
//
// Once you run `flutter_rust_bridge_codegen generate` from the project root,
// `lib/src/rust/frb_generated.dart` and `lib/src/rust/api/*.dart` will be generated.
// You can then uncomment the imports below and wire `RustBridgeRepository` in `main.dart`.
//
// Example:
// import 'package:path/path.dart' as p;
// import 'package:path_provider/path_provider.dart';
// import 'package:lingox/src/rust/frb_generated.dart';
// import 'package:lingox/src/rust/api/system.dart' as rust_system;
// import 'package:lingox/src/rust/api/chat.dart' as rust_chat;
// import 'package:lingox_core/...';
//
// In `init()`:
//   await RustLib.init();
//   final dir = await getApplicationDocumentsDirectory();
//   final dbPath = p.join(dir.path, 'lingox.sqlite');
//   await rust_system.initDatabase(dbPath: dbPath);

import 'package:lingox/core/repository/lingo_repository.dart';

/// Placeholder subclass ready to delegate to generated `flutter_rust_bridge` bindings.
/// Falls back to [LocalFallbackRepository] until codegen bindings are wired.
class RustBridgeRepository extends LocalFallbackRepository {
  RustBridgeRepository();
}
