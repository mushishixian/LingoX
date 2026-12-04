import 'package:flutter/material.dart' show Colors;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/glass.dart';

class CardsPage extends StatefulWidget {
  final AppController controller;

  const CardsPage({super.key, required this.controller});

  @override
  State<CardsPage> createState() => _CardsPageState();
}

class _CardsPageState extends State<CardsPage> {
  final TextEditingController _searchCtrl = TextEditingController();

  List<StudyCard> _cards = [];
  String _sourceFilter = 'all'; // 'all' | 'chat' | 'translation' | 'manual'
  String _syncFilter = 'all'; // 'all' | 'pending' | 'synced' | 'dirty'
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadCards();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCards() async {
    final list = await widget.controller.repository.listStudyCards();
    if (!mounted) return;
    setState(() {
      _cards = list;
      _loading = false;
    });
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
        .map(
          (c) =>
              '${clean(c.front)}\t${clean(c.back)}\t${c.tags.join(' ')}',
        )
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
    final typingCtrl = TextEditingController(text: existing?.typingAnswer ?? '');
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
                        control: FTextFieldControl.managed(controller: origCtrl),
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
    _ => '手动',
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final glass = isGlassMode(widget.controller.settings);

    final pendingCount =
        _cards.where((c) => c.ankiSyncStatus == 'pending').length;
    final syncedCount =
        _cards.where((c) => c.ankiSyncStatus == 'synced').length;
    final dirtyCount = _cards.where((c) => c.ankiSyncStatus == 'dirty').length;
    final visible = _filteredCards;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isPhone = constraints.maxWidth < 640;
        final filterChips = [
          for (final src in [
            ('all', '全部来源'),
            ('chat', 'AI对话'),
            ('translation', '翻译练习'),
            ('manual', '手动'),
          ])
            FButton(
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              variant: _sourceFilter == src.$1
                  ? FButtonVariant.primary
                  : FButtonVariant.outline,
              onPress: () => setState(() => _sourceFilter = src.$1),
              child: Text(src.$2),
            ),
          for (final st in [
            ('all', '全部状态'),
            ('pending', '待同步'),
            ('synced', '已同步'),
            ('dirty', '待更新'),
          ])
            FButton(
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              variant: _syncFilter == st.$1
                  ? FButtonVariant.secondary
                  : FButtonVariant.ghost,
              onPress: () => setState(() => _syncFilter = st.$1),
              child: Text(st.$2),
            ),
        ];

        return Padding(
          padding: EdgeInsets.all(isPhone ? 12 : 18),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FBadge(
                        variant: FBadgeVariant.secondary,
                        child: Text('总卡片 ${_cards.length}'),
                      ),
                      FBadge(
                        variant: FBadgeVariant.outline,
                        child: Text('待同步 $pendingCount'),
                      ),
                      FBadge(
                        variant: FBadgeVariant.primary,
                        child: Text('已同步 $syncedCount'),
                      ),
                      if (dirtyCount > 0)
                        FBadge(
                          variant: FBadgeVariant.destructive,
                          child: Text('待更新 $dirtyCount'),
                        ),
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        prefix: const Icon(FIcons.plus, size: 13),
                        onPress: () => _showCardEditor(),
                        child: const Text('新建卡片'),
                      ),
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.outline,
                        onPress: _copyAnkiTsv,
                        child: const Text('复制 Anki TSV'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (isPhone) ...[
                    FTextField(
                      control: FTextFieldControl.managed(
                        controller: _searchCtrl,
                        onChange: (_) => setState(() {}),
                      ),
                      hint: '搜索问题、答案或 Anki ID...',
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final chip in filterChips)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: chip,
                            ),
                        ],
                      ),
                    ),
                  ] else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 240,
                          child: FTextField(
                            control: FTextFieldControl.managed(
                              controller: _searchCtrl,
                              onChange: (_) => setState(() {}),
                            ),
                            hint: '搜索问题、答案或 Anki ID...',
                          ),
                        ),
                        ...filterChips,
                      ],
                    ),
          const SizedBox(height: 12),
          const FDivider(),
          const SizedBox(height: 12),
          Expanded(
            child: _loading
                ? const Center(child: FCircularProgress())
                : TweenAnimationBuilder<double>(
                    key: ValueKey('${_sourceFilter}_$_syncFilter'),
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, child) => Opacity(
                      opacity: value,
                      child: Transform.translate(
                        offset: Offset(0, (1 - value) * 8),
                        child: child,
                      ),
                    ),
                    child: visible.isEmpty
                        ? Center(
                            child: Text(
                              '暂无卡片。在「AI对话」或「翻译练习」纠错后点击「收入卡片」，即可在此统一整理并同步到 Anki。',
                              style: typography.sm.copyWith(
                                color: colors.mutedForeground,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : ListView.separated(
                            itemCount: visible.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) =>
                                _buildCardRow(context, visible[index], glass),
                          ),
                  ),
          ),
        ],
          ),
        ),
      ),
    );
      },
    );
  }

  Widget _buildCardRow(BuildContext context, StudyCard card, bool glass) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;

    final syncLabel = switch (card.ankiSyncStatus) {
      'synced' => 'Anki #${card.ankiNoteId ?? '-'}',
      'dirty' => '待更新 Anki #${card.ankiNoteId ?? '-'}',
      _ => '未同步 Anki',
    };

    return GlassSurface(
      glass: glass,
      blur: 14,
      radius: 12,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    FBadge(
                      variant: FBadgeVariant.secondary,
                      child: Text(_sourceText(card.source)),
                    ),
                    FBadge(
                      variant: FBadgeVariant.outline,
                      child: Text(card.category.labelZh),
                    ),
                    FBadge(
                      variant: card.ankiSyncStatus == 'synced'
                          ? FBadgeVariant.primary
                          : (card.ankiSyncStatus == 'dirty'
                              ? FBadgeVariant.destructive
                              : FBadgeVariant.outline),
                      child: Text(syncLabel),
                    ),
                  ],
                ),
              ),
              FButton(
                size: FButtonSizeVariant.xs,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.ghost,
                onPress: () => _showCardEditor(existing: card),
                child: const Text('编辑'),
              ),
              FButton.icon(
                size: FButtonSizeVariant.xs,
                variant: FButtonVariant.ghost,
                onPress: () async {
                  await widget.controller.repository.deleteStudyCard(card.id);
                  await _loadCards();
                },
                child: const Icon(FIcons.trash2, size: 14),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '问：${card.front}',
            style: typography.sm.copyWith(fontWeight: FontWeight.w600, height: 1.45),
          ),
          const SizedBox(height: 4),
          Text(
            '答：${card.back}',
            style: typography.xs.copyWith(
              color: colors.mutedForeground,
              height: 1.45,
            ),
          ),
          if (card.originalText.isNotEmpty || card.suggestionText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (card.originalText.isNotEmpty)
                  Text(
                    card.originalText,
                    style: typography.xs.copyWith(
                      decoration: TextDecoration.lineThrough,
                      color: colors.mutedForeground,
                    ),
                  ),
                if (card.originalText.isNotEmpty &&
                    card.suggestionText.isNotEmpty)
                  const Icon(FIcons.arrowRight, size: 11),
                if (card.suggestionText.isNotEmpty)
                  Text(
                    card.suggestionText,
                    style: typography.xs.copyWith(
                      fontWeight: FontWeight.w700,
                      color: Colors.green.shade400,
                    ),
                  ),
              ],
            ),
          ],
          if (card.typingAnswer != null) ...[
            const SizedBox(height: 6),
            FBadge(
              variant: FBadgeVariant.outline,
              child: Text('拼写：${card.typingAnswer}'),
            ),
          ],
        ],
      ),
    );
  }
}
