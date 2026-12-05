import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_sync_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';

const _sourceOptions = <(String, String)>[
  ('all', '全部来源'),
  ('chat', 'AI对话'),
  ('translation', '翻译练习'),
  ('query', 'AI查询'),
  ('manual', '手动'),
];

const _syncOptions = <(String, String)>[
  ('all', '全部状态'),
  ('pending', '待同步'),
  ('synced', '已同步'),
  ('dirty', '待更新'),
];

class CardsPage extends StatefulWidget {
  final AppController controller;

  const CardsPage({super.key, required this.controller});

  @override
  State<CardsPage> createState() => _CardsPageState();
}

class _CardsPageState extends State<CardsPage> {
  final TextEditingController _searchCtrl = TextEditingController();

  List<StudyCard> _cards = [];
  String _sourceFilter =
      'all'; // 'all' | 'chat' | 'translation' | 'query' | 'manual'
  String _syncFilter = 'all'; // 'all' | 'pending' | 'synced' | 'dirty'
  bool _loading = true;

  // Anki sync state (desktop only).
  int _pendingDeletions = 0;
  bool _syncing = false;
  String? _syncStage;
  int _syncDone = 0;
  int _syncTotal = 0;
  int _lastDataVersion = 0;
  int _lastCardsVersion = 0;

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    _lastCardsVersion = widget.controller.cardsVersion;
    widget.controller.addListener(_onControllerChanged);
    _loadCards();
  }

  void _onControllerChanged() {
    final v = widget.controller.dataVersion;
    final cv = widget.controller.cardsVersion;
    if (v != _lastDataVersion || cv != _lastCardsVersion) {
      _lastDataVersion = v;
      _lastCardsVersion = cv;
      _loadCards();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCards() async {
    final repo = widget.controller.repository;
    final list = await repo.listStudyCards();
    final tombstones = await repo.listPendingAnkiDeletions();
    if (!mounted) return;
    setState(() {
      _cards = list;
      _pendingDeletions = tombstones.length;
      _loading = false;
    });
  }

  int get _notSyncedCount =>
      _cards.where((c) => c.ankiSyncStatus != 'synced').length;

  Future<void> _syncToAnki() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _syncStage = null;
    });

    AnkiSyncReport? report;
    String? error;
    try {
      report = await widget.controller.ankiSync.sync(
        widget.controller.settings,
        onProgress: (stage, done, total) {
          if (!mounted) return;
          setState(() {
            _syncStage = stage;
            _syncDone = done;
            _syncTotal = total;
          });
        },
      );
    } on AnkiConnectException catch (e) {
      error = e.message;
    } catch (e) {
      error = '同步失败：$e';
    }

    if (!mounted) return;
    setState(() => _syncing = false);
    await _loadCards();
    if (!mounted) return;

    if (report == null) {
      _showSyncError(error ?? '同步失败');
    } else if (report.ok) {
      showFToast(
        context: context,
        icon: const Icon(FIcons.check),
        title: const Text('已同步到 Anki'),
        description: Text(report.summary),
      );
    } else {
      // The results sheet already shows the summary and each failure.
      _showSyncResults(report);
    }
  }

  void _showSyncError(String message) {
    showFToast(
      context: context,
      variant: FToastVariant.destructive,
      title: const Text('无法同步到 Anki'),
      description: Text(message),
      suffixBuilder: (toastContext, entry) => FButton(
        size: FButtonSizeVariant.xs,
        variant: FButtonVariant.outline,
        mainAxisSize: MainAxisSize.min,
        onPress: () {
          entry.dismiss();
          widget.controller.setTab(LxTabs.settings);
        },
        child: const Text('去设置'),
      ),
    );
  }

  Future<void> _showSyncResults(AnkiSyncReport report) {
    return showLxSheet<void>(
      context,
      title: '同步结果',
      builder: (sheetContext) {
        final lx = LxColors.of(sheetContext);
        final typography = sheetContext.theme.typography;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              report.summary,
              style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
            ),
            const SizedBox(height: 12),
            for (final failure in report.failures) ...[
              LxCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      failure.card,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: typography.sm.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                        color: lx.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      failure.error,
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        height: 1.5,
                        color: lx.danger,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ],
        );
      },
    );
  }

  /// Returns true to delete from Anki too, false to keep the note, null to cancel.
  Future<bool?> _confirmDelete(StudyCard card) {
    return showLxSheet<bool>(
      context,
      title: '删除卡片',
      builder: (sheetContext) {
        final lx = LxColors.of(sheetContext);
        final typography = sheetContext.theme.typography;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              card.front,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: typography.sm.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.4,
                color: lx.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Anki #${card.ankiNoteId}',
              style: typography.xs.copyWith(color: lx.textSubtle),
            ),
            const SizedBox(height: 16),
            FButton(
              onPress: () => Navigator.of(sheetContext).pop(true),
              child: const Text('同时从 Anki 删除'),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 12),
              child: Text(
                '下次同步时生效',
                textAlign: TextAlign.center,
                style: typography.xs.copyWith(color: lx.textSubtle),
              ),
            ),
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(sheetContext).pop(false),
              child: const Text('仅删除 LingoX 中的卡片'),
            ),
            const SizedBox(height: 8),
            FButton(
              variant: FButtonVariant.ghost,
              onPress: () => Navigator.of(sheetContext).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );
  }

  List<StudyCard> get _filteredCards {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _cards.where((c) {
      if (_sourceFilter != 'all' && c.source != _sourceFilter) return false;
      if (_syncFilter != 'all' && c.ankiSyncStatus != _syncFilter) return false;
      if (q.isEmpty) return true;
      return c.front.toLowerCase().contains(q) ||
          c.back.toLowerCase().contains(q) ||
          c.originalText.toLowerCase().contains(q) ||
          c.suggestionText.toLowerCase().contains(q) ||
          (c.ankiNoteId?.toString().contains(q) ?? false);
    }).toList();
  }

  Future<void> _copyAnkiTsv() async {
    final rows = _filteredCards;
    if (rows.isEmpty) {
      showFToast(context: context, title: const Text('当前没有可导出的卡片'));
      return;
    }
    String clean(String s) => s.replaceAll('\t', ' ').replaceAll('\n', '<br>');
    final tsv = rows
        .map((c) => '${clean(c.front)}\t${clean(c.back)}\t${c.tags.join(' ')}')
        .join('\n');
    await Clipboard.setData(ClipboardData(text: tsv));
    if (!mounted) return;
    showFToast(
      context: context,
      title: Text('已复制 ${rows.length} 张卡片（Anki TSV 格式）'),
      description: const Text('可直接粘贴到文件并导入 Anki'),
    );
  }

  Future<void> _showCardEditor({StudyCard? existing}) async {
    final isNew = existing == null;
    final frontCtrl = TextEditingController(text: existing?.front ?? '');
    final backCtrl = TextEditingController(text: existing?.back ?? '');
    final typingCtrl = TextEditingController(
      text: existing?.typingAnswer ?? '',
    );
    final origCtrl = TextEditingController(text: existing?.originalText ?? '');
    final sugCtrl = TextEditingController(text: existing?.suggestionText ?? '');
    final tagsCtrl = TextEditingController(
      text: existing?.tags.join(', ') ?? 'LingoX',
    );
    final ankiIdCtrl = TextEditingController(
      text: existing?.ankiNoteId?.toString() ?? '',
    );
    var category = existing?.category ?? WritingIssueCategory.grammar;

    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => StatefulBuilder(
        builder: (context, setDialogState) => FDialog(
          style: style,
          animation: animation,
          title: Text(isNew ? '新建问答卡片' : '编辑问答卡片'),
          body: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('问题分类', style: context.theme.typography.xs),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final cat in WritingIssueCategory.values)
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: category == cat
                            ? FButtonVariant.primary
                            : FButtonVariant.outline,
                        onPress: () => setDialogState(() => category = cat),
                        child: Text(cat.labelZh),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                FTextField.multiline(
                  control: FTextFieldControl.managed(controller: frontCtrl),
                  label: const Text('正面（问题 Front）'),
                  minLines: 2,
                  maxLines: 3,
                ),
                const SizedBox(height: 8),
                FTextField.multiline(
                  control: FTextFieldControl.managed(controller: backCtrl),
                  label: const Text('背面（答案与解析 Back）'),
                  minLines: 2,
                  maxLines: 4,
                ),
                const SizedBox(height: 8),
                FTextField(
                  control: FTextFieldControl.managed(controller: typingCtrl),
                  label: const Text('拼写答案（可选 {{type:}}）'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FTextField(
                        control: FTextFieldControl.managed(
                          controller: origCtrl,
                        ),
                        label: const Text('原表达'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FTextField(
                        control: FTextFieldControl.managed(controller: sugCtrl),
                        label: const Text('建议表达'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                FTextField(
                  control: FTextFieldControl.managed(controller: tagsCtrl),
                  label: const Text('标签（逗号分隔）'),
                ),
                const SizedBox(height: 8),
                FTextField(
                  control: FTextFieldControl.managed(controller: ankiIdCtrl),
                  label: const Text('预留 Anki Note ID（同步后回填）'),
                  hint: '例如：1712345678901（未同步留空）',
                  keyboardType: TextInputType.number,
                ),
              ],
            ),
          ),
          actions: [
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FButton(
              onPress: () async {
                final front = frontCtrl.text.trim();
                final back = backCtrl.text.trim();
                if (front.isEmpty || back.isEmpty) return;

                final tags = tagsCtrl.text
                    .split(RegExp(r'[,，\s]+'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                final typing = typingCtrl.text.trim();
                final parsedAnkiId = int.tryParse(ankiIdCtrl.text.trim());

                if (isNew) {
                  await widget.controller.repository.addStudyCard(
                    source: 'manual',
                    sourceLabel: '手动创建',
                    category: category,
                    front: front,
                    back: back,
                    typingAnswer: typing.isEmpty ? null : typing,
                    originalText: origCtrl.text.trim(),
                    suggestionText: sugCtrl.text.trim(),
                    tags: tags,
                    ankiNoteId: parsedAnkiId,
                  );
                } else {
                  await widget.controller.repository.updateStudyCard(
                    existing.copyWith(
                      category: category,
                      front: front,
                      back: back,
                      typingAnswer: typing.isEmpty ? null : typing,
                      clearTypingAnswer: typing.isEmpty,
                      originalText: origCtrl.text.trim(),
                      suggestionText: sugCtrl.text.trim(),
                      tags: tags,
                      ankiNoteId: parsedAnkiId,
                      clearAnkiNoteId: parsedAnkiId == null,
                      ankiSyncStatus: parsedAnkiId == null
                          ? 'pending'
                          : (existing.ankiSyncStatus == 'synced'
                                ? 'dirty'
                                : existing.ankiSyncStatus),
                    ),
                  );
                }
                if (context.mounted) Navigator.of(context).pop();
                await _loadCards();
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    frontCtrl.dispose();
    backCtrl.dispose();
    typingCtrl.dispose();
    origCtrl.dispose();
    sugCtrl.dispose();
    tagsCtrl.dispose();
    ankiIdCtrl.dispose();
  }

  String _sourceText(String source) => switch (source) {
    'chat' => 'AI对话',
    'translation' => '翻译练习',
    'query' => 'AI查询',
    _ => '手动',
  };

  int get _activeFilterCount =>
      (_sourceFilter != 'all' ? 1 : 0) + (_syncFilter != 'all' ? 1 : 0);

  int _sourceCount(String key) => key == 'all'
      ? _cards.length
      : _cards.where((c) => c.source == key).length;

  int _syncCount(String key) => key == 'all'
      ? _cards.length
      : _cards.where((c) => c.ankiSyncStatus == key).length;

  void _clearFilters() {
    setState(() {
      _sourceFilter = 'all';
      _syncFilter = 'all';
      _searchCtrl.clear();
    });
  }

  Future<void> _deleteCard(StudyCard card) async {
    var deleteInAnki = true;
    if (card.ankiNoteId != null && AnkiConnectClient.isSupportedPlatform) {
      final choice = await _confirmDelete(card);
      if (choice == null) return;
      deleteInAnki = choice;
    }
    await widget.controller.repository.deleteStudyCard(
      card.id,
      deleteInAnki: deleteInAnki,
    );
    await _loadCards();
  }

  Future<void> _openFilterSheet() {
    return showLxSheet<void>(
      context,
      title: '筛选',
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          void update(VoidCallback change) {
            setState(change);
            setSheetState(() {});
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LxSectionTitle('来源'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _filterChips(
                  _sourceOptions,
                  selected: _sourceFilter,
                  countOf: _sourceCount,
                  onPick: (v) => update(() => _sourceFilter = v),
                ),
              ),
              const SizedBox(height: 16),
              const LxSectionTitle('同步状态'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _filterChips(
                  _syncOptions,
                  selected: _syncFilter,
                  countOf: _syncCount,
                  onPick: (v) => update(() => _syncFilter = v),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FButton(
                  variant: FButtonVariant.ghost,
                  onPress: _activeFilterCount == 0
                      ? null
                      : () => update(() {
                          _sourceFilter = 'all';
                          _syncFilter = 'all';
                        }),
                  child: const Text('重置'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _filterChips(
    List<(String, String)> options, {
    required String selected,
    required int Function(String) countOf,
    required ValueChanged<String> onPick,
  }) => [
    for (final (value, label) in options)
      LxChip(
        label: label,
        count: countOf(value),
        selected: selected == value,
        onTap: () => onPick(value),
      ),
  ];

  Widget _buildSearchField() {
    return FTextField(
      control: FTextFieldControl.managed(
        controller: _searchCtrl,
        onChange: (_) => setState(() {}),
      ),
      hint: '搜索问题、答案或 Anki ID...',
      prefixBuilder: (context, style, variants) => FTextField.prefixIconBuilder(
        context,
        style,
        variants,
        const Icon(FIcons.search),
      ),
    );
  }

  String get _syncProgressText {
    final stage = _syncStage;
    if (stage == null) return '同步中…';
    return '同步中 · $stage $_syncDone/$_syncTotal';
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final anki = AnkiConnectClient.isSupportedPlatform;
    final pendingCount = _syncCount('pending');
    final tombstones = anki ? _pendingDeletions : 0;
    final syncBadge = _notSyncedCount + tombstones;

    final String subtitle;
    if (!anki) {
      subtitle = '共 ${_cards.length} 张 · 待同步 $pendingCount';
    } else if (_syncing) {
      subtitle = _syncProgressText;
    } else {
      // Same meaning as the 待同步 stat tile; edits and deletions listed apart.
      final dirtyCount = _syncCount('dirty');
      subtitle =
          '共 ${_cards.length} 张 · 待同步 $pendingCount'
          '${dirtyCount > 0 ? ' · 待更新 $dirtyCount' : ''}'
          '${tombstones > 0 ? ' · 待删除 $tombstones' : ''}';
    }

    final Widget? syncAction = !anki
        ? null
        : compact
        ? (_syncing
              ? const SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    ),
                  ),
                )
              : LxIconAction(
                  icon: FIcons.refreshCw,
                  tooltip: '同步到 Anki',
                  badge: syncBadge > 0 ? '$syncBadge' : null,
                  onPress: _syncToAnki,
                ))
        // Outline like its neighbours (a filled button reads visually larger
        // in this row); the accent icon keeps it findable.
        : FButton(
            variant: FButtonVariant.outline,
            mainAxisSize: MainAxisSize.min,
            prefix: _syncing
                ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
                : Icon(
                    FIcons.refreshCw,
                    size: 14,
                    color: LxColors.of(context).accent,
                  ),
            onPress: _syncing ? null : _syncToAnki,
            child: const Text('同步到 Anki'),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxPageHeader(
          title: '卡片整理',
          subtitle: subtitle,
          actions: compact
              ? [
                  ?syncAction,
                  LxIconAction(
                    icon: FIcons.copy,
                    tooltip: '复制 Anki TSV',
                    onPress: _copyAnkiTsv,
                  ),
                  LxIconAction(
                    icon: FIcons.plus,
                    tooltip: '新建卡片',
                    filled: true,
                    onPress: () => _showCardEditor(),
                  ),
                ]
              : [
                  FButton(
                    variant: FButtonVariant.outline,
                    mainAxisSize: MainAxisSize.min,
                    prefix: const Icon(FIcons.copy, size: 14),
                    onPress: _copyAnkiTsv,
                    child: const Text('复制 Anki TSV'),
                  ),
                  ?syncAction,
                  FButton(
                    variant: anki
                        ? FButtonVariant.outline
                        : FButtonVariant.primary,
                    mainAxisSize: MainAxisSize.min,
                    prefix: const Icon(FIcons.plus, size: 14),
                    onPress: () => _showCardEditor(),
                    child: const Text('新建卡片'),
                  ),
                ],
        ),
        Expanded(
          child: _loading
              ? const Center(child: FCircularProgress())
              : LayoutBuilder(
                  builder: (context, constraints) => _buildBody(
                    context,
                    compact: compact,
                    width: constraints.maxWidth,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required bool compact,
    required double width,
  }) {
    final pad = compact ? 16.0 : 28.0;
    final gap = compact ? 12.0 : 16.0;
    final columns = !compact && width >= 1100 ? 2 : 1;
    final visible = _filteredCards;

    final Widget list;
    if (_cards.isEmpty) {
      list = SliverFillRemaining(
        hasScrollBody: false,
        child: LxEmptyState(
          icon: FIcons.bookOpen,
          title: '还没有卡片',
          message: '在「AI对话」「翻译练习」或「AI查询」纠错后点击「收入卡片」，即可在此统一整理并同步到 Anki。',
          actionLabel: '新建卡片',
          onAction: () => _showCardEditor(),
        ),
      );
    } else if (visible.isEmpty) {
      list = SliverFillRemaining(
        hasScrollBody: false,
        child: LxEmptyState(
          icon: FIcons.searchX,
          title: '没有匹配的卡片',
          actionLabel: '清除筛选',
          onAction: _clearFilters,
        ),
      );
    } else {
      list = SliverPadding(
        padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
        sliver: SliverList.builder(
          itemCount: (visible.length + columns - 1) ~/ columns,
          itemBuilder: (context, row) => _buildGridRow(
            context,
            visible,
            start: row * columns,
            columns: columns,
            gap: gap,
            compact: compact,
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, gap),
              sliver: SliverToBoxAdapter(
                child: _buildToolbar(context, compact: compact),
              ),
            ),
            list,
          ],
        ),
      ),
    );
  }

  Widget _buildGridRow(
    BuildContext context,
    List<StudyCard> cards, {
    required int start,
    required int columns,
    required double gap,
    required bool compact,
  }) {
    final children = <Widget>[];
    for (var c = 0; c < columns; c++) {
      final index = start + c;
      if (c > 0) children.add(SizedBox(width: gap));
      children.add(
        Expanded(
          child: index < cards.length
              ? _buildCardItem(context, cards[index], compact: compact)
              : const SizedBox.shrink(),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: gap),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, {required bool compact}) {
    final lx = LxColors.of(context);
    final pendingCount = _syncCount('pending');
    final syncedCount = _syncCount('synced');
    final stats = LxStatRow(
      tiles: [
        LxStatTile(label: '总卡片', value: '${_cards.length}'),
        LxStatTile(
          label: '待同步',
          value: '$pendingCount',
          tone: pendingCount > 0 ? lx.warning : null,
        ),
        LxStatTile(label: '已同步', value: '$syncedCount', tone: lx.success),
      ],
    );

    if (compact) {
      final count = _activeFilterCount;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          stats,
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _buildSearchField()),
              const SizedBox(width: 8),
              LxIconAction(
                icon: FIcons.listFilter,
                tooltip: '筛选',
                active: count > 0,
                badge: count > 0 ? '$count' : null,
                onPress: _openFilterSheet,
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        stats,
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: 320, child: _buildSearchField()),
            LxChipBar(
              children: _filterChips(
                _sourceOptions,
                selected: _sourceFilter,
                countOf: _sourceCount,
                onPick: (v) => setState(() => _sourceFilter = v),
              ),
            ),
            Container(width: 1, height: 20, color: lx.border),
            LxChipBar(
              children: _filterChips(
                _syncOptions,
                selected: _syncFilter,
                countOf: _syncCount,
                onPick: (v) => setState(() => _syncFilter = v),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCardItem(
    BuildContext context,
    StudyCard card, {
    required bool compact,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;

    final (
      String syncLabel,
      Color syncFg,
      Color syncBg,
    ) = !AnkiConnectClient.isSupportedPlatform
        ? ('未同步 Anki', lx.warning, lx.warningSoft)
        : switch (card.ankiSyncStatus) {
            'synced' => (
              'Anki #${card.ankiNoteId ?? '-'}',
              lx.success,
              lx.successSoft,
            ),
            'dirty' => ('待更新', lx.warning, lx.warningSoft),
            _ => ('未同步', lx.textMuted, lx.surfaceMuted),
          };

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The card text can be selected and copied; the action row below
          // stays outside the selection.
          LxSelectable(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  card.category.labelZh,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typography.xs.copyWith(
                    color: lx.textSubtle,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  card.front,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typography.sm.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                    color: lx.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  card.back,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typography.sm.copyWith(
                    fontSize: 13,
                    height: 1.5,
                    color: lx.textMuted,
                  ),
                ),
                if (card.originalText.isNotEmpty ||
                    card.suggestionText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buildCorrection(context, card),
                ],
                if (card.typingAnswer != null) ...[
                  const SizedBox(height: 8),
                  _Tag(
                    label: '拼写：${card.typingAnswer}',
                    fg: lx.textMuted,
                    bg: const Color(0x00000000),
                    border: lx.border,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _Tag(
                      label: _sourceText(card.source),
                      fg: lx.textMuted,
                      bg: lx.surfaceMuted,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: _Tag(label: syncLabel, fg: syncFg, bg: syncBg),
                    ),
                  ],
                ),
              ),
              LxIconAction(
                icon: FIcons.pencil,
                tooltip: '编辑',
                onPress: () => _showCardEditor(existing: card),
              ),
              LxIconAction(
                icon: FIcons.trash2,
                tooltip: '删除',
                onPress: () => _deleteCard(card),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCorrection(BuildContext context, StudyCard card) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final hasBoth =
        card.originalText.isNotEmpty && card.suggestionText.isNotEmpty;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (card.originalText.isNotEmpty)
          Text(
            card.originalText,
            style: typography.sm.copyWith(
              fontSize: 13,
              decoration: TextDecoration.lineThrough,
              color: lx.textMuted,
            ),
          ),
        if (hasBoth) Icon(FIcons.arrowRight, size: 12, color: lx.textSubtle),
        if (card.suggestionText.isNotEmpty)
          Text(
            card.suggestionText,
            style: typography.sm.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: lx.success,
            ),
          ),
      ],
    );
  }
}

/// Small pill label used for source, sync status and spelling hints.
class _Tag extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;
  final Color? border;

  const _Tag({
    required this.label,
    required this.fg,
    required this.bg,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
        border: border == null ? null : Border.all(color: border!),
      ),
      // Center(widthFactor: 1) keeps the tag as wide as its label.
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.theme.typography.xs.copyWith(
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      ),
    );
  }
}
