import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../models/models.dart';
import '../tts/local_tts_backend.dart';
import '../tts/tts_text.dart';

/// Outcome of [TtsService.speak].
enum TtsResult { started, stopped, failed, unavailable }

/// Whether speech can run on this device, for the hint shown to the user.
enum TtsAvailability { ok, noEngine, missingLanguageData, unsupported }

/// An installed system voice.
class TtsVoice {
  final String name;
  final String locale;

  const TtsVoice({required this.name, required this.locale});
}

/// Reads words and sentences aloud with the device's system voices. Windows
/// uses the runner's own WinRT speech channel (`lingox/tts`, see
/// windows/runner/tts_windows.cpp); other platforms use `flutter_tts`.
/// English text can instead be read by an installed offline voice when
/// [AppSettings.ttsEngine] is not 'system' (see [localBackend]); when that
/// voice cannot be used, the system voice speaks.
///
/// Use [instance]; it is one shared engine per process. Tests can swap it with
/// a subclass through the [instance] setter.
///
/// Speed: the UI multiplier (0.5-1.5, [AppSettings.ttsSpeed]) is converted to
/// the plugin's rate by [speechRate]: Android and iOS treat 0.5 as normal, so
/// `rate = 0.5 * speed`; Windows (WinRT) sets `SpeakingRate = rate + 0.5` and
/// treats 1.0 as normal, so `rate = speed - 0.5`.
class TtsService {
  TtsService();

  static TtsService? _instance;

  /// Shared engine, created on first use.
  static TtsService get instance => _instance ??= TtsService();

  @visibleForTesting
  static set instance(TtsService s) => _instance = s;

  /// Windows speech channel, implemented in windows/runner/tts_windows.cpp.
  static const MethodChannel _nativeChannel = MethodChannel('lingox/tts');

  /// Offline voices for English. Tests replace it with a fake; null disables
  /// offline voices.
  static LocalTtsBackend? localBackend = DefaultLocalTtsBackend.instance;

  /// Whether speech goes through [_nativeChannel] instead of flutter_tts.
  static bool get _useNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static final RegExp _cjk = RegExp('[一-鿿]');
  static final RegExp _latin = RegExp('[A-Za-z]');
  static const int _maxChars = 600;

  final ValueNotifier<String?> _speaking = ValueNotifier<String?>(null);
  FlutterTts? _engine;
  String _accent = 'en-US';
  double _speed = 1.0;
  String _voice = '';
  String _systemEngine = '';
  String? _appliedSystemEngine;
  AppSettings _settings = const AppSettings();

  /// End/cancel events still expected from utterances that [stop] interrupted,
  /// and when that expectation expires. See [_onUtteranceEnded].
  int _staleEnds = 0;
  DateTime _staleUntil = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _staleWindow = Duration(seconds: 2);

  List<TtsVoice>? _voiceCache;
  final Map<String, bool> _langAvailable = {};

  /// Windows: the native id of the utterance that is speaking. Each speak gets
  /// a fresh id, so an event from an earlier utterance never clears a newer one.
  String? _nativeId;
  int _utteranceSeq = 0;
  bool _nativeHandlerSet = false;

  /// Id of the text currently speaking, or null when idle.
  ValueListenable<String?> get speaking => _speaking;

  /// Applies accent, speed, voice and system engine from [settings]. Cheap;
  /// call on change.
  void configure(AppSettings settings) {
    _accent = settings.ttsAccent == 'en-GB' ? 'en-GB' : 'en-US';
    _speed = settings.ttsSpeed.clamp(0.5, 1.5).toDouble();
    _voice = settings.ttsVoice;
    if (settings.ttsSystemEngine != _systemEngine) {
      _systemEngine = settings.ttsSystemEngine;
      _voiceCache = null;
      _langAvailable.clear();
    }
    _settings = settings;
  }

  /// Speaks [text]. Calling again with the id that is already speaking stops
  /// it (toggle) and returns [TtsResult.stopped]. Otherwise the current
  /// utterance is stopped and [text] is spoken. [id] defaults to [text].
  /// [language] null means detect: CJK-only text uses zh-CN, else the
  /// configured accent.
  Future<TtsResult> speak(String text, {String? id, String? language}) async {
    final key = id ?? text;
    if (_speaking.value == key) {
      await stop();
      return TtsResult.stopped;
    }
    if (!_platformSupported) return TtsResult.unavailable;
    final spoken = cleanText(text);
    if (spoken.isEmpty) return TtsResult.failed;

    await stop();
    final requested = language ?? detectLanguage(spoken, _accent);
    final backend = localBackend;
    // The offline voice never needs the system language check, so try it
    // first; on Windows that check initializes the system engine and is slow.
    if (backend != null &&
        requested.startsWith('en') &&
        _settings.ttsEngine != 'system') {
      final local = await _speakLocal(key, spoken, backend, requested);
      if (local != null) return local;
    }
    return _speakSystem(key, spoken, requested);
  }

  /// Speaks [spoken] with the system voice in [requested] (or the closest
  /// available English).
  Future<TtsResult> _speakSystem(
    String key,
    String spoken,
    String requested,
  ) async {
    final lang = await _resolveLanguage(requested);
    if (_useNative) return _speakNative(key, spoken, lang);
    _speaking.value = key;
    try {
      await _ensureSystemEngine();
      final tts = _tts;
      await tts.awaitSpeakCompletion(false);
      await tts.setSpeechRate(speechRate(_speed, defaultTargetPlatform));
      final langResult = await tts.setLanguage(lang);
      if (langResult is num && langResult == 0) {
        _speaking.value = null;
        return TtsResult.unavailable;
      }
      final voice = await _voiceFor(lang);
      if (voice != null) {
        await tts.setVoice({'name': voice.name, 'locale': voice.locale});
      }
      final started = await tts.speak(spoken);
      if (started is num && started == 0) {
        _speaking.value = null;
        return TtsResult.failed;
      }
      return TtsResult.started;
    } on Exception {
      // MissingPluginException (tests, unsupported platforms) or PlatformException.
      _speaking.value = null;
      return TtsResult.unavailable;
    }
  }

  /// Bumped by every offline utterance and every [stop]; a playback loop
  /// whose run number is no longer current ends (see [_playLocal]).
  int _localRun = 0;

  /// Stops the current utterance, if any. Never throws.
  Future<void> stop() async {
    _localRun++;
    final backend = localBackend;
    if (backend != null) {
      try {
        await backend.stop();
      } catch (_) {
        // Playback plugin missing or already gone: nothing to stop.
      }
    }
    if (_useNative) {
      _nativeId = null;
      _speaking.value = null;
      try {
        await _nativeChannel.invokeMethod<void>('stop');
      } on Exception {
        // Plugin missing or engine gone: nothing to stop.
      }
      return;
    }
    if (_speaking.value != null) {
      // The engine reports the interrupted utterance's end/cancel later. Those
      // events must not clear whatever is spoken next (see _onUtteranceEnded).
      _staleEnds++;
      _staleUntil = DateTime.now().add(_staleWindow);
    }
    _speaking.value = null;
    if (!_platformSupported) return;
    try {
      await _tts.stop();
    } on Exception {
      // Plugin missing or engine gone: nothing to stop.
    }
  }

  /// Loads the offline voice for the configured engine so the first English
  /// sentence starts sooner. Does nothing for the system voice. Never throws.
  Future<void> warmUp() async {
    final backend = localBackend;
    if (backend == null || _settings.ttsEngine == 'system') return;
    try {
      await backend.warmUp(_settings);
    } catch (_) {
      // Best effort: speak() loads the voice when it needs it.
    }
  }

  /// Synthesizes English [text] with the offline voice in the background, so a
  /// later [speak] of it starts quickly. Does not change [speaking].
  void prefetch(String text, {String? language}) {
    final backend = localBackend;
    if (backend == null || _settings.ttsEngine == 'system') return;
    final spoken = cleanText(text);
    if (spoken.isEmpty) return;
    final lang = language ?? detectLanguage(spoken, _accent);
    if (!lang.startsWith('en')) return;
    // Sentence by sentence, the same pieces speak() asks for.
    for (final part in splitForLocalTts(spoken)) {
      unawaited(
        Future<void>.sync(
          () => backend.prefetch(part, _settings),
        ).catchError((Object _) {}),
      );
    }
  }

  /// Installed Android system TTS engine package names. Empty on other
  /// platforms or when unavailable.
  Future<List<String>> systemEngines() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const [];
    }
    try {
      final raw = await _tts.getEngines;
      if (raw is! List) return const [];
      final seen = <String>{};
      final out = <String>[];
      for (final item in raw) {
        final pkg = item?.toString().trim() ?? '';
        if (pkg.isEmpty || !seen.add(pkg)) continue;
        out.add(pkg);
      }
      return out;
    } on Exception {
      return const [];
    }
  }

  Future<void> _ensureSystemEngine() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (_appliedSystemEngine == null && _systemEngine.isEmpty) return;
    if (_appliedSystemEngine == _systemEngine) return;
    try {
      final String target;
      if (_systemEngine.isNotEmpty) {
        target = _systemEngine;
      } else {
        final def = await _tts.getDefaultEngine;
        if (def is! String || def.isEmpty) return;
        target = def;
      }
      await _tts.setEngine(target);
      _appliedSystemEngine = _systemEngine;
      _voiceCache = null;
      _langAvailable.clear();
    } on Exception {
      // MissingPluginException or engine unavailable: degrade gracefully.
    }
  }

  /// Installed voices, optionally only those whose locale is [languagePrefix]
  /// (e.g. 'en' matches en-US and en-GB). Empty when unavailable.
  Future<List<TtsVoice>> voices({String? languagePrefix}) async {
    if (!_platformSupported) return const [];
    try {
      if (!_useNative) await _ensureSystemEngine();
      final raw = _useNative
          ? await _nativeChannel.invokeMethod<Object?>('voices')
          : await _tts.getVoices;
      if (raw is! List) return const [];
      final prefix = languagePrefix == null
          ? null
          : _normalizeLocale(languagePrefix);
      final out = <TtsVoice>[];
      for (final v in raw) {
        if (v is! Map) continue;
        final name = v['name']?.toString() ?? '';
        final locale = v['locale']?.toString() ?? '';
        if (name.isEmpty) continue;
        if (prefix != null) {
          final l = _normalizeLocale(locale);
          if (l != prefix && !l.startsWith('$prefix-')) continue;
        }
        out.add(TtsVoice(name: name, locale: locale));
      }
      return out;
    } on Exception {
      return const [];
    }
  }

  /// Whether speech can run for the configured accent on this device.
  Future<TtsAvailability> availability() async {
    if (!_platformSupported) return TtsAvailability.unsupported;
    try {
      final all = await voices();
      if (all.isEmpty) return TtsAvailability.noEngine;
      return await _hasLanguage(_accent)
          ? TtsAvailability.ok
          : TtsAvailability.missingLanguageData;
    } on Exception {
      return TtsAvailability.noEngine;
    }
  }

  /// Language for [text]: zh-CN when it has CJK and no Latin letters,
  /// otherwise [accent].
  @visibleForTesting
  static String detectLanguage(String text, String accent) {
    return _cjk.hasMatch(text) && !_latin.hasMatch(text) ? 'zh-CN' : accent;
  }

  /// Plain text for the synthesizer: drops Markdown markup, phonetic
  /// transcriptions (/…/) and [bracketed] content, collapses whitespace and
  /// caps the length.
  @visibleForTesting
  static String cleanText(String input) {
    var t = input.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
    t = t.replaceAll(RegExp(r'/[^/\s]{1,40}/'), ' ');
    t = t
        .split('\n')
        .map(
          (line) => line
              .replaceFirst(RegExp(r'^\s*#{1,6}\s+'), '')
              .replaceFirst(RegExp(r'^\s*>+\s*'), '')
              .replaceFirst(RegExp(r'^\s*[-+*]\s+'), ''),
        )
        .join(' ');
    t = t.replaceAll(RegExp(r'[*_`]'), '');
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length > _maxChars) t = t.substring(0, _maxChars).trimRight();
    return t;
  }

  /// True when [text] (after stripping Markdown) contains Latin letters and
  /// no CJK characters.
  static bool isPureEnglish(String text) {
    final cleaned = cleanText(text);
    return cleaned.isNotEmpty &&
        _latin.hasMatch(cleaned) &&
        !_cjk.hasMatch(cleaned);
  }

  /// The English to read aloud from [text], or null unless [text] is pure
  /// English (contains Latin letters and no CJK characters).
  static String? englishForSpeech(String text) {
    final cleaned = cleanText(text);
    if (cleaned.isEmpty ||
        !_latin.hasMatch(cleaned) ||
        _cjk.hasMatch(cleaned)) {
      return null;
    }
    return cleaned;
  }

  /// Plugin rate for a UI [speed] on [platform]; see the class docs.
  @visibleForTesting
  static double speechRate(double speed, TargetPlatform platform) {
    return platform == TargetPlatform.windows ? speed - 0.5 : speed * 0.5;
  }

  static bool get _platformSupported {
    if (kIsWeb) return false;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.windows:
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return true;
      case TargetPlatform.linux:
      case TargetPlatform.fuchsia:
        return false;
    }
  }

  static String _normalizeLocale(String s) =>
      s.trim().toLowerCase().replaceAll('_', '-');

  static String _primaryLanguage(String lang) =>
      _normalizeLocale(lang).split('-').first;

  FlutterTts get _tts {
    final existing = _engine;
    if (existing != null) return existing;
    final engine = FlutterTts();
    engine.setCompletionHandler(_onUtteranceEnded);
    engine.setCancelHandler(_onUtteranceEnded);
    engine.setErrorHandler((_) => _onUtteranceEnded());
    return _engine = engine;
  }

  /// End, cancel and error events from the engine. Events that belong to an
  /// utterance interrupted by [stop] arrive after the new speak started, so
  /// they are swallowed while [_staleEnds] is positive and the window is open.
  /// The window also bounds the count, so a missing event cannot leave it
  /// stuck and hide a later real completion.
  void _onUtteranceEnded() {
    if (_staleEnds > 0 && DateTime.now().isBefore(_staleUntil)) {
      _staleEnds--;
      return;
    }
    _staleEnds = 0;
    _speaking.value = null;
  }

  @visibleForTesting
  void debugUtteranceEnded() => _onUtteranceEnded();

  /// Speaks [spoken] with the offline voice, sentence by sentence: the first
  /// sentence plays as soon as it is generated and each next one is generated
  /// while the one before plays. Returns null when the offline voice cannot
  /// read the first sentence, so the system voice should speak instead; the
  /// speaking marker is cleared first in that case. Returns
  /// [TtsResult.stopped] when the user stopped (or switched to another text)
  /// while the audio was being prepared.
  Future<TtsResult?> _speakLocal(
    String key,
    String spoken,
    LocalTtsBackend backend,
    String requested,
  ) async {
    _speaking.value = key;
    final run = ++_localRun;
    final parts = splitForLocalTts(spoken);
    if (parts.isEmpty) parts.add(spoken);
    final path = await _prepareQuietly(backend, parts.first);
    if (run != _localRun || _speaking.value != key) return TtsResult.stopped;
    if (path == null) {
      _speaking.value = null;
      return null;
    }
    unawaited(_playLocal(backend, key, run, parts, path, requested));
    return TtsResult.started;
  }

  /// [LocalTtsBackend.prepare] that never throws (null on failure).
  Future<String?> _prepareQuietly(LocalTtsBackend backend, String text) async {
    try {
      return await backend.prepare(text, _settings);
    } catch (_) {
      return null;
    }
  }

  /// Plays [firstPath] (the first of [parts]), then the remaining parts in
  /// order, generating each while the one before plays. When a later part
  /// cannot be read offline the system voice reads the rest. Clears the
  /// speaking marker at the end, unless something else is speaking by then.
  Future<void> _playLocal(
    LocalTtsBackend backend,
    String key,
    int run,
    List<String> parts,
    String firstPath,
    String requested,
  ) async {
    bool current() => run == _localRun && _speaking.value == key;
    var path = firstPath;
    for (var i = 0; ; i++) {
      final next = i + 1 < parts.length
          ? _prepareQuietly(backend, parts[i + 1])
          : null;
      try {
        await backend.play(path);
      } catch (_) {
        // Playback failed: go on with the next part.
      }
      if (!current() || next == null) break;
      final nextPath = await next;
      if (!current()) return;
      if (nextPath == null) {
        _speaking.value = null;
        await _speakSystem(key, parts.sublist(i + 1).join(' '), requested);
        return;
      }
      path = nextPath;
    }
    if (current()) _speaking.value = null;
  }

  /// Windows: the native engine picks the voice and reports start, end or
  /// failure per utterance id. Returns [TtsResult.unavailable] when no
  /// installed voice matches [lang] (the native speak call returns false).
  Future<TtsResult> _speakNative(String key, String spoken, String lang) async {
    _ensureNativeHandler();
    final nativeId = '${++_utteranceSeq}';
    _nativeId = nativeId;
    _speaking.value = key;
    var started = false;
    try {
      started =
          await _nativeChannel.invokeMethod<bool>('speak', {
            'id': nativeId,
            'text': spoken,
            'language': lang,
            'voice': _voice,
            'rate': _speed,
          }) ==
          true;
    } on Exception {
      // MissingPluginException (tests, no runner channel) or PlatformException.
    }
    if (!started) {
      if (_nativeId == nativeId) {
        _nativeId = null;
        _speaking.value = null;
      }
      return TtsResult.unavailable;
    }
    return TtsResult.started;
  }

  void _ensureNativeHandler() {
    if (_nativeHandlerSet) return;
    _nativeHandlerSet = true;
    _nativeChannel.setMethodCallHandler(_onNativeCall);
  }

  /// Events from the native engine. Only the current utterance's end, cancel
  /// or error clears [speaking]; onStart and anything stale are ignored.
  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method == 'onStart') return;
    if (call.method != 'onComplete' &&
        call.method != 'onCancel' &&
        call.method != 'onError') {
      return;
    }
    final args = call.arguments;
    final id = args is Map ? args['id']?.toString() : null;
    if (id != null && id == _nativeId) {
      _nativeId = null;
      _speaking.value = null;
    }
  }

  /// Installed voices, cached after the first non-empty listing.
  Future<List<TtsVoice>> _allVoices() async {
    final cached = _voiceCache;
    if (cached != null) return cached;
    final list = await voices();
    if (list.isNotEmpty) _voiceCache = list;
    return list;
  }

  /// The language to use for [lang]. An English accent with no installed voice
  /// (and no engine data for it) silently falls back to en-US, the one English
  /// locale Windows is known to ship.
  Future<String> _resolveLanguage(String lang) async {
    if (_primaryLanguage(lang) != 'en') return lang;
    final cached = _langAvailable[lang];
    if (cached != null) return cached ? lang : 'en-US';
    final available = await _hasLanguage(lang);
    _langAvailable[lang] = available;
    return available ? lang : 'en-US';
  }

  Future<TtsVoice?> _voiceFor(String lang) async {
    if (_voice.isEmpty) return null;
    final prefix = _primaryLanguage(lang);
    for (final v in await _allVoices()) {
      if (_primaryLanguage(v.locale) == prefix && v.name == _voice) return v;
    }
    return null;
  }

  /// Android reports installed data through isLanguageAvailable; Windows does
  /// not implement it, so fall back to the voice list there.
  Future<bool> _hasLanguage(String lang) async {
    if (_useNative) {
      try {
        final ok = await _nativeChannel.invokeMethod<bool>(
          'isLanguageAvailable',
          {'language': lang},
        );
        return ok == true;
      } on Exception {
        return false;
      }
    }
    try {
      await _ensureSystemEngine();
      final ok = await _tts.isLanguageAvailable(lang);
      if (ok is bool) return ok;
    } on Exception {
      // Not implemented on this platform.
    }
    final target = _normalizeLocale(lang);
    final list = await _allVoices();
    return list.any((v) => _normalizeLocale(v.locale) == target);
  }
}
