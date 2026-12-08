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

  /// Plays [path]; completes when playback ends or is stopped.
  Future<void> play(String path);

  Future<void> stop();
}

/// Production backend: installed models through [LocalTtsSynth] (sherpa-onnx)
/// and one audioplayers [AudioPlayer]. Use [instance].
class DefaultLocalTtsBackend implements LocalTtsBackend {
  DefaultLocalTtsBackend({LocalTtsSynth? synth})
    : _synth = synth ?? SherpaLocalTts();

  static final DefaultLocalTtsBackend instance = DefaultLocalTtsBackend();

  final LocalTtsSynth _synth;
  Future<LocalTtsModelManager>? _manager;
  Future<String>? _formsTsv;
  bool _pruned = false;
  AudioPlayer? _player;
  Completer<void>? _playing;

  /// Test seam: when set, [manager] returns this instead of the real one.
  @visibleForTesting
  static LocalTtsModelManager? debugManager;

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

  @override
  Future<String?> prepare(String text, AppSettings settings) async {
    try {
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
      final sha = model.packageFor(platformKey)!.sha256;

      final cacheDir = Directory(
        p.join((await getTemporaryDirectory()).path, 'tts_cache'),
      );
      await cacheDir.create(recursive: true);
      if (!_pruned) {
        _pruned = true;
        await pruneLocalTtsCache(cacheDir);
      }

      final path = p.join(
        cacheDir.path,
        '${localTtsCacheKey(request, sha)}.wav',
      );
      if (await File(path).exists()) return path;

      final result = await _synth.synthesize(request, path);
      if (result.ok) return result.path;
      if (result.unknownWords.isNotEmpty) {
        debugPrint(
          '[tts] unknown words for $engine: ${result.unknownWords.join(', ')}',
        );
      } else {
        debugPrint('[tts] synthesis failed: ${result.error}');
      }
      return null;
    } catch (e) {
      debugPrint('[tts] prepare failed: $e');
      return null;
    }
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
      await player.play(DeviceFileSource(path));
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
