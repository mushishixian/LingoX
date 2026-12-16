import 'dart:math' as math;
import 'dart:typed_data';

/// Decoded PCM16 WAV audio clip.
class WavClip {
  const WavClip({
    required this.sampleRate,
    required this.channels,
    required this.samples,
  });

  final int sampleRate;
  final int channels;
  final Int16List samples;

  int get frameCount => channels <= 0 ? 0 : samples.length ~/ channels;

  double get durationSec =>
      sampleRate <= 0 || channels <= 0 ? 0 : frameCount / sampleRate;
}

/// Parses a standard RIFF/WAVE PCM16 buffer, or returns null when unsupported.
WavClip? parseWavPcm16(Uint8List bytes) {
  if (bytes.length < 44) return null;
  if (_tagAt(bytes, 0) != 'RIFF' || _tagAt(bytes, 8) != 'WAVE') return null;

  final view = ByteData.sublistView(bytes);
  var offset = 12;
  int? sampleRate;
  int? channels;
  int? bitsPerSample;
  int? audioFormat;
  int? dataOffset;
  int? dataLength;

  while (offset + 8 <= bytes.length) {
    final chunkId = _tagAt(bytes, offset);
    final chunkSize = view.getUint32(offset + 4, Endian.little);
    final bodyStart = offset + 8;
    if (bodyStart > bytes.length) break;

    if (chunkId == 'fmt ' && bodyStart + 16 <= bytes.length) {
      audioFormat = view.getUint16(bodyStart, Endian.little);
      channels = view.getUint16(bodyStart + 2, Endian.little);
      sampleRate = view.getUint32(bodyStart + 4, Endian.little);
      bitsPerSample = view.getUint16(bodyStart + 14, Endian.little);
    } else if (chunkId == 'data') {
      dataOffset = bodyStart;
      dataLength = math.min(chunkSize, bytes.length - bodyStart);
      break;
    }

    final padded = chunkSize + (chunkSize.isOdd ? 1 : 0);
    offset = bodyStart + padded;
  }

  if (audioFormat != 1 ||
      bitsPerSample != 16 ||
      channels == null ||
      channels < 1 ||
      sampleRate == null ||
      sampleRate <= 0 ||
      dataOffset == null ||
      dataLength == null ||
      dataLength < 2) {
    return null;
  }

  final sampleCount = dataLength ~/ 2;
  final samples = Int16List(sampleCount);
  for (var i = 0; i < sampleCount; i++) {
    samples[i] = view.getInt16(dataOffset + i * 2, Endian.little);
  }
  return WavClip(sampleRate: sampleRate, channels: channels, samples: samples);
}

/// Computes [bars] normalized amplitude bars in `[0.0, 1.0]` for waveform UI.
List<double> wavWaveformBars(WavClip clip, {int bars = 72}) {
  final totalFrames = clip.frameCount;
  if (bars <= 0 || totalFrames <= 0) {
    return List<double>.filled(math.max(0, bars), 0);
  }

  final raw = List<double>.filled(bars, 0);
  var globalMax = 0.0;
  for (var b = 0; b < bars; b++) {
    final startFrame = (b * totalFrames) ~/ bars;
    final endFrame = math.max(startFrame + 1, ((b + 1) * totalFrames) ~/ bars);
    var peak = 0;
    for (var f = startFrame; f < endFrame && f < totalFrames; f++) {
      for (var c = 0; c < clip.channels; c++) {
        final v = clip.samples[f * clip.channels + c].abs();
        if (v > peak) peak = v;
      }
    }
    final val = peak / 32768.0;
    raw[b] = val;
    if (val > globalMax) globalMax = val;
  }

  if (globalMax <= 0.0001) return raw;
  return [for (final v in raw) (v / globalMax).clamp(0.0, 1.0)];
}

/// Trims [clip] to `[startSec, endSec]` and applies a smooth cosine fade-in
/// and fade-out of [fadeSec] seconds at each end.
Uint8List trimAndFadeWav(
  WavClip clip, {
  required double startSec,
  required double endSec,
  double fadeSec = 0.15,
}) {
  final totalFrames = clip.frameCount;
  if (totalFrames == 0 || clip.sampleRate <= 0 || clip.channels <= 0) {
    return encodeWavPcm16(
      sampleRate: math.max(1, clip.sampleRate),
      channels: math.max(1, clip.channels),
      samples: Int16List(0),
    );
  }

  final dur = clip.durationSec;
  final safeStart = startSec.clamp(0.0, dur);
  final minSpan = math.min(0.15, dur);
  final safeEnd = endSec.clamp(math.min(dur, safeStart + minSpan), dur);

  var startFrame = (safeStart * clip.sampleRate).floor().clamp(
    0,
    totalFrames - 1,
  );
  var endFrame = (safeEnd * clip.sampleRate).ceil().clamp(
    startFrame + 1,
    totalFrames,
  );
  final outFrames = endFrame - startFrame;
  final outSamples = Int16List(outFrames * clip.channels);

  final fadeFrames = fadeSec <= 0
      ? 0
      : math.min(
          (fadeSec * clip.sampleRate).round(),
          (outFrames * 0.25).floor(),
        );

  for (var f = 0; f < outFrames; f++) {
    var gain = 1.0;
    if (fadeFrames > 0 && f < fadeFrames) {
      gain *= 0.5 * (1.0 - math.cos(math.pi * (f / fadeFrames)));
    }
    if (fadeFrames > 0 && f >= outFrames - fadeFrames) {
      final tail = (outFrames - 1 - f) / fadeFrames;
      gain *= 0.5 * (1.0 - math.cos(math.pi * tail));
    }
    final srcBase = (startFrame + f) * clip.channels;
    final dstBase = f * clip.channels;
    for (var c = 0; c < clip.channels; c++) {
      final scaled = (clip.samples[srcBase + c] * gain).round();
      outSamples[dstBase + c] = scaled.clamp(-32768, 32767);
    }
  }

  return encodeWavPcm16(
    sampleRate: clip.sampleRate,
    channels: clip.channels,
    samples: outSamples,
  );
}

/// Automatically trims leading/trailing silence and short edge-bleed syllables
/// separated by a pause, then applies a smooth cosine [fadeSec] edge fade.
Uint8List autoTrimAndFadeWav(WavClip clip, {double fadeSec = 0.15}) {
  final totalFrames = clip.frameCount;
  final dur = clip.durationSec;
  if (totalFrames == 0 || dur < 0.4 || clip.sampleRate <= 0) {
    return trimAndFadeWav(clip, startSec: 0, endSec: dur, fadeSec: fadeSec);
  }

  const windowSec = 0.02;
  final windowFrames = math.max(1, (clip.sampleRate * windowSec).round());
  final windowCount = (totalFrames / windowFrames).ceil();
  final rmsValues = List<double>.filled(windowCount, 0);
  var peakRms = 0.0;

  for (var w = 0; w < windowCount; w++) {
    final startF = w * windowFrames;
    final endF = math.min(totalFrames, startF + windowFrames);
    var sumSq = 0.0;
    var count = 0;
    for (var f = startF; f < endF; f++) {
      for (var c = 0; c < clip.channels; c++) {
        final s = clip.samples[f * clip.channels + c].toDouble();
        sumSq += s * s;
        count++;
      }
    }
    final rms = count > 0 ? math.sqrt(sumSq / count) : 0.0;
    rmsValues[w] = rms;
    if (rms > peakRms) peakRms = rms;
  }

  if (peakRms < 100) {
    return trimAndFadeWav(clip, startSec: 0, endSec: dur, fadeSec: fadeSec);
  }

  final silenceFloor = math.max(250.0, peakRms * 0.08);
  var firstVoice = 0;
  while (firstVoice < windowCount && rmsValues[firstVoice] < silenceFloor) {
    firstVoice++;
  }
  var lastVoice = windowCount - 1;
  while (lastVoice > firstVoice && rmsValues[lastVoice] < silenceFloor) {
    lastVoice--;
  }
  if (firstVoice >= windowCount) {
    return trimAndFadeWav(clip, startSec: 0, endSec: dur, fadeSec: fadeSec);
  }

  var startSec = math.max(0.0, firstVoice * windowSec - 0.08);
  var endSec = math.min(dur, (lastVoice + 1) * windowSec + 0.08);

  // Trim a tiny stray edge syllable separated by >= 0.16s pause near the edge.
  final gapFloor = math.max(300.0, peakRms * 0.14);
  const minGapWindows = 8;
  final span = endSec - startSec;

  final headLimit = math.min(
    lastVoice,
    firstVoice + (0.5 / windowSec).round(),
  );
  var quietRun = 0;
  for (var w = firstVoice; w <= headLimit; w++) {
    if (rmsValues[w] < gapFloor) {
      quietRun++;
    } else {
      if (quietRun >= minGapWindows) {
        final candidate = math.max(0.0, w * windowSec - 0.04);
        if (endSec - candidate >= span * 0.65) {
          startSec = candidate;
        }
        break;
      }
      quietRun = 0;
    }
  }

  final activeSpan = endSec - startSec;
  final tailLimit = math.max(
    firstVoice,
    lastVoice - (0.5 / windowSec).round(),
  );
  quietRun = 0;
  for (var w = lastVoice; w >= tailLimit; w--) {
    if (rmsValues[w] < gapFloor) {
      quietRun++;
    } else {
      if (quietRun >= minGapWindows) {
        final candidate = math.min(dur, (w + 1) * windowSec + 0.04);
        if (candidate - startSec >= activeSpan * 0.65) {
          endSec = candidate;
        }
        break;
      }
      quietRun = 0;
    }
  }

  return trimAndFadeWav(
    clip,
    startSec: startSec,
    endSec: endSec,
    fadeSec: fadeSec,
  );
}

/// Encodes [samples] into a standard 44-byte header RIFF/WAVE PCM16 buffer.
Uint8List encodeWavPcm16({
  required int sampleRate,
  required int channels,
  required Int16List samples,
}) {
  final dataLen = samples.length * 2;
  final out = Uint8List(44 + dataLen);
  final view = ByteData.sublistView(out);
  _writeTag(out, 0, 'RIFF');
  view.setUint32(4, 36 + dataLen, Endian.little);
  _writeTag(out, 8, 'WAVE');
  _writeTag(out, 12, 'fmt ');
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little);
  view.setUint16(22, channels, Endian.little);
  view.setUint32(24, sampleRate, Endian.little);
  view.setUint32(28, sampleRate * channels * 2, Endian.little);
  view.setUint16(32, channels * 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  _writeTag(out, 36, 'data');
  view.setUint32(40, dataLen, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    view.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return out;
}

String _tagAt(Uint8List bytes, int offset) =>
    String.fromCharCodes(bytes.sublist(offset, offset + 4));

void _writeTag(Uint8List bytes, int offset, String tag) {
  for (var i = 0; i < 4; i++) {
    bytes[offset + i] = tag.codeUnitAt(i);
  }
}
