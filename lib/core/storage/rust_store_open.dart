// Rust-backed store entry. Native builds try the Rust core first; web
// builds (and any platform without the native library) keep the Dart store.
export 'rust_store_open_io.dart'
    if (dart.library.js_interop) 'rust_store_open_stub.dart';
