import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/ai_streaming.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/ui/word_hover_popup.dart';

part 'ai_query_cards.dart';
part 'ai_query_history.dart';
part 'ai_query_templates.dart';

/// Mode name of a record saved from the dictionary alone (no AI answer).
const String _dictOnlyModeName = '查词';

/// Whether the AI is set up: an API key, or a local Ollama-style endpoint.
bool _aiReady(AppSettings s) {
  if (s.aiApiKey.trim().isNotEmpty) return true;
  final url = s.aiBaseUrl;
  return url.contains('localhost') || url.contains('127.0.0.1');
}

/// A record made from the dictionary alone: the word's card back as answer.
/// The answer must match the dictionary text, so older AI 查词 records that
/// have no cards or 助记 still show their AI answer.
bool _isDictOnly(AiQueryRecord r) {
  if (r.modeId != 'word' ||
      r.modeName != _dictOnlyModeName ||
      r.cards.isNotEmpty ||
      r.mnemonics.isNotEmpty) {
    return false;
  }
  final hit = dictionaryIfReady()?.lookup(r.question);
  return hit != null && r.answer.trim() == dictCardBack(hit).trim();
}

/// 助记 as plain text for copying / saving: '' when there are none, else
/// '【助记】' followed by numbered lines.
String _mnemonicsText(List<AiQueryMnemonic> items) {
  if (items.isEmpty) return '';
  final lines = [
    for (var i = 0; i < items.length; i++) '${i + 1}. ${items[i].text}',
  ];
  return '【助记】\n${lines.join('\n')}';
}

/// Text style helper: the forui body style with explicit size and color.
TextStyle _aqText(
  BuildContext context, {
  required double size,
  required Color color,
  FontWeight weight = FontWeight.w400,
  double? height,
}) {
  return context.theme.typography.sm.copyWith(
    fontSize: size,
    color: color,
    fontWeight: weight,
    height: height,
  );
}

/// `MM-dd HH:mm` in local time, or an empty string when unparseable.
String _formatTime(String iso) {
  final dt = DateTime.tryParse(iso)?.toLocal();
  if (dt == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

/// Display name of the type [modeId] (the AI's choice); 自由问 if unknown.
String _modeNameFor(List<AiQueryMode> modes, String modeId) {
  for (final m in modes) {
    if (m.id == modeId) return m.name;
  }
  return '自由问';
}

/// Source label for saved cards: the question, trimmed to 60 characters.
String _sourceLabelFor(String question) {
  final q = question.trim();
  return q.length > 60 ? q.substring(0, 60) : q;
}

class AiQueryPage extends StatefulWidget {
  final AppController controller;

  const AiQueryPage({super.key, required this.controller});

  @override
  State<AiQueryPage> createState() => _AiQueryPageState();
}

class _AiQueryPageState extends State<AiQueryPage> {
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final GlobalKey _resultKey = GlobalKey();
  final ScrollController _mainScroll = ScrollController();

  List<AiQueryRecord> _history = const [];
  AiQueryRecord? _current;
  bool _loading = false;

  /// Dictionary hit for the query in flight; shown above the loading card.
  DictLookup? _pendingDict;

  /// Question of the query in flight.
  String _pendingQuestion = '';

  /// Live answer and cards of the query in flight.
  final ValueNotifier<AiStreamUpdate?> _stream = ValueNotifier(null);

  /// Cancels the query in flight (stop button, or leaving the page).
  AiCancelToken? _cancel;

  /// Refreshes the history sheet while it is open.
  VoidCallback? _sheetRefresh;

  /// Last [AppController.queriesRevision] seen; a change means records were
  /// saved outside this page (the popup), so the history is reloaded.
  late int _seenQueriesRevision;

  @override
  void initState() {
    super.initState();
    _seenQueriesRevision = widget.controller.queriesRevision;
    widget.controller.addListener(_onControllerChanged);
    _loadHistory();
    unawaited(_selectPendingRecord());
    // Load the dictionary now so the first query can show its card at once.
    preloadDictionary()
        .then((_) {
          if (mounted) setState(() {});
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _cancel?.cancel();
    _stream.dispose();
    _inputController.dispose();
    _inputFocus.dispose();
    _mainScroll.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    // 深入查询 from 划词翻译: fill the input (not sent) and focus it.
    final draft = widget.controller.queryDraft;
    if (draft != null) {
      widget.controller.consumeQueryDraft();
      _inputController.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _inputFocus.requestFocus();
      });
    }
    if (widget.controller.queriesRevision != _seenQueriesRevision) {
      _seenQueriesRevision = widget.controller.queriesRevision;
      unawaited(_loadHistory());
    }
    if (widget.controller.pendingQueryRecordId != null) {
      unawaited(_selectPendingRecord());
    }
    setState(() {});
  }

  /// 深入查询 from the popup: reloads the history, then shows the record the
  /// controller points at, as if it had been clicked in the history.
  Future<void> _selectPendingRecord() async {
    final id = widget.controller.pendingQueryRecordId;
    if (id == null) return;
    widget.controller.consumeQueryRecordId();
    final records = await _fetchHistory();
    if (!mounted) return;
    _setAll(() => _history = records);
    for (final record in records) {
      if (record.id == id) {
        _openRecord(record);
        return;
      }
    }
  }

  /// setState for the page plus the open history sheet, if any.
  void _setAll(VoidCallback fn) {
    setState(fn);
    _sheetRefresh?.call();
  }

  Future<List<AiQueryRecord>> _fetchHistory() =>
      widget.controller.repository.listAiQueries();

  Future<void> _loadHistory() async {
    final records = await _fetchHistory();
    if (!mounted) return;
    _setAll(() => _history = records);
  }

  /// Scrolls the main column so the top of the result card sits ~12 px below
  /// the viewport top. [animate] false jumps (used when a different record
  /// was just opened); true animates (used after a new query).
  ///
  /// Not `Scrollable.ensureVisible(alignment: ...)`: for a card taller than the
  /// viewport it pushes the card's top past the edge, hiding the question.
  void _scrollToResult({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _resultKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      if (!_mainScroll.hasClients) return;
      final ro = ctx.findRenderObject();
      if (ro == null) return;
      final viewport = RenderAbstractViewport.of(ro);
      final position = _mainScroll.position;
      final target = (viewport.getOffsetToReveal(ro, 0.0).offset - 12)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      if (animate) {
        _mainScroll.animateTo(
          target,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      } else {
        _mainScroll.jumpTo(target);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Query
  // ---------------------------------------------------------------------------

  /// 助记 for a word lookup: the user's own 墨墨 notes first (when 墨墨 is
  /// configured; capped at 8 s, any error ignored), then the AI ones, with
  /// duplicates by text removed.
  Future<List<AiQueryMnemonic>> _buildMnemonics(
    AppSettings settings,
    AiQueryResult result,
  ) async {
    final out = <AiQueryMnemonic>[];
    final seen = <String>{};
    void add(String text, String source) {
      final t = text.trim();
      if (t.isEmpty || !seen.add(t)) return;
      out.add(AiQueryMnemonic(text: t, source: source));
    }

    if (settings.maimemoConfigured &&
        result.modeId == 'word' &&
        result.headword.isNotEmpty) {
      try {
        final notes = await widget.controller.maimemoClient
            .getMyNotes(settings, result.headword)
            .timeout(const Duration(seconds: 8));
        for (final note in notes) {
          add(note, 'momo');
        }
      } catch (_) {
        // 墨墨 is optional: failures fall back to the AI mnemonics silently.
      }
    }
    for (final text in result.mnemonics) {
      add(text, 'ai');
    }
    return out;
  }

  Future<void> _submit() async {
    final question = _inputController.text.trim();
    if (question.isEmpty) {
      showFToast(context: context, title: const Text('请先输入要查询的内容'));
      return;
    }
    if (_loading) return;

    final settings = widget.controller.settings;
    // The dictionary answers first (offline, instant); the AI runs after its
    // card is on screen.
    final dict = _lookupDict(question);
    final cancel = AiCancelToken();
    _cancel = cancel;
    _stream.value = null;
    setState(() {
      _loading = true;
      _pendingDict = dict;
      _pendingQuestion = question;
    });

    final result = await widget.controller.aiClient.query(
      settings: settings,
      modes: settings.aiQueryModes,
      question: question,
      onUpdate: (update) {
        if (mounted && identical(_cancel, cancel)) _stream.value = update;
      },
      cancel: cancel,
    );
    if (!mounted) return;
    // Stopped by the user or the page was replaced: _stopQuery already reset
    // the loading state, and a cancelled call must not be saved.
    if (cancel.isCancelled) return;
    _cancel = null;

    if (result == null && dict != null) {
      // The dictionary still has the word: keep it as a record. Only a failed
      // AI call is reported; an unconfigured AI shows a hint in the card.
      await _finishQuery(_dictOnlyRecord(question, dict));
      if (!mounted) return;
      if (_aiReady(settings)) {
        showFToast(context: context, title: const Text('AI 补充失败，已显示词典释义'));
      }
      return;
    }

    if (result == null) {
      setState(() {
        _loading = false;
        _pendingDict = null;
      });
      showFToast(
        context: context,
        title: const Text('AI 查询失败'),
        description: const Text('请检查 AI 配置或网络'),
        suffixBuilder: (ctx, entry) => FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          variant: FButtonVariant.ghost,
          onPress: () {
            entry.dismiss();
            widget.controller.setTab(LxTabs.settings);
          },
          child: const Text('去设置'),
        ),
      );
      return;
    }

    final mnemonics = await _buildMnemonics(settings, result);
    if (!mounted) return;

    final now = DateTime.now();
    await _finishQuery(
      AiQueryRecord(
        id: now.microsecondsSinceEpoch,
        modeId: result.modeId,
        modeName: _modeNameFor(settings.aiQueryModes, result.modeId),
        question: question,
        answer: result.answer,
        cards: result.cards,
        mnemonics: mnemonics,
        createdAt: now.toIso8601String(),
      ),
    );
  }

  /// The user pressed 停止: drops the stream and leaves the loading state.
  void _stopQuery() {
    _cancel?.cancel();
    _cancel = null;
    _stream.value = null;
    setState(() {
      _loading = false;
      _pendingDict = null;
    });
  }

  /// Dictionary hit for [question], or null when it is not an English term,
  /// not in the dictionary, or the dictionary is still loading.
  DictLookup? _lookupDict(String question) {
    if (!OfflineDictionary.looksLikeEnglishTerm(question)) return null;
    return dictionaryIfReady()?.lookup(question);
  }

  AiQueryRecord _dictOnlyRecord(String question, DictLookup dict) {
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

  /// Saves [record], makes it the shown record and leaves the loading state.
  Future<void> _finishQuery(AiQueryRecord record) async {
    final saved = await widget.controller.repository.saveAiQuery(record);
    final records = await _fetchHistory();
    if (!mounted) return;
    _setAll(() {
      _loading = false;
      _pendingDict = null;
      _current = saved;
      _history = records;
    });
    _scrollToResult(animate: true);
  }

  void _openRecord(AiQueryRecord record) {
    _setAll(() => _current = record);
    _scrollToResult(animate: false);
  }

  Future<void> _deleteRecord(int id) async {
    await widget.controller.repository.deleteAiQuery(id);
    final records = await _fetchHistory();
    if (!mounted) return;
    _setAll(() {
      _history = records;
      if (_current?.id == id) _current = null;
    });
  }

  Future<void> _confirmClear() async {
    final count = _history.length;
    final confirmed = await showLxSheet<bool>(
      context,
      title: '清空历史记录',
      builder: (sheetContext) => _ConfirmClearBody(count: count),
    );
    if (confirmed != true || !mounted) return;
    await widget.controller.repository.clearAiQueries();
    if (!mounted) return;
    _setAll(() {
      _history = const [];
      _current = null;
    });
  }

  void _copyAnswer(String text) {
    Clipboard.setData(ClipboardData(text: text));
    showFToast(context: context, title: const Text('已复制'));
  }

  // ---------------------------------------------------------------------------
  // Save as cards
  // ---------------------------------------------------------------------------

  /// Saves the Q&A as a single card.
  Future<void> _addWhole(AiQueryRecord record) async {
    if (record.wholeAdded) return;
    // A dictionary-only record is a vocabulary card: front is the headword.
    var front = '【${record.modeName}】${record.question}';
    if (_isDictOnly(record)) {
      final hit = _lookupDict(record.question);
      front = hit?.entry.word ?? record.question.trim();
    }
    final category = defaultCategoryForAiQueryMode(record.modeId);
    final draft = WordCardDraft(
      front: front,
      back: [
        record.answer,
        _mnemonicsText(record.mnemonics),
      ].where((part) => part.isNotEmpty).join('\n\n'),
      source: 'query',
      sourceLabel: _sourceLabelFor(record.question),
      category: category,
      kind: inferCardKindFrom(
        source: 'query',
        category: category,
        front: front,
      ),
      tags: ['AI查询', record.modeName],
      originalText: record.question,
      originApp: 'LingoX',
      originTitle: 'AI查询',
      originContext: record.question,
    );
    if (await addWordCard(widget.controller.repository, draft) ==
        WordCardAddResult.exists) {
      await _persistRecord(record.copyWith(wholeAdded: true));
      if (!mounted) return;
      showFToast(context: context, title: const Text('卡片已存在'));
      return;
    }
    widget.controller.notifyCardsChanged();
    await _persistRecord(record.copyWith(wholeAdded: true));
    if (!mounted) return;
    showFToast(context: context, title: const Text('已加入卡片整理'));
  }

  /// Saves the given suggested cards (index -> final front/back).
  Future<void> _addSuggestedCards(
    AiQueryRecord record,
    Map<int, _CardDraft> drafts,
  ) async {
    final repo = widget.controller.repository;
    final added = [...record.addedCardIndexes];
    var newCount = 0;
    var skipped = 0;
    for (final entry in drafts.entries) {
      if (added.contains(entry.key)) continue;
      final card = record.cards[entry.key];
      final draft = WordCardDraft(
        front: entry.value.front,
        back: entry.value.back,
        source: 'query',
        sourceLabel: _sourceLabelFor(record.question),
        category: card.category,
        typingAnswer: card.typingAnswer,
        kind: inferCardKindFrom(
          source: 'query',
          category: card.category,
          front: entry.value.front,
        ),
        tags: ['AI查询', record.modeName, card.category.name],
        originalText: record.question,
        originApp: 'LingoX',
        originTitle: 'AI查询',
        originContext: record.question,
      );
      if (await addWordCard(repo, draft) == WordCardAddResult.added) {
        newCount++;
      } else {
        skipped++;
      }
      added.add(entry.key);
    }
    widget.controller.notifyCardsChanged();
    await _persistRecord(record.copyWith(addedCardIndexes: added));
    if (!mounted) return;
    final String title;
    if (newCount == 0) {
      title = skipped == 1 ? '卡片已存在' : '这些卡片都已存在';
    } else if (skipped > 0) {
      title = '已加入 $newCount 张卡片，跳过 $skipped 张已存在的';
    } else {
      title = newCount == 1 ? '已加入卡片整理' : '已加入 $newCount 张卡片';
    }
    showFToast(
      context: context,
      title: Text(title),
      description: const Text('可在「卡片整理」中统一管理'),
    );
  }

  Future<void> _addCard(AiQueryRecord record, int index) {
    final card = record.cards[index];
    return _addSuggestedCards(record, {
      index: _CardDraft(card.question, card.answer),
    });
  }

  Future<void> _editAndAddCard(AiQueryRecord record, int index) async {
    final card = record.cards[index];
    final draft = await showLxSheet<_CardDraft>(
      context,
      title: '编辑后加入',
      builder: (_) => _CardEditorBody(
        initialFront: card.question,
        initialBack: card.answer,
      ),
    );
    if (draft == null || !mounted) return;
    await _addSuggestedCards(record, {index: draft});
  }

  Future<void> _addAllCards(AiQueryRecord record) {
    final drafts = <int, _CardDraft>{};
    for (var i = 0; i < record.cards.length; i++) {
      if (record.addedCardIndexes.contains(i)) continue;
      final card = record.cards[i];
      drafts[i] = _CardDraft(card.question, card.answer);
    }
    if (drafts.isEmpty) return Future.value();
    return _addSuggestedCards(record, drafts);
  }

  /// Writes [updated] to storage and refreshes the current record and history.
  Future<void> _persistRecord(AiQueryRecord updated) async {
    final saved = await widget.controller.repository.saveAiQuery(updated);
    if (!mounted) return;
    _setAll(() {
      if (_current?.id == saved.id) _current = saved;
      _history = [for (final r in _history) r.id == saved.id ? saved : r];
    });
  }

  // ---------------------------------------------------------------------------
  // Sheets
  // ---------------------------------------------------------------------------

  Future<void> _openHistorySheet() async {
    await showLxSheet<void>(
      context,
      title: '历史记录',
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          _sheetRefresh = () {
            if (ctx.mounted) setSheetState(() {});
          };
          return _HistoryPanel(
            records: _history,
            currentId: _current?.id,
            shrink: true,
            onOpen: (record) {
              _sheetRefresh = null;
              Navigator.of(sheetContext).maybePop();
              _openRecord(record);
            },
            onDelete: _deleteRecord,
            onClear: _confirmClear,
          );
        },
      ),
    );
    _sheetRefresh = null;
  }

  Future<void> _openTemplates() {
    return showLxSheet<void>(
      context,
      title: '提示词模板',
      builder: (_) => _TemplateManager(controller: widget.controller),
    );
  }

  // ---------------------------------------------------------------------------
  // Layout
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;

    final header = LxPageHeader(
      title: 'AI查询',
      subtitle: '查词义 · 问语法 · 纠错误',
      actions: [
        if (compact)
          LxIconAction(
            icon: FIcons.history,
            tooltip: '历史记录',
            badge: _history.isEmpty ? null : '${_history.length}',
            onPress: _openHistorySheet,
          ),
        LxIconAction(
          icon: FIcons.slidersHorizontal,
          tooltip: '提示词模板',
          onPress: _openTemplates,
        ),
      ],
    );

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Expanded(
            child: SingleChildScrollView(
              controller: _mainScroll,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: RepaintBoundary(
                child: _buildMainColumn(context, compact: true),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: SingleChildScrollView(
                        controller: _mainScroll,
                        padding: const EdgeInsets.only(bottom: 4),
                        child: RepaintBoundary(
                          child: _buildMainColumn(context, compact: false),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                SizedBox(width: 320, child: _buildHistoryPane(context)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMainColumn(BuildContext context, {required bool compact}) {
    final current = _current;
    return WordPopupAddScope(
      onAddWord: (word) => addWordFromPopup(
        context,
        widget.controller,
        word,
        sourceLabel: 'AI查询',
      ),
      inCards: (word) => wordPopupInCards(widget.controller, word),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _QueryInputCard(
            controller: _inputController,
            focusNode: _inputFocus,
            compact: compact,
            loading: _loading,
            onSubmit: _submit,
          ),
          if (_loading) ...[
            const SizedBox(height: 12),
            if (_pendingDict != null) ...[
              _DictCard(
                lookup: _pendingDict!,
                detailOrder: widget.controller.settings.wordDetailOrder,
                hiddenBlocks: widget.controller.settings.wordDetailHiddenBlocks,
              ),
              const SizedBox(height: 12),
            ],
            _StreamingQueryCard(
              question: _pendingQuestion,
              stream: _stream,
              onStop: _stopQuery,
            ),
          ],
          const SizedBox(height: 12),
          if (current == null)
            const LxCard(
              child: LxEmptyState(
                icon: FIcons.textSearch,
                title: '有什么想问的？',
                message: '直接输入你的问题，AI 会判断是查词、语法还是纠错并作答。答案里的要点可以一键加入卡片。',
              ),
            )
          else
            KeyedSubtree(
              key: _resultKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _DictForQuestion(
                    question: current.question,
                    detailOrder: widget.controller.settings.wordDetailOrder,
                    hiddenBlocks:
                        widget.controller.settings.wordDetailHiddenBlocks,
                  ),
                  _ResultCard(
                    record: current,
                    dictOnly: _isDictOnly(current),
                    aiHint:
                        _isDictOnly(current) &&
                        !_aiReady(widget.controller.settings),
                    onCopy: () => _copyAnswer(
                      [
                        current.answer,
                        _mnemonicsText(current.mnemonics),
                      ].where((part) => part.isNotEmpty).join('\n\n'),
                    ),
                    onAddWhole: () => _addWhole(current),
                    onAddCard: (i) => _addCard(current, i),
                    onEditCard: (i) => _editAndAddCard(current, i),
                    onAddAll: () => _addAllCards(current),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHistoryPane(BuildContext context) {
    return LxCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LxSectionTitle('历史记录'),
          Expanded(
            child: _HistoryPanel(
              records: _history,
              currentId: _current?.id,
              shrink: false,
              onOpen: _openRecord,
              onDelete: _deleteRecord,
              onClear: _confirmClear,
            ),
          ),
        ],
      ),
    );
  }
}
