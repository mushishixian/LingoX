import 'local_store.dart';

/// Web has no access to the Rust core: always keep the Dart store.
Future<LocalStore> preferRustStore(LocalStore store) async => store;
