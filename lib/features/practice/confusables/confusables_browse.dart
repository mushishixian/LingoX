import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/confusables/confusable_card.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/shared/practice_browse.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// Searchable list of groups for memorizing, with familiarity filters.
/// The list is shared (PracticeBrowseView); this file supplies the 易混词
/// row, filters and detail page. Tap a group for its detail.
class ConfusableBrowseView extends StatelessWidget {
  const ConfusableBrowseView({
    super.key,
    required this.controller,
    required this.groups,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;
  final List<ConfusableGroup> groups;
  final Map<String, ConfusableProgress> progress;
  final ValueChanged<ConfusableProgress> onProgress;

  @override
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeBrowseView<ConfusableGroup>(
      items: groups,
      progress: progress,
      onProgress: onProgress,
      save: repo.saveConfusableProgress,
      facets: [_statusFacet],
      searchText: confusableSearchText,
      searchHint: '搜索单词、辨析或标签',
      rowContent: _GroupRowContent.new,
      openPage: (group, p, onP, cardAdded, onCardAdded) => ConfusableDetailPage(
        controller: controller,
        group: group,
        progress: p,
        onProgress: onP,
        cardAdded: cardAdded,
        onCardAdded: onCardAdded,
      ),
      loadCardIds: () => confusableCardGroupIds(repo),
      addCard: (group) => addConfusableCard(repo, group),
      noun: '词组',
      emptyMessage: '还没有易混词。',
    );
  }
}

/// The one filter row: 全部, the five levels, 已收藏. Selecting a level only
/// allows 全部加入卡片 (the starred set does not).
final PracticeFacet<ConfusableGroup> _statusFacet = PracticeFacet([
  const PracticeFacetValue('全部', bulkAdd: false),
  for (final l in ConfusableLevel.values)
    PracticeFacetValue(l.label, keep: (group, p) => confusableLevel(p) == l),
  PracticeFacetValue(
    '已收藏',
    keep: (group, p) => p?.starred ?? false,
    bulkAdd: false,
  ),
]);

/// The text the search matches for a group: title, every word, meaning,
/// example, note, tags and tip.
String confusableSearchText(ConfusableGroup g) => [
  g.title,
  for (final w in g.words) ...[w.word, w.meaningZh, w.example],
  ...g.note,
  ...g.tags,
  if (g.tip != null) g.tip!,
].join('\n');

/// Lowercase text per group id that the search matches against. Build once
/// per groups list.
Map<String, String> confusableSearchIndex(List<ConfusableGroup> groups) =>
    practiceSearchIndex(groups, confusableSearchText);

/// Groups matching [query] (case-insensitive, see [confusableSearchIndex]),
/// at [level] (null = any), and only starred ones when [starredOnly].
/// Pass [index] to reuse a search index; it is built when missing.
List<ConfusableGroup> filterConfusableGroups(
  List<ConfusableGroup> groups,
  String query, {
  Map<String, ConfusableProgress> progress = const {},
  ConfusableLevel? level,
  bool starredOnly = false,
  Map<String, String>? index,
}) => filterPracticeItems(
  groups,
  query,
  progress: progress,
  keep: [
    if (level != null) (g, p) => confusableLevel(p) == level,
    if (starredOnly) (g, p) => p?.starred ?? false,
  ],
  index: index,
  searchText: confusableSearchText,
);

/// The row content of a group: its words as pills, then the first note.
class _GroupRowContent extends StatelessWidget {
  const _GroupRowContent(this.group);

  final ConfusableGroup group;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final firstNote = group.note.isEmpty ? '' : group.note.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: LxSpace.sm,
          runSpacing: LxSpace.xs,
          children: [
            for (final w in group.words)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: lx.accentSoft,
                  borderRadius: BorderRadius.circular(LxRadius.pill),
                ),
                child: Text(
                  w.word,
                  style: typography.sm.copyWith(
                    fontWeight: FontWeight.w700,
                    color: lx.accent,
                  ),
                ),
              ),
          ],
        ),
        if (firstNote.isNotEmpty) ...[
          const SizedBox(height: LxSpace.sm),
          Text(
            firstNote,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typography.xs.copyWith(color: lx.textMuted),
          ),
        ],
      ],
    );
  }
}

/// One group in full: study status, comparison table, notes, memory tip,
/// star and 加入卡片.
class ConfusableDetailPage extends StatefulWidget {
  const ConfusableDetailPage({
    super.key,
    required this.controller,
    required this.group,
    required this.progress,
    required this.onProgress,
    this.cardAdded = false,
    this.onCardAdded,
  });

  final AppController controller;
  final ConfusableGroup group;
  final ConfusableProgress? progress;
  final ValueChanged<ConfusableProgress> onProgress;

  /// Whether the group already has a study card.
  final bool cardAdded;

  /// Called after a card is added for this group.
  final VoidCallback? onCardAdded;

  @override
  State<ConfusableDetailPage> createState() => _ConfusableDetailPageState();
}

class _ConfusableDetailPageState extends State<ConfusableDetailPage> {
  late ConfusableProgress? _progress = widget.progress;
  late bool _cardAdded = widget.cardAdded;

  LingoRepository get _repo => widget.controller.repository;

  void _saved(ConfusableProgress saved) {
    setState(() => _progress = saved);
    widget.onProgress(saved);
  }

  Future<void> _toggleStar() async {
    final base = _progress ?? ConfusableProgress(groupId: widget.group.id);
    final saved = await _repo.saveConfusableProgress(
      base.copyWith(starred: !base.starred),
    );
    if (!mounted) return;
    _saved(saved);
  }

  Future<void> _addCard() async {
    try {
      final result = await addConfusableCard(_repo, widget.group);
      if (!mounted) return;
      // An existing card for this group also means the group is in the set.
      setState(() => _cardAdded = true);
      widget.onCardAdded?.call();
      if (result == ConfusableCardResult.added) {
        showFToast(
          context: context,
          icon: const Icon(FIcons.check),
          title: const Text('已加入卡片'),
        );
      } else {
        showFToast(context: context, title: const Text('卡片已存在'));
      }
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
    final typography = context.theme.typography;
    final group = widget.group;
    final starred = _progress?.starred ?? false;

    return ColoredBox(
      color: lx.canvas,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LxPageHeader(
              title: group.title,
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
                              itemId: group.id,
                              progress: _progress,
                              save: _repo.saveConfusableProgress,
                              onSaved: _saved,
                            ),
                          ),
                          const SizedBox(height: LxSpace.lg),
                          LxCard(
                            padding: const EdgeInsets.all(LxSpace.md),
                            child: _ComparisonTable(words: group.words),
                          ),
                          if (group.note.isNotEmpty) ...[
                            const SizedBox(height: LxSpace.lg),
                            const LxSectionTitle('辨析要点'),
                            LxCard(
                              padding: const EdgeInsets.all(LxSpace.lg),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final n in group.note)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: LxSpace.sm,
                                      ),
                                      child: Text(
                                        '· $n',
                                        style: typography.sm.copyWith(
                                          color: lx.text,
                                          height: 1.5,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                          if (group.tip != null) ...[
                            const SizedBox(height: LxSpace.lg),
                            const LxSectionTitle('记忆口诀'),
                            LxCard(
                              padding: const EdgeInsets.all(LxSpace.lg),
                              child: Text(
                                group.tip!,
                                style: typography.sm.copyWith(
                                  color: lx.text,
                                  height: 1.5,
                                ),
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

class _ComparisonTable extends StatelessWidget {
  const _ComparisonTable({required this.words});

  final List<ConfusableWord> words;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;

    Widget cell(String text, {bool header = false, bool strong = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Text(
            text,
            style: typography.xs.copyWith(
              height: 1.45,
              fontWeight: header || strong ? FontWeight.w700 : FontWeight.w400,
              color: header ? lx.textMuted : lx.text,
            ),
          ),
        );

    return Table(
      columnWidths: const {
        0: FixedColumnWidth(88),
        1: FixedColumnWidth(52),
        2: FlexColumnWidth(1),
        3: FlexColumnWidth(2),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.top,
      border: TableBorder(
        horizontalInside: BorderSide(color: lx.border),
        bottom: BorderSide(color: lx.border),
      ),
      children: [
        TableRow(
          children: [
            cell('单词', header: true),
            cell('词性', header: true),
            cell('释义', header: true),
            cell('例句', header: true),
          ],
        ),
        for (final w in words)
          TableRow(
            children: [
              cell(w.word, strong: true),
              cell(w.pos),
              cell(w.meaningZh),
              cell(
                w.exampleZh.isEmpty
                    ? w.example
                    : '${w.example}\n${w.exampleZh}',
              ),
            ],
          ),
      ],
    );
  }
}
