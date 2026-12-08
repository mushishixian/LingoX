import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/tts/local_tts_backend.dart';
import 'package:lingox/core/tts/local_tts_catalog.dart';
import 'package:lingox/core/tts/local_tts_engine.dart';
import 'package:lingox/core/tts/local_tts_models.dart';

const _sha = 'aa11bb22cc33';

LocalTtsCatalog _catalog() {
  return parseLocalTtsCatalog(
    jsonEncode({
      'version': 1,
      'baseUrl': 'https://files.test/tts/',
      'models': [
        {
          'id': 'kokoro',
          'kind': 'kokoro',
          'name': 'Kokoro',
          'descriptionZh': '测试模型',
          'license': 'Apache-2.0',
          'sampleRate': 24000,
          'lexicons': {'en-US': 'lexicon-us.txt'},
          'defaultVoice': 'af_heart',
          'voices': [
            {'id': 'af_heart', 'sid': 0, 'labelZh': 'Heart', 'accent': 'en-US'},
          ],
          'packages': {
            'android': {
              'file': 'kokoro.zip',
              'bytes': 1,
              'sha256': _sha,
              'installedBytes': 1,
            },
          },
        },
      ],
    }),
  );
}

/// Synthesis that waits for [gate] and counts the calls. Writes no file.
class _GateSynth implements LocalTtsSynth {
  int calls = 0;
  final List<bool> backgroundFlags = [];
  final Completer<void> started = Completer<void>();
  final Completer<void> gate = Completer<void>();

  @override
  Future<LocalTtsSynthResult> synthesize(
    LocalTtsRequest r,
    String outPath, {
    bool background = false,
  }) async {
    calls++;
    backgroundFlags.add(background);
    if (!started.isCompleted) started.complete();
    await gate.future;
    return LocalTtsSynthResult(path: outPath);
  }

  @override
  Future<void> warmUp(LocalTtsRequest r) async {}

  @override
  Future<void> unload() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('localTtsIdleUnloadFor', () {
    test('phones free the model after 10 minutes', () {
      expect(
        localTtsIdleUnloadFor(TargetPlatform.android),
        const Duration(minutes: 10),
      );
      expect(
        localTtsIdleUnloadFor(TargetPlatform.iOS),
        const Duration(minutes: 10),
      );
    });

    test('desktop keeps the model for 15 minutes', () {
      for (final p in [
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      ]) {
        expect(
          localTtsIdleUnloadFor(p),
          const Duration(minutes: 15),
          reason: '$p',
        );
      }
    });
  });

  group('DefaultLocalTtsBackend in-flight dedupe', () {
    late Directory root;
    late Directory cacheRoot;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      root = await Directory.systemTemp.createTemp('tts_models_test');
      cacheRoot = await Directory.systemTemp.createTemp('tts_cache_test');
      // Mark kokoro as installed: the marker holds the package sha256.
      final modelDir = Directory('${root.path}/kokoro')..createSync();
      File('${modelDir.path}/.installed').writeAsStringSync(_sha);
      final mgr = LocalTtsModelManager(
        catalog: _catalog(),
        rootDir: () async => root,
        platformKey: 'android',
      );
      await mgr.refresh();
      DefaultLocalTtsBackend.debugManager = mgr;
      DefaultLocalTtsBackend.debugCacheRoot = cacheRoot.path;
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      DefaultLocalTtsBackend.debugManager = null;
      DefaultLocalTtsBackend.debugCacheRoot = null;
      root.deleteSync(recursive: true);
      cacheRoot.deleteSync(recursive: true);
    });

    test('two prepares of the same text share one synthesis', () async {
      final synth = _GateSynth();
      final backend = DefaultLocalTtsBackend(synth: synth);
      const settings = AppSettings(ttsEngine: 'kokoro');

      final first = backend.prepare('hello world', settings);
      await synth.started.future;
      final second = backend.prepare('hello world', settings);
      // The second call does some real file-system work before it looks for
      // the running synthesis; let it get there while the first is still busy.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      synth.gate.complete();

      final results = await Future.wait([first, second]);
      expect(synth.calls, 1);
      expect(results[0], isNotNull);
      expect(results[1], results[0]);

      // Once the first run has finished, a new prepare synthesizes again.
      await backend.prepare('hello world', settings);
      expect(synth.calls, 2);
    });

    test(
      'a press for a queued prefetch asks the synth to run it first',
      () async {
        final synth = _GateSynth();
        final backend = DefaultLocalTtsBackend(synth: synth);
        const settings = AppSettings(ttsEngine: 'kokoro');

        final prefetch = backend.prefetch('hello world', settings);
        await synth.started.future;
        final press = backend.prepare('hello world', settings);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        synth.gate.complete();
        await prefetch;
        expect(await press, isNotNull);
        // The real synth joins the second call to the first job and moves it
        // ahead of other background work.
        expect(synth.backgroundFlags, [true, false]);
      },
    );
  });
}
