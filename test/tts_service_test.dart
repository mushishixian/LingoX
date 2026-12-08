import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/tts_service.dart';

const _channel = MethodChannel('flutter_tts');

/// Records every call to the flutter_tts channel. [handler] overrides replies.
class _TtsMock {
  final List<MethodCall> calls = [];
  List<Map<String, String>> voices = const [
    {'name': 'Samantha', 'locale': 'en-US'},
    {'name': 'Daniel', 'locale': 'en-GB'},
    {'name': 'Ting-Ting', 'locale': 'zh-CN'},
  ];
  bool languageAvailable = true;
  /// Windows does not implement isLanguageAvailable; it replies null.
  bool implementsLanguageCheck = true;
  bool missingPlugin = false;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    if (missingPlugin) throw MissingPluginException();
    switch (call.method) {
      case 'getVoices':
        return voices;
      case 'isLanguageAvailable':
        return implementsLanguageCheck ? languageAvailable : null;
      case 'setLanguage':
        return languageAvailable ? 1 : 0;
      default:
        return 1;
    }
  }

  Iterable<MethodCall> named(String method) =>
      calls.where((c) => c.method == method);

  Object? argOf(String method) => named(method).last.arguments;
}

/// Simulates the native engine reporting [event] (e.g. speak.onComplete).
Future<void> _nativeEvent(String event) async {
  final data = const StandardMethodCodec().encodeMethodCall(MethodCall(event));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
    'flutter_tts',
    data,
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _TtsMock mock;

  void platform(TargetPlatform p) => debugDefaultTargetPlatformOverride = p;

  setUp(() {
    mock = _TtsMock();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, mock.handle);
    platform(TargetPlatform.android);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('detectLanguage', () {
    test('CJK-only text is zh-CN', () {
      expect(TtsService.detectLanguage('你好世界', 'en-US'), 'zh-CN');
    });

    test('mixed CJK and Latin uses the configured accent', () {
      expect(TtsService.detectLanguage('hello 你好', 'en-GB'), 'en-GB');
    });

    test('English uses the configured accent', () {
      expect(TtsService.detectLanguage('hello', 'en-US'), 'en-US');
      expect(TtsService.detectLanguage('hello', 'en-GB'), 'en-GB');
    });
  });

  group('cleanText', () {
    test('strips Markdown symbols and collapses whitespace', () {
      expect(
        TtsService.cleanText('**bold**  and _it_ `code`'),
        'bold and it code',
      );
    });

    test('drops headings, quotes and list markers at line start', () {
      expect(
        TtsService.cleanText('# Title\n- first item\n> quoted'),
        'Title first item quoted',
      );
    });

    test('removes phonetic brackets and [bracketed] content', () {
      expect(
        TtsService.cleanText('word /wɜːd/ [noun] meaning'),
        'word meaning',
      );
    });

    test('caps the length at 600 characters', () {
      final long = 'a' * 1000;
      expect(TtsService.cleanText(long).length, lessThanOrEqualTo(600));
    });

    test('empty after cleanup for markup-only input', () {
      expect(TtsService.cleanText('**  **\n-  '), isEmpty);
    });
  });

  group('speechRate', () {
    test('Android and iOS treat 0.5 as normal speed', () {
      expect(TtsService.speechRate(1.0, TargetPlatform.android), 0.5);
      expect(TtsService.speechRate(0.5, TargetPlatform.android), 0.25);
      expect(TtsService.speechRate(1.5, TargetPlatform.iOS), 0.75);
    });

    test('Windows maps speed to SpeakingRate = rate + 0.5', () {
      // SpeakingRate 1.0 is normal; rate 0.5 gives that.
      expect(TtsService.speechRate(1.0, TargetPlatform.windows), 0.5);
      expect(TtsService.speechRate(0.5, TargetPlatform.windows), 0.0);
      expect(TtsService.speechRate(1.5, TargetPlatform.windows), 1.0);
    });

    test('speak sends the platform rate', () async {
      // Windows speaks through lingox/tts now; flutter_tts keeps Android rates.
      platform(TargetPlatform.android);
      await TtsService().speak('hello');
      expect(mock.argOf('setSpeechRate'), 0.5);
    });
  });

  group('speak', () {
    test('sets rate and language, then speaks cleaned text', () async {
      final tts = TtsService()
        ..configure(const AppSettings(ttsAccent: 'en-GB', ttsSpeed: 1.0));
      final result = await tts.speak('**Hello** world');
      expect(result, TtsResult.started);
      expect(mock.argOf('setLanguage'), 'en-GB');
      expect(mock.argOf('speak'), 'Hello world');
      expect(mock.named('awaitSpeakCompletion').single.arguments, false);
    });

    test('CJK text switches to zh-CN', () async {
      await TtsService().speak('你好');
      expect(mock.argOf('setLanguage'), 'zh-CN');
    });

    test('sets the voice by name when it matches the language', () async {
      final tts = TtsService()
        ..configure(const AppSettings(ttsVoice: 'Daniel'));
      await tts.speak('hello');
      expect(mock.argOf('setVoice'), {'name': 'Daniel', 'locale': 'en-GB'});
    });

    test('keeps the system default voice when the name is unknown', () async {
      final tts = TtsService()
        ..configure(const AppSettings(ttsVoice: 'Nobody'));
      await tts.speak('hello');
      expect(mock.named('setVoice'), isEmpty);
    });

    test('same id while speaking toggles to stopped', () async {
      final tts = TtsService();
      expect(await tts.speak('hello', id: 'w1'), TtsResult.started);
      expect(tts.speaking.value, 'w1');

      expect(await tts.speak('other text', id: 'w1'), TtsResult.stopped);
      expect(tts.speaking.value, isNull);
      expect(mock.named('stop'), isNotEmpty);
    });

    test('a different id stops the current one and speaks', () async {
      final tts = TtsService();
      await tts.speak('first', id: 'a');
      expect(await tts.speak('second', id: 'b'), TtsResult.started);
      expect(tts.speaking.value, 'b');
      expect(mock.named('stop'), isNotEmpty);
    });

    test('id defaults to the text', () async {
      final tts = TtsService();
      await tts.speak('hello');
      expect(tts.speaking.value, 'hello');
    });

    test('speaking is cleared on completion, cancel and error', () async {
      final tts = TtsService();
      await tts.speak('hello');
      expect(tts.speaking.value, 'hello');
      await _nativeEvent('speak.onComplete');
      expect(tts.speaking.value, isNull);

      await tts.speak('again');
      await _nativeEvent('speak.onCancel');
      expect(tts.speaking.value, isNull);

      await tts.speak('error case');
      await _nativeEvent('speak.onError');
      expect(tts.speaking.value, isNull);
    });

    test('empty text after cleanup fails without speaking', () async {
      final tts = TtsService();
      expect(await tts.speak('**  **'), TtsResult.failed);
      expect(mock.named('speak'), isEmpty);
      expect(tts.speaking.value, isNull);
    });

    test('a missing language reports unavailable', () async {
      mock.languageAvailable = false;
      final tts = TtsService();
      expect(await tts.speak('hello'), TtsResult.unavailable);
      expect(tts.speaking.value, isNull);
    });

    test('unsupported platform returns unavailable with no channel calls',
        () async {
      platform(TargetPlatform.linux);
      final tts = TtsService();
      expect(await tts.speak('hello'), TtsResult.unavailable);
      expect(mock.calls, isEmpty);
      expect(await tts.availability(), TtsAvailability.unsupported);
      expect(await tts.voices(), isEmpty);
    });

    test('MissingPluginException becomes unavailable without throwing',
        () async {
      mock.missingPlugin = true;
      final tts = TtsService();
      expect(await tts.speak('hello'), TtsResult.unavailable);
      expect(tts.speaking.value, isNull);
      await tts.stop();
      expect(await tts.voices(), isEmpty);
      expect(await tts.availability(), TtsAvailability.noEngine);
    });

    test('no mock handler at all (plugin not registered) does not throw',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
      final tts = TtsService();
      expect(await tts.speak('hello'), TtsResult.unavailable);
    });
  });

  group('isPureEnglish & englishForSpeech', () {
    test('null/false when there are no Latin letters', () {
      expect(TtsService.isPureEnglish('你好世界'), isFalse);
      expect(TtsService.isPureEnglish(''), isFalse);
      expect(TtsService.isPureEnglish('123 !!'), isFalse);
      expect(TtsService.englishForSpeech('你好世界'), isNull);
      expect(TtsService.englishForSpeech(''), isNull);
      expect(TtsService.englishForSpeech('123 !!'), isNull);
    });

    test('pure English is accepted and cleaned like cleanText', () {
      expect(TtsService.isPureEnglish('**hello** world'), isTrue);
      expect(TtsService.englishForSpeech('**hello** world'), 'hello world');
      expect(TtsService.englishForSpeech("Don't stop!"), "Don't stop!");
    });

    test('mixed Chinese and English returns false/null', () {
      expect(TtsService.isPureEnglish('苹果 apple 是 fruit'), isFalse);
      expect(TtsService.englishForSpeech('苹果 apple 是 fruit'), isNull);
      expect(TtsService.englishForSpeech('我 a 喜欢 cats'), isNull);
      expect(TtsService.englishForSpeech('这是 Hello, 世界 world!'), isNull);
      expect(TtsService.englishForSpeech("Don't 说"), isNull);
    });
  });

  group('stale end events', () {
    test('an interrupted utterance end does not clear the new speak',
        () async {
      final tts = TtsService();
      await tts.speak('first', id: 'a');
      await tts.speak('second', id: 'b');
      expect(tts.speaking.value, 'b');

      await _nativeEvent('speak.onCancel');
      expect(tts.speaking.value, 'b');

      // The new utterance's own end is not stale and does clear.
      await _nativeEvent('speak.onComplete');
      expect(tts.speaking.value, isNull);
    });

    test('a stop event after an explicit stop is ignored too', () async {
      final tts = TtsService();
      await tts.speak('first', id: 'a');
      await tts.stop();
      await tts.speak('second', id: 'b');
      await _nativeEvent('speak.onCancel');
      expect(tts.speaking.value, 'b');
    });

    test('once the stale end is consumed, a real end clears', () async {
      final tts = TtsService();
      await tts.speak('first', id: 'a');
      await tts.speak('second', id: 'b');
      tts.debugUtteranceEnded(); // the stale end of 'a' (swallowed)
      expect(tts.speaking.value, 'b');
      tts.debugUtteranceEnded(); // the real end of 'b'
      expect(tts.speaking.value, isNull);
    });
  });

  group('accent fallback', () {
    test('falls back to en-US when the accent has no installed voice',
        () async {
      mock.implementsLanguageCheck = false;
      mock.voices = const [
        {'name': 'David', 'locale': 'en-US'},
      ];
      final tts = TtsService()..configure(const AppSettings(ttsAccent: 'en-GB'));
      expect(await tts.speak('hello'), TtsResult.started);
      expect(mock.argOf('setLanguage'), 'en-US');
    });

    test('keeps the accent when its voice is installed', () async {
      mock.implementsLanguageCheck = false;
      final tts = TtsService()..configure(const AppSettings(ttsAccent: 'en-GB'));
      await tts.speak('hello');
      expect(mock.argOf('setLanguage'), 'en-GB');
    });
  });

  group('voices', () {
    test('filters by language prefix', () async {
      final tts = TtsService();
      final en = await tts.voices(languagePrefix: 'en');
      expect(en.map((v) => v.name), ['Samantha', 'Daniel']);
      expect((await tts.voices()).length, 3);
    });
  });

  group('availability', () {
    test('ok when the accent language is installed', () async {
      expect(await TtsService().availability(), TtsAvailability.ok);
    });

    test('missingLanguageData when the accent is not installed', () async {
      mock.languageAvailable = false;
      expect(
        await TtsService().availability(),
        TtsAvailability.missingLanguageData,
      );
    });

    test('noEngine when there are no voices', () async {
      mock.voices = const [];
      expect(await TtsService().availability(), TtsAvailability.noEngine);
    });
  });
}
