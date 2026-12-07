// Platform file operations for the local data file (the kv store's JSON).
// Native builds use dart:io; web builds get a stub.
export 'local_data_stub.dart' if (dart.library.io) 'local_data_io.dart';
