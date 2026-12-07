import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Searchable list of groups for memorizing. Tap a group for its detail.
class ConfusableBrowseView extends StatefulWidget {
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
  State<ConfusableBrowseView> createState() => _ConfusableBrowseViewState();
}

/// Groups whose words, notes, tags or meanings contain [query]
/// (case-insensitive). An empty query matches everything.
List<ConfusableGroup> filterConfusableGroups(
  List<ConfusableGroup> groups,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return groups;
  bool hit(String s) => s.toLowerCase().contains(q);
  return [
    for (final g in groups)
      if (hit(g.title) ||
          g.words.any((w) => hit(w.meaningZh) || hit(w.example)) ||
          g.note.any(hit) ||
          g.tags.any(hit) ||
          (g.tip != null && hit(g.tip!)))
        g,
  ];
}

class _ConfusableBrowseViewState extends State<ConfusableBrowseView> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(ConfusableGroup group) async {
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        pageBuilder: (routeContext, animation, secondary) =>
            ConfusableDetailPage(
              controller: widget.controller,
              group: group,
              progress: widget.progress[group.id],
              onProgress: widget.onProgress,
            ),
        transitionsBuilder: (routeContext, animation, secondary, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 180),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final matches = filterConfusableGroups(widget.groups, _search.text);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, LxSpace.md),
              child: FTextField(
                control: FTextFieldControl.managed(controller: _search),
                hint: '搜索单词、辨析或标签',
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? LxEmptyState(
                      icon: FIcons.searchX,
                      title: '没有匹配的词组',
                      message: widget.groups.isEmpty ? '还没有易混词。' : null,
                    )
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                      itemCount: matches.length,
                      itemBuilder: (context, i) {
                        final g = matches[i];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: LxSpace.sm),
                          child: _GroupRow(
                            group: g,
                            progress: widget.progress[g.id],
                            onTap: () => _open(g),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.group,
    required this.progress,
    required this.onTap,
  });

  final ConfusableGroup group;
  final ConfusableProgress? progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final firstNote = group.note.isEmpty ? '' : group.note.first;
    return LxCard(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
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
            ),
          ),
          if (progress?.starred ?? false)
            Padding(
              padding: const EdgeInsets.only(left: LxSpace.sm),
              child: Icon(FIcons.star, size: 16, color: lx.warning),
            ),
          if (progress?.mastered ?? false)
            Padding(
              padding: const EdgeInsets.only(left: LxSpace.sm),
              child: Icon(FIcons.circleCheck, size: 16, color: lx.success),
            ),
          Padding(
            padding: const EdgeInsets.only(left: LxSpace.xs),
            child: Icon(FIcons.chevronRight, size: 18, color: lx.textSubtle),
          ),
        ],
      ),
    );
  }
}

/// One group in full: comparison table, notes, memory tip, star and 加入卡片.
class ConfusableDetailPage extends StatefulWidget {
  const ConfusableDetailPage({
    super.key,
    required this.controller,
    required this.group,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;
  final ConfusableGroup group;
  final ConfusableProgress? progress;
  final ValueChanged<ConfusableProgress> onProgress;

  @override
  State<ConfusableDetailPage> createState() => _ConfusableDetailPageState();
}

class _ConfusableDetailPageState extends State<ConfusableDetailPage> {
  late ConfusableProgress? _progress = widget.progress;

  LingoRepository get _repo => widget.controller.repository;

  Future<void> _toggleStar() async {
    final base = _progress ?? ConfusableProgress(groupId: widget.group.id);
    final saved = await _repo.saveConfusableProgress(
      base.copyWith(starred: !base.starred),
    );
    if (!mounted) return;
    setState(() => _progress = saved);
    widget.onProgress(saved);
  }

  Future<void> _addCard() async {
    try {
      await _repo.addStudyCard(
        source: 'manual',
        sourceLabel: '易混词',
        category: WritingIssueCategory.vocabulary,
        front: widget.group.title,
        back: widget.group.comparisonText,
        tags: const ['易混词'],
      );
      if (!mounted) return;
      showFToast(
        context: context,
        icon: const Icon(FIcons.check),
        title: const Text('已加入卡片'),
      );
    } on DuplicateStudyCardException {
      if (!mounted) return;
      showFToast(context: context, title: const Text('卡片已存在'));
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
                            onPress: _addCard,
                            child: const Text('加入卡片'),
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
