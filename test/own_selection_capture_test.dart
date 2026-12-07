import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
// The app's widgets need MaterialLocalizations (SelectionArea).
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show MaterialApp, Scaffold;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/platform/capture_channel.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/selectable.dart';

/// Fakes the Windows `lingox/capture` channel; `captureSelection` answers
/// with [method] and no text, as native does for LingoX's own window.
class _FakeCapture {
  String method = 'own';
  String text = '';
  final calls = <MethodCall>[];

  List<MethodCall> named(String name) =>
      calls.where((c) => c.method == name).toList();

  void install() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('lingox/capture'), (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'captureSelection') {
            return {'text': text, 'x': 1, 'y': 2, 'method': method};
          }
          return null;
        });
  }

  void uninstall() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('lingox/capture'), null);
  }

  String? shownText() {
    final shows = named('showPopup');
    if (shows.isEmpty) return null;
    return (shows.last.arguments as Map)['text'] as String?;
  }
}

Widget _app(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  late _FakeCapture fake;
  late AppController controller;

  Future<void> start(WidgetTester tester) async {
    controller = AppController(repository: LocalFallbackRepository.inMemory());
    await tester.runAsync(() async {
      await controller.initialize();
      await controller.capture.start();
    });
  }

  Future<void> pressSelectionHotkey(WidgetTester tester) async {
    await tester.runAsync(() async {
      await CaptureChannel.handleNativeCall(
        const MethodCall('onHotkey', 'selection'),
      );
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    });
  }

  setUp(() {
    LxSelectionTracker.resetForTesting();
    fake = _FakeCapture()..install();
  });

  tearDown(() {
    controller.dispose();
    LxSelectionTracker.resetForTesting();
  });

  testWidgets('captures the selection of a focused text field in LingoX', (
    tester,
  ) async {
    await start(tester);
    final text = TextEditingController(text: 'hello brave world');
    final focus = FocusNode();
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 300,
          child: EditableText(
            controller: text,
            focusNode: focus,
            style: const TextStyle(fontSize: 14),
            cursorColor: const Color(0xFF000000),
            backgroundCursorColor: const Color(0xFF888888),
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    text.selection = const TextSelection(baseOffset: 6, extentOffset: 11);
    await tester.pump();

    await pressSelectionHotkey(tester);

    expect(fake.shownText(), 'brave');
    text.dispose();
    focus.dispose();
    fake.uninstall();
  });

  testWidgets('captures text selected in an LxSelectable', (tester) async {
    await start(tester);
    await tester.pumpWidget(
      _app(
        const LxSelectable(
          child: Text('serendipity', style: TextStyle(fontSize: 20)),
        ),
      ),
    );
    final rect = tester.getRect(find.text('serendipity'));
    final gesture = await tester.startGesture(
      rect.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(rect.centerRight + const Offset(10, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(LxSelectionTracker.selectableText, 'serendipity');

    await pressSelectionHotkey(tester);

    expect(fake.shownText(), 'serendipity');
    fake.uninstall();
  });

  testWidgets('another app in front ignores LingoX\'s own selection', (
    tester,
  ) async {
    await start(tester);
    fake
      ..method = 'uia'
      ..text = 'from notepad';
    await tester.pumpWidget(_app(const LxSelectable(child: Text('ignored'))));

    await pressSelectionHotkey(tester);

    expect(fake.shownText(), 'from notepad');
    fake.uninstall();
  });

  testWidgets('a removed LxSelectable no longer provides its selection', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const LxSelectable(child: Text('gone', style: TextStyle(fontSize: 20))),
      ),
    );
    final rect = tester.getRect(find.text('gone'));
    final gesture = await tester.startGesture(
      rect.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(rect.centerRight + const Offset(10, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(LxSelectionTracker.selectableText, 'gone');

    await tester.pumpWidget(_app(const SizedBox()));
    expect(LxSelectionTracker.selectableText, '');
    controller = AppController(repository: LocalFallbackRepository.inMemory());
    fake.uninstall();
  });
}
