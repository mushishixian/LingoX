import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'local_tts_catalog.dart';
import 'local_tts_lexicon.dart';
import 'tts_text.dart';

/// One sentence to synthesize with an installed model.
class LocalTtsRequest {
  const LocalTtsRequest({
    required this.model,
    required this.voice,
    required this.modelDir,
    required this.text,
    required this.speed,
    this.formsTsv = '',
  });

  final LocalTtsModel model;
  final LocalTtsVoice voice;

  /// Folder of the installed model (model.onnx, voices.bin, tokens.txt, ...).
  final String modelDir;
  final String text;

  /// Speaking speed multiplier, 1.0 is normal.
  final double speed;

  /// Optional ECDICT inflection table (`assets/dict/ecdict_forms.tsv`) used to
  /// synthesize missing inflected forms into a supplemental lexicon.
  final String formsTsv;
}

/// Outcome of [LocalTtsSynth.synthesize]. Exactly one of these holds:
/// [path] is set (the WAV was written), [unknownWords] is not empty (nothing
/// was generated because the lexicon lacks words), or [error] is set.
class LocalTtsSynthResult {
  const LocalTtsSynthResult({
    this.path,
    this.unknownWords = const [],
    this.error,
  });

  final String? path;
  final List<String> unknownWords;
  final String? error;

  bool get ok => path != null;
}

/// Turns text into a WAV file with a local model. Implementations never throw.
abstract interface class LocalTtsSynth {
  /// Writes the speech for [r] to [outPath]. A [background] request (prefetch)
  /// waits until no other request is queued; a repeat for the same [outPath]
  /// joins the queued or running one, and a foreground repeat moves a
  /// background one ahead.
  Future<LocalTtsSynthResult> synthesize(
    LocalTtsRequest r,
    String outPath, {
    bool background = false,
  });

  /// Loads the model for [r] if needed and runs one throwaway generation so
  /// the runtime is warm. Returns at once when that model is already loaded.
  /// Never throws.
  Future<void> warmUp(LocalTtsRequest r);

  /// Frees the model and any worker it runs in. The next call reloads it.
  Future<void> unload();
}

/// How long the worker may sit idle before its model is freed.
const kLocalTtsIdleUnload = Duration(minutes: 3);

/// Silence in milliseconds prepended to every synthesized clip. Audio devices
/// (especially Bluetooth) swallow the first 100 to 300 ms of playback, so this
/// keeps the first word from being clipped. Part of [localTtsCacheKey].
const kLocalTtsLeadInMs = 200;

/// One queued unit of worker work (see [SherpaLocalTts]).
class _LocalTtsJob {
  _LocalTtsJob(this.run, {required this.background});

  final Future<Object?> Function() run;
  bool background;
  final Completer<Object?> done = Completer<Object?>();
}

/// Synthesizes with sherpa-onnx in a long-lived worker isolate. The worker is
/// spawned on the first request and unloaded after [idleTimeout] without one.
/// Requests run one at a time: foreground requests (speech the user asked
/// for) before background ones (prefetch), each in arrival order.
class SherpaLocalTts implements LocalTtsSynth {
  SherpaLocalTts({this.idleTimeout = kLocalTtsIdleUnload});

  final Duration idleTimeout;

  Isolate? _isolate;
  ReceivePort? _recv;
  SendPort? _inbox;
  Completer<SendPort>? _ready;
  Future<SendPort>? _starting;
  final Map<int, Completer<Map<Object?, Object?>>> _pending = {};
  int _seq = 0;
  Timer? _idle;

  /// Work waiting for the worker; [_pump] runs it one job at a time.
  final List<_LocalTtsJob> _queue = [];
  bool _pumping = false;

  /// Queued or running syntheses by output path.
  final Map<String, _LocalTtsJob> _byPath = {};

  @override
  Future<LocalTtsSynthResult> synthesize(
    LocalTtsRequest r,
    String outPath, {
    bool background = false,
  }) {
    var job = _byPath[outPath];
    if (job == null) {
      final created = _LocalTtsJob(
        () => _synthesizeNow(r, outPath),
        background: background,
      );
      job = created;
      _byPath[outPath] = created;
      created.done.future.then<void>(
        (_) => _byPath.remove(outPath),
        onError: (_) => _byPath.remove(outPath),
      );
      _enqueue(created);
    } else if (!background) {
      job.background = false;
    }
    return job.done.future.then((v) => v as LocalTtsSynthResult);
  }

  @override
  Future<void> warmUp(LocalTtsRequest r) =>
      _enqueue(_LocalTtsJob(() => _warmNow(r), background: false));

  @override
  Future<void> unload() =>
      _enqueue(_LocalTtsJob(_unloadNow, background: false));

  Future<Object?> _enqueue(_LocalTtsJob job) {
    _queue.add(job);
    unawaited(_pump());
    return job.done.future;
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        final first = _queue.indexWhere((j) => !j.background);
        final job = _queue.removeAt(first < 0 ? 0 : first);
        try {
          job.done.complete(await job.run());
        } catch (e, st) {
          job.done.completeError(e, st);
        }
      }
    } finally {
      _pumping = false;
    }
  }

  /// The model fields every worker request needs, for [r].
  Map<String, Object?> _modelFields(LocalTtsRequest r) => <String, Object?>{
    'kind': r.model.kind,
    'dir': r.modelDir,
    'lexicon': r.model.lexiconFor(r.voice.accent),
    'accent': r.voice.accent,
    'formsTsv': r.formsTsv,
    'sid': r.voice.sid,
    'speed': r.speed,
    'threads': math.min(4, Platform.numberOfProcessors),
  };

  Future<void> _warmNow(LocalTtsRequest r) async {
    _idle?.cancel();
    _idle = null;
    try {
      final inbox = await _workerInbox();
      final id = ++_seq;
      final reply = Completer<Map<Object?, Object?>>();
      _pending[id] = reply;
      inbox.send(<String, Object?>{'id': id, 'op': 'warm', ..._modelFields(r)});
      await reply.future;
    } catch (_) {
      // Best effort: the first real request loads the model instead.
    } finally {
      _armIdle();
    }
  }

  Future<LocalTtsSynthResult> _synthesizeNow(
    LocalTtsRequest r,
    String outPath,
  ) async {
    _idle?.cancel();
    _idle = null;
    try {
      final inbox = await _workerInbox();
      final id = ++_seq;
      final reply = Completer<Map<Object?, Object?>>();
      _pending[id] = reply;
      inbox.send(<String, Object?>{
        'id': id,
        'op': 'synth',
        ..._modelFields(r),
        'text': r.text,
        'outPath': outPath,
      });
      final msg = await reply.future;
      final error = msg['error'];
      if (error is String) return LocalTtsSynthResult(error: error);
      final unknown = msg['unknown'];
      if (unknown is List) {
        return LocalTtsSynthResult(
          unknownWords: [for (final w in unknown) '$w'],
        );
      }
      return LocalTtsSynthResult(path: msg['path'] as String?);
    } catch (e) {
      return LocalTtsSynthResult(error: '$e');
    } finally {
      _armIdle();
    }
  }

  Future<void> _unloadNow() async {
    _idle?.cancel();
    _idle = null;
    final inbox = _inbox;
    if (inbox != null) {
      final id = ++_seq;
      final reply = Completer<Map<Object?, Object?>>();
      _pending[id] = reply;
      inbox.send(<String, Object?>{'id': id, 'op': 'unload'});
      try {
        await reply.future.timeout(const Duration(seconds: 2));
      } catch (_) {
        // The worker is stuck or gone: killing it below frees its memory.
      }
    }
    _isolate?.kill(priority: Isolate.immediate);
    _onWorkerGone();
  }

  void _armIdle() {
    _idle?.cancel();
    _idle = Timer(idleTimeout, () => unawaited(unload()));
  }

  Future<SendPort> _workerInbox() {
    final inbox = _inbox;
    if (inbox != null) return Future<SendPort>.value(inbox);
    return _starting ??= _spawn();
  }

  Future<SendPort> _spawn() async {
    final recv = ReceivePort();
    _recv = recv;
    final ready = Completer<SendPort>();
    _ready = ready;
    recv.listen((Object? msg) {
      if (msg is SendPort) {
        _inbox = msg;
        if (!ready.isCompleted) ready.complete(msg);
      } else if (msg is Map<Object?, Object?>) {
        _onReply(msg);
      } else if (msg == null) {
        _onWorkerGone();
      }
    });
    try {
      _isolate = await Isolate.spawn(
        _workerMain,
        recv.sendPort,
        onExit: recv.sendPort,
        debugName: 'local-tts',
      );
      return await ready.future;
    } catch (_) {
      _onWorkerGone();
      rethrow;
    } finally {
      _starting = null;
    }
  }

  void _onReply(Map<Object?, Object?> msg) {
    final id = msg['id'];
    if (id is! int) return;
    _pending.remove(id)?.complete(msg);
  }

  /// The worker exited or was killed: fail what it still owed us and forget it.
  void _onWorkerGone() {
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.complete(<Object?, Object?>{'error': 'local TTS worker stopped'});
      }
    }
    _pending.clear();
    final ready = _ready;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('local TTS worker stopped'));
    }
    _ready = null;
    _isolate = null;
    _inbox = null;
    _starting = null;
    _recv?.close();
    _recv = null;
  }
}

/// Entry point of the worker isolate. Messages are handled one at a time.
void _workerMain(SendPort events) {
  // A missing or broken native library must not kill the worker silently:
  // every request then answers with the load error.
  String? initError;
  try {
    sherpa.initBindings();
  } catch (e) {
    initError = 'sherpa-onnx failed to load: $e';
  }
  final inbox = ReceivePort();
  events.send(inbox.sendPort);
  final worker = _LocalTtsWorker();
  inbox.listen((Object? msg) async {
    final m = (msg as Map).cast<String, Object?>();
    final reply = initError == null
        ? await worker.handle(m)
        : <Object?, Object?>{'id': m['id'], 'error': initError};
    events.send(reply);
  });
}

/// Worker-side state: one loaded model and its lexicon keys.
class _LocalTtsWorker {
  sherpa.OfflineTts? _tts;
  String? _key;
  Set<String> _keys = {};

  Future<Map<Object?, Object?>> handle(Map<String, Object?> m) async {
    final id = m['id'];
    try {
      if (m['op'] == 'unload') {
        _free();
        return {'id': id};
      }
      if (m['op'] == 'warm') {
        await _warm(m);
        return {'id': id};
      }
      return {'id': id, ...await _synth(m)};
    } catch (e) {
      return {'id': id, 'error': '$e'};
    }
  }

  void _free() {
    _tts?.free();
    _tts = null;
    _key = null;
    _keys = {};
  }

  String _keyOf(Map<String, Object?> m) =>
      '${m['kind']}|${m['dir']}|${m['lexicon']}|${m['accent']}';

  /// Loads the model named by [m] unless it is already the loaded one.
  Future<void> _warm(Map<String, Object?> m) async {
    if (_key == _keyOf(m)) return;
    await _ensureLoaded(m);
    _tts!.generateWithConfig(
      text: 'Hi.',
      config: sherpa.OfflineTtsGenerationConfig(
        sid: m['sid'] as int,
        speed: (m['speed'] as num).toDouble(),
      ),
    );
  }

  /// Loads the model named by [m] unless it is already the loaded one.
  Future<void> _ensureLoaded(Map<String, Object?> m) async {
    final kind = m['kind'] as String;
    final dir = m['dir'] as String;
    final lexiconFile = m['lexicon'] as String;
    final key = _keyOf(m);
    if (_key != key) {
      _free();
      // espeak-ng reads every word the lexicon lacks. Packages since r2 ship
      // it; without it the native code may abort, so refuse to load.
      final dataDir = p.join(dir, 'espeak-ng-data');
      if (!Directory(dataDir).existsSync()) {
        throw StateError(
          'the model has no espeak-ng-data; download the voice again',
        );
      }
      // espeak-ng voice names: 'en' is British English ('en-gb' does not
      // exist in this espeak-ng-data and makes every sentence silent).
      final espeakLang = m['accent'] == 'en-GB' ? 'en' : 'en-us';
      final lexiconPath = lexiconFile.isEmpty ? '' : p.join(dir, lexiconFile);
      final baseEntries = lexiconPath.isEmpty
          ? <String, String>{}
          : parseLexiconEntries(await File(lexiconPath).readAsString());
      final keys = baseEntries.keys.toSet();
      var effectiveLexicon = lexiconPath;

      if (lexiconPath.isNotEmpty && !lexiconPath.contains(',')) {
        final extraPath = '$lexiconPath.extra.v1.txt';
        final extraFile = File(extraPath);
        if (!await extraFile.exists()) {
          final formsTsv = (m['formsTsv'] as String?) ?? '';
          if (formsTsv.isNotEmpty) {
            final extraContent = buildExtraLexiconContent(
              baseLexicon: baseEntries,
              ecdictFormsTsv: formsTsv,
              isBritish: lexiconFile.contains('-gb'),
              pipeSeparated: kind == 'kitten',
            );
            final tmpExtra = File(
              '$extraPath.${DateTime.now().microsecondsSinceEpoch}.tmp',
            );
            try {
              await tmpExtra.writeAsString(extraContent, flush: true);
              await tmpExtra.rename(extraPath);
            } catch (_) {
              try {
                if (await tmpExtra.exists()) await tmpExtra.delete();
              } catch (_) {}
            }
          }
        }
        if (await extraFile.exists() && !extraPath.contains(',')) {
          keys.addAll(parseLexiconKeys(await extraFile.readAsString()));
          effectiveLexicon = '$lexiconPath,$extraPath';
        }
      }

      final threads = m['threads'] as int;
      final sherpa.OfflineTtsModelConfig model;
      switch (kind) {
        case 'kokoro':
          model = sherpa.OfflineTtsModelConfig(
            kokoro: sherpa.OfflineTtsKokoroModelConfig(
              model: p.join(dir, 'model.onnx'),
              voices: p.join(dir, 'voices.bin'),
              tokens: p.join(dir, 'tokens.txt'),
              dataDir: dataDir,
              lexicon: effectiveLexicon,
              lang: espeakLang,
            ),
            numThreads: threads,
            debug: false,
          );
        case 'kitten':
          model = sherpa.OfflineTtsModelConfig(
            kitten: sherpa.OfflineTtsKittenModelConfig(
              model: p.join(dir, 'model.onnx'),
              voices: p.join(dir, 'voices.bin'),
              tokens: p.join(dir, 'tokens.txt'),
              // KittenTTS takes no lexicon here: espeak-ng phonemizes it all.
              dataDir: dataDir,
            ),
            numThreads: threads,
            debug: false,
          );
        default:
          throw ArgumentError('unknown local TTS kind "$kind"');
      }
      // One sentence per batch is the default (1.13.8 spells the option
      // maxNumSenetences).
      _tts = sherpa.OfflineTts(sherpa.OfflineTtsConfig(model: model));
      _keys = keys;
      _key = key;
    }
  }

  Future<Map<String, Object?>> _synth(Map<String, Object?> m) async {
    await _ensureLoaded(m);

    final text = expandUnknownContractions(
      expandUnknownAcronyms(normalizeForLocalTts(m['text'] as String), _keys),
      _keys,
    );
    // No unknown-word check: espeak-ng reads words the lexicon lacks.

    final audio = _tts!.generateWithConfig(
      text: text,
      config: sherpa.OfflineTtsGenerationConfig(
        sid: m['sid'] as int,
        speed: (m['speed'] as num).toDouble(),
      ),
    );
    if (audio.samples.isEmpty) return {'error': 'no audio was generated'};

    final outPath = m['outPath'] as String;
    if (await File(outPath).exists()) return {'path': outPath};

    final leadIn = audio.sampleRate * kLocalTtsLeadInMs ~/ 1000;
    final samples = Float32List(leadIn + audio.samples.length)
      ..setRange(leadIn, leadIn + audio.samples.length, audio.samples);

    final tmp = File('$outPath.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await tmp.writeAsBytes(encodeWav16(samples, audio.sampleRate), flush: true);
    try {
      await tmp.rename(outPath);
    } on FileSystemException {
      try {
        await tmp.delete();
      } catch (_) {}
      if (await File(outPath).exists()) return {'path': outPath};
      rethrow;
    }
    return {'path': outPath};
  }
}

/// A 16-bit PCM mono WAV file for [samples] at [sampleRate]. Samples outside
/// [-1, 1] are clamped; NaN becomes silence.
Uint8List encodeWav16(Float32List samples, int sampleRate) {
  const channels = 1;
  const bitsPerSample = 16;
  const bytesPerSample = bitsPerSample ~/ 8;
  final dataLength = samples.length * bytesPerSample;
  final out = ByteData(44 + dataLength);

  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      out.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  out.setUint32(4, 36 + dataLength, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  out.setUint32(16, 16, Endian.little); // fmt chunk size
  out.setUint16(20, 1, Endian.little); // PCM
  out.setUint16(22, channels, Endian.little);
  out.setUint32(24, sampleRate, Endian.little);
  out.setUint32(
    28,
    sampleRate * channels * bytesPerSample,
    Endian.little,
  ); // byte rate
  out.setUint16(32, channels * bytesPerSample, Endian.little); // block align
  out.setUint16(34, bitsPerSample, Endian.little);
  ascii(36, 'data');
  out.setUint32(40, dataLength, Endian.little);

  for (var i = 0; i < samples.length; i++) {
    final v = samples[i];
    final clamped = v.isNaN ? 0.0 : v.clamp(-1.0, 1.0).toDouble();
    out.setInt16(
      44 + i * bytesPerSample,
      (clamped * 32767).round(),
      Endian.little,
    );
  }
  return out.buffer.asUint8List();
}

/// Stable name for the audio of [r] under the package with [packageSha256].
/// Changes with the model, package, voice, speed (2 decimals), the normalized
/// text and the lead-in version, so clips cached without lead-in are not reused.
String localTtsCacheKey(LocalTtsRequest r, String packageSha256) {
  final raw =
      '${r.model.id}|$packageSha256|${r.voice.id}|'
      '${r.speed.toStringAsFixed(2)}|${normalizeForLocalTts(r.text)}'
      '|lead$kLocalTtsLeadInMs';
  return sha1.convert(utf8.encode(raw)).toString();
}

/// Deletes the oldest `.wav` files in [dir] (by modified time) until their
/// total size is at most [maxBytes]. A missing folder is not an error.
Future<void> pruneLocalTtsCache(
  Directory dir, {
  int maxBytes = 200 * 1024 * 1024,
}) async {
  if (!await dir.exists()) return;
  final entries = <({File file, FileStat stat})>[];
  var total = 0;
  await for (final e in dir.list()) {
    if (e is! File || !e.path.endsWith('.wav')) continue;
    final stat = await e.stat();
    total += stat.size;
    entries.add((file: e, stat: stat));
  }
  entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
  for (final e in entries) {
    if (total <= maxBytes) break;
    try {
      await e.file.delete();
      total -= e.stat.size;
    } on FileSystemException {
      // Busy or already gone: try the next one.
    }
  }
}
