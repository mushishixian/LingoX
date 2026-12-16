import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'local_storage.dart';

const _allowedExts = {'wav', 'webm', 'mp3', 'm4a'};
final _random = Random();

Directory _audioDir(String? dirOverride) {
  if (dirOverride != null && dirOverride.trim().isNotEmpty) {
    return Directory(dirOverride);
  }
  final dbPath = localDataFilePath();
  if (dbPath.isNotEmpty) {
    return Directory(p.join(p.dirname(dbPath), 'listening_audio'));
  }
  return Directory(p.join(Directory.systemTemp.path, 'lingox_listening_audio'));
}

bool _isSafeBasename(String? fileName) {
  if (fileName == null || fileName.trim().isEmpty) return false;
  return !fileName.contains('/') &&
      !fileName.contains('\\') &&
      !fileName.contains('..');
}

/// Saves [bytes] as a local listening clip and returns its basename.
Future<String?> saveListeningAudio(
  List<int> bytes, {
  String ext = 'wav',
  String? dirOverride,
}) async {
  if (bytes.isEmpty) return null;
  final cleanExt = ext.trim().toLowerCase();
  final safeExt = _allowedExts.contains(cleanExt) ? cleanExt : 'wav';
  final dir = _audioDir(dirOverride);
  await dir.create(recursive: true);
  final hex = _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
  final name = 'yt_${DateTime.now().millisecondsSinceEpoch}_$hex.$safeExt';
  await File(p.join(dir.path, name)).writeAsBytes(bytes, flush: true);
  return name;
}

/// Resolves [fileName] to an existing local file path, or null.
String? resolveListeningAudioPath(String? fileName, {String? dirOverride}) {
  if (!_isSafeBasename(fileName)) return null;
  final file = File(p.join(_audioDir(dirOverride).path, fileName));
  return file.existsSync() ? file.path : null;
}

Future<void> deleteListeningAudio(
  String? fileName, {
  String? dirOverride,
}) async {
  if (!_isSafeBasename(fileName)) return;
  try {
    final file = File(p.join(_audioDir(dirOverride).path, fileName));
    if (file.existsSync()) {
      await file.delete();
    }
  } catch (_) {}
}

Future<Uint8List?> readListeningAudioBytes(String path) async {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    return await file.readAsBytes();
  } catch (_) {
    return null;
  }
}

Future<void> writeListeningAudioBytes(String path, Uint8List bytes) async {
  await File(path).writeAsBytes(bytes, flush: true);
}

Future<String?> writeTempPreviewAudio(Uint8List bytes) async {
  try {
    final file = File(
      p.join(Directory.systemTemp.path, 'lingox_listening_preview.wav'),
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  } catch (_) {
    return null;
  }
}
