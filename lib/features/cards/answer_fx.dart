import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:lingox/core/ui/tokens.dart';

/// What the review screen just did: a reveal or one of the four answers.
enum AnswerFxKind { reveal, again, hard, good, easy }

/// Where a reveal or answer came from. A tap plays the animation and haptics,
/// a key press plays the animation only, auto advance plays neither.
enum ReviewInput { tap, key, auto }

/// Length of the shared timeline. Every kind finishes inside it.
const Duration answerFxDuration = Duration(milliseconds: 600);

const _reduceMs = 300;
const _shakeMs = 300;
const _nudgeMs = 300;

int _kindMs(AnswerFxKind kind) => switch (kind) {
  AnswerFxKind.reveal => 300,
  AnswerFxKind.again => 400,
  AnswerFxKind.hard => 450,
  AnswerFxKind.good => 450,
  AnswerFxKind.easy => 600,
};

double _progress(double elapsedMs, int durationMs) =>
    math.min(1.0, math.max(0.0, elapsedMs / durationMs));

(Color, Color) _tones(LxColors lx, AnswerFxKind kind) => switch (kind) {
  AnswerFxKind.again => (lx.danger, lx.dangerSoft),
  AnswerFxKind.hard => (lx.warning, lx.warningSoft),
  AnswerFxKind.good => (lx.success, lx.successSoft),
  AnswerFxKind.easy || AnswerFxKind.reveal => (lx.accent, lx.accentSoft),
};

/// Owns the shared timeline for the answer effects. The state that creates it
/// passes itself as [vsync] and must call [dispose] in its own dispose().
/// Calling [play] mid-effect restarts the timeline from zero.
class AnswerFxController extends ChangeNotifier {
  AnswerFxController({required TickerProvider vsync})
    : _timeline = AnimationController(
        vsync: vsync,
        duration: answerFxDuration,
      ) {
    _timeline.addListener(_onTimeline);
  }

  final AnimationController _timeline;
  AnswerFxKind? _kind;
  int _seq = 0;
  bool _disposed = false;

  void _onTimeline() => notifyListeners();

  AnswerFxKind? get kind => _kind;

  /// Increases on every [play]; seeds the particle layout.
  int get seq => _seq;

  /// True while the current effect is running.
  bool get active => _kind != null && _timeline.isAnimating;

  /// Milliseconds since the last [play], capped at the timeline length.
  double get elapsedMs => _timeline.value * answerFxDuration.inMilliseconds;

  /// Visual length of [kind]'s effect within the shared timeline.
  int durationMsOf(AnswerFxKind kind) => _kindMs(kind);

  void play(AnswerFxKind kind) {
    if (_disposed) return;
    _kind = kind;
    _seq++;
    _timeline.forward(from: 0);
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timeline.removeListener(_onTimeline);
    _timeline.dispose();
    super.dispose();
  }
}

/// Wraps the action area (rating row or reveal button). The child is always
/// the first Stack child, so its size and element stay put; the effect is an
/// IgnorePointer layer on top that is only built while an effect runs.
class AnswerFxStage extends StatefulWidget {
  const AnswerFxStage({
    super.key,
    required this.controller,
    required this.child,
    this.revealWidth,
  });

  final AnswerFxController controller;
  final Widget child;

  /// Width of the centred reveal button on desktop; null = full width.
  final double? revealWidth;

  @override
  State<AnswerFxStage> createState() => _AnswerFxStageState();
}

class _AnswerFxStageState extends State<AnswerFxStage> {
  /// Child size captured right after each play's first frame. Answering
  /// swaps the child (rating row -> reveal button) one frame later, which
  /// changes this stage's size and origin; without the capture the effect
  /// geometry jumps (or lands off-stage and is clipped away) mid-flight.
  final GlobalKey _childKey = GlobalKey();
  int _capScheduledSeq = -1;
  Size? _capSize;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      child: widget.child,
      builder: (context, child) {
        final kind = controller.kind;
        final active = controller.active && kind != null;
        if (!active) {
          _capSize = null;
          _capScheduledSeq = -1;
        } else if (controller.seq != _capScheduledSeq) {
          _capScheduledSeq = controller.seq;
          final seq = controller.seq;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || widget.controller.seq != seq) return;
            final box =
                _childKey.currentContext?.findRenderObject() as RenderBox?;
            final s = box?.size;
            if (s != null &&
                s.width.isFinite &&
                s.height.isFinite &&
                s != _capSize) {
              setState(() => _capSize = s);
            }
          });
        }
        final stack = Stack(
          clipBehavior: Clip.none,
          children: [
            KeyedSubtree(key: _childKey, child: child!),
            if (active)
              _layer(
                context,
                kind,
                MediaQuery.maybeDisableAnimationsOf(context) ?? false,
              ),
          ],
        );
        final cap = _capSize;
        return (active && cap != null)
            ? SizedBox(width: cap.width, height: cap.height, child: stack)
            : stack;
      },
    );
  }

  Widget _layer(BuildContext context, AnswerFxKind kind, bool reduce) {
    final lx = LxColors.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        key: const ValueKey('answer-fx-layer'),
        child: LayoutBuilder(
          builder: (context, box) => _paint(lx, kind, reduce, box.biggest),
        ),
      ),
    );
  }

  Rect _ghostRect(AnswerFxKind kind, Size size) {
    if (kind == AnswerFxKind.reveal) {
      final w = widget.revealWidth == null
          ? size.width
          : math.min(size.width, widget.revealWidth!);
      return Rect.fromLTWH((size.width - w) / 2, 0, w, size.height);
    }
    // Rating row: four slots, 8px gaps (see _buildRatingRow).
    final slotW = math.max(0.0, (size.width - 24) / 4);
    final index = switch (kind) {
      AnswerFxKind.again => 0,
      AnswerFxKind.hard => 1,
      AnswerFxKind.good => 2,
      _ => 3,
    };
    return Rect.fromLTWH(index * (slotW + 8), 0, slotW, size.height);
  }

  Widget _paint(LxColors lx, AnswerFxKind kind, bool reduce, Size size) {
    final (fg, bg) = _tones(lx, kind);
    final rect = _ghostRect(kind, size);
    final p = _progress(
      widget.controller.elapsedMs,
      reduce ? _reduceMs : _kindMs(kind),
    );
    final children = <Widget>[];

    if (reduce) {
      // Reduced motion: a colour flash only, alpha 0 -> 0.6 -> 0.
      children.add(
        Positioned.fromRect(
          rect: rect,
          child: Transform(
            key: const ValueKey('answer-fx-ghost'),
            alignment: Alignment.center,
            transform: Matrix4.identity(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fg.withValues(alpha: 0.6 * math.sin(math.pi * p)),
                borderRadius: BorderRadius.circular(LxRadius.md),
              ),
            ),
          ),
        ),
      );
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: children,
      );
    }

    final ease = Curves.easeOut.transform(p);
    var scale = 1.0;
    var dx = 0.0;
    switch (kind) {
      case AnswerFxKind.easy:
        scale = 1 + 0.12 * math.sin(math.pi * p);
      case AnswerFxKind.good:
        scale = 0.94 + 0.06 * ease;
      case AnswerFxKind.hard:
        scale = 0.9 + 0.1 * ease;
        final n = _progress(widget.controller.elapsedMs, _nudgeMs);
        dx = 4 * math.sin(2 * math.pi * 2 * n) * (1 - n);
      case AnswerFxKind.again:
        scale = 0.9 + 0.1 * ease;
      case AnswerFxKind.reveal:
        scale = 0.96 + 0.04 * ease;
    }

    // Ghost: the pressed button, fading out over the slot.
    children.add(
      Positioned.fromRect(
        rect: rect,
        child: Transform(
          key: const ValueKey('answer-fx-ghost'),
          alignment: Alignment.center,
          transform: Matrix4.translationValues(dx, 0, 0)
            ..scaleByDouble(scale, scale, 1.0, 1.0),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: bg.withValues(alpha: 1 - p),
              borderRadius: BorderRadius.circular(LxRadius.md),
            ),
          ),
        ),
      ),
    );

    switch (kind) {
      case AnswerFxKind.good:
        children.add(_ring(rect.center, p, lx.accent, rect.width * 0.7));
      case AnswerFxKind.hard:
        children.add(_ring(rect.center, p, lx.warning, rect.width * 0.7));
        children.add(
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 3,
            child: ColoredBox(
              color: lx.warning.withValues(alpha: 0.9 * (1 - p)),
            ),
          ),
        );
      case AnswerFxKind.again:
        children.add(
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: lx.danger.withValues(alpha: 0.85 * (1 - p)),
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(LxRadius.md),
              ),
            ),
          ),
        );
      case AnswerFxKind.easy:
        children.add(
          Positioned.fill(
            child: CustomPaint(
              key: const ValueKey('answer-fx-particles'),
              painter: _ParticlePainter(
                origin: rect.center,
                seconds: widget.controller.elapsedMs / 1000,
                seed: widget.controller.seq,
                colors: [lx.accent, lx.success],
              ),
            ),
          ),
        );
      case AnswerFxKind.reveal:
        break;
    }

    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: children,
    );
  }

  Widget _ring(Offset center, double p, Color color, double maxRadius) {
    return Positioned.fill(
      child: CustomPaint(
        painter: _RingPainter(
          center: center,
          progress: p,
          color: color,
          maxRadius: math.max(maxRadius, 10),
        ),
      ),
    );
  }
}

/// Shakes the review card left and right when the answer is "again". Other
/// kinds and reduced motion render the child with no offset. Uses
/// Transform.translate, so layout never changes.
class AnswerFxShake extends StatelessWidget {
  const AnswerFxShake({
    super.key,
    required this.controller,
    required this.child,
  });

  final AnswerFxController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return ListenableBuilder(
      listenable: controller,
      child: child,
      builder: (context, child) {
        var dx = 0.0;
        if (!reduce &&
            controller.active &&
            controller.kind == AnswerFxKind.again) {
          final p = _progress(controller.elapsedMs, _shakeMs);
          dx = 6 * math.sin(2 * math.pi * 2.5 * p) * (1 - p);
        }
        // RepaintBoundary: the translate must composite the cached layer,
        // not re-rasterize the whole card content every shake frame.
        return Transform.translate(
          offset: Offset(dx, 0),
          child: RepaintBoundary(child: child),
        );
      },
    );
  }
}


class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.center,
    required this.progress,
    required this.color,
    required this.maxRadius,
  });

  final Offset center;
  final double progress;
  final Color color;
  final double maxRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final e = Curves.easeOut.transform(progress);
    final radius = 8 + (maxRadius - 8) * e;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color.withValues(alpha: 0.35 * (1 - progress));
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.center != center ||
      old.maxRadius != maxRadius;
}

/// A burst of 10-14 dots from [origin], launched into an upward cone, pulled
/// down by gravity and faded over the particle life. The layout is seeded by
/// [seed], so each play gets its own burst and repaints stay stable.
class _ParticlePainter extends CustomPainter {
  _ParticlePainter({
    required this.origin,
    required this.seconds,
    required this.seed,
    required this.colors,
  });

  final Offset origin;
  final double seconds;
  final int seed;
  final List<Color> colors;

  static const _gravity = 520.0;
  static const _life = 0.6;

  @override
  void paint(Canvas canvas, Size size) {
    if (seconds >= _life) return;
    final rnd = math.Random(seed);
    final count = 10 + rnd.nextInt(5);
    final t = seconds;
    final alpha = math.max(0.0, 1 - t / _life);
    for (var i = 0; i < count; i++) {
      final angle = -math.pi / 2 + (rnd.nextDouble() - 0.5) * math.pi * 0.8;
      final speed = 140 + rnd.nextDouble() * 160;
      final radius = 2 + rnd.nextDouble() * 2;
      final x = origin.dx + math.cos(angle) * speed * t;
      final y =
          origin.dy + math.sin(angle) * speed * t + 0.5 * _gravity * t * t;
      final paint = Paint()
        ..color = colors[i % colors.length].withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), radius, paint);
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter old) =>
      old.seconds != seconds || old.seed != seed;
}
