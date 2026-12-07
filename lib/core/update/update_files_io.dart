import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// File and process operations used by UpdateService (dart:io).
class UpdateFiles {
  const UpdateFiles();

  /// Temporary directory root (Android: the app cache dir).
  Future<String> tempRoot() async => (await getTemporaryDirectory()).path;

  Future<void> ensureDir(String path) => Directory(path).create(recursive: true);

  /// Streams [chunks] into [path] (created or truncated). [onBytes] gets the
  /// running total. Calls [isCancelled] before each chunk and throws
  /// [UpdateFileCancelled] when it returns true; the partial file is removed.
  Future<int> writeChunks(
    String path,
    Stream<List<int>> chunks, {
    required void Function(int total) onBytes,
    required bool Function() isCancelled,
  }) async {
    final sink = File(path).openWrite();
    var total = 0;
    try {
      await for (final chunk in chunks) {
        if (isCancelled()) throw const UpdateFileCancelled();
        sink.add(chunk);
        total += chunk.length;
        onBytes(total);
      }
      await sink.close();
      return total;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      await delete(path);
      rethrow;
    }
  }

  Future<int> length(String path) => File(path).length();

  Future<String> sha256Hex(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();

  Future<void> rename(String from, String to) async {
    await File(from).rename(to);
  }

  Future<void> delete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Starts [executable] detached (it outlives this process).
  Future<void> startDetached(String executable, List<String> arguments) async {
    await Process.start(executable, arguments, mode: ProcessStartMode.detached);
  }

  String? get localAppData => Platform.environment['LOCALAPPDATA'];

  String get executablePath => Platform.resolvedExecutable;

  void exitProcess() => exit(0);
}

/// Thrown from a write when the user cancels.
class UpdateFileCancelled implements Exception {
  const UpdateFileCancelled();
}
