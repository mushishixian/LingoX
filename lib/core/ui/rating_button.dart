import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Semantic tone of a [LxRatingButton], shared by the card-review FSRS
/// grades and the 墨墨单词 self ratings:
/// again/hard are warm (danger/warning), good is success, easy is accent.
enum LxRatingTone { again, hard, good, easy }

/// One of four rating buttons: tinted background, colored label and an
/// optional small sublabel underneath (the next FSRS interval in card
/// review; unused by the 墨墨单词 page).
class LxRatingButton extends StatelessWidget {
  const LxRatingButton({
    super.key,
    required this.label,
    this.sublabel,
    required this.tone,
    required this.onPress,
  });

  final String label;
  final String? sublabel;
  final LxRatingTone tone;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final (fg, bg) = switch (tone) {
      LxRatingTone.again => (lx.danger, lx.dangerSoft),
      LxRatingTone.hard => (lx.warning, lx.warningSoft),
      LxRatingTone.good => (lx.success, lx.successSoft),
      LxRatingTone.easy => (lx.accent, lx.accentSoft),
    };
    return LxPressable(
      onTap: onPress,
      scaleOnPress: false,
      builder: (context, pressed, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
        height: 56,
        decoration: BoxDecoration(
          // Hover deepens the tint a little, pressed much more.
          color: pressed
              ? Color.lerp(bg, fg, 0.35) ?? bg
              : hovered
              ? Color.lerp(bg, fg, 0.15) ?? bg
              : bg,
          borderRadius: BorderRadius.circular(LxRadius.md),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: typography.sm.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
            if (sublabel != null)
              Text(
                sublabel!,
                style: typography.xs.copyWith(
                  fontSize: 12,
                  color: lx.textMuted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
