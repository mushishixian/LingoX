import 'dart:math' as math;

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

/// Drives a fresh smoother through frames of [frameUs] microseconds until
/// [endUs]. Each entry in [notches] (time in us -> delta) arrives just before
/// the first frame at or after its time. Returns the total delta emitted by
/// each frame, stamped with the frame's end time in us.
Future<List<({int us, Offset step})>> _play(
  WidgetTester tester,
  Map<int, Offset> notches, {
  required int frameUs,
  required int endUs,
}) async {
  final emitted = <Offset>[];
  final smoother = LxWheelSmoother(emit: (e) => emitted.add(e.scrollDelta));
  final times = notches.keys.toList()..sort();
  final frames = <({int us, Offset step})>[];
  var now = 0;
  var next = 0;
  while (now < endUs) {
    while (next < times.length && times[next] <= now) {
      smoother.add(_wheel(notches[times[next]]!));
      next++;
    }
    emitted.clear();
    await tester.pump(Duration(microseconds: frameUs));
    now += frameUs;
    frames.add((
      us: now,
      step: emitted.fold(Offset.zero, (sum, d) => sum + d),
    ));
  }
  // Let the last notch finish so no animation outlives the test.
  while (smoother.pending != Offset.zero) {
    emitted.clear();
    await tester.pump(Duration(microseconds: frameUs));
    now += frameUs;
    frames.add((
      us: now,
      step: emitted.fold(Offset.zero, (sum, d) => sum + d),
    ));
  }
  return frames;
}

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
    expect(smoother.velocity, Offset.zero);
  });

  testWidgets('a single notch never overshoots and lands on its target', (
    tester,
  ) async {
    final frames = await _play(
      tester,
      {0: const Offset(0, 100)},
      frameUs: 16667,
      endUs: 400000,
    );
    final steps = frames.map((f) => f.step.dy).toList();
    expect(steps.first, greaterThan(3), reason: 'first frame visibly moves');
    expect(steps.first, lessThan(40), reason: 'but eases in');
    expect(steps.every((s) => s >= 0), isTrue, reason: 'no reverse steps');
    final at200ms = steps.take(12).fold(0.0, (a, b) => a + b);
    expect(at200ms, greaterThan(90));
    expect(at200ms, lessThan(99));
    expect(steps.fold(0.0, (a, b) => a + b), closeTo(100, 0.5));
  });

  testWidgets('continuous rolling keeps the speed steady at 165 Hz', (
    tester,
  ) async {
    const frameUs = 6061;
    final frames = await _play(
      tester,
      {for (var i = 0; i < 10; i++) i * 60000: const Offset(0, 100)},
      frameUs: frameUs,
      endUs: 600000,
    );
    final velocities = [
      for (final f in frames)
        if (f.us >= 150000 && f.us <= 600000) f.step.dy / (frameUs / 1e6),
    ];
    final fastest = velocities.reduce(math.max);
    final slowest = velocities.reduce(math.min);
    expect(slowest, greaterThan(0));
    // The spring gives ~1.35 on this input; the old first-order filter ~2.4.
    expect(fastest / slowest, lessThan(1.6));
  });

  testWidgets('reversing mid-roll turns up on the first step', (tester) async {
    const frameUs = 6061;
    final frames = await _play(
      tester,
      {
        for (var i = 0; i < 5; i++) i * 60000: const Offset(0, 100),
        300000: const Offset(0, -100),
      },
      frameUs: frameUs,
      endUs: 500000,
    );
    // A frame's start is its end minus one interval; the reversal lands on
    // the first frame that starts after it arrived.
    final after = frames.where(
      (f) => f.us - frameUs >= 300000 && f.step != Offset.zero,
    );
    expect(after.first.step.dy, lessThan(0));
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
