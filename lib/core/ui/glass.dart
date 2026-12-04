import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';

bool isGlassMode(AppSettings settings) => settings.themeMode == 'glass';

bool isLightSurface(BuildContext context, bool glass) =>
    !glass && context.theme.colors.brightness == Brightness.light;

const kLightCanvas = Color(0xFFF5F6F8);
const kLightSidebar = Color(0xFFFFFFFF);
const kLightCard = Color(0xFFFFFFFF);
const kLightBorder = Color(0xFFEAECEF);
const kLightSubtleFill = Color(0xFFF3F4F6);
const kLightShadow = BoxShadow(
  color: Color(0x0A0F172A),
  blurRadius: 14,
  offset: Offset(0, 3),
);

/// Ambient dark canvas with soft purple/indigo/blue radial glow orbs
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
                      // Top-left indigo/violet glow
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
                      // Right-center purple/magenta glow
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
                      // Bottom-left deep cyan/blue glow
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

/// Frosted Gaussian-blur container in glass mode; crisp elevated card in light/dark mode.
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
    this.radius = 14.0,
    this.padding,
    this.tint,
    this.constraints,
    this.elevated = true,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final isLight = colors.brightness == Brightness.light;
    final effectiveBorder = glass
        ? Border.all(color: const Color(0xFFFFFFFF).withValues(alpha: 0.11))
        : (border ?? Border.all(color: isLight ? kLightBorder : colors.border));
    final effectiveRadius = (radius > 0 && effectiveBorder.isUniform)
        ? BorderRadius.circular(radius)
        : null;

    return Container(
      constraints: constraints,
      decoration: BoxDecoration(
        color: glass ? null : (tint ?? (isLight ? kLightCard : colors.background)),
        border: effectiveBorder,
        borderRadius: effectiveRadius,
        boxShadow: !glass && isLight && elevated ? const [kLightShadow] : null,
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
