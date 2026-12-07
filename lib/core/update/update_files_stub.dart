// Web (no dart:io): updates are not offered, so these are never reached.

class UpdateFiles {
  const UpdateFiles();

  Future<String> tempRoot() => Future.error(UnsupportedError('updates'));

  Future<void> ensureDir(String path) => Future.error(UnsupportedError('updates'));

  Future<int> writeChunks(
    String path,
    Stream<List<int>> chunks, {
    required void Function(int total) onBytes,
    required bool Function() isCancelled,
  }) => Future.error(UnsupportedError('updates'));

  Future<int> length(String path) => Future.error(UnsupportedError('updates'));

  Future<String> sha256Hex(String path) => Future.error(UnsupportedError('updates'));

  Future<void> rename(String from, String to) => Future.error(UnsupportedError('updates'));

  Future<void> delete(String path) async {}

  Future<void> startDetached(String executable, List<String> arguments) =>
      Future.error(UnsupportedError('updates'));

  String? get localAppData => null;

  String get executablePath => '';

  void exitProcess() {}
}

/// Thrown from a write when the user cancels.
class UpdateFileCancelled implements Exception {
  const UpdateFileCancelled();
}
