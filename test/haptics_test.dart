import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const hapticsChannel = MethodChannel('lingox/haptics');

  final played = <String>[];

  setUp(() {
    played.clear();
    Haptics.onPlay = played.add;
  });

  tearDown(() {
    Haptics.onPlay = null;
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(hapticsChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('patternFor maps each rating to its logical pattern', () {
    expect(Haptics.patternFor(CardRating.again), 'buzz');
    expect(Haptics.patternFor(CardRating.hard), 'thud');
    expect(Haptics.patternFor(CardRating.good), 'click');
    expect(Haptics.patternFor(CardRating.easy), 'happy');
  });

  test('supportedOn is true only for android and iOS', () {
    expect(Haptics.supportedOn(TargetPlatform.android), isTrue);
    expect(Haptics.supportedOn(TargetPlatform.iOS), isTrue);
    expect(Haptics.supportedOn(TargetPlatform.windows), isFalse);
    expect(Haptics.supportedOn(TargetPlatform.linux), isFalse);
    expect(Haptics.supportedOn(TargetPlatform.macOS), isFalse);
  });

  test('reveal and tap use the tick and click patterns', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await Haptics.reveal();
    await Haptics.tap();
    expect(played, ['tick', 'click']);
  });

  test('android sends the play call with the pattern name', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(hapticsChannel, (call) async {
      calls.add(call);
      return null;
    });

    await Haptics.answer(CardRating.easy);

    expect(calls.single.method, 'play');
    expect(calls.single.arguments, {'pattern': 'happy'});
    expect(played, ['happy']);
  });

  test('android falls back when the channel is missing, without throwing', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    // No mock handler: invokeMethod throws MissingPluginException.
    await expectLater(Haptics.answer(CardRating.hard), completes);
    expect(played, ['thud']);
  });

  test('iOS uses the warning notification for hard', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final types = <String>[];
    final channelCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        types.add(call.arguments as String);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(hapticsChannel, (call) async {
      channelCalls.add(call);
      return null;
    });

    await Haptics.answer(CardRating.hard);

    expect(types, ['HapticFeedbackType.warningNotification']);
    expect(channelCalls, isEmpty);
    expect(played, ['thud']);
  });

  test('windows and linux make no calls and never play', () async {
    final channelCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(hapticsChannel, (call) async {
      channelCalls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      channelCalls.add(call);
      return null;
    });

    for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
      debugDefaultTargetPlatformOverride = platform;
      await Haptics.answer(CardRating.again);
      await Haptics.reveal();
      await Haptics.tap();
    }

    expect(channelCalls, isEmpty);
    expect(played, isEmpty);
  });

  test('enabled: false makes no calls on android or iOS', () async {
    final channelCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(hapticsChannel, (call) async {
      channelCalls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      channelCalls.add(call);
      return null;
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      await Haptics.answer(CardRating.good, enabled: false);
      await Haptics.reveal(enabled: false);
      await Haptics.tap(enabled: false);
    }

    expect(channelCalls, isEmpty);
    expect(played, isEmpty);
  });

  group('AppSettings.reviewHaptics', () {
    test('defaults to true and is written to toJson', () {
      const settings = AppSettings();
      expect(settings.reviewHaptics, isTrue);
      expect(settings.toJson()['reviewHaptics'], isTrue);
    });

    test('is device-local: absent from toSyncJson', () {
      expect(const AppSettings().toSyncJson().containsKey('reviewHaptics'), isFalse);
    });

    test('mergeFromSyncJson keeps the local value', () {
      final local = const AppSettings().copyWith(reviewHaptics: false);
      final remote = const AppSettings().copyWith(reviewHaptics: true);

      final merged = local.mergeFromSyncJson(remote.toSyncJson());

      expect(merged.reviewHaptics, isFalse);
    });
  });
}
