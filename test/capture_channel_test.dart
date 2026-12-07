import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/platform/capture_channel.dart';

const int _modAlt = 0x1;
const int _modCtrl = 0x2;
const int _modShift = 0x4;
const int _modWin = 0x8;

void main() {
  group('parseAccelerator', () {
    test('Alt+Q', () {
      final parsed = parseAccelerator('Alt+Q');
      expect(parsed, isNotNull);
      expect(parsed!.modifiers, _modAlt);
      expect(parsed.vk, 0x51);
    });

    test('is case-insensitive and trims whitespace', () {
      final parsed = parseAccelerator('ctrl + shift + f1');
      expect(parsed, isNotNull);
      expect(parsed!.modifiers, _modCtrl | _modShift);
      expect(parsed.vk, 0x70);
    });

    test('bare letter without modifier is invalid', () {
      expect(parseAccelerator('Q'), isNull);
    });

    test('bare F-key is allowed', () {
      final parsed = parseAccelerator('F8');
      expect(parsed, isNotNull);
      expect(parsed!.modifiers, 0);
      expect(parsed.vk, 0x77);
    });

    test('modifier only is invalid', () {
      expect(parseAccelerator('Alt'), isNull);
    });

    test('two non-modifier keys are invalid', () {
      expect(parseAccelerator('Alt+Q+W'), isNull);
    });

    test('empty is invalid', () {
      expect(parseAccelerator(''), isNull);
      expect(parseAccelerator('   '), isNull);
    });

    test('Win+Space', () {
      final parsed = parseAccelerator('Win+Space');
      expect(parsed, isNotNull);
      expect(parsed!.modifiers, _modWin);
      expect(parsed.vk, 0x20);
    });

    test('digits, punctuation and aliases', () {
      expect(parseAccelerator('Control+Meta+5')!.vk, 0x35);
      expect(parseAccelerator('Super+Alt+/')!.vk, 0xBF);
      expect(parseAccelerator('Alt+`')!.vk, 0xC0);
      expect(parseAccelerator('Ctrl+\\')!.vk, 0xDC);
      expect(parseAccelerator('Ctrl+F24')!.vk, 0x87);
    });

    test('unknown key or dangling plus is invalid', () {
      expect(parseAccelerator('Alt+Foo'), isNull);
      expect(parseAccelerator('Alt+'), isNull);
    });
  });

  group('formatAccelerator', () {
    test('canonical modifier order', () {
      expect(
        formatAccelerator(
          ctrl: true,
          alt: true,
          shift: true,
          win: true,
          key: 'q',
        ),
        'Ctrl+Alt+Shift+Win+Q',
      );
      expect(
        formatAccelerator(
          ctrl: false,
          alt: true,
          shift: false,
          win: true,
          key: 'x',
        ),
        'Alt+Win+X',
      );
    });

    test('keys are normalised', () {
      expect(
        formatAccelerator(
          ctrl: true,
          alt: false,
          shift: false,
          win: false,
          key: 'space',
        ),
        'Ctrl+Space',
      );
      expect(
        formatAccelerator(
          ctrl: false,
          alt: false,
          shift: false,
          win: false,
          key: 'f5',
        ),
        'F5',
      );
    });
  });

  group('displayAccelerator', () {
    test('joins with spaced plus', () {
      expect(displayAccelerator('Alt+Q'), 'Alt + Q');
      expect(displayAccelerator('Ctrl+Shift+F1'), 'Ctrl + Shift + F1');
    });

    test('empty shows placeholder', () {
      expect(displayAccelerator(''), '未设置');
    });
  });

  group('acceleratorFromKeyEvent', () {
    testWidgets('Alt held + Q gives Alt+Q; modifier alone gives null', (
      tester,
    ) async {
      final results = <String?>[];
      await tester.pumpWidget(
        Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            results.add(acceleratorFromKeyEvent(event));
            return KeyEventResult.handled;
          },
          child: const SizedBox(),
        ),
      );

      await simulateKeyDownEvent(LogicalKeyboardKey.altLeft);
      expect(results.last, isNull);

      await simulateKeyDownEvent(LogicalKeyboardKey.keyQ);
      expect(results.last, 'Alt+Q');

      await simulateKeyUpEvent(LogicalKeyboardKey.keyQ);
      await simulateKeyUpEvent(LogicalKeyboardKey.altLeft);
    });

    testWidgets('bare letter without modifier is rejected', (tester) async {
      final results = <String?>[];
      await tester.pumpWidget(
        Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            results.add(acceleratorFromKeyEvent(event));
            return KeyEventResult.handled;
          },
          child: const SizedBox(),
        ),
      );

      await simulateKeyDownEvent(LogicalKeyboardKey.keyQ);
      expect(results.last, isNull);
      await simulateKeyUpEvent(LogicalKeyboardKey.keyQ);
    });
  });

  group('onDoubleClick', () {
    test('emits the screen position of the double-click', () async {
      final next = CaptureChannel.doubleClicks.first;
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', {'x': 1280, 'y': 720}),
      );
      expect(await next, (x: 1280, y: 720));
    });

    test('ignores a malformed payload', () async {
      final emitted = <({int x, int y})>[];
      final sub = CaptureChannel.doubleClicks.listen(emitted.add);
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', 'oops'),
      );
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(emitted, isEmpty);
    });
  });

  group('onPopupOpenInQuery and onPopupSaveQuery', () {
    test('a String argument is the plain text (no record)', () async {
      final next = CaptureChannel.popupOpenInQuery.first;
      await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupOpenInQuery', 'take off'),
      );
      expect(await next, (text: 'take off', recordId: null));
    });

    test('a Map argument carries the text and the record id', () async {
      final next = CaptureChannel.popupOpenInQuery.first;
      await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupOpenInQuery', {
          'text': 'take off',
          'recordId': 1700000000000002,
        }),
      );
      expect(await next, (text: 'take off', recordId: 1700000000000002));
    });

    test('onPopupSaveQuery returns the handler id', () async {
      String? received;
      CaptureChannel.onPopupSaveQuery = (json) async {
        received = json;
        return 42;
      };
      addTearDown(() => CaptureChannel.onPopupSaveQuery = null);

      final reply = await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupSaveQuery', '{"id":1}'),
      );
      expect(reply, 42);
      expect(received, '{"id":1}');
    });

    test('a failing onPopupSaveQuery becomes a PlatformException', () async {
      CaptureChannel.onPopupSaveQuery = (json) async {
        throw StateError('disk full');
      };
      addTearDown(() => CaptureChannel.onPopupSaveQuery = null);

      await expectLater(
        CaptureChannel.handleNativeCall(
          const MethodCall('onPopupSaveQuery', '{}'),
        ),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'save_failed'),
        ),
      );
    });
  });

  group('onPopupFindCard and the save error relay', () {
    test('onPopupFindCard returns the handler map', () async {
      String? front;
      CaptureChannel.onPopupFindCard = (f) async {
        front = f;
        return {'id': 3, 'front': f, 'createdAt': '2026-01-02T03:04:05Z'};
      };
      addTearDown(() => CaptureChannel.onPopupFindCard = null);

      final reply = await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupFindCard', 'abandon'),
      );
      expect(front, 'abandon');
      expect(reply, {
        'id': 3,
        'front': 'abandon',
        'createdAt': '2026-01-02T03:04:05Z',
      });
    });

    test('onPopupFindCard returns null when no card matches', () async {
      CaptureChannel.onPopupFindCard = (f) async => null;
      addTearDown(() => CaptureChannel.onPopupFindCard = null);

      final reply = await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupFindCard', 'abandon'),
      );
      expect(reply, isNull);
    });

    test('onPopupFindCard without a handler returns null', () async {
      CaptureChannel.onPopupFindCard = null;
      final reply = await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupFindCard', 'abandon'),
      );
      expect(reply, isNull);
    });

    test(
      'a DUPLICATE PlatformException from onPopupSaveCard keeps its code',
      () async {
        CaptureChannel.onPopupSaveCard = (json) async {
          throw PlatformException(code: 'DUPLICATE', message: 'abandon');
        };
        addTearDown(() => CaptureChannel.onPopupSaveCard = null);

        await expectLater(
          CaptureChannel.handleNativeCall(
            const MethodCall('onPopupSaveCard', '{}'),
          ),
          throwsA(
            isA<PlatformException>()
                .having((e) => e.code, 'code', 'DUPLICATE')
                .having((e) => e.message, 'message', 'abandon'),
          ),
        );
      },
    );
  });

  group('CaptureChannel outside Windows', () {
    test('methods complete without throwing', () async {
      final registered = await CaptureChannel.registerHotkeys(const [
        CaptureHotkey('selection', 'Alt+Q'),
        CaptureHotkey('bad', 'Q'),
      ]);
      expect(registered, isA<Map<String, bool>>());
      if (!CaptureChannel.isSupported) {
        expect(registered, isEmpty);
      }

      final selection = await CaptureChannel.captureSelection();
      expect(selection.text, isA<String>());
      expect(selection.x, isA<int>());
      expect(selection.y, isA<int>());

      await CaptureChannel.showPopup(text: 'take off', settingsJson: '{}');
      await CaptureChannel.hidePopup();
      expect(await CaptureChannel.isPopupVisible(), isFalse);
    });

    test('setDoubleClick completes without throwing', () async {
      await CaptureChannel.setDoubleClick(enabled: true, modifier: 'ctrl');
      await CaptureChannel.setDoubleClick(enabled: false, modifier: 'none');
    });

    test('isSupported matches the platform check', () {
      expect(
        CaptureChannel.isSupported,
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
      );
    });
  });
}
