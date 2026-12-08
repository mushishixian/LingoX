import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'local_tts_catalog.dart';
import 'local_tts_engine.dart';
import 'local_tts_models.dart';

/// What TtsService needs from offline voices. Keeps the sherpa and audio
/// plugins out of the service so tests can substitute a fake.
abstract interface class LocalTtsBackend {
  /// A WAV file for [text] with the engine/voice in [settings], or null when
  /// local TTS cannot read it (engine 'system', model not installed, platform
  /// without local TTS, unknown words, or an error) — the caller then uses the
  /// system voice.
  Future<String?> prepare(String text, AppSettings settings);

  /// Loads the model for [settings] and warms the runtime, so the first
  /// sentence is not slow. Does nothing when local TTS cannot run. Never throws.
  Future<void> warmUp(AppSettings settings);

  /// Synthesizes [text] into the cache ahead of time (same as [prepare], result
  /// ignored), so a later speak of it starts at once.
  Future<void> prefetch(String text, AppSettings settings);

  /// Plays [path]; completes when playback ends or is stopped.
  Future<void> play(String path);

  Future<void> stop();
}

/// How long the synth worker may sit idle before its model is freed. Desktop
/// keeps it loaded longer (15 min). Phones free memory sooner (10 min): a
/// reload there takes seconds, so a pause in study should not trigger one.
Duration localTtsIdleUnloadFor(TargetPlatform platform) {
  switch (platform) {
    case TargetPlatform.android:
    case TargetPlatform.iOS:
      return const Duration(minutes: 10);
    case TargetPlatform.windows:
    case TargetPlatform.macOS:
    case TargetPlatform.linux:
    case TargetPlatform.fuchsia:
      return const Duration(minutes: 15);
  }
}

/// Production backend: installed models through [LocalTtsSynth] (sherpa-onnx)
/// and one audioplayers [AudioPlayer]. Use [instance].
class DefaultLocalTtsBackend implements LocalTtsBackend {
  DefaultLocalTtsBackend({LocalTtsSynth? synth})
    : _synth =
          synth ??
          SherpaLocalTts(
            idleTimeout: localTtsIdleUnloadFor(defaultTargetPlatform),
          );

  static final DefaultLocalTtsBackend instance = DefaultLocalTtsBackend();

  final LocalTtsSynth _synth;
  Future<LocalTtsModelManager>? _manager;
  Future<String>? _formsTsv;
  bool _pruned = false;
  AudioPlayer? _player;
  Completer<void>? _playing;

  /// Syntheses still running, by cache path. A second [prepare] for the same
  /// path joins the running one instead of synthesizing twice.
  final Map<String, Future<String?>> _inFlight = {};

  /// Paths in [_inFlight] started as a background prefetch.
  final Set<String> _inFlightBackground = {};

  /// Test seam: when set, [manager] returns this instead of the real one.
  @visibleForTesting
  static LocalTtsModelManager? debugManager;

  /// Test seam: when set, the cache folder is `<debugCacheRoot>/tts_cache`
  /// instead of one under the platform temporary directory.
  @visibleForTesting
  static String? debugCacheRoot;

  /// The shared model manager (catalog, installs, downloads). The settings UI
  /// uses this same instance. Loads the catalog and refreshes it on first use.
  Future<LocalTtsModelManager> get manager {
    final debug = debugManager;
    if (debug != null) return Future.value(debug);
    return _manager ??= _createManager();
  }

  Future<LocalTtsModelManager> _createManager() async {
    final catalog = await loadLocalTtsCatalog();
    final m = LocalTtsModelManager(
      catalog: catalog,
      rootDir: () async => Directory(
        p.join((await getApplicationSupportDirectory()).path, 'tts_models'),
      ),
    );
    await m.refresh();
    return m;
  }

  Future<String> _loadFormsTsv() => _formsTsv ??= rootBundle
      .loadString('assets/dict/ecdict_forms.tsv')
      .catchError((Object _) => '');

  /// The synthesis request for [text] with the engine and voice in [settings],
  /// plus the package hash that names its cache file. Null when local TTS
  /// cannot run it (engine 'system', platform, model not installed).
  Future<({LocalTtsRequest request, String sha})?> _buildRequest(
    String text,
    AppSettings settings,
  ) async {
    final engine = settings.ttsEngine;
    if (engine != 'kokoro' && engine != 'kitten') return null;
    final platformKey = localTtsPlatformKey();
    if (platformKey == null) return null;

    final mgr = await manager;
    final model = mgr.models.where((m) => m.kind == engine).firstOrNull;
    if (model == null || !mgr.isInstalled(model.id)) return null;
    final dir = await mgr.installedDir(model.id);
    if (dir == null) return null;

    final voice = model.voiceOrDefault(
      engine == 'kokoro' ? settings.ttsKokoroVoice : settings.ttsKittenVoice,
    );
    final formsTsv = await _loadFormsTsv();
    final request = LocalTtsRequest(
      model: model,
      voice: voice,
      modelDir: dir.path,
      text: text,
      speed: settings.ttsSpeed.clamp(0.5, 1.5).toDouble(),
      formsTsv: formsTsv,
    );
    return (request: request, sha: model.packageFor(platformKey)!.sha256);
  }

  /// The `tts_cache` folder (created when missing).
  Future<Directory> _cacheDirectory() async {
    final dir = Directory(
      p.join(
        debugCacheRoot ?? (await getTemporaryDirectory()).path,
        'tts_cache',
      ),
    );
    await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<String?> prepare(String text, AppSettings settings) =>
      _prepare(text, settings, background: false);

  /// [prepare]; a [background] synthesis waits behind foreground ones.
  Future<String?> _prepare(
    String text,
    AppSettings settings, {
    required bool background,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final built = await _buildRequest(text, settings);
      if (built == null) return null;
      final request = built.request;

      final cacheDir = await _cacheDirectory();
      if (!_pruned) {
        _pruned = true;
        unawaited(pruneLocalTtsCache(cacheDir));
      }

      final path = p.join(
        cacheDir.path,
        '${localTtsCacheKey(request, built.sha)}.wav',
      );
      final running = _inFlight[path];
      if (running != null) {
        // A foreground request for a queued prefetch: asking the synth again
        // moves that job ahead (it joins it, nothing is synthesized twice).
        if (!background && _inFlightBackground.remove(path)) {
          unawaited(_synth.synthesize(request, path).then((_) {}));
        }
        return await running;
      }
      if (await File(path).exists()) {
        debugPrint('[tts] prepare cached ${sw.elapsedMilliseconds} ms');
        return path;
      }

      // Registered before any await, so a concurrent call sees it. The removal
      // runs after completion (whenComplete is always asynchronous).
      final run = _synthesizeTo(request, path, background: background);
      _inFlight[path] = run;
      if (background) _inFlightBackground.add(path);
      unawaited(
        run.whenComplete(() {
          if (identical(_inFlight[path], run)) {
            _inFlight.remove(path);
            _inFlightBackground.remove(path);
          }
        }),
      );
      final result = await run;
      if (result != null) {
        debugPrint('[tts] prepare synth ${sw.elapsedMilliseconds} ms');
      }
      return result;
    } catch (e) {
      debugPrint('[tts] prepare failed: $e');
      return null;
    }
  }

  /// Runs one synthesis into [path]. Never throws; null when it failed.
  Future<String?> _synthesizeTo(
    LocalTtsRequest request,
    String path, {
    required bool background,
  }) async {
    try {
      final result = await _synth.synthesize(
        request,
        path,
        background: background,
      );
      if (result.ok) return result.path;
      if (result.unknownWords.isNotEmpty) {
        debugPrint(
          '[tts] unknown words for ${request.model.kind}: '
          '${result.unknownWords.join(', ')}',
        );
      } else {
        debugPrint('[tts] synthesis failed: ${result.error}');
      }
      return null;
    } catch (e) {
      debugPrint('[tts] synthesis failed: $e');
      return null;
    }
  }

  @override
  Future<void> warmUp(AppSettings settings) async {
    try {
      final built = await _buildRequest('Hi.', settings);
      if (built == null) return;
      final sw = Stopwatch()..start();
      await _synth.warmUp(built.request);
      debugPrint(
        '[tts] warm-up ${settings.ttsEngine} ${sw.elapsedMilliseconds} ms',
      );
      await _wakeAudio();
    } catch (e) {
      debugPrint('[tts] warm-up failed: $e');
    }
  }

  /// On desktop, plays a short silent clip (when nothing is playing) so the
  /// audio output is initialized before the first sentence. Not used on
  /// phones, where playing would take audio focus from the user's music.
  /// Never throws.
  Future<void> _wakeAudio() async {
    try {
      final platform = defaultTargetPlatform;
      final desktop =
          platform == TargetPlatform.windows ||
          platform == TargetPlatform.linux ||
          platform == TargetPlatform.macOS;
      if (!desktop || _playing != null) return;

      final file = File(p.join((await _cacheDirectory()).path, 'silence.wav'));
      if (!await file.exists()) {
        await file.writeAsBytes(
          encodeWav16(Float32List(24000 * 300 ~/ 1000), 24000),
          flush: true,
        );
      }
      final sw = Stopwatch()..start();
      final player = _player ??= _createPlayer();
      await player.play(DeviceFileSource(file.path));
      debugPrint('[tts] audio warm-up ${sw.elapsedMilliseconds} ms');
    } catch (e) {
      debugPrint('[tts] audio warm-up failed: $e');
    }
  }

  @override
  Future<void> prefetch(String text, AppSettings settings) async {
    await _prepare(text, settings, background: true);
  }

  /// Same as [prepare]; the settings screen's 试听 (listen) button uses it.
  Future<String?> sample(String text, AppSettings settings) =>
      prepare(text, settings);

  @override
  Future<void> play(String path) async {
    _completePlayback();
    final player = _player ??= _createPlayer();
    final done = Completer<void>();
    _playing = done;
    try {
      final sw = Stopwatch()..start();
      await player.play(DeviceFileSource(path));
      debugPrint('[tts] play started ${sw.elapsedMilliseconds} ms');
    } catch (e) {
      debugPrint('[tts] playback failed: $e');
      _completePlayback(done);
    }
    return done.future;
  }

  @override
  Future<void> stop() async {
    try {
      await _player?.stop();
    } catch (e) {
      debugPrint('[tts] stop failed: $e');
    }
    _completePlayback();
  }

  AudioPlayer _createPlayer() {
    final player = AudioPlayer();
    player.onPlayerComplete.listen((_) => _completePlayback());
    return player;
  }

  /// Ends the current playback (or [only] when it is still the current one).
  void _completePlayback([Completer<void>? only]) {
    final current = _playing;
    if (current == null || (only != null && !identical(current, only))) {
      return;
    }
    _playing = null;
    if (!current.isCompleted) current.complete();
  }
}
