import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/irregular/irregular_card.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/irregular/irregular_question.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/irregular/irregular_detail.dart';
import 'package:lingox/features/practice/shared/practice_browse.dart';
import 'package:lingox/features/practice/shared/practice_detail.dart';

/// 动词表: every verb as a row (base, past, participle, meaning) with the
/// familiarity, filtered by pattern and familiarity, with search.
class IrregularBrowseView extends StatelessWidget {
  const IrregularBrowseView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;
  final List<IrregularVerb> items;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  @override
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeBrowseView<IrregularVerb>(
      items: items,
      progress: progress,
      onProgress: onProgress,
      save: repo.saveIrregularProgress,
      facets: [_patternFacet, _statusFacet],
      searchText: irregularSearchText,
      searchHint: '搜索动词、过去式或释义',
      rowContent: _VerbRowContent.new,
      openPage: (verb, p, onP, cardAdded, onCardAdded) => PracticeDetailPage(
        title: verb.base,
        itemId: verb.id,
        progress: p,
        save: repo.saveIrregularProgress,
        onProgress: onP,
        body: IrregularDetailPanel(verb: verb, tip: patternTip(verb, items)),
        addCard: () => addIrregularCard(repo, verb),
        cardAdded: cardAdded,
        onCardAdded: onCardAdded,
      ),
      loadCardIds: () => irregularCardItemIds(repo),
      addCard: (verb) => addIrregularCard(repo, verb),
      noun: '动词',
      emptyMessage: '还没有不规则动词。',
    );
  }
}

/// The pattern filter: 全部, then AAA ABB ABA ABC AAB.
final PracticeFacet<IrregularVerb> _patternFacet = PracticeFacet([
  const PracticeFacetValue('全部', bulkAdd: false),
  for (final p in kIrregularPatterns)
    PracticeFacetValue(p, keep: (verb, _) => verb.pattern == p),
]);

/// The familiarity filter: 全部, the five levels, 已收藏.
final PracticeFacet<IrregularVerb> _statusFacet = PracticeFacet([
  const PracticeFacetValue('全部', bulkAdd: false),
  for (final l in FamiliarityLevel.values)
    PracticeFacetValue(l.label, keep: (verb, p) => familiarityLevel(p) == l),
  PracticeFacetValue(
    '已收藏',
    keep: (verb, p) => p?.starred ?? false,
    bulkAdd: false,
  ),
]);

/// The search text of a verb: the forms, the meaning and the tags.
String irregularSearchText(IrregularVerb verb) => [
  verb.base,
  ...verb.pastForms,
  ...verb.participleForms,
  verb.meaningZh,
  ...verb.tags,
].join('\n');

/// One row: the base, the past and the participle, each with its 朗读, then
/// the meaning. Wraps on a narrow phone.
class _VerbRowContent extends StatelessWidget {
  const _VerbRowContent(this.verb);

  final IrregularVerb verb;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final forms = [
      (verb.base, '原形'),
      (verb.formText(IrregularForm.past), '过去式'),
      (verb.formText(IrregularForm.participle), '过去分词'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: LxSpace.md,
          runSpacing: LxSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (text, label) in forms)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    text,
                    style: typography.sm.copyWith(
                      fontWeight: FontWeight.w700,
                      color: label == '原形' ? lx.accent : lx.text,
                    ),
                  ),
                  LxSpeakButton(
                    text: text.split('/').first,
                    language: 'en-US',
                    tooltip: '朗读$label',
                  ),
                ],
              ),
          ],
        ),
        if (verb.meaningZh.isNotEmpty) ...[
          const SizedBox(height: LxSpace.xs),
          Text(
            verb.meaningZh,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typography.xs.copyWith(color: lx.textMuted),
          ),
        ],
      ],
    );
  }
}
