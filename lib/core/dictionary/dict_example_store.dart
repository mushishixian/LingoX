// On-device store for user/AI-generated dictionary examples. The popup
// engine runs in its own Flutter engine, so examples live in a JSON file
// that both engines can read (see dict_example_store_io.dart); the stub
// keeps them in memory only on platforms without dart:io.
export 'dict_example_store_stub.dart'
    if (dart.library.io) 'dict_example_store_io.dart';
