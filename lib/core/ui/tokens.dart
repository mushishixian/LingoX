import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/components.dart';

/// Resolved color tokens. Built from the theme brightness, glass mode and the
/// accent chosen in Settings (`AppSettings.themeColor`).
@immutable
class LxColors {
  final bool isDark;
  final bool glass;
  final Color canvas;
  final Color surface;
  final Color surfaceMuted;
  final Color border;
  final Color borderStrong;
  final Color text;
  final Color textMuted;
  final Color textSubtle;

  /// Text / icon accent.
  final Color accent;

  /// Filled primary button and active indicator background.
  final Color accentFill;

  /// Text on [accentFill].
  final Color onAccent;

  /// Tinted selected background.
  final Color accentSoft;

  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;

  const LxColors({
    required this.isDark,
    required this.glass,
    required this.canvas,
    required this.surface,
    required this.surfaceMuted,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textMuted,
    required this.textSubtle,
    required this.accent,
    required this.accentFill,
    required this.onAccent,
    required this.accentSoft,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
  });

  /// Resolves tokens. Glass is always dark and always uses the indigo accent.
  factory LxColors.build({
    required bool isDark,
    required bool glass,
    required String accent,
  }) {
    final dark = isDark || glass;
    final a = _accentFor(glass ? 'indigo' : accent, dark);

    if (glass) {
      return LxColors(
        isDark: true,
        glass: true,
        canvas: const Color(0xFF090B12),
        surface: const Color(0x0FFFFFFF),
        surfaceMuted: const Color(0x17FFFFFF),
        border: const Color(0x1CFFFFFF),
        borderStrong: const Color(0x2EFFFFFF),
        text: const Color(0xFFF3F4F8),
        textMuted: const Color(0xB3FFFFFF),
        textSubtle: const Color(0x7AFFFFFF),
        accent: a.accent,
        accentFill: a.fill,
        onAccent: a.onAccent,
        accentSoft: a.soft,
        success: const Color(0xFF4ADE80),
        successSoft: const Color(0x244ADE80),
        warning: const Color(0xFFFBBF24),
        warningSoft: const Color(0x24FBBF24),
        danger: const Color(0xFFFB7185),
        dangerSoft: const Color(0x24FB7185),
      );
    }

    if (dark) {
      return LxColors(
        isDark: true,
        glass: false,
        canvas: const Color(0xFF0D0F16),
        surface: const Color(0xFF151824),
        surfaceMuted: const Color(0xFF1C2030),
        border: const Color(0xFF262B3D),
        borderStrong: const Color(0xFF343A52),
        text: const Color(0xFFF3F4F8),
        textMuted: const Color(0xFFA3AABD),
        textSubtle: const Color(0xFF707891),
        accent: a.accent,
        accentFill: a.fill,
        onAccent: a.onAccent,
        accentSoft: a.soft,
        success: const Color(0xFF4ADE80),
        successSoft: const Color(0x244ADE80),
        warning: const Color(0xFFFBBF24),
        warningSoft: const Color(0x24FBBF24),
        danger: const Color(0xFFFB7185),
        dangerSoft: const Color(0x24FB7185),
      );
    }

    return LxColors(
      isDark: false,
      glass: false,
      canvas: const Color(0xFFF6F7FB),
      surface: const Color(0xFFFFFFFF),
      surfaceMuted: const Color(0xFFF1F3F9),
      border: const Color(0xFFE6E8F0),
      borderStrong: const Color(0xFFD5D9E4),
      text: const Color(0xFF111827),
      textMuted: const Color(0xFF5B6475),
      textSubtle: const Color(0xFF8A93A6),
      accent: a.accent,
      accentFill: a.fill,
      onAccent: a.onAccent,
      accentSoft: a.soft,
      success: const Color(0xFF16A34A),
      successSoft: const Color(0xFFEAF7EE),
      warning: const Color(0xFFD97706),
      warningSoft: const Color(0xFFFFF6E5),
      danger: const Color(0xFFE11D48),
      dangerSoft: const Color(0xFFFFF0F3),
    );
  }

  /// Tokens for the current context. [glass] overrides the LxScope value when
  /// a caller already knows the mode (e.g. `GlassSurface.glass`).
  static LxColors of(BuildContext context, {bool? glass}) {
    final scope = LxScope.of(context);
    final isDark = FTheme.of(context).colors.brightness == Brightness.dark;
    return LxColors.build(
      isDark: isDark,
      glass: glass ?? scope.glass,
      accent: scope.accent,
    );
  }
}

typedef _AccentSet = ({Color accent, Color fill, Color onAccent, Color soft});

_AccentSet _accentFor(String name, bool dark) {
  const white = Color(0xFFFFFFFF);
  switch (name) {
    case 'blue':
      return dark
          ? const (
              accent: Color(0xFF93C5FD),
              fill: Color(0xFF3B82F6),
              onAccent: white,
              soft: Color(0x2E3B82F6),
            )
          : const (
              accent: Color(0xFF2563EB),
              fill: Color(0xFF2563EB),
              onAccent: white,
              soft: Color(0xFFEEF4FF),
            );
    case 'slate':
      return dark
          ? const (
              accent: Color(0xFFCBD5E1),
              fill: Color(0xFF64748B),
              onAccent: white,
              soft: Color(0x2994A3B8),
            )
          : const (
              accent: Color(0xFF475569),
              fill: Color(0xFF334155),
              onAccent: white,
              soft: Color(0xFFEEF2F6),
            );
    case 'zinc':
      return dark
          ? const (
              accent: Color(0xFFFAFAFA),
              fill: Color(0xFFFAFAFA),
              onAccent: Color(0xFF18181B),
              soft: Color(0x1AFFFFFF),
            )
          : const (
              accent: Color(0xFF18181B),
              fill: Color(0xFF18181B),
              onAccent: white,
              soft: Color(0xFFF1F1F3),
            );
    default: // 'indigo'
      return dark
          ? const (
              accent: Color(0xFFA5B4FC),
              fill: Color(0xFF6366F1),
              onAccent: white,
              soft: Color(0x2E6366F1),
            )
          : const (
              accent: Color(0xFF4F46E5),
              fill: Color(0xFF4F46E5),
              onAccent: white,
              soft: Color(0xFFEEF0FF),
            );
  }
}

/// Spacing scale (px).
abstract final class LxSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// Corner radii (px).
abstract final class LxRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const pill = 999.0;
}

/// Soft card shadow used in light mode (spec section 3, LxCard).
const List<BoxShadow> lxCardShadow = [
  BoxShadow(color: Color(0x0A102028), blurRadius: 2, offset: Offset(0, 1)),
  BoxShadow(color: Color(0x0A102028), blurRadius: 12, offset: Offset(0, 4)),
];
