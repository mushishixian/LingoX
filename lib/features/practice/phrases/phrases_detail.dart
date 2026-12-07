import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Everything about one phrase: meanings, senses, examples (with 朗读), forms,
/// synonyms and the related phrases. Used after an answer and on the detail
/// page.
class PhraseDetailPanel extends StatelessWidget {
  const PhraseDetailPanel({
    super.key,
    required this.item,
    this.related = const [],
  });

  final PhraseItem item;

  /// The related phrases as items, when the catalog could resolve them.
  final List<PhraseItem> related;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final muted = typography.xs.copyWith(color: lx.textMuted, height: 1.5);
    final body = typography.sm.copyWith(color: lx.text, height: 1.5);
    final relatedText = related.isNotEmpty
        ? related.map((r) => r.phrase).toList()
        : item.related;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LxSectionTitle('释义'),
        Text(
          item.phrase,
          style: typography.lg.copyWith(
            fontWeight: FontWeight.w700,
            color: lx.accent,
          ),
        ),
        if (item.meaningZh.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            item.meaningZh,
            style: typography.sm.copyWith(
              fontWeight: FontWeight.w600,
              color: lx.text,
            ),
          ),
        ],
        if (item.meaningEn.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(item.meaningEn, style: muted),
        ],
        if (item.senses.isNotEmpty) ...[
          const SizedBox(height: LxSpace.md),
          for (final s in item.senses)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                [
                  if (s.zh.isNotEmpty) s.zh,
                  if (s.en.isNotEmpty) s.en,
                ].join('　'),
                style: body,
              ),
            ),
        ],
        if (item.examples.isNotEmpty) ...[
          const LxSectionTitle('例句'),
          for (final e in item.examples)
            Padding(
              padding: const EdgeInsets.only(bottom: LxSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(e.en, style: body)),
                      LxSpeakButton(
                        text: e.en,
                        language: 'en-US',
                        tooltip: '朗读例句',
                      ),
                    ],
                  ),
                  if (e.zh.isNotEmpty) Text(e.zh, style: muted),
                ],
              ),
            ),
        ],
        if (item.forms.isNotEmpty)
          Text('形式：${item.forms.join('、')}', style: body),
        if (item.synonyms.isNotEmpty)
          Text('近义：${item.synonyms.join('、')}', style: body),
        if (relatedText.isNotEmpty)
          Text('相关短语：${relatedText.join('、')}', style: body),
      ],
    );
  }
}
