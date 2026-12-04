export 'kv_store_stub.dart'
    if (dart.library.js_interop) 'kv_store_web.dart'
    if (dart.library.io) 'kv_store_io.dart';
