import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Everything about one grammar item: the wrong and the right sentence (the
/// right one with 朗读), the English rule note, the topic with its tips and
/// the source. Used after an answer and on the detail page. Long sentences
/// wrap.
class GrammarDetailPanel extends StatelessWidget {
  const GrammarDetailPanel({
    super.key,
    required this.item,
    this.topic,
    this.source,
  });

  final GrammarItem item;
  final GrammarTopic? topic;
  final GrammarSource? source;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final body = typography.sm.copyWith(color: lx.text, height: 1.5);
    final muted = typography.xs.copyWith(color: lx.textMuted, height: 1.5);
    final topic = this.topic;
    final source = this.source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SentenceRow(
          icon: FIcons.x,
          text: item.wrong,
          background: lx.dangerSoft,
          color: lx.danger,
          style: body,
        ),
        const SizedBox(height: LxSpace.sm),
        _SentenceRow(
          icon: FIcons.check,
          text: item.right,
          background: lx.successSoft,
          color: lx.success,
          style: body,
          speak: true,
        ),
        if (item.note.isNotEmpty) ...[
          const LxSectionTitle('规则说明'),
          Text(item.note, style: body),
        ],
        if (topic != null) ...[
          const LxSectionTitle('语法点'),
          Text(
            topic.nameZh,
            style: typography.sm.copyWith(
              fontWeight: FontWeight.w600,
              color: lx.text,
            ),
          ),
          if (topic.summaryZh.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(topic.summaryZh, style: muted),
          ],
          for (final tip in topic.tipsZh)
            Padding(
              padding: const EdgeInsets.only(top: LxSpace.xs),
              child: Text('• $tip', style: muted),
            ),
        ],
        if (source != null) ...[
          const SizedBox(height: LxSpace.md),
          Text('来源：${source.label}', style: muted),
        ],
      ],
    );
  }
}

/// One sentence in a tinted row with its icon. The text wraps; [speak] adds
/// the 朗读 button at the end.
class _SentenceRow extends StatelessWidget {
  const _SentenceRow({
    required this.icon,
    required this.text,
    required this.background,
    required this.color,
    required this.style,
    this.speak = false,
  });

  final IconData icon;
  final String text;
  final Color background;
  final Color color;
  final TextStyle style;
  final bool speak;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: LxSpace.md),
          Expanded(child: Text(text, style: style)),
          if (speak)
            LxSpeakButton(text: text, language: 'en-US', tooltip: '朗读'),
        ],
      ),
    );
  }
}
