import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/tts_service.dart';

const _channel = MethodChannel('lingox/tts');
const _flutterTts = MethodChannel('flutter_tts');

/// Records calls to the native lingox/tts channel and fakes its replies.
class _NativeMock {
  final List<MethodCall> calls = [];
  bool speakResult = true;
  bool languageAvailable = true;
  bool missingPlugin = false;
  List<Map<String, String>> voices = const [
    {'name': 'Zira', 'locale': 'en-US'},
    {'name': 'Huihui', 'locale': 'zh-CN'},
  ];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    if (missingPlugin) throw MissingPluginException();
    switch (call.method) {
      case 'speak':
        return speakResult;
      case 'voices':
        return voices;
      case 'isLanguageAvailable':
        return languageAvailable;
      default:
        return null;
    }
  }

  Iterable<MethodCall> named(String method) =>
      calls.where((c) => c.method == method);

  Map<Object?, Object?> argsOf(String method) =>
      named(method).last.arguments as Map<Object?, Object?>;
}

/// Simulates the native engine sending [method] for utterance [id].
Future<void> _nativeEvent(String method, String id) async {
  final data = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, {'id': id}),
  );
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(_channel.name, data, (_) {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _NativeMock mock;
  late List<MethodCall> flutterTtsCalls;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    mock = _NativeMock();
    flutterTtsCalls = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, mock.handle);
    messenger.setMockMethodCallHandler(_flutterTts, (call) async {
      flutterTtsCalls.add(call);
      return 1;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(_flutterTts, null);
  });

  group('speak', () {
    test('sends id, cleaned text, language, voice and rate', () async {
      final tts = TtsService()
        ..configure(
          const AppSettings(
            ttsAccent: 'en-US',
            ttsVoice: 'Zira',
            ttsSpeed: 1.25,
          ),
        );
      expect(await tts.speak('**Hello** world', id: 'w1'), TtsResult.started);
      expect(tts.speaking.value, 'w1');

      final args = mock.argsOf('speak');
      expect(args['text'], 'Hello world');
      expect(args['language'], 'en-US');
      expect(args['voice'], 'Zira');
      expect(args['rate'], 1.25);
      expect(args['id'], isNotEmpty);
    });

    test('never touches flutter_tts on Windows', () async {
      final tts = TtsService();
      await tts.speak('hello');
      await tts.stop();
      await tts.voices();
      expect(flutterTtsCalls, isEmpty);
    });

    test('CJK text asks for zh-CN', () async {
      await TtsService().speak('你好');
      expect(mock.argsOf('speak')['language'], 'zh-CN');
    });

    test('no installed voice for the language is unavailable', () async {
      mock.speakResult = false;
      final tts = TtsService();
      expect(await tts.speak('hello'), TtsResult.unavailable);
      expect(tts.speaking.value, isNull);
    });

    test('same id while speaking toggles to stopped', () async {
      final tts = TtsService();
      expect(await tts.speak('hello', id: 'w1'), TtsResult.started);
      expect(await tts.speak('other', id: 'w1'), TtsResult.stopped);
      expect(tts.speaking.value, isNull);
      expect(mock.named('stop'), isNotEmpty);
    });

    test(
      'MissingPluginException becomes unavailable without throwing',
      () async {
        mock.missingPlugin = true;
        final tts = TtsService();
        expect(await tts.speak('hello'), TtsResult.unavailable);
        expect(tts.speaking.value, isNull);
        expect(await tts.voices(), isEmpty);
        expect(await tts.availability(), TtsAvailability.noEngine);
      },
    );
  });

  group('completion events', () {
    test('onComplete for the current utterance clears speaking', () async {
      final tts = TtsService();
      await tts.speak('hello', id: 'w1');
      await _nativeEvent('onComplete', mock.argsOf('speak')['id'] as String);
      expect(tts.speaking.value, isNull);
    });

    test('onStart leaves speaking set', () async {
      final tts = TtsService();
      await tts.speak('hello', id: 'w1');
      await _nativeEvent('onStart', mock.argsOf('speak')['id'] as String);
      expect(tts.speaking.value, 'w1');
    });

    test('onError for the current utterance clears speaking', () async {
      final tts = TtsService();
      await tts.speak('hello', id: 'w1');
      await _nativeEvent('onError', mock.argsOf('speak')['id'] as String);
      expect(tts.speaking.value, isNull);
    });

    test('a stale onCancel from an earlier utterance does not clear', () async {
      final tts = TtsService();
      await tts.speak('first', id: 'a');
      final firstId = mock.argsOf('speak')['id'] as String;
      await tts.speak('second', id: 'b');
      final secondId = mock.argsOf('speak')['id'] as String;

      await _nativeEvent('onCancel', firstId);
      expect(tts.speaking.value, 'b');

      await _nativeEvent('onComplete', secondId);
      expect(tts.speaking.value, isNull);
    });

    test('a stop then a new speak ignores the cancelled utterance', () async {
      final tts = TtsService();
      await tts.speak('first', id: 'a');
      final firstId = mock.argsOf('speak')['id'] as String;
      await tts.stop();
      await tts.speak('second', id: 'b');
      await _nativeEvent('onCancel', firstId);
      expect(tts.speaking.value, 'b');
    });

    test('the same text spoken again gets a new id', () async {
      final tts = TtsService();
      await tts.speak('hello', id: 'a');
      final firstId = mock.argsOf('speak')['id'] as String;
      await tts.stop();
      await tts.speak('hello', id: 'a');
      final secondId = mock.argsOf('speak')['id'] as String;
      expect(secondId, isNot(firstId));

      await _nativeEvent('onCancel', firstId);
      expect(tts.speaking.value, 'a');
    });
  });

  group('voices', () {
    test('parses name and locale and filters by language prefix', () async {
      final tts = TtsService();
      final all = await tts.voices();
      expect(all.map((v) => v.name), ['Zira', 'Huihui']);
      expect(all.first.locale, 'en-US');

      final zh = await tts.voices(languagePrefix: 'zh');
      expect(zh.map((v) => v.name), ['Huihui']);
    });

    test('availability is ok when the accent language is installed', () async {
      expect(await TtsService().availability(), TtsAvailability.ok);
    });

    test('availability is missingLanguageData when it is not', () async {
      mock.languageAvailable = false;
      expect(
        await TtsService().availability(),
        TtsAvailability.missingLanguageData,
      );
    });

    test('availability is noEngine with no voices', () async {
      mock.voices = const [];
      expect(await TtsService().availability(), TtsAvailability.noEngine);
    });
  });
}
