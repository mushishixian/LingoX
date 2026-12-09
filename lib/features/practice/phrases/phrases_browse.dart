import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/phrases/phrase_card.dart';
import 'package:lingox/core/phrases/phrase_catalog.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/phrases/phrase_similar.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/phrases/phrases_detail.dart';
import 'package:lingox/features/practice/shared/practice_browse.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// The levels of the level filter (the data uses CEFR codes).
const kPhraseLevels = ['A1', 'A2', 'B1', 'B2', 'C1'];

/// Browse of all phrases: a set filter, a level filter and the familiarity
/// filter (each one row of chips), with search.
class PhrasesBrowseView extends StatelessWidget {
  const PhrasesBrowseView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;
  final List<PhraseItem> items;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  @override
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeBrowseView<PhraseItem>(
      items: items,
      progress: progress,
      onProgress: onProgress,
      save: repo.savePhraseProgress,
      facets: [_setFacet, _levelFacet, _statusFacet],
      searchText: phraseSearchText,
      searchHint: '搜索短语、释义或近义词',
      rowContent: _PhraseRowContent.new,
      openPage: (item, p, onP, cardAdded, onCardAdded) => PhraseDetailPage(
        controller: controller,
        item: item,
        related: relatedPhrases(item, items),
        catalog: items,
        progress: p,
        onProgress: onP,
        cardAdded: cardAdded,
        onCardAdded: onCardAdded,
      ),
      loadCardIds: () => phraseCardItemIds(repo),
      addCard: (item) => addPhraseCard(repo, item),
      noun: '短语',
      emptyMessage: '还没有短语。',
    );
  }
}

/// The set filter: 全部, 短语动词, 牛津短语.
final PracticeFacet<PhraseItem> _setFacet = PracticeFacet([
  const PracticeFacetValue('全部', bulkAdd: false),
  PracticeFacetValue('短语动词', keep: (item, p) => item.isPhrasal),
  PracticeFacetValue('牛津短语', keep: (item, p) => !item.isPhrasal),
]);

/// The level filter: 全部, A1..C1.
final PracticeFacet<PhraseItem> _levelFacet = PracticeFacet([
  const PracticeFacetValue('全部', bulkAdd: false),
  for (final l in kPhraseLevels)
    PracticeFacetValue(l, keep: (item, p) => item.level == l),
]);

/// The familiarity filter: 全部, the five levels, 已收藏.
final PracticeFacet<PhraseItem> _statusFacet = PracticeFacet([
  const PracticeFacetValue('全部', bulkAdd: false),
  for (final l in FamiliarityLevel.values)
    PracticeFacetValue(l.label, keep: (item, p) => familiarityLevel(p) == l),
  PracticeFacetValue(
    '已收藏',
    keep: (item, p) => p?.starred ?? false,
    bulkAdd: false,
  ),
]);

/// The search text of a phrase: the phrase, meanings, senses, synonyms and
/// tags.
String phraseSearchText(PhraseItem item) => [
  item.phrase,
  item.meaningZh,
  item.meaningEn,
  for (final s in item.senses) ...[s.zh, s.en],
  ...item.synonyms,
  ...item.tags,
].join('\n');

/// The row content: the phrase, then its meanings.
class _PhraseRowContent extends StatelessWidget {
  const _PhraseRowContent(this.item);

  final PhraseItem item;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final meaning = item.meaningZh.isNotEmpty ? item.meaningZh : item.meaningEn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: LxSpace.sm,
          runSpacing: LxSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              item.phrase,
              style: typography.sm.copyWith(
                fontWeight: FontWeight.w700,
                color: lx.accent,
              ),
            ),
            if (item.level.isNotEmpty)
              Text(
                item.level,
                style: typography.xs.copyWith(color: lx.textSubtle),
              ),
          ],
        ),
        if (meaning.isNotEmpty) ...[
          const SizedBox(height: LxSpace.xs),
          Text(
            meaning,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typography.xs.copyWith(color: lx.textMuted),
          ),
        ],
      ],
    );
  }
}

/// One phrase in full, with 加入卡片 and the star (route page, as 易混词).
class PhraseDetailPage extends StatefulWidget {
  const PhraseDetailPage({
    super.key,
    required this.controller,
    required this.item,
    required this.related,
    required this.catalog,
    required this.progress,
    required this.onProgress,
    this.cardAdded = false,
    this.onCardAdded,
  });

  final AppController controller;
  final PhraseItem item;
  final List<PhraseItem> related;

  /// The whole catalog, for the similar phrases (相似短语).
  final List<PhraseItem> catalog;
  final PracticeProgress? progress;
  final ValueChanged<PracticeProgress> onProgress;
  final bool cardAdded;
  final VoidCallback? onCardAdded;

  @override
  State<PhraseDetailPage> createState() => _PhraseDetailPageState();
}

class _PhraseDetailPageState extends State<PhraseDetailPage> {
  late PracticeProgress? _progress = widget.progress;
  late bool _cardAdded = widget.cardAdded;

  LingoRepository get _repo => widget.controller.repository;

  void _saved(PracticeProgress saved) {
    setState(() => _progress = saved);
    widget.onProgress(saved);
  }

  Future<void> _toggleStar() async {
    final base = _progress ?? PracticeProgress(itemId: widget.item.id);
    final saved = await _repo.savePhraseProgress(
      base.copyWith(starred: !base.starred),
    );
    if (!mounted) return;
    _saved(saved);
  }

  /// Opens another phrase's page, with its own progress and card state.
  Future<void> _openSimilar(PhraseItem other) async {
    final progress = await _repo.listPhraseProgress();
    final ids = await phraseCardItemIds(_repo);
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => PhraseDetailPage(
          controller: widget.controller,
          item: other,
          related: relatedPhrases(other, widget.catalog),
          catalog: widget.catalog,
          progress: progress.where((p) => p.itemId == other.id).firstOrNull,
          onProgress: widget.onProgress,
          cardAdded: ids.contains(other.id),
          onCardAdded: widget.onCardAdded,
        ),
      ),
    );
  }

  Future<void> _addCard() async {
    try {
      final result = await addPhraseCard(_repo, widget.item);
      if (!mounted) return;
      setState(() => _cardAdded = true);
      widget.onCardAdded?.call();
      showFToast(
        context: context,
        title: Text(result == PracticeCardResult.added ? '已加入卡片' : '卡片已存在'),
      );
    } catch (_) {
      if (!mounted) return;
      showFToast(context: context, title: const Text('加入失败'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final item = widget.item;
    final starred = _progress?.starred ?? false;
    final similar = similarPhrases(item, widget.catalog).take(8).toList();

    return ColoredBox(
      color: lx.canvas,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LxPageHeader(
              title: item.phrase,
              leading: LxIconAction(
                icon: FIcons.arrowLeft,
                tooltip: '返回',
                onPress: () => Navigator.of(context).maybePop(),
              ),
              actions: [
                LxIconAction(
                  icon: FIcons.star,
                  tooltip: starred ? '取消收藏' : '收藏',
                  active: starred,
                  onPress: _toggleStar,
                ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad, 4, pad, pad + LxSpace.lg),
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LxCard(
                            padding: const EdgeInsets.all(LxSpace.lg),
                            child: PracticeStudyStatus(
                              itemId: item.id,
                              progress: _progress,
                              save: _repo.savePhraseProgress,
                              onSaved: _saved,
                            ),
                          ),
                          const SizedBox(height: LxSpace.lg),
                          LxCard(
                            padding: const EdgeInsets.all(LxSpace.lg),
                            child: PhraseDetailPanel(
                              item: item,
                              related: widget.related,
                            ),
                          ),
                          if (similar.isNotEmpty) ...[
                            const SizedBox(height: LxSpace.lg),
                            LxCard(
                              padding: const EdgeInsets.all(LxSpace.lg),
                              child: PhraseSimilarSection(
                                items: similar,
                                onOpen: _openSimilar,
                              ),
                            ),
                          ],
                          const SizedBox(height: LxSpace.xl),
                          FButton(
                            variant: FButtonVariant.outline,
                            onPress: _cardAdded ? null : _addCard,
                            child: Text(_cardAdded ? '已加入卡片' : '加入卡片'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
