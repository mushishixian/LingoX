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

  @override
  Future<String?> prepare(String text, AppSettings settings) {
    prepared.add(text);
    final gate = prepareGate;
    if (gate != null) return gate.future;
    return Future.value(path);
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
}
