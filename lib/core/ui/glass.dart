import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/ui/tokens.dart';

bool isGlassMode(AppSettings settings) => settings.themeMode == 'glass';

bool isLightSurface(BuildContext context, bool glass) =>
    !glass && !LxColors.of(context, glass: false).isDark;

// Legacy color aliases. Kept so existing pages compile; new code should use
// LxColors tokens instead.
const kLightCanvas = Color(0xFFF6F7FB);
const kLightSidebar = Color(0xFFFFFFFF);
const kLightCard = Color(0xFFFFFFFF);
const kLightBorder = Color(0xFFE6E8F0);
const kLightSubtleFill = Color(0xFFF1F3F9);
const kLightShadow = BoxShadow(
  color: Color(0x0A102028),
  blurRadius: 12,
  offset: Offset(0, 4),
);

/// Ambient dark canvas with soft indigo/purple/blue radial glow orbs
/// so frosted `GlassSurface` panels pick up depth and color.
class GlassBackdrop extends StatelessWidget {
  final bool enabled;
  final Widget child;

  const GlassBackdrop({
    super.key,
    required this.enabled,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        enabled
            ? RepaintBoundary(
                child: DecoratedBox(
                  decoration: const BoxDecoration(color: Color(0xFF090B12)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Top-left indigo glow
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(-0.85, -0.75),
                            radius: 1.05,
                            colors: [
                              const Color(0xFF4F46E5).withValues(alpha: 0.32),
                              const Color(0xFF4F46E5).withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                      // Right-center purple glow
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0.92, -0.10),
                            radius: 0.95,
                            colors: [
                              const Color(0xFF9333EA).withValues(alpha: 0.30),
                              const Color(0xFF9333EA).withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                      // Bottom-left blue glow
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(-0.45, 0.90),
                            radius: 0.95,
                            colors: [
                              const Color(0xFF2563EB).withValues(alpha: 0.22),
                              const Color(0xFF2563EB).withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : const SizedBox.shrink(),
        child,
      ],
    );
  }
}

/// Frosted Gaussian-blur container in glass mode; crisp elevated card in
/// light/dark mode. Colors come from [LxColors].
class GlassSurface extends StatelessWidget {
  final bool glass;
  final Widget child;
  final double blur;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final Color? tint;
  final BoxConstraints? constraints;
  final bool elevated;
  final Border? border;

  const GlassSurface({
    super.key,
    required this.glass,
    required this.child,
    this.blur = 18.0,
    this.radius = LxRadius.lg,
    this.padding,
    this.tint,
    this.constraints,
    this.elevated = true,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context, glass: glass);
    final effectiveBorder = glass
        ? Border.all(color: lx.border)
        : (border ?? Border.all(color: lx.border));
    final effectiveRadius = (radius > 0 && effectiveBorder.isUniform)
        ? BorderRadius.circular(radius)
        : null;

    return Container(
      constraints: constraints,
      decoration: BoxDecoration(
        color: glass ? null : (tint ?? lx.surface),
        border: effectiveBorder,
        borderRadius: effectiveRadius,
        boxShadow: !glass && !lx.isDark && elevated ? lxCardShadow : null,
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: glass
                ? ClipRRect(
                    borderRadius: effectiveRadius ?? BorderRadius.zero,
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                      child: ColoredBox(color: tint ?? const Color(0x99121521)),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Padding(
            padding: padding ?? EdgeInsets.zero,
            child: child,
          ),
        ],
      ),
    );
  }
}
