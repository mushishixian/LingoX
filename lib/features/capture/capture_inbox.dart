// Inbox for 划词翻译 cards saved from the Android popup engine. The popup runs
// in its own Flutter engine, so it cannot write the kv store (the main app
// would overwrite it). It appends to a separate file instead, and the main app
// imports that file (see AppController.initialize and its resume hook).
export 'capture_inbox_stub.dart'
    if (dart.library.io) 'capture_inbox_io.dart';
