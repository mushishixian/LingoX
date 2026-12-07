// Platform file and process operations for the update service. Native
// builds use dart:io; web builds get a stub (updates are not offered there).
export 'update_files_stub.dart'
    if (dart.library.io) 'update_files_io.dart';
