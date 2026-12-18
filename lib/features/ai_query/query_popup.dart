import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/ui/ai_streaming.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/capture/capture_card.dart';

/// Mode name of a record saved from the dictionary alone (no AI answer). The
/// same name the AI 查询 page uses.
const String _dictOnlyModeName = '查词';

/// The AI 查询 popup body (global hotkey window, popup engine). Same queries
/// and records as the AI 查询 page, but it never touches the repository: the
/// finished record goes out through [onSaveQuery] and the main engine stores
/// it. The input stays at the top; the result scrolls underneath.
class QueryPopup extends StatefulWidget {
  const QueryPopup({
    super.key,
    required this.settings,
    required this.aiClient,
    this.initialText = '',
    this.autoSubmit = false,
    required this.onClose,
    required this.onSaveCard,
    this.onWordInCards,
    this.onSaveQuery,
    this.onOpenInQuery,
    this.onPinChanged,
    this.onDragStart,
    this.dictionary,
  });

  final AppSettings settings;
  final AiClient aiClient;

  /// Pre-fills the input; nothing is asked until the user does (unless
  /// [autoSubmit] is true).
  final String initialText;
  final bool autoSubmit;
  final VoidCallback onClose;
  final Future<void> Function(CaptureCardDraft draft) onSaveCard;

  /// Word-popup 已加入 check (host repository). Null always shows plus.
  final Future<bool> Function(String word)? onWordInCards;

  /// Saves a record given as JSON and returns its id. Throws when saving
  /// fails. Null: records are not saved and 在主窗口查看 passes only the text.
  final Future<int?> Function(String recordJson)? onSaveQuery;

  /// 在主窗口查看: [recordId] is the saved record, or null. Null hides the
  /// button.
  final void Function(String text, int? recordId)? onOpenInQuery;

  /// Null hides the pin button.
  final ValueChanged<bool>? onPinChanged;

  /// Called when a drag starts on the header, so the window can be moved.
  final VoidCallback? onDragStart;

  /// The offline dictionary; null uses [OfflineDictionary.instance]. Tests
  /// inject a fixture here.
  final Future<OfflineDictionary>? dictionary;

  @override
  State<QueryPopup> createState() => _QueryPopupState();
}

class _QueryPopupState extends State<QueryPopup> {
  late final TextEditingController _input = TextEditingController(
    text: widget.initialText.trim(),
  );
  final FocusNode _inputFocus = FocusNode();
  bool _pinned = false;

  /// Bumped by every ask; a response from an older ask is dropped.
  int _requestId = 0;

  /// The question of the current result; '' before the first ask.
  String _question = '';

  /// The AI call is in flight.
  bool _loading = false;

  /// Dictionary hit for an English term; shown at once.
  DictLookup? _dict;

  /// The record shown: the AI answer, or the dictionary-only record.
  AiQueryRecord? _record;
  bool _recordDictOnly = false;

  /// The AI call failed with no dictionary hit to fall back on.
  bool _failed = false;

  /// AI is not set up and there is no dictionary hit.
  bool _unconfigured = false;

  /// A dictionary hit is shown but the AI supplement failed.
  bool _dictAiFailed = false;

  /// The record is being saved in the main engine.
  bool _saving = false;

  /// The id the main engine gave the current record; null if not saved.
  int? _savedId;

  bool _wholeAdded = false;
  final Set<int> _addedCards = {};
  bool _copied = false;

  /// Live answer of the request in flight.
  final ValueNotifier<AiStreamUpdate?> _stream = ValueNotifier(null);

  /// Cancels the request in flight when a new question starts or the popup
  /// closes.
  AiCancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoSubmit && _input.text.trim().isNotEmpty) {
        Future<void>.delayed(const Duration(milliseconds: 80), () {
          if (mounted) _onAsk();
        });
      } else {
        _inputFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _stream.dispose();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  static bool _aiReadyFor(AppSettings s) {
    if (s.aiApiKey.trim().isNotEmpty) return true;
    final url = s.aiBaseUrl;
    return url.contains('localhost') || url.contains('127.0.0.1');
  }

  static String _modeNameFor(List<AiQueryMode> modes, String modeId) {
    for (final m in modes) {
      if (m.id == modeId) return m.name;
    }
    return '自由问';
  }

  Future<DictLookup?> _lookupDict(String text) async {
    if (!OfflineDictionary.looksLikeEnglishTerm(text)) return null;
    try {
      final dict = await (widget.dictionary ?? OfflineDictionary.instance());
      return dict.lookup(text);
    } catch (_) {
      return null;
    }
  }

  Future<AiQueryResult?> _callAi(
    String text,
    int id,
    AiCancelToken cancel,
  ) async {
    try {
      return await widget.aiClient.query(
        settings: widget.settings,
        modes: widget.settings.aiQueryModes,
        question: text,
        onUpdate: (update) {
          if (mounted && id == _requestId) _stream.value = update;
        },
        cancel: cancel,
      );
    } catch (_) {
      return null;
    }
  }

  /// Asks [text]: the dictionary card first (for an English term), then the
  /// AI answer, which is saved as a record.
  void _ask(String text) {
    final id = ++_requestId;
    _cancel?.cancel();
    final cancel = AiCancelToken();
    _cancel = cancel;
    _stream.value = null;
    setState(() {
      _question = text;
      _loading = true;
      _dict = null;
      _record = null;
      _recordDictOnly = false;
      _failed = false;
      _unconfigured = false;
      _dictAiFailed = false;
      _saving = false;
      _savedId = null;
      _wholeAdded = false;
      _addedCards.clear();
      _copied = false;
    });
    _fetch(id, text, cancel);
  }

  Future<void> _fetch(int id, String text, AiCancelToken cancel) async {
    final dict = await _lookupDict(text);
    if (!mounted || id != _requestId) return;
    setState(() => _dict = dict);

    final result = await _callAi(text, id, cancel);
    if (!mounted || id != _requestId) return;
    final settings = widget.settings;
    final aiReady = _aiReadyFor(settings);

    if (result == null) {
      setState(() {
        _loading = false;
        if (dict != null) {
          // The dictionary still answers: keep it as a record. Only a failed
          // AI call is reported; an unconfigured AI shows a hint.
          _record = _dictOnlyRecord(text, dict);
          _recordDictOnly = true;
          _dictAiFailed = aiReady;
        } else {
          _failed = aiReady;
          _unconfigured = !aiReady;
        }
      });
      final record = _record;
      if (record != null) await _save(id, record);
      return;
    }

    final now = DateTime.now();
    final record = AiQueryRecord(
      id: now.microsecondsSinceEpoch,
      modeId: result.modeId,
      modeName: _modeNameFor(settings.aiQueryModes, result.modeId),
      question: text,
      answer: result.answer,
      cards: result.cards,
      mnemonics: _mnemonicsFrom(result),
      createdAt: now.toIso8601String(),
    );
    setState(() {
      _loading = false;
      _record = record;
      _recordDictOnly = false;
    });
    await _save(id, record);
  }

  /// 助记 from the AI reply: trimmed, de-duplicated, source 'ai'.
  static List<AiQueryMnemonic> _mnemonicsFrom(AiQueryResult result) {
    final out = <AiQueryMnemonic>[];
    final seen = <String>{};
    for (final raw in result.mnemonics) {
      final text = raw.trim();
      if (text.isEmpty || !seen.add(text)) continue;
      out.add(AiQueryMnemonic(text: text, source: 'ai'));
    }
    return out;
  }

  static AiQueryRecord _dictOnlyRecord(String question, DictLookup dict) {
    final now = DateTime.now();
    return AiQueryRecord(
      id: now.microsecondsSinceEpoch,
      modeId: 'word',
      modeName: _dictOnlyModeName,
      question: question,
      answer: dictCardBack(dict),
      createdAt: now.toIso8601String(),
    );
  }

  /// Saves [record] in the main engine and keeps its id, unless a newer ask
  /// has replaced it meanwhile.
  Future<void> _save(int id, AiQueryRecord record) async {
    final onSave = widget.onSaveQuery;
    if (onSave == null) return;
    setState(() => _saving = true);
    int? savedId;
    var failed = false;
    try {
      savedId = await onSave(jsonEncode(record.toJson()));
    } catch (_) {
      failed = true;
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      _saving = false;
      _savedId = savedId;
    });
    if (failed) {
      showFToast(context: context, title: const Text('保存查询记录失败'));
    }
  }

  void _onAsk() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _ask(text);
  }

  void _retry() {
    if (_question.isNotEmpty) _ask(_question);
  }

  /// Enter asks; Ctrl/⌘+Enter asks too; Shift+Enter inserts a newline. Enter
  /// during IME composition is left to the input method.
  KeyEventResult _onInputKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed) {
      _onAsk();
      return KeyEventResult.handled;
    }
    if (keys.isShiftPressed) return KeyEventResult.ignored;
    if (_input.value.composing.isValid) return KeyEventResult.ignored;
    _onAsk();
    return KeyEventResult.handled;
  }

  void _togglePin() {
    setState(() => _pinned = !_pinned);
    widget.onPinChanged?.call(_pinned);
  }

  /// The answer and 助记 as text, or the dictionary senses when there is no
  /// AI record yet. Null when there is nothing to copy.
  String? get _copyText {
    final record = _record;
    if (record != null) {
      final parts = [
        record.answer.trim(),
        if (record.mnemonics.isNotEmpty) _mnemonicsText(record.mnemonics),
      ].where((p) => p.isNotEmpty);
      return parts.join('\n\n');
    }
    final dict = _dict;
    if (dict == null) return null;
    final text = dictSensesText(dict.entry);
    return text.isEmpty ? null : text;
  }

  static String _mnemonicsText(List<AiQueryMnemonic> items) {
    final lines = [
      for (var i = 0; i < items.length; i++) '${i + 1}. ${items[i].text}',
    ];
    return '【助记】\n${lines.join('\n')}';
  }

  void _copy() {
    final text = _copyText;
    if (text == null) return;
    Clipboard.setData(ClipboardData(text: text));
    setState(() => _copied = true);
  }

  /// 整条加入卡片: the whole Q&A as one card (a dictionary-only record is a
  /// vocabulary card, its front the headword).
  Future<void> _addWhole() async {
    final record = _record;
    if (record == null || _wholeAdded) return;
    final front = _recordDictOnly
        ? (_dict?.entry.word ?? record.question)
        : '【${record.modeName}】${record.question}';
    final back = [
      record.answer,
      if (record.mnemonics.isNotEmpty) _mnemonicsText(record.mnemonics),
    ].where((p) => p.trim().isNotEmpty).join('\n\n');
    final category = defaultCategoryForAiQueryMode(record.modeId);
    final draft = CaptureCardDraft(
      front: front,
      back: back,
      category: category,
      kind: inferCardKindFrom(
        source: 'query',
        category: category,
        front: front,
      ),
      source: 'query',
      sourceLabel: 'AI查询',
      tags: ['AI查询', record.modeName],
      originApp: 'LingoX',
      originTitle: 'AI查询',
      originContext: record.question,
    );
    if (!await _saveDraft(draft)) return;
    if (!mounted) return;
    setState(() => _wholeAdded = true);
  }

  Future<void> _addCard(int index) async {
    final card = _record!.cards[index];
    final draft = CaptureCardDraft(
      front: card.question,
      back: card.answer,
      typingAnswer: card.typingAnswer,
      category: card.category,
      kind: inferCardKindFrom(
        source: 'query',
        category: card.category,
        front: card.question,
      ),
      source: 'query',
      sourceLabel: 'AI查询',
      tags: ['AI查询', _record!.modeName, card.category.name],
      originApp: 'LingoX',
      originTitle: 'AI查询',
      originContext: _record?.question ?? '',
    );
    if (!await _saveDraft(draft)) return;
    if (!mounted) return;
    setState(() => _addedCards.add(index));
  }

  Future<void> _addWordFromDetailPopup(String word) async {
    try {
      final dict = await OfflineDictionary.instance();
      final lookup = dict.lookup(word);
      if (lookup == null) {
        if (mounted) {
          showFToast(context: context, title: const Text('词典未收录'));
        }
        return;
      }
      final built = buildWordCardDraft(
        front: lookup.entry.word,
        dict: lookup,
        source: 'query',
        sourceLabel: 'AI查询',
        originApp: 'LingoX',
        originTitle: 'AI查询',
      );
      final draft = CaptureCardDraft(
        front: built.front,
        back: built.back,
        typingAnswer: built.typingAnswer,
        category: built.category,
        kind: built.kind,
        source: built.source,
        sourceLabel: built.sourceLabel,
        tags: built.tags,
        originApp: built.originApp,
        originTitle: built.originTitle,
      );
      await widget.onSaveCard(draft);
      if (mounted) {
        showFToast(
          context: context,
          icon: const Icon(FIcons.check),
          title: const Text('已加入卡片'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final isDup =
          e is PlatformException && e.code == 'duplicate' ||
          e.toString().toLowerCase().contains('duplicate');
      showFToast(context: context, title: Text(isDup ? '卡片已存在' : '加入卡片失败'));
    }
  }

  /// Returns false (after a toast) when the main engine could not save it.
  Future<bool> _saveDraft(CaptureCardDraft draft) async {
    try {
      await widget.onSaveCard(draft);
      return true;
    } catch (_) {
      if (mounted) {
        showFToast(context: context, title: const Text('加入卡片失败'));
      }
      return false;
    }
  }

  void _openInMain() {
    widget.onOpenInQuery?.call(_question, _savedId);
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      },
      child: ColoredBox(
        color: lx.canvas,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(lx, typo),
              const SizedBox(height: 8),
              _inputCard(lx, typo),
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  child: LxSelectable(child: _resultSections(lx, typo)),
                ),
              ),
              const SizedBox(height: 10),
              LxNoSelect(child: _actionBar()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(LxColors lx, FTypography typo) {
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          _dragArea(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(FIcons.sparkles, size: 16, color: lx.accent),
                const SizedBox(width: 6),
                Text(
                  'AI 查询',
                  style: typo.md.copyWith(
                    fontWeight: FontWeight.w600,
                    color: lx.text,
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _dragArea(const SizedBox.expand())),
          if (widget.onPinChanged != null)
            LxIconAction(
              icon: _pinned ? FIcons.pin : FIcons.pinOff,
              tooltip: _pinned ? '取消置顶' : '置顶',
              active: _pinned,
              onPress: _togglePin,
            ),
          LxIconAction(icon: FIcons.x, tooltip: '关闭', onPress: widget.onClose),
        ],
      ),
    );
  }

  /// Dragging the piece moves the window; taps are unaffected.
  Widget _dragArea(Widget child) {
    final onDragStart = widget.onDragStart;
    if (onDragStart == null) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => onDragStart(),
      child: child,
    );
  }

  Widget _inputCard(LxColors lx, FTypography typo) {
    return LxCard(
      padding: const EdgeInsets.all(10),
      child: Focus(
        onKeyEvent: _onInputKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FTextField.multiline(
              control: FTextFieldControl.managed(controller: _input),
              focusNode: _inputFocus,
              minLines: 2,
              maxLines: 6,
              hint: '输入单词、句子或问题…',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Enter 查询 · Shift + Enter 换行 · Esc 关闭',
                    style: typo.xs.copyWith(color: lx.textSubtle),
                  ),
                ),
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  onPress: _onAsk,
                  prefix: _loading
                      ? const FCircularProgress(
                          size: FCircularProgressSizeVariant.sm,
                        )
                      : const Icon(FIcons.sparkles, size: 15),
                  child: const Text('查询'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// The scrolling part: dictionary card, AI state or answer, suggested cards.
  Widget _resultSections(LxColors lx, FTypography typo) {
    final muted = typo.sm.copyWith(color: lx.textMuted);
    final dict = _dict;
    final record = _record;
    final sections = <Widget>[];

    if (_question.isEmpty) {
      sections.add(
        Padding(
          padding: const EdgeInsets.all(4),
          child: Text('输入问题后按 Enter 查询。单词会先显示词典释义，AI 再补充讲解。', style: muted),
        ),
      );
    }

    if (dict != null) {
      sections.add(
        LxCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LxSectionTitle('词典'),
              DictEntryView(
                dict,
                detailOrder: widget.settings.wordDetailOrder,
                hiddenBlocks: widget.settings.wordDetailHiddenBlocks,
                onAddWord: _addWordFromDetailPopup,
                inCards: widget.onWordInCards,
              ),
            ],
          ),
        ),
      );
      if (_dictAiFailed) {
        sections.add(
          _inlineRow(
            Text(
              'AI 补充失败，已显示词典释义',
              style: typo.xs.copyWith(color: lx.textMuted),
            ),
          ),
        );
      } else if (record != null &&
          _recordDictOnly &&
          !_aiReadyFor(widget.settings)) {
        sections.add(
          _inlineRow(
            Text(
              '配置 AI 后可获得讲解、例句和助记',
              style: typo.xs.copyWith(color: lx.textSubtle),
            ),
          ),
        );
      }
    }

    if (_loading) {
      sections.add(_streamingCard(lx, typo));
    } else if (_unconfigured) {
      sections.add(LxCard(child: Text('请先在 设置 → AI 中配置模型', style: muted)));
    } else if (_failed) {
      sections.add(
        LxCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '查询失败',
                style: typo.sm.copyWith(
                  color: lx.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text('请检查网络或 AI 设置后重试。', style: muted),
              const SizedBox(height: 8),
              FButton(
                size: FButtonSizeVariant.sm,
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress: _retry,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (record != null && !_recordDictOnly) {
      sections.add(_resultCard(lx, typo, record));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < sections.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          sections[i],
        ],
      ],
    );
  }

  /// The answer while it streams in, with a caret; a spinner until the first
  /// token. Only this card rebuilds on each update.
  Widget _streamingCard(LxColors lx, FTypography typo) {
    final muted = typo.sm.copyWith(color: lx.textMuted);
    return LxCard(
      child: ValueListenableBuilder<AiStreamUpdate?>(
        valueListenable: _stream,
        builder: (context, update, _) {
          final text = update?.text ?? '';
          if (text.isEmpty) {
            return Row(
              children: [
                const FCircularProgress(size: FCircularProgressSizeVariant.sm),
                const SizedBox(width: 10),
                Expanded(child: Text('正在查询，通常需要几秒钟...', style: muted)),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LxMarkdown(
                text,
                style: typo.sm.copyWith(
                  fontSize: 15,
                  height: 1.6,
                  color: lx.text,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AiStreamingCaret(color: lx.accent),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// A line under the dictionary card, with 重试 when the AI failed.
  Widget _inlineRow(Widget text) {
    final showRetry = _dictAiFailed;
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 2),
      child: Row(
        children: [
          Flexible(child: text),
          if (showRetry) ...[
            const SizedBox(width: 8),
            FButton(
              size: FButtonSizeVariant.sm,
              variant: FButtonVariant.outline,
              mainAxisSize: MainAxisSize.min,
              onPress: _retry,
              child: const Text('重试'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _resultCard(LxColors lx, FTypography typo, AiQueryRecord record) {
    final cards = record.cards;
    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _QueryPill(
                label: record.modeName,
                fg: lx.accent,
                bg: lx.accentSoft,
              ),
              const Spacer(),
              // Speaks the English part of the question.
              LxSpeakInline(
                text: TtsService.englishForSpeech(record.question) ?? '',
                id: 'query-q:${record.id}',
                lineHeight: 22,
              ),
            ],
          ),
          const SizedBox(height: 10),
          LxMarkdown(
            record.answer,
            style: typo.sm.copyWith(fontSize: 15, height: 1.6, color: lx.text),
          ),
          if (record.mnemonics.isNotEmpty) ...[
            const SizedBox(height: 16),
            const LxSectionTitle('助记'),
            const SizedBox(height: 8),
            for (var i = 0; i < record.mnemonics.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _QueryMnemonicRow(index: i + 1, item: record.mnemonics[i]),
            ],
          ],
          if (cards.isEmpty) ...[
            const SizedBox(height: 16),
            Text('这次回答没有推荐卡片。', style: typo.xs.copyWith(color: lx.textSubtle)),
          ] else ...[
            const SizedBox(height: 16),
            const LxSectionTitle('推荐卡片'),
            const SizedBox(height: 8),
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _QuerySuggestedCard(
                card: cards[i],
                added: _addedCards.contains(i),
                onAdd: () => _addCard(i),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _actionBar() {
    final hasResult = _copyText != null;
    final record = _record;
    final busy = _loading || _saving;
    return Row(
      children: [
        FButton(
          size: FButtonSizeVariant.sm,
          variant: FButtonVariant.outline,
          mainAxisSize: MainAxisSize.min,
          prefix: Icon(_copied ? FIcons.check : FIcons.copy),
          onPress: hasResult ? _copy : null,
          child: Text(_copied ? '已复制' : '复制'),
        ),
        const SizedBox(width: 8),
        FButton(
          size: FButtonSizeVariant.sm,
          variant: _wholeAdded
              ? FButtonVariant.outline
              : FButtonVariant.primary,
          mainAxisSize: MainAxisSize.min,
          prefix: Icon(_wholeAdded ? FIcons.check : FIcons.bookPlus),
          onPress: (record == null || _wholeAdded) ? null : _addWhole,
          child: Text(_wholeAdded ? '已加入' : '整条加入卡片'),
        ),
        if (widget.onOpenInQuery != null) ...[
          const SizedBox(width: 8),
          FButton(
            size: FButtonSizeVariant.sm,
            variant: FButtonVariant.outline,
            mainAxisSize: MainAxisSize.min,
            prefix: const Icon(FIcons.search),
            onPress: (_question.isEmpty || busy) ? null : _openInMain,
            child: const Text('在主窗口查看'),
          ),
        ],
      ],
    );
  }
}

/// Small text tag (mode name, source).
class _QueryPill extends StatelessWidget {
  const _QueryPill({required this.label, required this.fg, required this.bg});

  final String label;
  final Color fg;
  final Color bg;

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
        style: context.theme.typography.xs.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// One numbered 助记 line.
class _QueryMnemonicRow extends StatelessWidget {
  const _QueryMnemonicRow({required this.index, required this.item});

  final int index;
  final AiQueryMnemonic item;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final fromMomo = item.source == 'momo';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 22),
          child: Text(
            '$index.',
            softWrap: false,
            style: typo.sm.copyWith(color: lx.textMuted, height: 1.6),
          ),
        ),
        _QueryPill(
          label: fromMomo ? '墨墨' : 'AI',
          fg: fromMomo ? lx.accent : lx.textMuted,
          bg: fromMomo ? lx.accentSoft : lx.surfaceMuted,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            item.text,
            style: typo.sm.copyWith(color: lx.text, height: 1.6),
          ),
        ),
      ],
    );
  }
}

/// One suggested card: question, answer and 加入卡片.
class _QuerySuggestedCard extends StatelessWidget {
  const _QuerySuggestedCard({
    required this.card,
    required this.added,
    required this.onAdd,
  });

  final AiQueryCard card;
  final bool added;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final typing = card.typingAnswer?.trim() ?? '';
    return LxCard(
      muted: true,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: _QueryPill(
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
                  style: typo.sm.copyWith(
                    color: lx.text,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                  ),
                ),
              ),
              // The English side: the question, else the typed or model answer.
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
            style: typo.sm.copyWith(color: lx.textMuted, height: 1.6),
          ),
          if (typing.isNotEmpty)
            Text('拼写答案：$typing', style: typo.xs.copyWith(color: lx.textSubtle)),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: added
                ? FButton(
                    size: FButtonSizeVariant.sm,
                    variant: FButtonVariant.secondary,
                    mainAxisSize: MainAxisSize.min,
                    prefix: const Icon(FIcons.check, size: 14),
                    onPress: null,
                    child: const Text('已加入'),
                  )
                : FButton(
                    size: FButtonSizeVariant.sm,
                    mainAxisSize: MainAxisSize.min,
                    prefix: const Icon(FIcons.plus, size: 14),
                    onPress: onAdd,
                    child: const Text('加入卡片'),
                  ),
          ),
        ],
      ),
    );
  }
}
