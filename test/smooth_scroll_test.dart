import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/smooth_scroll.dart';

Widget _list(ScrollController controller) => Directionality(
  textDirection: TextDirection.ltr,
  child: ListView.builder(
    controller: controller,
    itemExtent: 50,
    itemCount: 200,
    itemBuilder: (_, i) => Text('item $i'),
  ),
);

PointerScrollEvent _wheel(Offset delta) => PointerScrollEvent(
  position: const Offset(100, 100),
  scrollDelta: delta,
  kind: PointerDeviceKind.mouse,
);

void main() {
  group('AppSettings.smoothScroll', () {
    test('defaults off and survives a JSON round trip', () {
      expect(const AppSettings().smoothScroll, isFalse);
      final s = AppSettings.fromJson(
        const AppSettings(smoothScroll: true).toJson(),
      );
      expect(s.smoothScroll, isTrue);
    });

    test('is device-local: not synced, kept on merge', () {
      const local = AppSettings(smoothScroll: true);
      expect(local.toSyncJson().containsKey('smoothScroll'), isFalse);
      final merged = local.mergeFromSyncJson(
        const AppSettings(themeColor: 'green').toSyncJson(),
      );
      expect(merged.smoothScroll, isTrue);
      expect(merged.themeColor, 'green');
    });
  });

  test('desktop only', () {
    expect(lxSmoothScrollSupported(TargetPlatform.windows), isTrue);
    expect(lxSmoothScrollSupported(TargetPlatform.macOS), isTrue);
    expect(lxSmoothScrollSupported(TargetPlatform.android), isFalse);
    expect(lxSmoothScrollSupported(TargetPlatform.iOS), isFalse);
  });

  testWidgets('a wheel notch glides over several frames to the same target', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_list(controller));
    final smoother = LxWheelSmoother(emit: tester.binding.handlePointerEvent);

    smoother.add(_wheel(const Offset(0, 120)));
    expect(controller.offset, 0, reason: 'nothing moves before a frame');

    final offsets = <double>[];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      offsets.add(controller.offset);
    }
    expect(offsets.first, greaterThan(0));
    expect(offsets.first, lessThan(60), reason: 'first frame is a partial step');
    for (var i = 1; i < offsets.length; i++) {
      expect(offsets[i], greaterThanOrEqualTo(offsets[i - 1]));
    }
    expect(controller.offset, closeTo(120, 0.001));
    expect(smoother.pending, Offset.zero);
  });

  testWidgets('notches accumulate and reversing drops the remainder', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_list(controller));
    final smoother = LxWheelSmoother(emit: tester.binding.handlePointerEvent);

    smoother.add(_wheel(const Offset(0, 100)));
    smoother.add(_wheel(const Offset(0, 100)));
    expect(smoother.pending, const Offset(0, 200));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final mid = controller.offset;
    expect(mid, greaterThan(100));
    expect(mid, lessThan(200), reason: 'still gliding');

    smoother.add(_wheel(const Offset(0, -50)));
    expect(smoother.pending, const Offset(0, -50));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.offset, closeTo(mid - 50, 0.001));
  });

  testWidgets('flush applies the remainder at once', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_list(controller));
    final smoother = LxWheelSmoother(emit: tester.binding.handlePointerEvent);

    smoother.add(_wheel(const Offset(0, 300)));
    smoother.flush();
    await tester.pump();
    expect(controller.offset, closeTo(300, 0.001));
    expect(smoother.pending, Offset.zero);
  });

  Future<AppController> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    controller.setTab(LxTabs.settings);
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('通用外观'));
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('desktop settings toggle smooth scrolling', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final controller = await pumpSettings(tester);
    final toggle = find.text('启用平滑滚动');
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.settings.smoothScroll, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.settings.smoothScroll, isFalse);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('phones hide the smooth scrolling setting', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await pumpSettings(tester);
    expect(find.text('平滑滚动'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
