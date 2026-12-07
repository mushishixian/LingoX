import 'package:flutter/widgets.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/card_familiarity.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Small pill with the card kind (单词 / 短语 / ...).
class CardKindBadge extends StatelessWidget {
  const CardKindBadge({super.key, required this.kind});

  final String kind;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return _CardBadge(
      label: cardKindLabel(kind),
      foreground: lx.accent,
      background: lx.accentSoft,
    );
  }
}

/// Small pill with the familiarity group, in the same tone as its stat tile
/// on the 卡片整理 page: 陌生 danger, 学习中 accent, 掌握 success.
class CardFamiliarityBadge extends StatelessWidget {
  const CardFamiliarityBadge({super.key, required this.familiarity});

  final CardFamiliarity familiarity;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final (fg, bg) = switch (familiarity) {
      CardFamiliarity.unfamiliar => (lx.danger, lx.dangerSoft),
      CardFamiliarity.learning => (lx.accent, lx.accentSoft),
      CardFamiliarity.mastered => (lx.success, lx.successSoft),
    };
    return _CardBadge(
      label: familiarity.labelZh,
      foreground: fg,
      background: bg,
    );
  }
}

/// Familiarity of [card], as a badge.
Widget cardFamiliarityBadgeFor(StudyCard card) =>
    CardFamiliarityBadge(familiarity: cardFamiliarity(card));

class _CardBadge extends StatelessWidget {
  const _CardBadge({
    required this.label,
    required this.foreground,
    required this.background,
  });

  final String label;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: foreground,
          ),
        ),
      ),
    );
  }
}
