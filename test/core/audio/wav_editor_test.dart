import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/audio/wav_editor.dart';

void main() {
  test('parseWavPcm16 and trimAndFadeWav trim and fade edges', () {
    // 2 seconds of constant amplitude 10000 at 16kHz mono.
    const sr = 16000;
    final samples = Int16List.fromList(List<int>.filled(sr * 2, 10000));
    final raw = encodeWavPcm16(sampleRate: sr, channels: 1, samples: samples);

    final parsed = parseWavPcm16(raw);
    expect(parsed, isNotNull);
    expect(parsed!.sampleRate, sr);
    expect(parsed.channels, 1);
    expect(parsed.durationSec, closeTo(2.0, 0.001));

    // Trim [0.5, 1.5] => 1.0s with 0.2s cosine fade.
    final trimmedBytes = trimAndFadeWav(
      parsed,
      startSec: 0.5,
      endSec: 1.5,
      fadeSec: 0.2,
    );
    final trimmed = parseWavPcm16(trimmedBytes);
    expect(trimmed, isNotNull);
    expect(trimmed!.durationSec, closeTo(1.0, 0.01));
    expect(trimmed.samples.first, 0);
    expect(trimmed.samples.last, 0);
    // Middle sample stays at full amplitude.
    expect(trimmed.samples[trimmed.samples.length ~/ 2], 10000);

    // No-fade preserves original amplitude at edges.
    final noFadeBytes = trimAndFadeWav(
      parsed,
      startSec: 0.5,
      endSec: 1.5,
      fadeSec: 0,
    );
    final noFade = parseWavPcm16(noFadeBytes)!;
    expect(noFade.samples.first, 10000);
    expect(noFade.samples.last, 10000);
  });

  test('wavWaveformBars returns normalized bar count', () {
    const sr = 16000;
    final samples = Int16List(sr);
    for (var i = 0; i < sr; i++) {
      samples[i] = i < sr ~/ 2 ? 4000 : 16000;
    }
    final clip = WavClip(sampleRate: sr, channels: 1, samples: samples);
    final bars = wavWaveformBars(clip, bars: 20);
    expect(bars, hasLength(20));
    expect(bars.first, closeTo(0.25, 0.01));
    expect(bars.last, closeTo(1.0, 0.01));
  });

  test('autoTrimAndFadeWav strips silence and isolated edge bleed', () {
    const sr = 16000;
    // 0.3s silence + 0.1s stray head bleed + 0.2s pause + 1.4s main speech + 0.2s pause + 0.1s stray tail bleed + 0.3s silence = 2.6s
    final samples = Int16List(sr * 26 ~/ 10);
    void fill(double fromSec, double toSec, int amp) {
      final a = (fromSec * sr).round();
      final b = (toSec * sr).round();
      for (var i = a; i < b; i++) {
        samples[i] = amp;
      }
    }

    fill(0.3, 0.4, 8000);
    fill(0.6, 2.0, 12000);
    fill(2.2, 2.3, 8000);

    final clip = WavClip(sampleRate: sr, channels: 1, samples: samples);
    final outBytes = autoTrimAndFadeWav(clip, fadeSec: 0.15);
    final out = parseWavPcm16(outBytes)!;

    // Should keep ~1.48s (main speech + small padding) instead of 2.6s.
    expect(out.durationSec, greaterThan(1.35));
    expect(out.durationSec, lessThan(1.70));
    expect(out.samples.first, 0);
    expect(out.samples.last, 0);
    expect(out.samples[out.samples.length ~/ 2], 12000);
  });
}
