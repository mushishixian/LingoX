import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/grammar/grammar_card.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/grammar/grammar_detail.dart';
import 'package:lingox/features/practice/shared/practice_browse.dart';
import 'package:lingox/features/practice/shared/practice_detail.dart';

/// 语法点: every grammar item as a row (the right sentence, the wrong one and
/// the topic) with the familiarity, filtered by topic and familiarity, with
/// search.
class GrammarBrowseView extends StatelessWidget {
  const GrammarBrowseView({
    super.key,
    required this.controller,
    required this.catalog,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;
  final GrammarCatalog catalog;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  @override
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeBrowseView<GrammarItem>(
      items: catalog.items,
      progress: progress,
      onProgress: onProgress,
      save: repo.saveGrammarProgress,
      facets: [_topicFacet(catalog), _statusFacet],
      searchText: (item) => _searchText(item, catalog),
      searchHint: '搜索句子或语法点',
      rowContent: (item) => _GrammarRowContent(
        item: item,
        topic: catalog.topicOf(item)?.nameZh ?? '',
      ),
      openPage: (item, p, onP, cardAdded, onCardAdded) => PracticeDetailPage(
        title: catalog.topicOf(item)?.nameZh ?? '语法题',
        itemId: item.id,
        progress: p,
        save: repo.saveGrammarProgress,
        onProgress: onP,
        body: GrammarDetailPanel(
          item: item,
          topic: catalog.topicOf(item),
          source: catalog.sourceOf(item),
        ),
        addCard: () => addGrammarCard(repo, item, catalog),
        cardAdded: cardAdded,
        onCardAdded: onCardAdded,
      ),
      loadCardIds: () => grammarCardItemIds(repo),
      addCard: (item) => addGrammarCard(repo, item, catalog),
      noun: '语法题',
      emptyMessage: '还没有语法题。',
    );
  }
}

/// The topic filter: 全部, then one value per topic of the set.
PracticeFacet<GrammarItem> _topicFacet(GrammarCatalog catalog) =>
    PracticeFacet([
      const PracticeFacetValue('全部', bulkAdd: false),
      for (final topic in catalog.topics)
        PracticeFacetValue(
          topic.nameZh,
          keep: (item, _) => item.topic == topic.id,
        ),
    ]);

/// The familiarity filter: 全部, the five levels, 已收藏.
final PracticeFacet<GrammarItem> _statusFacet = PracticeFacet([
  const PracticeFacetValue('全部', bulkAdd: false),
  for (final l in FamiliarityLevel.values)
    PracticeFacetValue(l.label, keep: (item, p) => familiarityLevel(p) == l),
  PracticeFacetValue(
    '已收藏',
    keep: (item, p) => p?.starred ?? false,
    bulkAdd: false,
  ),
]);

/// The search text of an item: both sentences, the rule note and the topic.
String _searchText(GrammarItem item, GrammarCatalog catalog) => [
  item.right,
  item.wrong,
  item.note,
  catalog.topicOf(item)?.nameZh ?? '',
].join('\n');

/// One row: the right sentence, the wrong one below it in muted text, and the
/// topic as a small trailing label. Wraps on a narrow phone.
class _GrammarRowContent extends StatelessWidget {
  const _GrammarRowContent({required this.item, required this.topic});

  final GrammarItem item;
  final String topic;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.right,
                style: typography.sm.copyWith(color: lx.text, height: 1.5),
              ),
              const SizedBox(height: 2),
              Text(
                '✗ ${item.wrong}',
                style: typography.xs.copyWith(color: lx.textMuted, height: 1.5),
              ),
            ],
          ),
        ),
        if (topic.isNotEmpty) ...[
          const SizedBox(width: LxSpace.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 96),
            child: Text(
              topic,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typography.xs.copyWith(color: lx.textMuted),
            ),
          ),
        ],
      ],
    );
  }
}
