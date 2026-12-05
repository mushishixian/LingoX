import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Whether the smooth-scroll setting applies on [platform]. Phones scroll by
/// touch, so the setting is desktop (mouse wheel) only.
bool lxSmoothScrollSupported(TargetPlatform platform) =>
    platform != TargetPlatform.android && platform != TargetPlatform.iOS;

/// Smooth mouse-wheel scrolling for every scroll view in the app.
///
/// Flutter moves a scroll view by a wheel notch's whole delta in one frame,
/// which looks jumpy. While [enabled] is on, [LxBinding] holds each
/// mouse-wheel [PointerScrollEvent] back and replays its delta over the next
/// frames as smaller synthetic scroll events, easing out. The replayed events
/// go through normal hit testing, so all scrollables (nested ones included)
/// are smoothed without any per-widget change. Trackpads (pan/zoom events)
/// and touch are never affected.
abstract final class LxSmoothScroll {
  static bool _enabled = false;

  static bool get enabled => _enabled;

  static set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    if (!value) _smoother?.flush();
  }

  static LxWheelSmoother? _smoother;
}

/// The app binding: [WidgetsFlutterBinding] plus smooth wheel scrolling.
/// Call [LxBinding.ensureInitialized] in `main` instead of
/// `WidgetsFlutterBinding.ensureInitialized()`.
class LxBinding extends WidgetsFlutterBinding {
  LxBinding._() {
    LxSmoothScroll._smoother = LxWheelSmoother(emit: super.handlePointerEvent);
  }

  static WidgetsBinding ensureInitialized() {
    if (!_created) {
      _created = true;
      LxBinding._();
    }
    return WidgetsBinding.instance;
  }

  static bool _created = false;

  @override
  void handlePointerEvent(PointerEvent event) {
    final smoother = LxSmoothScroll._smoother;
    if (LxSmoothScroll.enabled &&
        smoother != null &&
        event is PointerScrollEvent &&
        event.kind == PointerDeviceKind.mouse) {
      smoother.add(event);
      return;
    }
    super.handlePointerEvent(event);
  }
}

/// Spreads mouse-wheel deltas over frames with an exponential ease-out.
///
/// [add] accumulates a wheel event's delta; each frame emits the part of the
/// remaining delta given by `1 - e^(-dt / timeConstant)`, so a notch is about
/// 95 % done after three time constants (~200 ms). Emitted events reuse the
/// latest wheel event's position, device and view.
class LxWheelSmoother {
  LxWheelSmoother({
    required this.emit,
    this.timeConstant = const Duration(milliseconds: 70),
  });

  final void Function(PointerScrollEvent event) emit;
  final Duration timeConstant;

  Offset _pending = Offset.zero;
  PointerScrollEvent? _last;
  Duration? _lastFrame;
  bool _scheduled = false;

  /// Remaining delta that has not been emitted yet.
  @visibleForTesting
  Offset get pending => _pending;

  void add(PointerScrollEvent event) {
    final last = _last;
    if (last != null &&
        (last.device != event.device || last.viewId != event.viewId)) {
      flush();
    }
    // Reversing direction drops the old remainder so the turn feels instant.
    final d = event.scrollDelta;
    if (_pending.dx * d.dx < 0) _pending = Offset(0, _pending.dy);
    if (_pending.dy * d.dy < 0) _pending = Offset(_pending.dx, 0);
    _pending += d;
    _last = event;
    _schedule();
  }

  /// Emits whatever is left at once.
  void flush() {
    if (_pending != Offset.zero) _emitStep(_pending);
    _pending = Offset.zero;
    _lastFrame = null;
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  void _onFrame(Duration timeStamp) {
    _scheduled = false;
    if (_pending == Offset.zero) {
      _lastFrame = null;
      return;
    }
    final previous = _lastFrame;
    _lastFrame = timeStamp;
    final dtSeconds = previous == null
        ? 1 / 60
        : ((timeStamp - previous).inMicroseconds / 1e6).clamp(0.0, 0.1);
    final tau = timeConstant.inMicroseconds / 1e6;
    final fraction = 1 - math.exp(-dtSeconds / tau);
    var step = _pending * fraction;
    if ((_pending - step).distance < 0.5) step = _pending;
    _pending -= step;
    _emitStep(step);
    if (_pending != Offset.zero) {
      _schedule();
    } else {
      _lastFrame = null;
    }
  }

  void _emitStep(Offset delta) {
    final last = _last;
    if (last == null || delta == Offset.zero) return;
    emit(
      PointerScrollEvent(
        viewId: last.viewId,
        timeStamp: last.timeStamp,
        kind: last.kind,
        device: last.device,
        position: last.position,
        scrollDelta: delta,
        embedderId: last.embedderId,
      ),
    );
  }
}
