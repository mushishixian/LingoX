import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/platform/capture_channel.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/capture/capture_card.dart';

Future<AppController> _controller() async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  return controller;
}

/// Fakes the `lingox/capture` channel on Windows and records every call.
class _FakeCapture {
  String text = '';
  String method = 'uia';
  final calls = <MethodCall>[];

  List<MethodCall> named(String name) =>
      calls.where((c) => c.method == name).toList();

  void install() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('lingox/capture'),
      (call) async {
        calls.add(call);
        if (call.method == 'captureSelection') {
          return {'text': text, 'x': 100, 'y': 200, 'method': method};
        }
        return null;
      },
    );
  }

  void uninstall() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('lingox/capture'), null);
  }
}

/// Lets the streams and the mocked channel calls run to completion.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void _doubleClickTests() {
  group('double-click capture (Windows channel fake)', () {
    late _FakeCapture fake;

    setUp(() {
      fake = _FakeCapture();
      fake.install();
    });

    tearDown(() => fake.uninstall());

    Future<AppController> start() async {
      final controller = await _controller();
      await controller.capture.start();
      await _settle();
      return controller;
    }

    Future<void> doubleClick() async {
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', {'x': 100, 'y': 200}),
      );
      await _settle();
    }

    test('captures the word and opens the popup with it', () async {
      fake.text = 'abandon';
      final controller = await start();
      final capture = controller.capture;

      await doubleClick();

      final captures = fake.named('captureSelection');
      expect(captures, hasLength(1));
      expect(
        (captures.single.arguments as Map)['source'],
        'doubleClick',
      );
      expect(
        (captures.single.arguments as Map)['restoreClipboard'],
        controller.settings.captureRestoreClipboard,
      );
      final shows = fake.named('showPopup');
      expect(shows, hasLength(1));
      expect((shows.single.arguments as Map)['text'], 'abandon');
      expect(capture.isOpen, isTrue);
      controller.dispose();
    });

    test('empty capture does not open the popup or input mode', () async {
      fake.text = '   ';
      final controller = await start();

      await doubleClick();

      expect(fake.named('captureSelection'), hasLength(1));
      expect(fake.named('showPopup'), isEmpty);
      expect(controller.capture.isOpen, isFalse);
      controller.dispose();
    });

    test('more than 60 characters does not open the popup', () async {
      fake.text = 'a' * 61;
      final controller = await start();

      await doubleClick();

      expect(fake.named('showPopup'), isEmpty);
      expect(controller.capture.isOpen, isFalse);
      controller.dispose();
    });

    test('exactly 60 characters still opens the popup', () async {
      fake.text = 'a' * 60;
      final controller = await start();

      await doubleClick();

      expect(fake.named('showPopup'), hasLength(1));
      controller.dispose();
    });

    test('while the popup is open, a double-click shows the new word',
        () async {
      fake.text = 'abandon';
      final controller = await start();
      final capture = controller.capture;
      await capture.open(text: 'hello');
      fake.calls.clear();

      await doubleClick();

      final shows = fake.named('showPopup');
      expect(shows, hasLength(1));
      expect((shows.single.arguments as Map)['text'], 'abandon');
      expect(capture.isOpen, isTrue);
      controller.dispose();
    });

    test('a double-click during a running capture is ignored', () async {
      fake.text = 'abandon';
      final controller = await start();
      fake.calls.clear();

      // Two events before the first capture finishes.
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', {'x': 1, 'y': 2}),
      );
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', {'x': 1, 'y': 2}),
      );
      await _settle();

      expect(fake.named('captureSelection'), hasLength(1));
      expect(fake.named('showPopup'), hasLength(1));
      controller.dispose();
    });

    test('start sends setDoubleClick from the settings', () async {
      final controller = await start();

      final calls = fake.named('setDoubleClick');
      expect(calls, isNotEmpty);
      expect(calls.last.arguments, {'enabled': true, 'modifier': 'none'});
      controller.dispose();
    });

    test('changing the double-click settings re-sends setDoubleClick',
        () async {
      final controller = await start();
      fake.calls.clear();

      await controller.updateSettings(
        controller.settings.copyWith(captureDoubleClickModifier: 'ctrl'),
      );
      await _settle();

      expect(
        fake.named('setDoubleClick').last.arguments,
        {'enabled': true, 'modifier': 'ctrl'},
      );
      controller.dispose();
    });

    test('captureEnabled false sends setDoubleClick(enabled: false)',
        () async {
      final controller = await start();
      fake.calls.clear();

      await controller.updateSettings(
        controller.settings.copyWith(captureEnabled: false),
      );
      await _settle();

      expect(
        fake.named('setDoubleClick').last.arguments,
        {'enabled': false, 'modifier': 'none'},
      );
      controller.dispose();
    });

    test('suspend disables the hook and resume restores it', () async {
      final controller = await start();
      fake.calls.clear();

      await controller.capture.suspendHotkeys();
      expect(
        fake.named('setDoubleClick').last.arguments,
        {'enabled': false, 'modifier': 'none'},
      );

      await controller.capture.resumeHotkeys();
      await _settle();
      expect(
        fake.named('setDoubleClick').last.arguments,
        {'enabled': true, 'modifier': 'none'},
      );
      controller.dispose();
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _doubleClickTests();

  test('open/close is plain state off Windows', () async {
    final controller = await _controller();
    final capture = controller.capture;
    expect(capture.isOpen, isFalse);
    expect(capture.hotkeyStatus, isEmpty);

    await capture.open(text: 'take off');
    expect(capture.isOpen, isTrue);

    await capture.open(text: 'hello');
    expect(capture.isOpen, isTrue);

    await capture.close();
    expect(capture.isOpen, isFalse);
    controller.dispose();
  });

  test('onPopupClosed from native clears isOpen', () async {
    final controller = await _controller();
    final capture = controller.capture;
    await capture.open(text: 'take off');
    expect(capture.isOpen, isTrue);

    await CaptureChannel.handleNativeCall(
      const MethodCall('onPopupClosed'),
    );
    expect(capture.isOpen, isFalse);
    controller.dispose();
  });

  test('onPopupOpenInQuery opens the AI查询 tab with the draft', () async {
    final controller = await _controller();
    final capture = controller.capture;
    await capture.open(text: 'take off');

    await CaptureChannel.handleNativeCall(
      const MethodCall('onPopupOpenInQuery', 'take off'),
    );
    expect(capture.isOpen, isFalse);
    expect(controller.currentTab, LxTabs.query);
    expect(controller.queryDraft, 'take off');
    controller.dispose();
  });

  test('onPopupSaveCard decodes the draft and saves a capture card', () async {
    final controller = await _controller();
    final before = controller.cardsVersion;
    final draft = jsonEncode(
      const CaptureCardDraft(
        front: 'take off',
        back: '起飞',
        category: WritingIssueCategory.vocabulary,
      ).toJson(),
    );
    await CaptureChannel.handleNativeCall(
      MethodCall('onPopupSaveCard', draft),
    );
    expect(controller.cardsVersion, before + 1);
    final cards = await controller.repository.listStudyCards();
    expect(cards.single.source, 'capture');
    expect(cards.single.sourceLabel, '划词翻译');
    expect(cards.single.front, 'take off');
    controller.dispose();
  });

  test('a failed card save is returned to native as a PlatformException',
      () async {
    final controller = await _controller();
    controller.dispose();
    // The controller disposed the service, so no handler is left.
    expect(
      () => CaptureChannel.handleNativeCall(
        const MethodCall('onPopupSaveCard', '{}'),
      ),
      throwsA(isA<PlatformException>()),
    );
  });

  test('saveCard adds a capture card and bumps cardsVersion', () async {
    final controller = await _controller();
    final before = controller.cardsVersion;
    await controller.capture.saveCard(
      const CaptureCardDraft(
        front: 'take off',
        back: '起飞',
        category: WritingIssueCategory.vocabulary,
      ),
    );
    expect(controller.cardsVersion, before + 1);
    final cards = await controller.repository.listStudyCards();
    expect(cards.single.source, 'capture');
    expect(cards.single.sourceLabel, '划词翻译');
    controller.dispose();
  });
}
