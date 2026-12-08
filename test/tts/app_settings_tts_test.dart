import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';

void main() {
  test('offline TTS defaults keep the system voice', () {
    const s = AppSettings();
    expect(s.ttsEngine, 'system');
    expect(s.ttsKokoroVoice, 'af_heart');
    expect(s.ttsKittenVoice, 'expr-voice-2-f');
  });

  test('copyWith changes only the given offline TTS fields', () {
    const base = AppSettings();
    final s = base.copyWith(
      ttsEngine: 'kokoro',
      ttsKokoroVoice: 'af_bella',
    );
    expect(s.ttsEngine, 'kokoro');
    expect(s.ttsKokoroVoice, 'af_bella');
    expect(s.ttsKittenVoice, base.ttsKittenVoice);
    expect(base.ttsEngine, 'system');
  });

  test('offline TTS fields survive a JSON round-trip', () {
    final s = const AppSettings().copyWith(
      ttsEngine: 'kitten',
      ttsKokoroVoice: 'af_sky',
      ttsKittenVoice: 'expr-voice-4-m',
    );
    final back = AppSettings.fromJson(s.toJson());
    expect(back.ttsEngine, 'kitten');
    expect(back.ttsKokoroVoice, 'af_sky');
    expect(back.ttsKittenVoice, 'expr-voice-4-m');
  });

  test('missing offline TTS keys read as the defaults', () {
    final back = AppSettings.fromJson(const <String, dynamic>{});
    expect(back.ttsEngine, 'system');
    expect(back.ttsKokoroVoice, 'af_heart');
    expect(back.ttsKittenVoice, 'expr-voice-2-f');
  });

  test('mergeFromSyncJson keeps this device\'s offline TTS choices', () {
    final local = const AppSettings().copyWith(
      ttsEngine: 'kokoro',
      ttsKokoroVoice: 'af_bella',
      ttsKittenVoice: 'expr-voice-3-f',
    );
    final merged = local.mergeFromSyncJson(const <String, dynamic>{
      'ttsEngine': 'system',
      'ttsKokoroVoice': 'af_sky',
      'ttsKittenVoice': 'expr-voice-5-m',
      'ttsAccent': 'en-GB',
    });
    expect(merged.ttsEngine, 'kokoro');
    expect(merged.ttsKokoroVoice, 'af_bella');
    expect(merged.ttsKittenVoice, 'expr-voice-3-f');
    expect(merged.ttsAccent, 'en-GB', reason: 'synced fields still merge');
  });
}
