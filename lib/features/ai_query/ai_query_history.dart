part of 'ai_query_page.dart';

/// History list with search. Used as the right pane on desktop and inside
/// the history sheet on phone ([shrink]: plain column, no inner scrolling).
class _HistoryPanel extends StatefulWidget {
  final List<AiQueryRecord> records;
  final int? currentId;
  final bool shrink;
  final ValueChanged<AiQueryRecord> onOpen;
  final ValueChanged<int> onDelete;
  final VoidCallback onClear;

  const _HistoryPanel({
    required this.records,
    required this.currentId,
    required this.shrink,
    required this.onOpen,
    required this.onDelete,
    required this.onClear,
  });

  @override
  State<_HistoryPanel> createState() => _HistoryPanelState();
}

class _HistoryPanelState extends State<_HistoryPanel> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<AiQueryRecord> get _filtered {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return widget.records;
    return widget.records.where((r) {
      return r.question.toLowerCase().contains(q) ||
          r.answer.toLowerCase().contains(q) ||
          r.modeName.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final items = _filtered;
    final hasRecords = widget.records.isNotEmpty;

    Widget list;
    if (!hasRecords) {
      list = const LxEmptyState(
        icon: FIcons.history,
        title: '还没有查询记录',
        message: '完成一次查询后，记录会自动保存在这里。',
      );
    } else if (items.isEmpty) {
      list = const LxEmptyState(icon: FIcons.search, title: '没有匹配的记录');
    } else if (widget.shrink) {
      list = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _historyTile(items[i]),
          ],
        ],
      );
    } else {
      list = Expanded(
        child: ListView.separated(
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) => _historyTile(items[index]),
        ),
      );
    }

    return Column(
      mainAxisSize: widget.shrink ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                hasRecords ? '共 ${widget.records.length} 条' : '暂无记录',
                style: _aqText(context, size: 13, color: lx.textMuted),
              ),
            ),
            if (hasRecords)
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.ghost,
                prefix: const Icon(FIcons.trash2, size: 14),
                onPress: widget.onClear,
                child: const Text('清空'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        FTextField(
          control: FTextFieldControl.managed(
            controller: _search,
            onChange: (_) => setState(() {}),
          ),
          hint: '搜索问题或答案...',
        ),
        const SizedBox(height: 12),
        list,
      ],
    );
  }

  Widget _historyTile(AiQueryRecord record) {
    final lx = LxColors.of(context);
    final selected = record.id == widget.currentId;
    final preview = record.answer.replaceAll('\n', ' ').trim();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onOpen(record),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 10),
        decoration: BoxDecoration(
          color: selected ? lx.accentSoft : lx.surfaceMuted,
          borderRadius: BorderRadius.circular(LxRadius.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _Pill(
                  label: record.modeName,
                  fg: lx.accent,
                  bg: lx.surface,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    [
                      _formatTime(record.createdAt),
                      if (record.cards.isNotEmpty) '${record.cards.length} 张卡片',
                    ].where((s) => s.isNotEmpty).join(' · '),
                    overflow: TextOverflow.ellipsis,
                    style: _aqText(context, size: 12, color: lx.textSubtle),
                  ),
                ),
                LxIconAction(
                  icon: FIcons.trash2,
                  tooltip: '删除',
                  onPress: () => widget.onDelete(record.id),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              record.question,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _aqText(
                context,
                size: 14,
                color: lx.text,
                weight: FontWeight.w600,
                height: 1.45,
              ),
            ),
            if (preview.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                preview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _aqText(
                  context,
                  size: 13,
                  color: lx.textMuted,
                  height: 1.45,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Body of the "clear history" confirmation sheet.
class _ConfirmClearBody extends StatelessWidget {
  final int count;

  const _ConfirmClearBody({required this.count});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final size = compact ? FButtonSizeVariant.md : FButtonSizeVariant.sm;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '将清空全部 $count 条查询记录，此操作无法撤销。已加入「卡片整理」的卡片不会被删除。',
          style: _aqText(context, size: 14, color: lx.textMuted, height: 1.6),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FButton(
              size: size,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            FButton(
              size: size,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.destructive,
              onPress: () => Navigator.of(context).pop(true),
              child: const Text('清空'),
            ),
          ],
        ),
      ],
    );
  }
}
