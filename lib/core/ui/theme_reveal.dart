import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Controller exposed by [ThemeRevealHost] to trigger a snapshot-based
/// circular reveal when switching themes.
abstract interface class ThemeRevealController {
  /// Captures the current rendered frame as a static GPU image, invokes
  /// [apply] so the underlying tree switches in a single frame, then expands
  /// a circular hole from [origin] (global coordinates) to reveal the new
  /// theme at full frame rate.
  void switchTheme({required VoidCallback apply, Offset? origin});
}

class _ThemeRevealInherited extends InheritedWidget {
  final ThemeRevealController controller;

  const _ThemeRevealInherited({
    required this.controller,
    required super.child,
  });

  @override
  bool updateShouldNotify(_ThemeRevealInherited oldWidget) =>
      controller != oldWidget.controller;
}

/// Hosts a [RepaintBoundary] around [child] and plays a Telegram-style
/// inverted circular reveal using a frozen snapshot of the previous theme.
class ThemeRevealHost extends StatefulWidget {
  final Widget child;
  final Duration duration;

  const ThemeRevealHost({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 420),
  });

  /// Returns the nearest [ThemeRevealController], if any.
  static ThemeRevealController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_ThemeRevealInherited>()
        ?.controller;
  }

  /// Returns the global center of [context]'s [RenderBox], or `null` when not
  /// yet laid out.
  static Offset? centerOf(BuildContext context) {
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.localToGlobal(renderObject.size.center(Offset.zero));
  }

  @override
  State<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends State<ThemeRevealHost>
    with SingleTickerProviderStateMixin
    implements ThemeRevealController {
  final GlobalKey _boundaryKey = GlobalKey();
  late final AnimationController _controller;
  late final CurvedAnimation _curved;

  ui.Image? _snapshot;
  Offset _localOrigin = Offset.zero;
  int _captureTicket = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(_clearSnapshot);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ThemeRevealHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
  }

  void _clearSnapshot() {
    _snapshot?.dispose();
    _snapshot = null;
  }

  @override
  void dispose() {
    _clearSnapshot();
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  void switchTheme({required VoidCallback apply, Offset? origin}) {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) {
      apply();
      return;
    }

    _controller.stop();
    if (_snapshot != null) {
      setState(_clearSnapshot);
    }

    final ticket = ++_captureTicket;
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ticket != _captureTicket) return;

      final boundary =
          _boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize || boundary.debugNeedsPaint) {
        apply();
        return;
      }

      final dpr = MediaQuery.devicePixelRatioOf(context);
      ui.Image image;
      try {
        image = boundary.toImageSync(pixelRatio: dpr);
      } catch (_) {
        apply();
        return;
      }

      final localOrigin = origin != null
          ? boundary.globalToLocal(origin)
          : boundary.size.center(Offset.zero);

      setState(() {
        _clearSnapshot();
        _snapshot = image;
        _localOrigin = localOrigin;
      });
      apply();
      _controller.forward(from: 0.0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return _ThemeRevealInherited(
      controller: this,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(key: _boundaryKey, child: widget.child),
          if (snapshot != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _curved,
                  builder: (context, child) => ClipPath(
                    clipper: _InvertedCircleClipper(
                      center: _localOrigin,
                      progress: _curved.value,
                    ),
                    child: child,
                  ),
                  child: RawImage(
                    key: const ValueKey('theme-reveal-snapshot'),
                    image: snapshot,
                    fit: BoxFit.fill,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InvertedCircleClipper extends CustomClipper<Path> {
  final Offset center;
  final double progress;

  const _InvertedCircleClipper({required this.center, required this.progress});

  @override
  Path getClip(Size size) {
    final maxRadius = _maxDistanceToCorner(size, center);
    final radius = maxRadius * progress.clamp(0.0, 1.0);
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    if (radius > 0) {
      path.addOval(Rect.fromCircle(center: center, radius: radius));
    }
    return path;
  }

  static double _maxDistanceToCorner(Size size, Offset center) {
    final dx = math.max(center.dx, size.width - center.dx);
    final dy = math.max(center.dy, size.height - center.dy);
    return math.sqrt(dx * dx + dy * dy);
  }

  @override
  bool shouldReclip(_InvertedCircleClipper oldClipper) =>
      oldClipper.center != center || oldClipper.progress != progress;
}
