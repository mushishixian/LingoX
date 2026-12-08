import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/tts/local_tts_catalog.dart';
import 'package:lingox/core/tts/local_tts_engine.dart';
import 'package:path/path.dart' as p;

LocalTtsModel _model() => LocalTtsModel.fromJson({
  'id': 'kokoro',
  'kind': 'kokoro',
  'name': 'Kokoro',
  'descriptionZh': '测试',
  'license': 'Apache-2.0',
  'sampleRate': 24000,
  'lexicons': {'en-US': 'lexicon-us.txt'},
  'defaultVoice': 'af_heart',
  'voices': [
    {'id': 'af_heart', 'sid': 3, 'labelZh': 'Heart', 'accent': 'en-US'},
    {'id': 'af_bella', 'sid': 2, 'labelZh': 'Bella', 'accent': 'en-US'},
  ],
  'packages': <String, Object?>{},
});

LocalTtsRequest _request({
  String voice = 'af_heart',
  double speed = 1.0,
  String text = 'Hello there.',
}) {
  final model = _model();
  return LocalTtsRequest(
    model: model,
    voice: model.voiceOrDefault(voice),
    modelDir: '/models/kokoro',
    text: text,
    speed: speed,
  );
}

const _sha = 'aa11bb22';

void main() {
  group('encodeWav16', () {
    test('writes a 16-bit mono PCM header with the given sample rate', () {
      final samples = Float32List.fromList([0, 0.5, -0.5, 0.25]);
      final bytes = encodeWav16(samples, 24000);
      final d = ByteData.sublistView(bytes);

      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
      expect(d.getUint32(4, Endian.little), 36 + 8);
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(bytes.sublist(12, 16)), 'fmt ');
      expect(d.getUint32(16, Endian.little), 16);
      expect(d.getUint16(20, Endian.little), 1, reason: 'PCM');
      expect(d.getUint16(22, Endian.little), 1, reason: 'mono');
      expect(d.getUint32(24, Endian.little), 24000);
      expect(d.getUint32(28, Endian.little), 48000, reason: 'byte rate');
      expect(d.getUint16(32, Endian.little), 2, reason: 'block align');
      expect(d.getUint16(34, Endian.little), 16, reason: '16-bit');
      expect(String.fromCharCodes(bytes.sublist(36, 40)), 'data');
      expect(d.getUint32(40, Endian.little), 8);
      expect(bytes.length, 44 + 8);
    });

    test('scales samples to int16 and clamps to [-1, 1]', () {
      final samples = Float32List.fromList([0, 0.5, -0.5, 2.0, -3.0, 1.0]);
      final bytes = encodeWav16(samples, 16000);
      final d = ByteData.sublistView(bytes);
      int at(int i) => d.getInt16(44 + i * 2, Endian.little);

      expect(at(0), 0);
      expect(at(1), (0.5 * 32767).round());
      expect(at(2), -(0.5 * 32767).round());
      expect(at(3), 32767, reason: 'above 1 clamps to full scale');
      expect(at(4), -32767, reason: 'below -1 clamps to negative full scale');
      expect(at(5), 32767);
    });

    test('empty input is a header with an empty data chunk', () {
      final bytes = encodeWav16(Float32List(0), 24000);
      expect(bytes.length, 44);
      expect(ByteData.sublistView(bytes).getUint32(40, Endian.little), 0);
    });
  });

  group('localTtsCacheKey', () {
    test('is a stable sha1 hex string', () {
      final a = localTtsCacheKey(_request(), _sha);
      final b = localTtsCacheKey(_request(), _sha);
      expect(a, b);
      expect(a, matches(RegExp(r'^[0-9a-f]{40}$')));
    });

    test('changes with voice, speed, text and package', () {
      final base = localTtsCacheKey(_request(), _sha);
      expect(localTtsCacheKey(_request(voice: 'af_bella'), _sha), isNot(base));
      expect(localTtsCacheKey(_request(speed: 1.2), _sha), isNot(base));
      expect(
        localTtsCacheKey(_request(text: 'Goodbye.'), _sha),
        isNot(base),
      );
      expect(localTtsCacheKey(_request(), 'cc33dd44'), isNot(base));
    });

    test('speed is compared to two decimals', () {
      expect(
        localTtsCacheKey(_request(speed: 1.001), _sha),
        localTtsCacheKey(_request(), _sha),
      );
    });
  });

  group('pruneLocalTtsCache', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tts_prune_test');
    });

    tearDown(() {
      dir.deleteSync(recursive: true);
    });

    test('deletes the oldest wav files first until under the limit', () async {
      final now = DateTime.now();
      final oldest = File('${dir.path}/a.wav')..writeAsBytesSync(List.filled(100, 0));
      final middle = File('${dir.path}/b.wav')..writeAsBytesSync(List.filled(100, 0));
      final newest = File('${dir.path}/c.wav')..writeAsBytesSync(List.filled(100, 0));
      final other = File('${dir.path}/notes.txt')..writeAsBytesSync(List.filled(500, 0));
      oldest.setLastModifiedSync(now.subtract(const Duration(days: 3)));
      middle.setLastModifiedSync(now.subtract(const Duration(days: 2)));
      newest.setLastModifiedSync(now.subtract(const Duration(days: 1)));

      // 300 bytes of wav, limit 250: only the oldest has to go.
      await pruneLocalTtsCache(dir, maxBytes: 250);
      expect(oldest.existsSync(), isFalse);
      expect(middle.existsSync(), isTrue);
      expect(newest.existsSync(), isTrue);
      expect(other.existsSync(), isTrue, reason: 'only .wav files are pruned');

      // Limit 150: the middle one goes too.
      await pruneLocalTtsCache(dir, maxBytes: 150);
      expect(middle.existsSync(), isFalse);
      expect(newest.existsSync(), isTrue);
    });

    test('a missing folder is not an error', () async {
      await pruneLocalTtsCache(Directory('${dir.path}/nope'));
    });
  });

  group('resolveLocalTtsDataDir', () {
    late Directory modelDir;

    setUp(() {
      modelDir = Directory.systemTemp.createTempSync('tts_datadir_test');
    });

    tearDown(() {
      modelDir.deleteSync(recursive: true);
    });

    test('returns empty string when espeak-ng-data is absent', () {
      expect(resolveLocalTtsDataDir(modelDir.path), '');
    });

    test('returns espeak-ng-data path when directory exists', () {
      final dataDir = Directory(p.join(modelDir.path, 'espeak-ng-data'))
        ..createSync();
      expect(resolveLocalTtsDataDir(modelDir.path), dataDir.path);
    });
  });
}
