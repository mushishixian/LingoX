import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/tts/local_tts_backend.dart';

/// Records calls; prepare returns [path] unless [prepareGate] holds it back.
class _FakeBackend implements LocalTtsBackend {
  String? path = '/cache/hello.wav';
  Completer<String?>? prepareGate;
  final List<String> prepared = [];
  final List<String> plays = [];
  Completer<void>? playDone;
  int stops = 0;
  int warmUps = 0;
  final List<String> prefetched = [];

  /// When set, prepare answers per text (missing text: null).
  Map<String, String?>? pathsByText;

  @override
  Future<String?> prepare(String text, AppSettings settings) {
    prepared.add(text);
    final gate = prepareGate;
    if (gate != null) return gate.future;
    final byText = pathsByText;
    if (byText != null) return Future.value(byText[text]);
    return Future.value(path);
  }

  @override
  Future<void> warmUp(AppSettings settings) async {
    warmUps++;
  }

  @override
  Future<void> prefetch(String text, AppSettings settings) async {
    prefetched.add(text);
  }

  @override
  Future<void> play(String p) {
    plays.add(p);
    final done = Completer<void>();
    playDone = done;
    return done.future;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

/// Lets queued microtasks and already-completed futures run.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeBackend backend;
  late TtsService tts;

  void platform(TargetPlatform p) => debugDefaultTargetPlatformOverride = p;

  void useEngine(String engine) {
    tts.configure(AppSettings(ttsEngine: engine));
  }

  setUp(() {
    // The Android test platform goes through flutter_tts; no channel is
    // mocked here, so the system path reports unavailable.
    platform(TargetPlatform.android);
    backend = _FakeBackend();
    TtsService.localBackend = backend;
    tts = TtsService();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TtsService.localBackend = DefaultLocalTtsBackend.instance;
  });

  test('kokoro with a prepared file plays it and reports started', () async {
    useEngine('kokoro');
    final seen = <String?>[];
    tts.speaking.addListener(() => seen.add(tts.speaking.value));

    final result = await tts.speak('hello world', id: 'w1');

    expect(result, TtsResult.started);
    expect(backend.prepared, ['hello world']);
    expect(backend.plays, ['/cache/hello.wav']);
    expect(tts.speaking.value, 'w1');

    backend.playDone!.complete();
    await _settle();
    expect(tts.speaking.value, isNull);
    expect(seen, contains('w1'));
  });

  test('a prepare that returns null falls back to the system voice', () async {
    useEngine('kitten');
    backend.path = null;

    final result = await tts.speak('hello world');

    expect(backend.prepared, ['hello world']);
    expect(backend.plays, isEmpty, reason: 'no offline playback');
    expect(result, isNot(TtsResult.started));
    expect(tts.speaking.value, isNull);
  });

  test('Chinese-only text never asks for an offline voice', () async {
    useEngine('kokoro');

    await tts.speak('你好世界');

    expect(backend.prepared, isEmpty);
    expect(backend.plays, isEmpty);
  });

  test('engine system never asks for an offline voice', () async {
    useEngine('system');

    await tts.speak('hello world');

    expect(backend.prepared, isEmpty);
    expect(backend.plays, isEmpty);
  });

  test('English with a local engine uses the offline voice first', () async {
    // The offline path runs before the system language check, so the result is
    // started even though the system engine would be unavailable here.
    useEngine('kokoro');

    final result = await tts.speak('hello world', language: 'en-GB');

    expect(result, TtsResult.started);
    expect(backend.prepared, ['hello world']);
    expect(backend.plays, ['/cache/hello.wav']);
  });

  test('stop during a slow prepare means no playback', () async {
    useEngine('kokoro');
    final gate = Completer<String?>();
    backend.prepareGate = gate;

    final pending = tts.speak('hello world', id: 'w2');
    // speak awaits a few platform calls before it asks for the file.
    while (backend.prepared.isEmpty) {
      await _settle();
    }
    expect(tts.speaking.value, 'w2', reason: 'marked while preparing');

    await tts.stop();
    gate.complete('/cache/late.wav');
    final result = await pending;

    expect(result, TtsResult.stopped);
    expect(backend.plays, isEmpty);
    expect(backend.stops, greaterThan(0));
    expect(tts.speaking.value, isNull);
  });

  test('stop() reaches the backend even when nothing is speaking', () async {
    await tts.stop();
    expect(backend.stops, 1);
  });

  test('warmUp loads the offline voice unless the engine is system', () async {
    useEngine('system');
    await tts.warmUp();
    expect(backend.warmUps, 0);

    useEngine('kitten');
    await tts.warmUp();
    expect(backend.warmUps, 1);
  });

  test('prefetch synthesizes English text with a local engine', () async {
    useEngine('kokoro');

    tts.prefetch('hello world');
    await _settle();

    expect(backend.prefetched, ['hello world']);
  });

  test(
    'prefetch skips Chinese text and an explicit non-English language',
    () async {
      useEngine('kokoro');

      tts.prefetch('你好世界');
      tts.prefetch('hello world', language: 'zh-CN');
      await _settle();

      expect(backend.prefetched, isEmpty);
    },
  );

  test('prefetch does nothing for the system engine', () async {
    useEngine('system');

    tts.prefetch('hello world');
    await _settle();

    expect(backend.prefetched, isEmpty);
  });

  test('prefetch does not change speaking', () async {
    useEngine('kokoro');
    final seen = <String?>[];
    tts.speaking.addListener(() => seen.add(tts.speaking.value));

    tts.prefetch('hello world');
    await _settle();

    expect(backend.prefetched, ['hello world']);
    expect(tts.speaking.value, isNull);
    expect(seen, isEmpty);
  });

  group('sentence by sentence', () {
    const text = 'Good morning. How are you today? I am fine, thanks.';

    setUp(() {
      backend.pathsByText = {
        'Good morning.': '/c/1.wav',
        'How are you today?': '/c/2.wav',
        'I am fine, thanks.': '/c/3.wav',
      };
      useEngine('kokoro');
    });

    test('plays the first sentence before the rest is generated', () async {
      expect(await tts.speak(text, id: 's'), TtsResult.started);
      // Only the first sentence was needed to start; the second is generated
      // while the first plays.
      await _settle();
      expect(backend.plays, ['/c/1.wav']);
      expect(backend.prepared, ['Good morning.', 'How are you today?']);
      expect(tts.speaking.value, 's');

      backend.playDone!.complete();
      await _settle();
      expect(backend.plays, ['/c/1.wav', '/c/2.wav']);
      expect(backend.prepared.last, 'I am fine, thanks.');

      backend.playDone!.complete();
      await _settle();
      backend.playDone!.complete();
      await _settle();
      expect(backend.plays, ['/c/1.wav', '/c/2.wav', '/c/3.wav']);
      expect(tts.speaking.value, isNull);
    });

    test('stop ends the sentences still to come', () async {
      await tts.speak(text, id: 's');
      await _settle();
      await tts.stop();
      backend.playDone!.complete();
      await _settle();
      expect(backend.plays, ['/c/1.wav']);
      expect(tts.speaking.value, isNull);
    });

    test('a replay of the same text does not keep the old run going', () async {
      await tts.speak(text, id: 's');
      await _settle();
      final firstRun = backend.playDone!;
      await tts.stop();
      await tts.speak(text, id: 's');
      firstRun.complete();
      await _settle();
      // The new run plays its own first sentence; the old run stopped.
      expect(backend.plays, ['/c/1.wav', '/c/1.wav']);
    });

    test(
      'a later sentence the offline voice cannot read ends offline playback',
      () async {
        backend.pathsByText!['How are you today?'] = null;
        await tts.speak(text, id: 's');
        await _settle();
        backend.playDone!.complete();
        await _settle();
        // The rest goes to the system voice (unavailable in tests).
        expect(backend.plays, ['/c/1.wav']);
        expect(tts.speaking.value, isNull);
      },
    );

    test('prefetch asks for each sentence', () async {
      tts.prefetch(text);
      await _settle();
      expect(backend.prefetched, [
        'Good morning.',
        'How are you today?',
        'I am fine, thanks.',
      ]);
    });
  });
}
