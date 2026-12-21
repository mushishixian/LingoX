import 'dart:async';

// SelectionArea and AdaptiveTextSelectionToolbar only exist in material.
// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    show
        AdaptiveTextSelectionToolbar,
        ContextMenuButtonItem,
        ContextMenuButtonKind,
        SelectionArea;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Opens the AI supplement sheet for [card] and returns the chosen Markdown
/// text (either the full AI reply or the highlighted selection) to append to
/// `card.back`, or null if dismissed.
Future<String?> showCardAiSupplementSheet(
  BuildContext context, {
  required AppController controller,
  required StudyCard card,
}) {
  return showLxSheet<String>(
    context,
    title: 'AI 补充解释',
    scrollable: false,
    builder: (ctx) => CardAiSupplementSheet(controller: controller, card: card),
  );
}

class _SupplementTurn {
  final String question;
  final String answer;

  const _SupplementTurn({required this.question, required this.answer});
}

/// Interactive sheet for asking AI follow-up questions about a [StudyCard].
///
/// Users can either add an entire AI reply (or all replies) or drag/long-press
/// to highlight any portion of the reply and add only the selected text.
class CardAiSupplementSheet extends StatefulWidget {
  final AppController controller;
  final StudyCard card;

  const CardAiSupplementSheet({
    super.key,
    required this.controller,
    required this.card,
  });

  @override
  State<CardAiSupplementSheet> createState() => _CardAiSupplementSheetState();
}

class _CardAiSupplementSheetState extends State<CardAiSupplementSheet> {
  static const _quickPrompts = <String>[
    '补充地道例句',
    '易混词辨析',
    '词根与助记',
    '常见固定搭配',
  ];

  final _questionCtrl = TextEditingController();
  final _editCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  final List<_SupplementTurn> _turns = [];
  String _selectedText = '';

  bool _loading = false;
  String? _activeQuestion;
  String _streamingText = '';
  String? _error;
  bool _editing = false;
  AiCancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    _questionCtrl.dispose();
    _editCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  String get _allAnswersMarkdown =>
      _turns.map((t) => t.answer.trim()).where((s) => s.isNotEmpty).join('\n\n');

  /// The raw Markdown source for a rendered selection: the selected passage
  /// with its Markdown markers preserved (inline formatting, list/heading
  /// prefixes). Falls back to the selected text itself — never the whole
  /// reply — when the selection cannot be anchored to the Markdown source.
  String _markdownForSelection(String selection) {
    final trimmed = selection.trim();
    if (trimmed.isEmpty) return _allAnswersMarkdown;
    final answers = <String>[
      if (_loading && _streamingText.trim().isNotEmpty) _streamingText,
      for (final turn in _turns.reversed) turn.answer,
    ];
    for (final answer in answers) {
      final mapped = markdownSourceForSelection(answer, trimmed);
      if (mapped != null && mapped.trim().isNotEmpty) return mapped;
    }
    return trimmed;
  }

  void _onSelectionChanged(String? raw) {
    final trimmed = (raw ?? '').trim();
    // Keep the last non-empty selection sticky so tapping the bottom action
    // button does not clear it before onPress fires.
    if (trimmed.isEmpty || trimmed == _selectedText) return;
    setState(() => _selectedText = trimmed);
  }

  void _clearSelection() {
    if (_selectedText.isEmpty) return;
    setState(() => _selectedText = '');
  }

  void _enterEditMode() {
    final seed = _selectedText.isNotEmpty
        ? _markdownForSelection(_selectedText)
        : _allAnswersMarkdown;
    if (seed.isEmpty) return;
    setState(() {
      _editCtrl.text = seed;
      _editing = true;
    });
  }

  void _popWith(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).pop(trimmed);
  }

  void _stopRequest() {
    _cancel?.cancel();
    _cancel = null;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _activeQuestion = null;
    });
  }

  Future<void> _ask([String? preset]) async {
    if (_loading) return;
    final question = (preset ?? _questionCtrl.text).trim();
    if (question.isEmpty) return;
    if (preset == null) _questionCtrl.clear();

    final history = <({String role, String content})>[
      for (final t in _turns) ...[
        (role: 'user', content: t.question),
        (role: 'assistant', content: t.answer),
      ],
    ];

    final cancel = AiCancelToken();
    _cancel?.cancel();
    _cancel = cancel;

    setState(() {
      _loading = true;
      _activeQuestion = question;
      _streamingText = '';
      _error = null;
      _editing = false;
      // A selection from a previous answer must not stay armed as the
      // content for the next "加入划选内容" tap.
      _selectedText = '';
    });

    final reply = await widget.controller.aiClient.askCardSupplement(
      settings: widget.controller.settings,
      card: widget.card,
      question: question,
      history: history,
      cancel: cancel,
      onChunk: (partial) {
        if (!mounted || cancel.isCancelled) return;
        setState(() => _streamingText = partial);
      },
    );

    if (!mounted || cancel.isCancelled) return;
    final answer = (reply ?? _streamingText).trim();
    if (answer.isEmpty) {
      setState(() {
        _loading = false;
        _activeQuestion = null;
        _error = 'AI 暂时没有返回内容，请检查网络或 AI 配置后重试。';
      });
      return;
    }

    setState(() {
      _loading = false;
      _activeQuestion = null;
      _streamingText = '';
      _turns.add(_SupplementTurn(question: question, answer: answer));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final typo = context.theme.typography;
    final configured = widget.controller.aiClient.isConfigured(
      widget.controller.settings,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: lx.surfaceMuted,
            borderRadius: BorderRadius.circular(LxRadius.md),
          ),
          child: Text(
            widget.card.front,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: typo.sm.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: lx.text,
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (!configured)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '请先在「设置 -> AI 配置」填写 API Key 后再使用 AI 补充。',
              style: typo.sm.copyWith(fontSize: 13, color: lx.warning),
            ),
          ),
        _buildQuickPrompts(compact, configured),
        const SizedBox(height: 10),
        _buildQuestionRow(configured),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: typo.sm.copyWith(fontSize: 13, color: lx.danger),
          ),
        ],
        if (_turns.isNotEmpty || _loading) ...[
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              controller: _scrollCtrl,
              child: _editing ? _buildEditBox() : _buildTurnsList(context, lx, typo),
            ),
          ),
        ],
        if (_turns.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(height: 1, color: lx.border),
          const SizedBox(height: 10),
          _buildBottomActions(lx, typo, compact),
        ],
      ],
    );
  }

  Widget _buildQuickPrompts(bool compact, bool configured) {
    final chips = [
      for (final prompt in _quickPrompts)
        LxChip(
          label: prompt,
          onTap: configured && !_loading ? () => _ask(prompt) : null,
        ),
    ];
    if (compact) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              chips[i],
            ],
          ],
        ),
      );
    }
    return Wrap(spacing: 8, runSpacing: 8, children: chips);
  }

  Widget _buildQuestionRow(bool configured) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: FTextField(
            control: FTextFieldControl.managed(controller: _questionCtrl),
            hint: '针对这张卡片提问，例如：和某某词有什么区别？',
            enabled: configured && !_loading,
            onSubmit: (_) => _ask(),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: _loading
              ? FButton(
                  variant: FButtonVariant.outline,
                  onPress: _stopRequest,
                  child: const Text('停止'),
                )
              : FButton(
                  onPress: configured ? () => _ask() : null,
                  child: const Text('提问'),
                ),
        ),
      ],
    );
  }

  Widget _buildTurnsList(BuildContext context, LxColors lx, FTypography typo) {
    return Actions(
      actions: <Type, Action<Intent>>{
        CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
          onInvoke: (intent) {
            if (_selectedText.trim().isEmpty) return null;
            unawaited(
              copyMarkdownToClipboard(
                context,
                _markdownForSelection(_selectedText),
              ),
            );
            return null;
          },
        ),
      },
      child: SelectionArea(
        onSelectionChanged: (content) =>
            _onSelectionChanged(content?.plainText),
        contextMenuBuilder: (menuContext, selectableRegionState) {
          // Replace the default plain-text copy item so every copy path
          // preserves the Markdown source.
          final defaultItems = selectableRegionState.contextMenuButtonItems
              .where((item) => item.kind != ContextMenuButtonKind.copy)
              .toList();
          final items = <ContextMenuButtonItem>[
            ContextMenuButtonItem(
              label: '复制 Markdown',
              onPressed: () {
                selectableRegionState.hideToolbar();
                unawaited(
                  copyMarkdownToClipboard(
                    context,
                    _markdownForSelection(_selectedText),
                  ),
                );
              },
            ),
            if (_selectedText.isNotEmpty)
              ContextMenuButtonItem(
                label: '加入卡片',
                onPressed: () {
                  selectableRegionState.hideToolbar();
                  _popWith(_markdownForSelection(_selectedText));
                },
              ),
            ...defaultItems,
          ];
          return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: selectableRegionState.contextMenuAnchors,
            buttonItems: items,
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          for (var i = 0; i < _turns.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            LxNoSelect(
              child: _buildQuestionBubble(lx, typo, _turns[i].question),
            ),
            const SizedBox(height: 8),
            _buildAnswerCard(lx, typo, _turns[i].answer),
          ],
          if (_loading && _activeQuestion != null) ...[
            if (_turns.isNotEmpty) const SizedBox(height: 12),
            LxNoSelect(
              child: _buildQuestionBubble(lx, typo, _activeQuestion!),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: lx.surfaceMuted,
                borderRadius: BorderRadius.circular(LxRadius.md),
                border: Border.all(color: lx.border),
              ),
              child: _streamingText.isEmpty
                  ? LxNoSelect(
                      child: Row(
                        children: [
                          const FCircularProgress(
                            size: FCircularProgressSizeVariant.sm,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'AI 思考中…',
                            style: typo.sm.copyWith(
                              fontSize: 13,
                              color: lx.textMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  : LxMarkdown(
                      _streamingText,
                      style: typo.sm.copyWith(
                        fontSize: 14,
                        height: 1.55,
                        color: lx.text,
                      ),
                    ),
            ),
          ],
        ],
        ),
      ),
    );
  }

  Widget _buildQuestionBubble(
    LxColors lx,
    FTypography typo,
    String question,
  ) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: lx.accentSoft,
          borderRadius: BorderRadius.circular(LxRadius.md),
        ),
        child: Text(
          question,
          style: typo.sm.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: lx.accent,
          ),
        ),
      ),
    );
  }

  Widget _buildAnswerCard(LxColors lx, FTypography typo, String answer) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.surface,
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: lx.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LxMarkdown(
            answer,
            style: typo.sm.copyWith(
              fontSize: 14,
              height: 1.6,
              color: lx.text,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              LxNoSelect(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => copyMarkdownToClipboard(context, answer.trim()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(FIcons.copy, size: 13, color: lx.textMuted),
                        const SizedBox(width: 4),
                        Text(
                          '复制 Markdown',
                          style: typo.sm.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: lx.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const Spacer(),
              if (_turns.length > 1)
                LxNoSelect(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _popWith(answer),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Text(
                        '加入本条全部',
                        style: typo.sm.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: lx.accent,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEditBox() {
    return FTextField.multiline(
      control: FTextFieldControl.managed(controller: _editCtrl),
      label: const Text('编辑后将追加到卡片背面'),
      minLines: 5,
      maxLines: 12,
    );
  }

  Widget _buildBottomActions(LxColors lx, FTypography typo, bool compact) {
    if (_editing) {
      if (compact) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 48,
              child: FButton(
                onPress: () => _popWith(_editCtrl.text),
                child: const Text('确认加入卡片'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: FButton(
                variant: FButtonVariant.outline,
                onPress: () => setState(() => _editing = false),
                child: const Text('返回'),
              ),
            ),
          ],
        );
      }
      return Row(
        children: [
          SizedBox(
            height: 40,
            child: FButton(
              variant: FButtonVariant.outline,
              onPress: () => setState(() => _editing = false),
              child: const Text('返回'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 40,
              child: FButton(
                onPress: () => _popWith(_editCtrl.text),
                child: const Text('确认加入卡片'),
              ),
            ),
          ),
        ],
      );
    }

    final hasSelection = _selectedText.isNotEmpty;
    final editBtn = SizedBox(
      height: compact ? 44 : 40,
      child: FButton(
        variant: FButtonVariant.outline,
        onPress: _enterEditMode,
        child: const Text('编辑后加入'),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasSelection)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            decoration: BoxDecoration(
              color: lx.accentSoft.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(LxRadius.md),
              border: Border.all(color: lx.accent.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '已划选：$_selectedText',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: typo.sm.copyWith(fontSize: 12, color: lx.text),
                  ),
                ),
                LxIconAction(
                  icon: FIcons.x,
                  tooltip: '清除划选',
                  onPress: _clearSelection,
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '拖动或长按划选任意文字即可只加入选中部分',
              style: typo.sm.copyWith(fontSize: 12, color: lx.textMuted),
            ),
          ),
        if (hasSelection)
          compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 48,
                      child: FButton(
                        onPress: () => _popWith(
                          _markdownForSelection(_selectedText),
                        ),
                        child: const Text('加入划选内容'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: editBtn),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: FButton(
                              variant: FButtonVariant.outline,
                              onPress: () => _popWith(_allAnswersMarkdown),
                              child: const Text('全部加入'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                )
              : Row(
                  children: [
                    editBtn,
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 40,
                      child: FButton(
                        variant: FButtonVariant.outline,
                        onPress: () => _popWith(_allAnswersMarkdown),
                        child: const Text('全部加入'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: FButton(
                          onPress: () => _popWith(
                            _markdownForSelection(_selectedText),
                          ),
                          child: const Text('加入划选内容'),
                        ),
                      ),
                    ),
                  ],
                )
        else
          compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 48,
                      child: FButton(
                        onPress: () => _popWith(_allAnswersMarkdown),
                        child: const Text('全部加入卡片'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    editBtn,
                  ],
                )
              : Row(
                  children: [
                    editBtn,
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: FButton(
                          onPress: () => _popWith(_allAnswersMarkdown),
                          child: const Text('全部加入卡片'),
                        ),
                      ),
                    ),
                  ],
                ),
      ],
    );
  }
}
