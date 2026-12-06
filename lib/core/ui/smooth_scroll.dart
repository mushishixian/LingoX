import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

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

/// Smooths mouse-wheel deltas with a critically damped spring that keeps its
/// velocity between notches, the way browsers do.
///
/// [add] accumulates a wheel event's delta into [pending], the distance still
/// to travel. Each frame integrates a critically damped spring that pulls
/// [pending] toward zero, emitting the distance covered. Because the spring
/// carries [velocity] from frame to frame, a new notch retargets the motion
/// instead of restarting it, so the speed changes smoothly while the user
/// rolls the wheel (a first-order filter would jump the speed on every notch).
///
/// A notch arriving at rest seeds the velocity with `delta * startVelocityGain`
/// per second. The spring alone starts from zero speed, so the first frame
/// would move only about 4 % of a notch at 165 Hz; the seed makes the first
/// frame move about 7 % (about 20 % at 60 Hz) while keeping the eased start.
///
/// Emitted events reuse the latest wheel event's position, device and view.
class LxWheelSmoother {
  LxWheelSmoother({
    required this.emit,
    this.omega = 22.0,
    this.startVelocityGain = 12.0,
  });

  final void Function(PointerScrollEvent event) emit;

  /// Spring stiffness in 1/s. A critically damped spring covers ~95 % of a
  /// notch after `4.74 / omega` seconds, so 22 gives ~215 ms.
  final double omega;

  /// Speed, in notch-deltas per second, given to a notch that starts from rest.
  final double startVelocityGain;

  Offset _pending = Offset.zero;
  Offset _velocity = Offset.zero;
  PointerScrollEvent? _last;
  Duration? _lastFrame;
  bool _scheduled = false;

  /// Remaining delta that has not been emitted yet.
  @visibleForTesting
  Offset get pending => _pending;

  /// Current speed of the emitted motion, in delta units per second.
  @visibleForTesting
  Offset get velocity => _velocity;

  void add(PointerScrollEvent event) {
    final last = _last;
    if (last != null &&
        (last.device != event.device || last.viewId != event.viewId)) {
      flush();
    }
    final d = event.scrollDelta;
    // Reversing direction drops the old remainder and speed on that axis so
    // the turn feels instant.
    if (_pending.dx * d.dx < 0) {
      _pending = Offset(0, _pending.dy);
      _velocity = Offset(0, _velocity.dy);
    }
    if (_pending.dy * d.dy < 0) {
      _pending = Offset(_pending.dx, 0);
      _velocity = Offset(_velocity.dx, 0);
    }
    // An axis at rest gets an eased start. A moving axis keeps its velocity,
    // which is what makes consecutive notches flow together.
    final seed = Offset(
      _pending.dx == 0 && _velocity.dx == 0 ? d.dx * startVelocityGain : 0,
      _pending.dy == 0 && _velocity.dy == 0 ? d.dy * startVelocityGain : 0,
    );
    _velocity += seed;
    _pending += d;
    _last = event;
    _schedule();
  }

  /// Emits whatever is left at once and stops the motion.
  void flush() {
    if (_pending != Offset.zero) _emitStep(_pending);
    _pending = Offset.zero;
    _velocity = Offset.zero;
    _lastFrame = null;
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  void _onFrame(Duration timeStamp) {
    _scheduled = false;
    final previous = _lastFrame;
    _lastFrame = timeStamp;
    if (_pending == Offset.zero) {
      _lastFrame = null;
      return;
    }
    final dtSeconds = previous == null
        ? _frameIntervalSeconds()
        : ((timeStamp - previous).inMicroseconds / 1e6).clamp(0.0, 0.1);

    final x = _integrate(_pending.dx, _velocity.dx, dtSeconds);
    final y = _integrate(_pending.dy, _velocity.dy, dtSeconds);
    var next = Offset(x.pending, y.pending);
    var nextVelocity = Offset(x.velocity, y.velocity);
    // Close enough and slow enough: finish now instead of creeping.
    if (next.distance < 0.5 && nextVelocity.distance < 20) {
      next = Offset.zero;
      nextVelocity = Offset.zero;
    }
    final step = _pending - next;
    _pending = next;
    _velocity = nextVelocity;
    _emitStep(step);
    if (_pending == Offset.zero) {
      _velocity = Offset.zero;
      _lastFrame = null;
    } else {
      _schedule();
    }
  }

  /// One axis of the critically damped spring, solved exactly for [dt] so it
  /// is stable at any frame rate. The spring pulls the position `x = -pending`
  /// toward 0 with no overshoot. A crossing of the target can only happen
  /// when the carried speed is large against the remainder; it is treated as
  /// arrival so the motion never goes past the target.
  ({double pending, double velocity}) _integrate(
    double pending,
    double velocity,
    double dt,
  ) {
    if (pending == 0) return (pending: 0.0, velocity: 0.0);
    final x0 = -pending;
    final a = velocity + omega * x0;
    final decay = math.exp(-omega * dt);
    final x1 = (x0 + a * dt) * decay;
    final v1 = (velocity - omega * a * dt) * decay;
    final next = -x1;
    if (next * pending <= 0) return (pending: 0.0, velocity: 0.0);
    return (pending: next, velocity: v1);
  }

  /// Interval of the first frame after the motion was idle: the display's
  /// refresh period when the platform reports a sane rate, else 1/60 s.
  static double _frameIntervalSeconds() {
    final hz =
        PlatformDispatcher.instance.implicitView?.display.refreshRate ?? 60;
    return hz >= 24 && hz <= 360 ? 1 / hz : 1 / 60;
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
