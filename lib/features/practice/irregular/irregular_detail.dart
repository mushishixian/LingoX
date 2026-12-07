import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';

/// What each spelling pattern says about the three forms.
const kIrregularPatternNotes = {
  'AAA': '三个形式都一样',
  'ABB': '过去式和过去分词相同',
  'ABA': '原形和过去分词相同',
  'ABC': '三个形式各不相同',
  'AAB': '原形和过去式相同',
};

/// Everything about one verb: the three forms with phonetics and 朗读, the
/// meaning, the pattern with same-pattern verbs, and the examples. Used after
/// an answer and on the detail page.
class IrregularDetailPanel extends StatelessWidget {
  const IrregularDetailPanel({super.key, required this.verb, this.tip = ''});

  final IrregularVerb verb;

  /// The same-pattern verbs line (see patternTip). Empty when not shown.
  final String tip;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final body = typography.sm.copyWith(color: lx.text, height: 1.5);
    final muted = typography.xs.copyWith(color: lx.textMuted, height: 1.5);
    final note = kIrregularPatternNotes[verb.pattern] ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LxSectionTitle('形式'),
        _FormRow(
          label: '原形',
          forms: [verb.base],
          phonetic: verb.phonetics['base'],
        ),
        _FormRow(
          label: '过去式',
          forms: verb.pastForms,
          phonetic: verb.phonetics['past'],
        ),
        _FormRow(
          label: '过去分词',
          forms: verb.participleForms,
          phonetic: verb.phonetics['pp'],
        ),
        if (verb.meaningZh.isNotEmpty) ...[
          const LxSectionTitle('释义'),
          Text(
            verb.meaningZh,
            style: typography.sm.copyWith(
              fontWeight: FontWeight.w600,
              color: lx.text,
            ),
          ),
        ],
        const LxSectionTitle('规律'),
        Text(
          note.isEmpty ? verb.pattern : '${verb.pattern} 型：$note',
          style: body,
        ),
        if (tip.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(tip, style: muted),
        ],
        if (verb.examples.isNotEmpty) ...[
          const LxSectionTitle('例句'),
          for (final e in verb.examples)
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
      ],
    );
  }
}

/// One row of the forms: a label, then each accepted spelling with its 朗读
/// and the phonetic.
class _FormRow extends StatelessWidget {
  const _FormRow({required this.label, required this.forms, this.phonetic});

  final String label;
  final List<String> forms;
  final String? phonetic;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Padding(
      padding: const EdgeInsets.only(bottom: LxSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: typography.xs.copyWith(
                color: lx.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: LxSpace.sm,
              runSpacing: LxSpace.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final form in forms)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        form,
                        style: typography.md.copyWith(
                          fontWeight: FontWeight.w700,
                          color: lx.accent,
                        ),
                      ),
                      LxSpeakButton(
                        text: form,
                        language: 'en-US',
                        tooltip: '朗读 $form',
                      ),
                    ],
                  ),
                if (phonetic != null)
                  Text(
                    phonetic!,
                    style: typography.xs.copyWith(color: lx.textMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
