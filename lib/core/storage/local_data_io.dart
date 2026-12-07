import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'local_state_format.dart';
import 'local_storage.dart';

/// The 本地存储 card's view of the data file: lingox.db (size includes its
/// WAL), or the old JSON file while a migration is not complete.
Future<LocalDataInfo?> localDataInfo() async {
  final path = localDataFilePath();
  final isDatabase = localDataIsDatabase();
  final dir = p.dirname(path);
  final file = File(path);
  if (!file.existsSync()) {
    return LocalDataInfo(path: path, dir: dir, isDatabase: isDatabase);
  }
  final stat = file.statSync();
  var size = stat.size;
  var modified = stat.modified;
  if (isDatabase) {
    final wal = File('$path-wal');
    if (wal.existsSync()) {
      final walStat = wal.statSync();
      size += walStat.size;
      if (walStat.modified.isAfter(modified)) modified = walStat.modified;
    }
  }
  return LocalDataInfo(
    path: path,
    dir: dir,
    isDatabase: isDatabase,
    size: size,
    modified: modified,
  );
}

/// Writes the export into [dirPath] under the export name, in the JSON backup
/// format. Returns the new file's path.
Future<String> exportLocalDataCopy(String dirPath, DateTime now) async {
  final dest = File(p.join(dirPath, exportFileName(now)));
  await dest.parent.create(recursive: true);
  await dest.writeAsString(exportLocalStateJson(), flush: true);
  return dest.path;
}

/// Replaces all local data with the backup [json] (old or new format). The
/// current data is backed up first. Returns the backup's path.
Future<String> replaceLocalData(String json, DateTime now) async =>
    replaceLocalStateFromJson(json, now);

/// Desktop: the user's Downloads folder, or the home folder when unknown.
Future<String?> localDownloadsDirectory() async {
  try {
    final dir = await getDownloadsDirectory();
    if (dir != null) return dir.path;
  } catch (_) {}
  return Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
}

/// Temporary folder (the mobile share copies go here).
Future<String?> localTempDirectory() async =>
    (await getTemporaryDirectory()).path;

Future<String> readLocalFile(String path) => File(path).readAsString();

/// Lets the user pick a .json file. Returns its path, or null on cancel.
Future<String?> pickBackupJson() async {
  final result = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['json'],
  );
  return result.firstOrNull?.path;
}

/// Opens the system share sheet with the file (mobile: save to Files, WeChat…).
Future<void> shareLocalDataFile(String path) async {
  await SharePlus.instance.share(
    ShareParams(files: [XFile(path)], subject: p.basename(path)),
  );
}

/// The command that reveals [path] in the platform's file manager.
({String executable, List<String> arguments})? folderOpenCommand(
  TargetPlatform platform,
  String path,
) {
  switch (platform) {
    case TargetPlatform.windows:
      // explorer wants "/select," and the path as one argument.
      return (executable: 'explorer.exe', arguments: ['/select,$path']);
    case TargetPlatform.macOS:
      return (executable: 'open', arguments: ['-R', path]);
    case TargetPlatform.linux:
      return (executable: 'xdg-open', arguments: [p.dirname(path)]);
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
      return null;
  }
}

Future<void> startLocalDataProcess(
  String executable,
  List<String> arguments,
) async {
  await Process.start(executable, arguments, mode: ProcessStartMode.detached);
}
