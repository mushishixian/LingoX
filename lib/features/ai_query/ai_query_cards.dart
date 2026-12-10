part of 'ai_query_page.dart';

/// Front/back of a card about to be saved (possibly edited by the user).
class _CardDraft {
  final String front;
  final String back;

  const _CardDraft(this.front, this.back);
}

/// Small text tag (mode name, category, counts).
class _Pill extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;

  const _Pill({required this.label, required this.fg, required this.bg});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        label,
        style: _aqText(context, size: 12, color: fg, weight: FontWeight.w600),
      ),
    );
  }
}

/// One numbered 助记 line with a source pill: 墨墨 (accent) or AI (muted).
class _MnemonicRow extends StatelessWidget {
  final int index;
  final AiQueryMnemonic item;

  const _MnemonicRow({required this.index, required this.item});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final fromMomo = item.source == 'momo';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Min width keeps the numbers aligned; it may grow with the UI scale
        // so "10." never wraps.
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 22),
          child: Text(
            '$index.',
            softWrap: false,
            style: _aqText(
              context,
              size: 15,
              color: lx.textMuted,
              height: 1.6,
            ),
          ),
        ),
        _Pill(
          label: fromMomo ? '墨墨' : 'AI',
          fg: fromMomo ? lx.accent : lx.textMuted,
          bg: fromMomo ? lx.accentSoft : lx.surfaceMuted,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            item.text,
            style: _aqText(context, size: 15, color: lx.text, height: 1.6),
          ),
        ),
      ],
    );
  }
}

const String _kQueryHint = '直接提问：查单词、问语法、贴句子纠错……';

/// Question input with the primary 查询 action.
class _QueryInputCard extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool compact;
  final bool loading;
  final VoidCallback onSubmit;

  const _QueryInputCard({
    required this.controller,
    this.focusNode,
    required this.compact,
    required this.loading,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final submitShortcut = {
      const SingleActivator(LogicalKeyboardKey.enter, control: true): onSubmit,
      const SingleActivator(LogicalKeyboardKey.enter, meta: true): onSubmit,
    };

    final field = FTextField.multiline(
      control: FTextFieldControl.managed(controller: controller),
      focusNode: focusNode,
      minLines: 3,
      maxLines: 8,
      hint: _kQueryHint,
    );

    final button = FButton(
      size: compact ? FButtonSizeVariant.lg : FButtonSizeVariant.sm,
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      onPress: loading ? null : onSubmit,
      prefix: loading
          ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
          : const Icon(FIcons.sparkles, size: 15),
      child: Text(loading ? '查询中...' : '查询'),
    );

    final shortcutHint = defaultTargetPlatform == TargetPlatform.macOS
        ? '⌘ + Enter 快速查询'
        : 'Ctrl + Enter 快速查询';
    final helperStyle = _aqText(context, size: 12, color: lx.textSubtle);

    return CallbackShortcuts(
      bindings: compact ? const {} : submitShortcut,
      child: LxCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field,
            const SizedBox(height: 8),
            if (compact) ...[
              Text('AI 会自动判断问题类型', style: helperStyle),
              const SizedBox(height: 12),
              SizedBox(height: 48, width: double.infinity, child: button),
            ] else
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'AI 自动判断类型 · $shortcutHint',
                      style: helperStyle,
                    ),
                  ),
                  SizedBox(height: 40, child: button),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// The offline dictionary entry for a query, shown above the AI answer.
class _DictCard extends StatelessWidget {
  final DictLookup lookup;
  final List<String>? detailOrder;
  final List<String>? hiddenBlocks;

  const _DictCard({required this.lookup, this.detailOrder, this.hiddenBlocks});

  @override
  Widget build(BuildContext context) {
    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LxSectionTitle('词典'),
          DictEntryView(
            lookup,
            detailOrder: detailOrder,
            hiddenBlocks: hiddenBlocks,
          ),
        ],
      ),
    );
  }
}

/// Looks [question] up in the dictionary when a record is shown; renders
/// nothing when it is not a hit (the lookup is cheap, so nothing is stored).
class _DictForQuestion extends StatelessWidget {
  final String question;
  final List<String>? detailOrder;
  final List<String>? hiddenBlocks;

  const _DictForQuestion({
    required this.question,
    this.detailOrder,
    this.hiddenBlocks,
  });

  @override
  Widget build(BuildContext context) {
    if (!OfflineDictionary.looksLikeEnglishTerm(question)) {
      return const SizedBox.shrink();
    }
    // Nothing to show until the dictionary has loaded; the page rebuilds
    // once it has.
    final hit = dictionaryIfReady()?.lookup(question);
    if (hit == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _DictCard(
        lookup: hit,
        detailOrder: detailOrder,
        hiddenBlocks: hiddenBlocks,
      ),
    );
  }
}

/// The query in flight: the answer streams in with a caret and suggested
/// cards appear one by one. It sits where the result card will be, and keeps
/// the same card shape so the swap to the final result does not move things.
class _StreamingQueryCard extends StatelessWidget {
  final String question;
  final ValueListenable<AiStreamUpdate?> stream;
  final VoidCallback onStop;

  const _StreamingQueryCard({
    required this.question,
    required this.stream,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Pill(label: 'AI 作答中', fg: lx.accent, bg: lx.accentSoft),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  question,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: _aqText(
                    context,
                    size: 15,
                    color: lx.text,
                    weight: FontWeight.w600,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
          ValueListenableBuilder<AiStreamUpdate?>(
            valueListenable: stream,
            builder: (context, update, _) {
              final text = update?.text ?? '';
              final items = update?.items ?? const <Map<String, dynamic>>[];
              if (text.isEmpty && items.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '正在查询，通常需要几秒钟...',
                          style: _aqText(context, size: 14, color: lx.textMuted),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (text.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text.rich(
                      TextSpan(
                        children: [
                          _answerSpan(
                            text,
                            base: _aqText(
                              context,
                              size: 15,
                              color: lx.text,
                              height: 1.6,
                            ),
                            heading: lx.accent,
                          ),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 2),
                              child: AiStreamingCaret(color: lx.accent),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (items.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const LxSectionTitle('推荐卡片'),
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _StreamedCardPreview(item: items[i]),
                    ],
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.ghost,
              onPress: onStop,
              child: const Text('停止'),
            ),
          ),
        ],
      ),
    );
  }
}

/// A suggested card that has arrived but whose tile is not final yet: the
/// question and answer, read-only.
class _StreamedCardPreview extends StatelessWidget {
  final Map<String, dynamic> item;

  const _StreamedCardPreview({required this.item});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final question = item['question']?.toString().trim() ?? '';
    final answer = item['answer']?.toString().trim() ?? '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            question,
            style: _aqText(
              context,
              size: 14,
              color: lx.text,
              weight: FontWeight.w600,
              height: 1.45,
            ),
          ),
          if (answer.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              answer,
              style: _aqText(context, size: 13, color: lx.textMuted, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }
}

/// The answer of the selected record, with copy / save actions and the
/// suggested cards.
class _ResultCard extends StatelessWidget {
  final AiQueryRecord record;

  /// Saved from the dictionary alone: no suggested cards, vocabulary-style.
  final bool dictOnly;

  /// Dictionary-only record while the AI is not configured: shows a hint.
  final bool aiHint;
  final VoidCallback onCopy;
  final VoidCallback onAddWhole;
  final ValueChanged<int> onAddCard;
  final ValueChanged<int> onEditCard;
  final VoidCallback onAddAll;

  const _ResultCard({
    required this.record,
    this.dictOnly = false,
    this.aiHint = false,
    required this.onCopy,
    required this.onAddWhole,
    required this.onAddCard,
    required this.onEditCard,
    required this.onAddAll,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final buttonSize = compact ? FButtonSizeVariant.md : FButtonSizeVariant.sm;
    final cards = record.cards;
    final pendingCount =
        cards.length -
        record.addedCardIndexes.where((i) => i < cards.length).toSet().length;

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Question and answer are selectable and copyable together.
          LxSelectable(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Pill(
                      label: record.modeName,
                      fg: lx.accent,
                      bg: lx.accentSoft,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              record.question,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: _aqText(
                                context,
                                size: 15,
                                color: lx.text,
                                weight: FontWeight.w600,
                                height: 1.45,
                              ),
                            ),
                          ),
                          // Speaks the English part of the question.
                          LxSpeakInline(
                            text:
                                TtsService.englishForSpeech(record.question) ??
                                '',
                            id: 'query-q:${record.id}',
                            lineHeight: 22,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatTime(record.createdAt),
                      style: _aqText(context, size: 12, color: lx.textSubtle),
                    ),
                  ],
                ),
                // A dictionary-only record's answer is the 词典 card's text
                // already shown above, so it is not repeated here.
                if (!dictOnly) ...[
                  const SizedBox(height: 12),
                  Text.rich(
                    _answerSpan(
                      record.answer,
                      base: _aqText(
                        context,
                        size: 15,
                        color: lx.text,
                        height: 1.6,
                      ),
                      heading: lx.accent,
                    ),
                  ),
                ],
                if (record.mnemonics.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const LxSectionTitle('助记'),
                  const SizedBox(height: 8),
                  for (var i = 0; i < record.mnemonics.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _MnemonicRow(index: i + 1, item: record.mnemonics[i]),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FButton(
                size: buttonSize,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                prefix: const Icon(FIcons.copy, size: 14),
                onPress: onCopy,
                child: const Text('复制'),
              ),
              FButton(
                size: buttonSize,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.secondary,
                prefix: Icon(
                  record.wholeAdded ? FIcons.check : FIcons.bookmarkPlus,
                  size: 14,
                ),
                onPress: record.wholeAdded ? null : onAddWhole,
                child: Text(record.wholeAdded ? '已加入' : '整条加入卡片'),
              ),
            ],
          ),
          if (aiHint) ...[
            const SizedBox(height: 12),
            Text(
              '配置 AI 后可获得讲解、例句和助记',
              style: _aqText(context, size: 13, color: lx.textSubtle),
            ),
          ],
          if (cards.isEmpty) ...[
            if (!dictOnly) ...[
              const SizedBox(height: 16),
              Text(
                '这次回答没有推荐卡片。',
                style: _aqText(context, size: 13, color: lx.textSubtle),
              ),
            ],
          ] else ...[
            const SizedBox(height: 16),
            LxSectionTitle(
              '推荐卡片',
              trailing: pendingCount == 0
                  ? null
                  : FButton(
                      size: buttonSize,
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.ghost,
                      prefix: const Icon(FIcons.plus, size: 14),
                      onPress: onAddAll,
                      child: const Text('全部加入'),
                    ),
            ),
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _SuggestedCardTile(
                card: cards[i],
                added: record.addedCardIndexes.contains(i),
                onAdd: () => onAddCard(i),
                onEdit: () => onEditCard(i),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// One suggested card: question, expandable answer and save buttons.
class _SuggestedCardTile extends StatefulWidget {
  final AiQueryCard card;
  final bool added;
  final VoidCallback onAdd;
  final VoidCallback onEdit;

  const _SuggestedCardTile({
    required this.card,
    required this.added,
    required this.onAdd,
    required this.onEdit,
  });

  @override
  State<_SuggestedCardTile> createState() => _SuggestedCardTileState();
}

class _SuggestedCardTileState extends State<_SuggestedCardTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final buttonSize = compact ? FButtonSizeVariant.md : FButtonSizeVariant.sm;
    final card = widget.card;
    final typing = card.typingAnswer?.trim() ?? '';
    final long =
        card.answer.length > 80 || '\n'.allMatches(card.answer).length >= 3;

    return LxCard(
      muted: true,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LxSelectable(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _Pill(
                    label: card.category.labelZh,
                    fg: lx.textMuted,
                    bg: lx.surface,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        card.question,
                        style: _aqText(
                          context,
                          size: 14,
                          color: lx.text,
                          weight: FontWeight.w600,
                          height: 1.5,
                        ),
                      ),
                    ),
                    // The English side: the question, else the typed or model
                    // answer.
                    LxSpeakInline(
                      text:
                          TtsService.englishForSpeech(card.question) ??
                          TtsService.englishForSpeech(
                            typing.isNotEmpty ? typing : card.answer,
                          ) ??
                          '',
                      id: 'card:${card.question}',
                      lineHeight: 22,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  card.answer,
                  maxLines: _expanded || !long ? null : 4,
                  overflow: TextOverflow.ellipsis,
                  style: _aqText(
                    context,
                    size: 14,
                    color: lx.textMuted,
                    height: 1.6,
                  ),
                ),
                if (long)
                  LxNoSelect(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          _expanded ? '收起' : '展开',
                          style: _aqText(
                            context,
                            size: 13,
                            color: lx.accent,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (typing.isNotEmpty)
                  Text(
                    '拼写答案：$typing',
                    style: _aqText(context, size: 13, color: lx.textSubtle),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: widget.added
                ? [
                    FButton(
                      size: buttonSize,
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.secondary,
                      prefix: const Icon(FIcons.check, size: 14),
                      onPress: null,
                      child: const Text('已加入'),
                    ),
                  ]
                : [
                    FButton(
                      size: buttonSize,
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.ghost,
                      prefix: const Icon(FIcons.pencil, size: 14),
                      onPress: widget.onEdit,
                      child: const Text('编辑后加入'),
                    ),
                    FButton(
                      size: buttonSize,
                      mainAxisSize: MainAxisSize.min,
                      prefix: const Icon(FIcons.plus, size: 14),
                      onPress: widget.onAdd,
                      child: const Text('加入卡片'),
                    ),
                  ],
          ),
        ],
      ),
    );
  }
}

/// Sheet body for editing a suggested card before saving it.
class _CardEditorBody extends StatefulWidget {
  final String initialFront;
  final String initialBack;

  const _CardEditorBody({
    required this.initialFront,
    required this.initialBack,
  });

  @override
  State<_CardEditorBody> createState() => _CardEditorBodyState();
}

class _CardEditorBodyState extends State<_CardEditorBody> {
  late final TextEditingController _front = TextEditingController(
    text: widget.initialFront,
  );
  late final TextEditingController _back = TextEditingController(
    text: widget.initialBack,
  );

  @override
  void dispose() {
    _front.dispose();
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LxSectionTitle('正面（问题）'),
        FTextField.multiline(
          control: FTextFieldControl.managed(controller: _front),
          minLines: 2,
          maxLines: 4,
        ),
        const SizedBox(height: 12),
        const LxSectionTitle('背面（答案）'),
        FTextField.multiline(
          control: FTextFieldControl.managed(controller: _back),
          minLines: 3,
          maxLines: 8,
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FButton(
              size: compact ? FButtonSizeVariant.md : FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(context).maybePop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            FButton(
              size: compact ? FButtonSizeVariant.md : FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              prefix: const Icon(FIcons.plus, size: 14),
              onPress: () {
                final front = _front.text.trim();
                final back = _back.text.trim();
                if (front.isEmpty || back.isEmpty) {
                  showFToast(context: context, title: const Text('正面和背面都不能为空'));
                  return;
                }
                Navigator.of(context).pop(_CardDraft(front, back));
              },
              child: const Text('加入卡片'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '保存到「卡片整理」，可在那里继续编辑。',
          style: _aqText(context, size: 12, color: lx.textSubtle),
        ),
      ],
    );
  }
}

/// Answer text with the AI's 【小标题】 section headings emphasised (bold,
/// accent colour), so long answers are easy to scan.
TextSpan _answerSpan(
  String text, {
  required TextStyle base,
  required Color heading,
}) {
  final headingStyle = base.copyWith(
    fontWeight: FontWeight.w700,
    color: heading,
  );
  final spans = <TextSpan>[];
  var last = 0;
  for (final m in RegExp(r'【[^】\n]{1,20}】').allMatches(text)) {
    if (m.start > last) {
      spans.add(TextSpan(text: text.substring(last, m.start)));
    }
    spans.add(TextSpan(text: m.group(0), style: headingStyle));
    last = m.end;
  }
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return TextSpan(style: base, children: spans);
}
