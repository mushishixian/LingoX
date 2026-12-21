import 'package:lingox/core/storage/local_storage_io.dart';

/// Same data folder as the app's SQLite store; native crash handlers
/// (Android files/crashes, Windows %USERPROFILE%\.lingox\crashes) write here.
String crashDataDirectory() => localDataDirectory();
