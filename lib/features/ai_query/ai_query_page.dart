import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';

part 'ai_query_cards.dart';
part 'ai_query_history.dart';
part 'ai_query_templates.dart';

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
  final GlobalKey _resultKey = GlobalKey();

  List<AiQueryRecord> _history = const [];
  AiQueryRecord? _current;
  bool _loading = false;

  /// Refreshes the history sheet while it is open.
  VoidCallback? _sheetRefresh;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _loadHistory();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _inputController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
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

  void _scrollToResult() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _resultKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.04,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Query
  // ---------------------------------------------------------------------------

  Future<void> _submit() async {
    final question = _inputController.text.trim();
    if (question.isEmpty) {
      showFToast(context: context, title: const Text('请先输入要查询的内容'));
      return;
    }
    if (_loading) return;

    final settings = widget.controller.settings;
    setState(() => _loading = true);
    final result = await widget.controller.aiClient.query(
      settings: settings,
      modes: settings.aiQueryModes,
      question: question,
    );
    if (!mounted) return;

    if (result == null) {
      setState(() => _loading = false);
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

    final now = DateTime.now();
    final record = AiQueryRecord(
      id: now.microsecondsSinceEpoch,
      modeId: result.modeId,
      modeName: _modeNameFor(settings.aiQueryModes, result.modeId),
      question: question,
      answer: result.answer,
      cards: result.cards,
      createdAt: now.toIso8601String(),
    );
    final saved = await widget.controller.repository.saveAiQuery(record);
    final records = await _fetchHistory();
    if (!mounted) return;
    _setAll(() {
      _loading = false;
      _current = saved;
      _history = records;
    });
    _scrollToResult();
  }

  void _openRecord(AiQueryRecord record) {
    _setAll(() => _current = record);
    _scrollToResult();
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
    await widget.controller.repository.addStudyCard(
      source: 'query',
      sourceLabel: _sourceLabelFor(record.question),
      category: defaultCategoryForAiQueryMode(record.modeId),
      front: '【${record.modeName}】${record.question}',
      back: record.answer,
      originalText: record.question,
      tags: ['AI查询', record.modeName],
    );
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
    for (final entry in drafts.entries) {
      if (added.contains(entry.key)) continue;
      final card = record.cards[entry.key];
      await repo.addStudyCard(
        source: 'query',
        sourceLabel: _sourceLabelFor(record.question),
        category: card.category,
        front: entry.value.front,
        back: entry.value.back,
        typingAnswer: card.typingAnswer,
        originalText: record.question,
        tags: ['AI查询', record.modeName, card.category.name],
      );
      added.add(entry.key);
    }
    widget.controller.notifyCardsChanged();
    await _persistRecord(record.copyWith(addedCardIndexes: added));
    if (!mounted) return;
    final count = drafts.length;
    showFToast(
      context: context,
      title: Text(count == 1 ? '已加入卡片整理' : '已加入 $count 张卡片'),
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
      builder: (_) =>
          _CardEditorBody(initialFront: card.question, initialBack: card.answer),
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
      _history = [
        for (final r in _history) r.id == saved.id ? saved : r,
      ];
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
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: _buildMainColumn(context, compact: true),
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
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _buildMainColumn(context, compact: false),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _QueryInputCard(
          controller: _inputController,
          compact: compact,
          loading: _loading,
          onSubmit: _submit,
        ),
        if (_loading) ...[
          const SizedBox(height: 12),
          const _LoadingCard(),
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
            child: _ResultCard(
              record: current,
              onCopy: () => _copyAnswer(current.answer),
              onAddWhole: () => _addWhole(current),
              onAddCard: (i) => _addCard(current, i),
              onEditCard: (i) => _editAndAddCard(current, i),
              onAddAll: () => _addAllCards(current),
            ),
          ),
      ],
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
