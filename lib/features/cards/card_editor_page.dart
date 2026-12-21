import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/dictionary/ai_info_sync.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/ui/word_hover_popup.dart';
import 'package:lingox/features/cards/card_details.dart';

/// Opens the card editor as a full-screen page. Returns the saved card, or
/// null when the user leaves without saving.
Future<StudyCard?> openCardEditor(
  BuildContext context, {
  required AppController controller,
  StudyCard? existing,
}) {
  final theme = FTheme.of(context);
  final scope = LxScope.of(context);
  return Navigator.of(context).push<StudyCard>(
    PageRouteBuilder<StudyCard>(
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (routeContext, animation, secondaryAnimation) => FTheme(
        data: theme,
        child: LxScope(
          glass: scope.glass,
          compact: scope.compact,
          accent: scope.accent,
          child: _CardEditorPage(controller: controller, existing: existing),
        ),
      ),
      transitionsBuilder: (routeContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.04),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

// Markdown toolbar tools.

class _InlineTool {
  final IconData icon;
  final String tooltip;
  final String open;
  final String close;
  final bool link;

  const _InlineTool(
    this.icon,
    this.tooltip,
    this.open,
    this.close, {
    this.link = false,
  });
}

class _LineTool {
  final IconData icon;
  final String tooltip;
  final RegExp pattern;
  final String prefix;
  final bool ordered;

  const _LineTool(
    this.icon,
    this.tooltip,
    this.pattern,
    this.prefix, {
    this.ordered = false,
  });
}

const _inlineTools = <_InlineTool>[
  _InlineTool(FIcons.bold, '粗体 (**)', '**', '**'),
  _InlineTool(FIcons.italic, '斜体 (*)', '*', '*'),
  _InlineTool(FIcons.code, '行内代码 (`)', '`', '`'),
  _InlineTool(FIcons.link, '链接 [文字](网址)', '[', '](https://)', link: true),
];

final _lineTools = <_LineTool>[
  _LineTool(FIcons.list, '无序列表 (- )', RegExp(r'^\s*[-*+]\s'), '- '),
  _LineTool(
    FIcons.listOrdered,
    '有序列表 (1. )',
    RegExp(r'^\s*\d+\.\s'),
    '',
    ordered: true,
  ),
  _LineTool(FIcons.quote, '引用 (> )', RegExp(r'^>\s?'), '> '),
  _LineTool(FIcons.heading2, '标题 (## )', RegExp(r'^#{1,6}\s'), '## '),
];

void _commitMarkdown(
  TextEditingController c,
  FocusNode f,
  String text,
  TextSelection selection,
) {
  c.value = TextEditingValue(text: text, selection: selection);
  f.requestFocus();
}

(int, int) _selectionRange(TextEditingController c) {
  final sel = c.value.selection;
  final text = c.text;
  if (!sel.isValid) return (text.length, text.length);
  return (math.min(sel.start, sel.end), math.max(sel.start, sel.end));
}

/// Wraps the selection in [tool]'s markers, or inserts an empty pair with the
/// cursor between them.
void _applyInline(TextEditingController c, FocusNode f, _InlineTool tool) {
  final text = c.text;
  final (s, e) = _selectionRange(c);
  final selected = text.substring(s, e);
  final next = text.replaceRange(s, e, '${tool.open}$selected${tool.close}');
  final TextSelection after;
  if (selected.isEmpty) {
    after = TextSelection.collapsed(offset: s + tool.open.length);
  } else if (tool.link) {
    // Select the URL placeholder so the user can type over it.
    final urlStart = s + tool.open.length + selected.length + 2; // after "]("
    after = TextSelection(
      baseOffset: urlStart,
      extentOffset: urlStart + 'https://'.length,
    );
  } else {
    after = TextSelection(
      baseOffset: s + tool.open.length,
      extentOffset: e + tool.open.length,
    );
  }
  _commitMarkdown(c, f, next, after);
}

/// Prefixes every line touched by the selection; removes the prefix when all
/// of those lines already have it.
void _applyLinePrefix(TextEditingController c, FocusNode f, _LineTool tool) {
  final text = c.text;
  final (s, e) = _selectionRange(c);
  final lineStart = s == 0 ? 0 : text.lastIndexOf('\n', s - 1) + 1;
  var lineEnd = text.indexOf('\n', e);
  if (lineEnd < 0) lineEnd = text.length;

  final lines = text.substring(lineStart, lineEnd).split('\n');
  final content = lines.where((l) => l.trim().isNotEmpty).toList();
  final removing = content.isNotEmpty && content.every(tool.pattern.hasMatch);

  var n = 0;
  final out = lines
      .map((line) {
        if (line.trim().isEmpty) return line;
        final body = line.replaceFirst(tool.pattern, '');
        if (removing) return body;
        n++;
        final marker = tool.ordered ? '$n. ' : tool.prefix;
        return '$marker$body';
      })
      .join('\n');

  _commitMarkdown(
    c,
    f,
    text.replaceRange(lineStart, lineEnd, out),
    TextSelection(baseOffset: lineStart, extentOffset: lineStart + out.length),
  );
}

class _MarkdownToolbar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;

  const _MarkdownToolbar({required this.controller, required this.focusNode});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 2,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final tool in _inlineTools)
          LxIconAction(
            icon: tool.icon,
            tooltip: tool.tooltip,
            onPress: () => _applyInline(controller, focusNode, tool),
          ),
        const SizedBox(width: 8),
        for (final tool in _lineTools)
          LxIconAction(
            icon: tool.icon,
            tooltip: tool.tooltip,
            onPress: () => _applyLinePrefix(controller, focusNode, tool),
          ),
      ],
    );
  }
}

class _ConfirmPanel extends StatelessWidget {
  final String message;
  final String cancelLabel;
  final String confirmLabel;
  final FButtonVariant confirmVariant;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  const _ConfirmPanel({
    required this.message,
    required this.cancelLabel,
    required this.confirmLabel,
    required this.confirmVariant,
    required this.onCancel,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          style: context.theme.typography.sm.copyWith(color: lx.textMuted),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FButton(
                variant: FButtonVariant.outline,
                onPress: onCancel,
                child: Text(cancelLabel),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FButton(
                variant: confirmVariant,
                onPress: onConfirm,
                child: Text(confirmLabel),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CardEditorPage extends StatefulWidget {
  final AppController controller;
  final StudyCard? existing;

  const _CardEditorPage({required this.controller, this.existing});

  @override
  State<_CardEditorPage> createState() => _CardEditorPageState();
}

class _CardEditorPageState extends State<_CardEditorPage> {
  static final _tagSplit = RegExp(r'[,，\s]+');

  /// Latest stored state of the card; null while creating a new one.
  StudyCard? _card;
  late WritingIssueCategory _category;

  /// Chosen card kind; null = not chosen (a stored card keeps its null kind).
  String? _kind;
  late final TextEditingController _frontCtrl;
  late final TextEditingController _backCtrl;
  late final TextEditingController _typingCtrl;
  late final TextEditingController _origCtrl;
  late final TextEditingController _sugCtrl;
  late final TextEditingController _tagCtrl;
  late final TextEditingController _ankiCtrl;
  late final FocusNode _frontFocus;
  late final FocusNode _backFocus;
  final List<String> _tags = [];
  late final String _baseline;

  bool _previewFront = false;
  bool _previewBack = false;
  final ValueNotifier<double> _frontEditorHeight = ValueNotifier(0);
  final ValueNotifier<double> _backEditorHeight = ValueNotifier(0);
  bool _advancedOpen = false;
  bool _saving = false;
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _card = e;
    _category = e?.category ?? WritingIssueCategory.grammar;
    _kind = e?.kind;
    _frontCtrl = TextEditingController(text: e?.front ?? '');
    _backCtrl = TextEditingController(text: e?.back ?? '');
    _typingCtrl = TextEditingController(text: e?.typingAnswer ?? '');
    _origCtrl = TextEditingController(text: e?.originalText ?? '');
    _sugCtrl = TextEditingController(text: e?.suggestionText ?? '');
    _tagCtrl = TextEditingController();
    _ankiCtrl = TextEditingController(text: e?.ankiNoteId?.toString() ?? '');
    _frontFocus = FocusNode();
    _backFocus = FocusNode();
    _frontFocus.addListener(_onFocusChanged);
    _backFocus.addListener(_onFocusChanged);
    _advancedOpen =
        (e?.typingAnswer ?? '').trim().isNotEmpty ||
        (e?.originalText ?? '').trim().isNotEmpty ||
        (e?.suggestionText ?? '').trim().isNotEmpty;
    _tags.addAll(e?.tags ?? const ['LingoX']);
    _baseline = _snapshot();
  }

  @override
  void dispose() {
    _frontCtrl.dispose();
    _backCtrl.dispose();
    _typingCtrl.dispose();
    _origCtrl.dispose();
    _sugCtrl.dispose();
    _tagCtrl.dispose();
    _ankiCtrl.dispose();
    _frontFocus.removeListener(_onFocusChanged);
    _backFocus.removeListener(_onFocusChanged);
    _frontFocus.dispose();
    _backFocus.dispose();
    _frontEditorHeight.dispose();
    _backEditorHeight.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  /// The kind shown as selected: the chosen one, else the stored or inferred
  /// kind of the card (for a new card, from the front text). `word` is only
  /// shown for a single pure English word; anything else reads as `phrase`
  /// (see [normalizeCardKind]), matching what the save will store.
  String get _shownKind {
    final shown =
        _kind ?? _card?.effectiveKind ?? textCardKind(_frontCtrl.text);
    return normalizeCardKind(shown, _frontCtrl.text) ?? shown;
  }

  String _snapshot() => [
    _category.name,
    _kind ?? '',
    _frontCtrl.text,
    _backCtrl.text,
    _typingCtrl.text,
    _origCtrl.text,
    _sugCtrl.text,
    _tags.join('\u0001'),
    _tagCtrl.text,
    _ankiCtrl.text,
  ].join('\u0000');

  bool get _isDirty => _snapshot() != _baseline;

  void _onTagChanged(TextEditingValue value) {
    final text = value.text;
    if (text.contains(',') || text.contains('，')) _commitTagInput();
  }

  void _commitTagInput() {
    final parts = _tagCtrl.text
        .split(_tagSplit)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    setState(() {
      for (final tag in parts) {
        if (!_tags.contains(tag)) _tags.add(tag);
      }
      _tagCtrl.clear();
    });
  }

  Future<void> _handleBack() async {
    if (_sheetOpen) return;
    if (!_isDirty) {
      Navigator.of(context).pop();
      return;
    }
    _sheetOpen = true;
    final discard = await showLxSheet<bool>(
      context,
      title: '放弃未保存的修改？',
      builder: (sheetContext) => _ConfirmPanel(
        message: '离开后，刚才的修改不会保存。',
        cancelLabel: '继续编辑',
        confirmLabel: '放弃修改',
        confirmVariant: FButtonVariant.destructive,
        onCancel: () => Navigator.of(sheetContext).pop(false),
        onConfirm: () => Navigator.of(sheetContext).pop(true),
      ),
    );
    _sheetOpen = false;
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    if (_saving) return;
    final front = _frontCtrl.text.trim();
    final back = _backCtrl.text.trim();
    if (front.isEmpty || back.isEmpty) {
      showFToast(context: context, title: const Text('正面和背面不能为空'));
      return;
    }
    _commitTagInput();

    setState(() => _saving = true);
    final repo = widget.controller.repository;
    final typing = _typingCtrl.text.trim();
    final origin = _origCtrl.text.trim();
    final suggestion = _sugCtrl.text.trim();
    final tags = List<String>.of(_tags);
    final current = _card;
    // While Anki is off the Note ID field is hidden, so keep the stored id
    // and sync status untouched instead of reading the (hidden) field.
    final ankiOn = widget.controller.settings.ankiEnabled;
    final ankiId = ankiOn
        ? int.tryParse(_ankiCtrl.text.trim())
        : current?.ankiNoteId;
    try {
      final StudyCard saved;
      if (current == null) {
        saved = await repo.addStudyCard(
          source: 'manual',
          sourceLabel: '手动创建',
          category: _category,
          front: front,
          back: back,
          typingAnswer: typing.isEmpty ? null : typing,
          originalText: origin,
          suggestionText: suggestion,
          tags: tags,
          ankiNoteId: ankiId,
          kind: normalizeCardKind(_kind, front),
        );
      } else {
        final clash = await repo.findStudyCardByFront(front);
        if (clash != null && clash.id != current.id) {
          throw DuplicateStudyCardException(clash);
        }
        // copyWith keeps srs and reviewLogs, so review progress survives.
        saved = await repo.updateStudyCard(
          current.copyWith(
            category: _category,
            front: front,
            back: back,
            typingAnswer: typing.isEmpty ? null : typing,
            clearTypingAnswer: typing.isEmpty,
            originalText: origin,
            suggestionText: suggestion,
            tags: tags,
            ankiNoteId: ankiId,
            clearAnkiNoteId: ankiOn && ankiId == null,
            // Null keeps the stored kind; the repository demotes a stored
            // `word` whose (possibly edited) front is not a pure word.
            kind: normalizeCardKind(_kind, front),
            ankiSyncStatus: !ankiOn
                ? current.ankiSyncStatus
                : ankiId == null
                ? 'pending'
                : (current.ankiSyncStatus == 'synced'
                      ? 'dirty'
                      : current.ankiSyncStatus),
          ),
        );
      }
      await _syncAiSupplement(
        front: front,
        kind: _shownKind,
        originContext: origin,
        initialBack: _card?.back ?? '',
        savedBack: saved.back,
      );
      widget.controller.notifyCardsChanged();
      if (!mounted) return;
      showFToast(context: context, title: const Text('已保存'));
      Navigator.of(context).pop(saved);
    } on DuplicateStudyCardException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showFToast(
        context: context,
        title: Text('已有正面相同的卡片：${error.existing.front}'),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showFToast(
        context: context,
        title: const Text('保存失败'),
        description: Text('$error'),
      );
    }
  }

  /// Keeps a word/phrase card's stored AI补充 record in sync with edits to
  /// the `AI 补充解释：` block in the back field. Only a changed block is
  /// written (including removal), so editing other back text never touches
  /// the AI record and review shows the edited supplement.
  Future<void> _syncAiSupplement({
    required String front,
    required String kind,
    required String originContext,
    required String initialBack,
    required String savedBack,
  }) async {
    final term = aiTermForCardFields(
      front: front,
      kind: kind,
      originContext: originContext,
    );
    if (term == null) return;
    final before = parseAiSupplementBlock(initialBack);
    final after = parseAiSupplementBlock(savedBack);
    if (before.found == after.found && listEquals(before.items, after.items)) {
      return;
    }
    final key = normalizeAiWordKey(term);
    if (key.isEmpty) return;
    try {
      await widget.controller.repository.saveAiSupplements(
        key,
        after.items,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      );
    } catch (e) {
      debugPrint('[cards] AI supplement sync failed: $e');
    }
  }

  Future<void> _confirmReset() async {
    if (_sheetOpen) return;
    final card = _card;
    if (card == null) return;
    _sheetOpen = true;
    final ok = await showLxSheet<bool>(
      context,
      title: '重置复习进度？',
      builder: (sheetContext) => _ConfirmPanel(
        message: '卡片会变回新卡片，下次复习从头开始。已有的复习记录会保留。',
        cancelLabel: '取消',
        confirmLabel: '重置',
        confirmVariant: FButtonVariant.destructive,
        onCancel: () => Navigator.of(sheetContext).pop(false),
        onConfirm: () => Navigator.of(sheetContext).pop(true),
      ),
    );
    _sheetOpen = false;
    if (ok != true || !mounted) return;

    final updated = await widget.controller.repository.resetCardSchedule(
      card.id,
    );
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    // Review progress is not a content edit, so the editor stays clean.
    setState(() => _card = updated ?? card.copyWith(clearSrs: true));
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final isNew = _card == null;
    final horizontal = compact ? 16.0 : 28.0;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final focusedCtrl = _frontFocus.hasFocus
        ? _frontCtrl
        : _backFocus.hasFocus
        ? _backCtrl
        : null;
    final focusedFocus = _frontFocus.hasFocus
        ? _frontFocus
        : _backFocus.hasFocus
        ? _backFocus
        : null;

    final header = LxPageHeader(
      title: isNew ? '新建卡片' : '编辑卡片',
      leading: LxIconAction(
        icon: FIcons.arrowLeft,
        tooltip: '返回',
        onPress: _handleBack,
      ),
      actions: compact
          ? (keyboardOpen
                ? [
                    FButton(
                      size: FButtonSizeVariant.sm,
                      mainAxisSize: MainAxisSize.min,
                      onPress: _saving ? null : _save,
                      child: const Text('保存'),
                    ),
                  ]
                : const [])
          : [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: _saving ? null : _save,
                child: const Text('保存'),
              ),
            ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
          const SingleActivator(LogicalKeyboardKey.escape): _handleBack,
        },
        child: Focus(
          autofocus: true,
          child: ColoredBox(
            color: lx.canvas,
            child: SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: compact ? double.infinity : 960,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header,
                        Expanded(
                          child: SingleChildScrollView(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: EdgeInsets.fromLTRB(
                              horizontal,
                              8,
                              horizontal,
                              24,
                            ),
                            child: RepaintBoundary(child: _buildBody(compact)),
                          ),
                        ),
                        if (compact && !keyboardOpen)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                            child: SizedBox(
                              height: 48,
                              width: double.infinity,
                              child: FButton(
                                onPress: _saving ? null : _save,
                                child: const Text('保存'),
                              ),
                            ),
                          ),
                        if (compact && keyboardOpen && focusedFocus != null)
                          _dockedToolbar(focusedCtrl!, focusedFocus),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(bool compact) {
    final card = _card;
    final children = <Widget>[
      if (compact) ...[
        _editorBlock(
          label: '正面（问题）',
          labelAction: _dictLookupButton(),
          controller: _frontCtrl,
          focusNode: _frontFocus,
          minLines: 3,
          compact: true,
          preview: _previewFront,
          onTogglePreview: () => setState(() => _previewFront = !_previewFront),
        ),
        const SizedBox(height: 16),
        _editorBlock(
          label: '背面（答案与解析）',
          controller: _backCtrl,
          focusNode: _backFocus,
          minLines: 6,
          compact: true,
          preview: _previewBack,
          onTogglePreview: () => setState(() => _previewBack = !_previewBack),
        ),
      ] else ...[
        _desktopFieldPair(
          label: '正面（问题）',
          labelAction: _dictLookupButton(),
          controller: _frontCtrl,
          focusNode: _frontFocus,
          minLines: 4,
          editorHeight: _frontEditorHeight,
        ),
        const SizedBox(height: 20),
        _desktopFieldPair(
          label: '背面（答案与解析）',
          controller: _backCtrl,
          focusNode: _backFocus,
          minLines: 8,
          editorHeight: _backEditorHeight,
        ),
      ],
      const SizedBox(height: 24),
      const LxSectionTitle('类型'),
      // Rebuilds with the front text: `word` only stays selected while the
      // front is a single pure English word (see [_shownKind]).
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _frontCtrl,
        builder: (context, value, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LxChipBar(
              children: [
                for (final kind in kCardKinds)
                  LxChip(
                    label: cardKindLabel(kind),
                    selected: _shownKind == kind,
                    onTap: () => setState(() => _kind = kind),
                  ),
              ],
            ),
            if (_kind == 'word' &&
                value.text.trim().isNotEmpty &&
                !isPureEnglishWord(value.text)) ...[
              const SizedBox(height: 8),
              Text(
                '单词仅限单个纯英文词，这里将按短语保存',
                style: context.theme.typography.sm.copyWith(
                  color: LxColors.of(context).textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 24),
      const LxSectionTitle('分类'),
      LxChipBar(
        children: [
          for (final cat in WritingIssueCategory.values)
            LxChip(
              label: cat.labelZh,
              selected: _category == cat,
              onTap: () => setState(() => _category = cat),
            ),
        ],
      ),
      const SizedBox(height: 24),
      const LxSectionTitle('标签'),
      _tagSection(compact),
      const SizedBox(height: 16),
      _moreOptionsSection(compact),
      if (card != null) ...[
        const SizedBox(height: 24),
        const LxSectionTitle('详情'),
        CardDetailsPanel(
          rows: cardDetailRows(
            card,
            ankiOn: widget.controller.settings.ankiEnabled,
          ),
        ),
      ],
      if (card != null) ...[
        const SizedBox(height: 24),
        const LxSectionTitle('复习进度'),
        LxCard(padding: const EdgeInsets.all(16), child: _reviewPanel(card)),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _sideBySide(Widget left, Widget right) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: left),
      const SizedBox(width: 16),
      Expanded(child: right),
    ],
  );

  Widget _pair(bool compact, Widget left, Widget right) => compact
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, const SizedBox(height: 12), right],
        )
      : _sideBySide(left, right);

  Widget _fieldLabel(String label, {String? hint, Widget? action}) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: typo.sm.copyWith(
              fontWeight: FontWeight.w600,
              color: lx.text,
            ),
          ),
        ),
        if (hint != null)
          Text(hint, style: typo.xs.copyWith(color: lx.textSubtle)),
        if (action != null) ...[const SizedBox(width: 8), action],
      ],
    );
  }

  /// 查词典 next to the front field, shown when the front is an English term.
  /// Fills the back with the dictionary senses.
  Widget _dictLookupButton() {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _frontCtrl,
      builder: (context, value, _) {
        if (!OfflineDictionary.looksLikeEnglishTerm(value.text)) {
          return const SizedBox.shrink();
        }
        return FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          variant: FButtonVariant.outline,
          prefix: const Icon(FIcons.bookOpen, size: 14),
          onPress: () => _fillFromDictionary(value.text),
          child: const Text('查词典'),
        );
      },
    );
  }

  Future<void> _fillFromDictionary(String word) async {
    final dict = dictionaryIfReady() ?? await OfflineDictionary.instance();
    if (!mounted) return;
    final hit = dict.lookup(word);
    if (hit == null) {
      showFToast(context: context, title: const Text('词典中没有找到'));
      return;
    }
    final text = dictCardBack(hit);
    final back = _backCtrl.text;
    _backCtrl.text = back.trim().isEmpty ? text : '$back\n\n$text';
    showFToast(context: context, title: const Text('已填入词典释义'));
  }

  Widget _editorHeader({
    required String label,
    required TextEditingController controller,
    required bool compact,
    Widget? labelAction,
    bool preview = false,
    VoidCallback? onTogglePreview,
  }) {
    // Speaks the English of this field; the id is the label, which is unique.
    final speaker = ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => LxSpeakButton(
        text: TtsService.englishForSpeech(value.text) ?? '',
        id: 'card-editor:$label',
      ),
    );
    return _fieldLabel(
      label,
      hint: compact ? null : '支持 Markdown',
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (labelAction != null) ...[labelAction, const SizedBox(width: 4)],
          speaker,
          if (compact && onTogglePreview != null) ...[
            const SizedBox(width: 4),
            LxIconAction(
              icon: preview ? FIcons.pencil : FIcons.eye,
              tooltip: preview ? '编辑' : '预览',
              onPress: onTogglePreview,
            ),
          ],
        ],
      ),
    );
  }

  Widget _editorBlock({
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required int minLines,
    required bool compact,
    Widget? labelAction,
    bool preview = false,
    VoidCallback? onTogglePreview,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _editorHeader(
          label: label,
          controller: controller,
          compact: compact,
          labelAction: labelAction,
          preview: preview,
          onTogglePreview: onTogglePreview,
        ),
        const SizedBox(height: 6),
        if (preview)
          _previewBox(controller)
        else ...[
          if (!compact) ...[
            // Taps on the toolbar share the field's tap group, so the keyboard
            // stays open while a format button is pressed.
            TapRegion(
              groupId: focusNode,
              child: _MarkdownToolbar(
                controller: controller,
                focusNode: focusNode,
              ),
            ),
            const SizedBox(height: 6),
          ],
          FTextField.multiline(
            control: FTextFieldControl.managed(controller: controller),
            focusNode: focusNode,
            groupId: focusNode,
            minLines: minLines,
            maxLines: null,
            hint: '使用 Markdown 书写',
          ),
        ],
      ],
    );
  }

  Widget _desktopFieldPair({
    required String label,
    Widget? labelAction,
    required TextEditingController controller,
    required FocusNode focusNode,
    required int minLines,
    required ValueNotifier<double> editorHeight,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: _editorHeader(
                label: label,
                controller: controller,
                compact: false,
                labelAction: labelAction,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(child: _fieldLabel('预览')),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TapRegion(
                groupId: focusNode,
                child: _MarkdownToolbar(
                  controller: controller,
                  focusNode: focusNode,
                ),
              ),
            ),
            const SizedBox(width: 16),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _MeasureHeight(
                height: editorHeight,
                child: FTextField.multiline(
                  control: FTextFieldControl.managed(controller: controller),
                  focusNode: focusNode,
                  groupId: focusNode,
                  minLines: minLines,
                  maxLines: null,
                  hint: '使用 Markdown 书写',
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<double>(
                valueListenable: editorHeight,
                builder: (context, h, _) =>
                    _previewBox(controller, minHeight: math.max(120, h)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _previewBox(
    TextEditingController controller, {
    double minHeight = 120,
  }) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final style = typo.sm.copyWith(color: lx.text, height: 1.6, fontSize: 15);
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: lx.surface,
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: lx.border),
      ),
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => controller.text.trim().isEmpty
            ? Text('暂无内容', style: typo.sm.copyWith(color: lx.textSubtle))
            : LxSelectable(
                child: LxMarkdown(
                  controller.text,
                  style: style,
                  hoverWords: true,
                  onAddWord: (word) => addWordFromPopup(
                    context,
                    widget.controller,
                    word,
                    sourceLabel: '卡片详情',
                  ),
                  inCards: (word) => wordPopupInCards(widget.controller, word),
                ),
              ),
      ),
    );
  }

  Widget _dockedToolbar(TextEditingController controller, FocusNode focusNode) {
    final lx = LxColors.of(context);
    return TapRegion(
      groupId: focusNode,
      child: Container(
        decoration: BoxDecoration(
          color: lx.surface,
          border: Border(top: BorderSide(color: lx.border)),
        ),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final tool in _inlineTools)
                LxIconAction(
                  icon: tool.icon,
                  tooltip: tool.tooltip,
                  onPress: () => _applyInline(controller, focusNode, tool),
                ),
              Container(
                width: 1,
                height: 24,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                color: lx.border,
              ),
              for (final tool in _lineTools)
                LxIconAction(
                  icon: tool.icon,
                  tooltip: tool.tooltip,
                  onPress: () => _applyLinePrefix(controller, focusNode, tool),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tagSection(bool compact) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final removeSize = compact ? 40.0 : 28.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_tags.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in _tags)
                Container(
                  padding: const EdgeInsets.only(left: 12),
                  decoration: BoxDecoration(
                    color: lx.surfaceMuted,
                    border: Border.all(color: lx.border),
                    borderRadius: BorderRadius.circular(LxRadius.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(tag, style: typo.sm.copyWith(color: lx.text)),
                      Semantics(
                        button: true,
                        label: '移除标签 $tag',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _tags.remove(tag)),
                          child: SizedBox(
                            width: removeSize,
                            height: removeSize,
                            child: Icon(
                              FIcons.x,
                              size: 14,
                              color: lx.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        if (_tags.isNotEmpty) const SizedBox(height: 8),
        FTextField(
          control: FTextFieldControl.managed(
            controller: _tagCtrl,
            onChange: _onTagChanged,
          ),
          hint: '输入标签，回车或逗号添加',
          textInputAction: TextInputAction.done,
          onSubmit: (_) => _commitTagInput(),
        ),
      ],
    );
  }

  Widget _moreOptionsSection(bool compact) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _advancedOpen = !_advancedOpen),
          child: SizedBox(
            height: compact ? 44 : 36,
            child: Row(
              children: [
                Icon(
                  _advancedOpen ? FIcons.chevronDown : FIcons.chevronRight,
                  size: 18,
                  color: lx.textMuted,
                ),
                const SizedBox(width: 6),
                Text(
                  '更多选项',
                  style: typo.sm.copyWith(
                    fontWeight: FontWeight.w600,
                    color: lx.text,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_advancedOpen) ...[
          const SizedBox(height: 16),
          FTextField(
            control: FTextFieldControl.managed(controller: _typingCtrl),
            label: const Text('拼写答案（可选）'),
            hint: '复习时可输入作答，用于拼写练习',
          ),
          const SizedBox(height: 24),
          const LxSectionTitle('纠错对照'),
          _pair(
            compact,
            FTextField(
              control: FTextFieldControl.managed(controller: _origCtrl),
              label: const Text('原表达（可选）'),
            ),
            FTextField(
              control: FTextFieldControl.managed(controller: _sugCtrl),
              label: const Text('建议表达（可选）'),
            ),
          ),
          if (widget.controller.settings.ankiEnabled) ...[
            const SizedBox(height: 24),
            FTextField(
              control: FTextFieldControl.managed(controller: _ankiCtrl),
              label: const Text('Anki Note ID'),
              hint: '同步到 Anki 后自动回填',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
          ],
        ],
      ],
    );
  }

  Widget _reviewPanel(StudyCard card) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final srs = card.srs;
    if (srs == null) {
      return Text('新卡片，尚未复习', style: typo.sm.copyWith(color: lx.textMuted));
    }
    final now = DateTime.now();
    final recall = FsrsScheduler(
      FsrsConfig.fromSettings(widget.controller.settings),
    ).retrievability(srs, now);

    Widget stat(String label, String value) => SizedBox(
      width: 140,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: typo.xs.copyWith(color: lx.textMuted)),
          const SizedBox(height: 2),
          Text(
            value,
            style: typo.sm.copyWith(
              fontWeight: FontWeight.w600,
              color: lx.text,
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 14,
          children: [
            stat('状态', CardSrsState.labelZh(srs.state)),
            stat('下次复习', _dueLabel(srs.due, now)),
            stat('稳定性', '${(srs.stability ?? 0).toStringAsFixed(1)} 天'),
            stat('难度', '${(srs.difficulty ?? 0).toStringAsFixed(1)} / 10'),
            stat('当前记忆率', '${(recall * 100).round()}%'),
            stat('复习次数', '${srs.reps}'),
            stat('遗忘次数', '${srs.lapses}'),
          ],
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            size: FButtonSizeVariant.sm,
            variant: FButtonVariant.outline,
            mainAxisSize: MainAxisSize.min,
            prefix: const Icon(FIcons.rotateCcw, size: 16),
            onPress: _confirmReset,
            child: const Text('重置复习进度'),
          ),
        ),
      ],
    );
  }

  static String _dueLabel(DateTime due, DateTime now) {
    final dueLocal = due.toLocal();
    if (!dueLocal.isAfter(now)) return '已到期';
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(dueLocal.year, dueLocal.month, dueLocal.day);
    final days = dueDay.difference(today).inDays;
    if (days <= 0) return '今天';
    return '$days 天后';
  }
}

/// Reports its child's laid-out height to [height] after layout.
class _MeasureHeight extends SingleChildRenderObjectWidget {
  const _MeasureHeight({required this.height, super.child});
  final ValueNotifier<double> height;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureHeight(height);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeasureHeight renderObject,
  ) {
    renderObject.height = height;
  }
}

class _RenderMeasureHeight extends RenderProxyBox {
  _RenderMeasureHeight(this.height);
  ValueNotifier<double> height;
  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    if (h != height.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (attached) height.value = h;
      });
    }
  }
}
