import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/storage/local_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'subtitle_aligner.dart';
import 'wav_editor.dart';

const _modelUrl =
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/'
    'sherpa-onnx-nemo-ctc-en-conformer-small.tar.bz2';

/// Offline English ASR aligner powered by `sherpa_onnx` NeMo CTC. When
/// installed, trims recorded listening clips to the exact spoken subtitle
/// boundaries.
class ListeningAligner {
  ListeningAligner._();

  static final ListeningAligner instance = ListeningAligner._();

  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  bool _downloading = false;
  double _progress = 0;
  String? _error;

  bool get isInstalled => _resolveModelFiles() != null;
  bool get downloading => _downloading;
  double get progress => _progress;
  String? get error => _error;

  Directory _modelDir() {
    final dbPath = localDataFilePath();
    final base = dbPath.isNotEmpty
        ? p.dirname(dbPath)
        : Directory.systemTemp.path;
    return Directory(p.join(base, 'asr_models', 'nemo-ctc-en-small'));
  }

  ({String modelPath, String tokensPath})? _resolveModelFiles() {
    final dir = _modelDir();
    if (!dir.existsSync()) return null;
    final tokens = File(p.join(dir.path, 'tokens.txt'));
    if (!tokens.existsSync()) return null;
    final int8 = File(p.join(dir.path, 'model.int8.onnx'));
    if (int8.existsSync()) {
      return (modelPath: int8.path, tokensPath: tokens.path);
    }
    final fp32 = File(p.join(dir.path, 'model.onnx'));
    if (fp32.existsSync()) {
      return (modelPath: fp32.path, tokensPath: tokens.path);
    }
    return null;
  }

  void _notify() {
    changes.value++;
  }

  Future<bool> downloadModel() async {
    if (_downloading) return false;
    _downloading = true;
    _progress = 0;
    _error = null;
    _notify();

    final client = http.Client();
    final tempArchive = File(
      p.join(Directory.systemTemp.path, 'lingox_nemo_ctc_en.tar.bz2'),
    );
    try {
      final req = http.Request('GET', Uri.parse(_modelUrl));
      final res = await client.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final total = res.contentLength ?? 0;
      var received = 0;
      final sink = tempArchive.openWrite();
      try {
        await for (final chunk in res.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final next = (received / total).clamp(0.0, 0.95);
            if (next - _progress >= 0.02) {
              _progress = next;
              _notify();
            }
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      _progress = 0.96;
      _notify();

      final targetDir = _modelDir().path;
      final archivePath = tempArchive.path;
      await Isolate.run(() => _extractModelArchive(archivePath, targetDir));

      _progress = 1.0;
      _downloading = false;
      _notify();
      return isInstalled;
    } catch (e) {
      _error = '$e';
      _downloading = false;
      _notify();
      return false;
    } finally {
      client.close();
      try {
        if (tempArchive.existsSync()) tempArchive.deleteSync();
      } catch (_) {}
    }
  }

  Future<void> deleteModel() async {
    if (_downloading) return;
    final dir = _modelDir();
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
    _error = null;
    _notify();
  }

  /// Recognizes [wavBytes] locally and trims it to the [subtitle] boundaries
  /// with smooth [fadeSec] edge fades. Returns null if the model is missing or
  /// alignment confidence is too low.
  Future<Uint8List?> alignAndTrimWav(
    Uint8List wavBytes,
    String subtitle, {
    double fadeSec = 0.15,
  }) async {
    final files = _resolveModelFiles();
    if (files == null) return null;
    final clip = parseWavPcm16(wavBytes);
    if (clip == null || clip.frameCount == 0 || clip.durationSec < 0.4) {
      return null;
    }

    final mono = Float32List(clip.frameCount);
    for (var f = 0; f < clip.frameCount; f++) {
      var sum = 0.0;
      for (var c = 0; c < clip.channels; c++) {
        sum += clip.samples[f * clip.channels + c] / 32768.0;
      }
      mono[f] = sum / clip.channels;
    }

    try {
      final decoded = await Isolate.run(
        () => _recognizeInIsolate(
          modelPath: files.modelPath,
          tokensPath: files.tokensPath,
          samples: mono,
          sampleRate: clip.sampleRate,
        ),
      );
      final words = mergeBpeTokens(
        decoded.tokens,
        decoded.timestamps,
        clip.durationSec,
      );
      final span = alignSubtitleToWords(subtitle, words, clip.durationSec);
      if (span == null) return null;
      return trimAndFadeWav(
        clip,
        startSec: span.startSec,
        endSec: span.endSec,
        fadeSec: fadeSec,
      );
    } catch (e) {
      debugPrint('[listening-aligner] failed: $e');
      return null;
    }
  }
}

void _extractModelArchive(String archivePath, String targetDir) {
  final rawBytes = File(archivePath).readAsBytesSync();
  final tarBytes = BZip2Decoder().decodeBytes(rawBytes);
  final archive = TarDecoder().decodeBytes(tarBytes);

  final outDir = Directory(targetDir);
  if (outDir.existsSync()) {
    outDir.deleteSync(recursive: true);
  }
  outDir.createSync(recursive: true);

  for (final file in archive) {
    if (!file.isFile) continue;
    final base = p.basename(file.name);
    if (base == 'tokens.txt' || base.endsWith('.onnx')) {
      final content = file.content as List<int>;
      File(p.join(outDir.path, base)).writeAsBytesSync(content, flush: true);
    }
  }
}

({List<String> tokens, List<double> timestamps}) _recognizeInIsolate({
  required String modelPath,
  required String tokensPath,
  required Float32List samples,
  required int sampleRate,
}) {
  sherpa.initBindings();
  final recognizer = sherpa.OfflineRecognizer(
    sherpa.OfflineRecognizerConfig(
      feat: const sherpa.FeatureConfig(sampleRate: 16000, featureDim: 80),
      model: sherpa.OfflineModelConfig(
        nemoCtc: sherpa.OfflineNemoEncDecCtcModelConfig(model: modelPath),
        tokens: tokensPath,
        numThreads: 2,
        debug: false,
        provider: 'cpu',
      ),
    ),
  );
  final stream = recognizer.createStream();
  try {
    stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
    recognizer.decode(stream);
    final result = recognizer.getResult(stream);
    return (tokens: result.tokens, timestamps: result.timestamps);
  } finally {
    stream.free();
    recognizer.free();
  }
}
