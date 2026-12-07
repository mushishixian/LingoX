// Local data files exist only where dart:io does (desktop and mobile).
// Web keeps its data in localStorage, so every action here is a no-op.

import 'package:flutter/foundation.dart';

import 'local_state_format.dart';

Future<LocalDataInfo?> localDataInfo() async => null;

Future<String> exportLocalDataCopy(String dirPath, DateTime now) =>
    throw UnsupportedError('local data files are not available on web');

Future<String> replaceLocalData(String json, DateTime now) =>
    throw UnsupportedError('local data files are not available on web');

Future<String?> localDownloadsDirectory() async => null;

Future<String?> localTempDirectory() async => null;

Future<String> readLocalFile(String path) async => '';

Future<String?> pickBackupJson() async => null;

Future<void> shareLocalDataFile(String path) async {}

({String executable, List<String> arguments})? folderOpenCommand(
  TargetPlatform platform,
  String path,
) => null;

Future<void> startLocalDataProcess(
  String executable,
  List<String> arguments,
) async {}
