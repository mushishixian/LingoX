import 'dart:typed_data';

Future<String?> saveListeningAudio(
  List<int> bytes, {
  String ext = 'wav',
  String? dirOverride,
}) async => null;

String? resolveListeningAudioPath(String? fileName, {String? dirOverride}) =>
    null;

Future<void> deleteListeningAudio(
  String? fileName, {
  String? dirOverride,
}) async {}

Future<Uint8List?> readListeningAudioBytes(String path) async => null;

Future<void> writeListeningAudioBytes(String path, Uint8List bytes) async {}

Future<String?> writeTempPreviewAudio(Uint8List bytes) async => null;
