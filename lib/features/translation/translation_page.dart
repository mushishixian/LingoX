import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/translation/translation_diff.dart';

class _TranslationPrompt {
  final String level;
  final String direction;
  final String source;
  final String reference;

  const _TranslationPrompt({
    required this.level,
    required this.direction,
    required this.source,
    required this.reference,
  });
}

const _builtInPrompts = [
  _TranslationPrompt(
    level: 'B1',
    direction: 'zh2en',
    source: '每天坚持十五分钟的沉浸式练习，比周末突击三小时更有效。',
    reference:
        'Committing to fifteen minutes of immersive practice every day is more effective than cramming for three hours on the weekend.',
  ),
  _TranslationPrompt(
    level: 'B2',
    direction: 'zh2en',
    source: '请详细说明一下你们是如何精简这个工作流程的。',
    reference:
        'Could you elaborate on how your team streamlined this workflow?',
  ),
  _TranslationPrompt(
    level: 'B2',
    direction: 'en2zh',
    source:
        'Understanding cultural nuances helps you sound much more natural in daily conversations.',
    reference: '理解文化上的细微差别，能让你在日常对话中听起来更地道自然。',
  ),
  _TranslationPrompt(
    level: 'B1',
    direction: 'en2zh',
    source:
        'Making mistakes is an inevitable part of building fluency, so keep your momentum alive.',
    reference: '犯错是提升流利度过程中不可避免的一部分，因此要保持学习势头。',
  ),
  _TranslationPrompt(
    level: 'C1',
    direction: 'zh2en',
    source: '把数据保存在本地数据库里，可以明显降低网络延迟并保护用户隐私。',
    reference:
        'Storing data in a local database noticeably reduces network latency and protects user privacy.',
  ),
  _TranslationPrompt(
    level: 'A2',
    direction: 'zh2en',
    source: '我每天早上喝完咖啡后都会复习二十个英文单词。',
    reference:
        'I review twenty English words every morning after drinking coffee.',
  ),
];

/// Text style helper: the forui body style with explicit size and color.
TextStyle _ts(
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

class TranslationPage extends StatefulWidget {
  final AppController controller;

  const TranslationPage({super.key, required this.controller});

  @override
  State<TranslationPage> createState() => _TranslationPageState();
}

class _TranslationPageState extends State<TranslationPage> {
  static const _levels = ['全部', 'A2', 'B1', 'B2', 'C1', '自定义'];

  final TextEditingController _sourceController = TextEditingController();
  final TextEditingController _userController = TextEditingController();
  final TextEditingController _historySearchCtrl = TextEditingController();

  String _selectedLevel = '全部';
  String _direction = 'zh2en';
  int _promptIndex = 0;

  bool _referenceRevealed = false;
  bool _correcting = false;
  bool _onlyFavorites = false;

  String? _currentReference;
  WritingCorrectionResult? _correction;
  String? _correctedBodySnapshot;
  int? _selectedRecordId;
  List<TranslationRecord> _history = [];
  final Set<String> _addedIssueKeys = {};
  int _lastDataVersion = 0;

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    widget.controller.addListener(_onControllerChanged);
    _applyPrompt(_builtInPrompts.first);
    _syncAddedCards();
    _loadHistory();
  }

  void _onControllerChanged() {
    final v = widget.controller.dataVersion;
    if (v != _lastDataVersion) {
      _lastDataVersion = v;
      _syncAddedCards();
      _loadHistory();
    }
  }

  String _issueKey(WritingIssue issue) =>
      '${issue.original.trim()}=>${issue.suggestion.trim()}';

  bool _isIssueAdded(WritingIssue issue) {
    if (_addedIssueKeys.contains(_issueKey(issue))) return true;
    final q = ensureIssueQa(issue).question.trim();
    return q.isNotEmpty && _addedIssueKeys.contains(q);
  }

  Future<void> _syncAddedCards() async {
    final cards = await widget.controller.repository.listStudyCards();
    if (!mounted) return;
    setState(() {
      _addedIssueKeys.clear();
      for (final c in cards) {
        _addedIssueKeys.add(
          '${c.originalText.trim()}=>${c.suggestionText.trim()}',
        );
        if (c.front.trim().isNotEmpty) {
          _addedIssueKeys.add(c.front.trim());
        }
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _sourceController.dispose();
    _userController.dispose();
    _historySearchCtrl.dispose();
    super.dispose();
  }

  List<_TranslationPrompt> get _filteredPrompts {
    final byDirection = _builtInPrompts
        .where((p) => p.direction == _direction)
        .toList();
    final pool = byDirection.isNotEmpty ? byDirection : _builtInPrompts;
    if (_selectedLevel == '全部' || _selectedLevel == '自定义') {
      return pool;
    }
    final byLevel = pool.where((p) => p.level == _selectedLevel).toList();
    return byLevel.isNotEmpty ? byLevel : pool;
  }

  List<TranslationRecord> get _filteredHistory {
    final query = _historySearchCtrl.text.trim().toLowerCase();
    return _history.where((item) {
      if (_onlyFavorites && !item.isFavorite) return false;
      if (query.isEmpty) return true;
      return item.sourceText.toLowerCase().contains(query) ||
          item.userTranslation.toLowerCase().contains(query);
    }).toList();
  }

  void _applyPrompt(_TranslationPrompt prompt) {
    _sourceController.text = prompt.source;
    _currentReference = prompt.reference;
    _userController.clear();
    _referenceRevealed = false;
    _correction = null;
    _correctedBodySnapshot = null;
  }

  Future<void> _loadHistory() async {
    await _syncAddedCards();
    final records = await widget.controller.repository.listTranslationRecords();
    if (!mounted) return;
    setState(() => _history = records);
  }

  void _selectLevel(String level) {
    setState(() {
      _selectedLevel = level;
      _promptIndex = 0;
      if (level == '自定义') {
        _sourceController.clear();
        _currentReference = null;
        _userController.clear();
        _referenceRevealed = false;
        _correction = null;
        _correctedBodySnapshot = null;
      } else {
        final pool = _filteredPrompts;
        if (pool.isNotEmpty) {
          _applyPrompt(pool.first);
        }
      }
    });
  }

  void _toggleDirection() {
    setState(() {
      _direction = _direction == 'zh2en' ? 'en2zh' : 'zh2en';
      if (_selectedLevel != '自定义') {
        _promptIndex = 0;
        final pool = _filteredPrompts;
        if (pool.isNotEmpty) {
          _applyPrompt(pool.first);
        }
      }
    });
  }

  void _newPrompt() {
    final pool = _filteredPrompts;
    if (pool.isEmpty) return;
    setState(() {
      _promptIndex = (_promptIndex + 1) % pool.length;
      _applyPrompt(pool[_promptIndex]);
    });
  }

  void _newBlankDraft() {
    setState(() {
      _selectedRecordId = null;
      _userController.clear();
      _correction = null;
      _correctedBodySnapshot = null;
      _referenceRevealed = false;
    });
  }

  void _openRecord(TranslationRecord record, {bool retryMode = false}) {
    setState(() {
      _selectedRecordId = record.id;
      _direction = record.direction;
      _sourceController.text = record.sourceText;
      _currentReference = record.referenceTranslation;
      _userController.text = retryMode ? '' : record.userTranslation;
      if (!retryMode &&
          (record.correctedText.isNotEmpty ||
              record.issues.isNotEmpty ||
              record.feedback.isNotEmpty)) {
        _correction = WritingCorrectionResult(
          corrected: record.correctedText.isNotEmpty
              ? record.correctedText
              : record.referenceTranslation,
          comment: record.feedback,
          issues: record.issues,
        );
        _correctedBodySnapshot = record.userTranslation;
      } else {
        _correction = null;
        _correctedBodySnapshot = null;
      }
      _referenceRevealed = false;
    });
  }

  Future<void> _requestCorrection() async {
    final source = _sourceController.text.trim();
    final userBody = _userController.text.trim();
    if (source.isEmpty || userBody.isEmpty || _correcting) return;

    setState(() => _correcting = true);

    final result = await widget.controller.aiClient.correctTranslation(
      settings: widget.controller.settings,
      direction: _direction,
      sourceText: source,
      userTranslation: userBody,
      referenceTranslation: _currentReference,
    );

    await widget.controller.repository.saveTranslationRecord(
      direction: _direction,
      sourceText: source,
      userTranslation: userBody,
      referenceTranslation: _currentReference ?? result.corrected,
      correctedText: result.corrected,
      feedback: result.comment,
      issues: result.issues,
    );

    if (!mounted) return;
    setState(() {
      _correcting = false;
      _correction = result;
      _correctedBodySnapshot = _userController.text;
    });
    await _loadHistory();
  }

  // ---------------------------------------------------------------------------
  // Layout
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Desktop shows the history rail from 1024 px; narrower desktop keeps
        // history in the header sheet. Phone always uses the single column.
        final wide = !compact && constraints.maxWidth >= 1024;

        final header = _buildHeader(context, compact: compact, wide: wide);

        if (wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: 300, child: _buildHistoryRail(context)),
                      const SizedBox(width: 16),
                      Expanded(
                        child: _buildWorkspace(
                          context,
                          compact: false,
                          maxWidth: 880,
                          padding: const EdgeInsets.only(bottom: 4),
                        ),
                      ),
                    ],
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
              child: _buildWorkspace(
                context,
                compact: compact,
                maxWidth: 880,
                padding: compact
                    ? const EdgeInsets.fromLTRB(16, 8, 16, 16)
                    : const EdgeInsets.fromLTRB(28, 8, 28, 20),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required bool compact,
    required bool wide,
  }) {
    final directionLabel = _direction == 'zh2en' ? '中译英' : '英译中';
    final levelLabel = _selectedLevel == '全部' ? '全部级别' : _selectedLevel;
    final canShuffle = _selectedLevel != '自定义';

    final List<Widget> actions;
    if (compact) {
      actions = [
        LxIconAction(
          icon: FIcons.arrowLeftRight,
          tooltip: '切换方向',
          onPress: _toggleDirection,
        ),
        if (canShuffle)
          LxIconAction(
            icon: FIcons.shuffle,
            tooltip: '换一题',
            onPress: _newPrompt,
          ),
        LxIconAction(
          icon: FIcons.history,
          tooltip: '练习历史',
          badge: _history.isEmpty ? null : '${_history.length}',
          onPress: _openHistorySheet,
        ),
      ];
    } else {
      actions = [
        FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          variant: FButtonVariant.outline,
          prefix: const Icon(FIcons.arrowLeftRight, size: 15),
          onPress: _toggleDirection,
          child: const Text('切换方向'),
        ),
        if (canShuffle)
          FButton(
            size: FButtonSizeVariant.sm,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            prefix: const Icon(FIcons.shuffle, size: 15),
            onPress: _newPrompt,
            child: const Text('换一题'),
          ),
        if (!wide)
          LxIconAction(
            icon: FIcons.history,
            tooltip: '练习历史',
            badge: _history.isEmpty ? null : '${_history.length}',
            onPress: _openHistorySheet,
          ),
      ];
    }

    return LxPageHeader(
      title: '翻译练习',
      subtitle: '$directionLabel · $levelLabel',
      actions: actions,
      bottom: LxChipBar(
        children: [
          for (final level in _levels)
            LxChip(
              label: level,
              selected: _selectedLevel == level,
              onTap: () => _selectLevel(level),
            ),
        ],
      ),
    );
  }

  /// Scrollable column holding the task card, editor and correction results.
  Widget _buildWorkspace(
    BuildContext context, {
    required bool compact,
    required double maxWidth,
    required EdgeInsetsGeometry padding,
  }) {
    return SingleChildScrollView(
      padding: padding,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTaskCard(context),
              const SizedBox(height: 12),
              _buildEditorCard(context, compact: compact),
              if (_correction != null) ...[
                const SizedBox(height: 12),
                _buildCorrectionPanel(context),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Task card
  // ---------------------------------------------------------------------------

  Widget _buildTaskCard(BuildContext context) {
    final lx = LxColors.of(context);
    final hasCorrection = _correction != null;
    final hasReference =
        _currentReference != null && _currentReference!.isNotEmpty;
    final showReference = (_referenceRevealed || hasCorrection) && hasReference;

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LxSectionTitle(
            '题目',
            trailing: hasReference && !hasCorrection
                ? _ReferenceToggle(
                    label: showReference ? '隐藏参考' : '显示参考',
                    icon: showReference ? FIcons.eyeOff : FIcons.eye,
                    onTap: () => setState(
                      () => _referenceRevealed = !_referenceRevealed,
                    ),
                  )
                : null,
          ),
          if (_selectedLevel == '自定义')
            FTextField.multiline(
              control: FTextFieldControl.managed(controller: _sourceController),
              minLines: 2,
              maxLines: 3,
              hint: '输入你想练习翻译的原文句子...',
            )
          else
            TweenAnimationBuilder<double>(
              key: ValueKey(
                '${_direction}_${_promptIndex}_${_sourceController.text.hashCode}',
              ),
              tween: Tween(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, (1 - value) * 6),
                  child: child,
                ),
              ),
              child: LxSelectable(child: _buildPromptBlock(context, lx)),
            ),
          if (showReference) ...[
            const SizedBox(height: 12),
            LxSelectable(child: _buildReferenceBox(context, lx)),
          ],
        ],
      ),
    );
  }

  Widget _buildPromptBlock(BuildContext context, LxColors lx) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 3,
            decoration: BoxDecoration(
              color: lx.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _sourceController.text,
              style: _ts(context, size: 15, color: lx.text, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReferenceBox(BuildContext context, LxColors lx) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('参考译文', style: _ts(context, size: 12, color: lx.textSubtle)),
          const SizedBox(height: 4),
          Text(
            _currentReference!,
            style: _ts(
              context,
              size: 14,
              color: lx.textMuted,
              weight: FontWeight.w500,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Editor card
  // ---------------------------------------------------------------------------

  Widget _buildEditorCard(BuildContext context, {required bool compact}) {
    final stats = computeTextStats(_userController.text);
    final canCorrect =
        _sourceController.text.trim().isNotEmpty &&
        _userController.text.trim().isNotEmpty &&
        !_correcting;
    final lx = LxColors.of(context);

    final counters = Wrap(
      spacing: 14,
      runSpacing: 4,
      children: [
        Text(
          '词数 ${stats.words}',
          style: _ts(context, size: 12, color: lx.textSubtle),
        ),
        Text(
          '字符 ${stats.characters}',
          style: _ts(context, size: 12, color: lx.textSubtle),
        ),
        Text(
          '句数 ${stats.sentences}',
          style: _ts(context, size: 12, color: lx.textSubtle),
        ),
      ],
    );

    final correctButton = FButton(
      size: compact ? FButtonSizeVariant.lg : FButtonSizeVariant.sm,
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      onPress: canCorrect ? _requestCorrection : null,
      prefix: _correcting
          ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
          : const Icon(FIcons.sparkles, size: 15),
      child: Text(_correcting ? '批改中...' : 'AI 批改'),
    );

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LxSectionTitle('你的译文'),
          FTextField.multiline(
            control: FTextFieldControl.managed(
              controller: _userController,
              onChange: (_) => setState(() {}),
            ),
            minLines: 6,
            maxLines: 10,
            hint: _direction == 'zh2en'
                ? '在这里输入你的英文译文，然后点击「AI 批改」...'
                : '在这里输入你的中文译文，然后点击「AI 批改」...',
          ),
          const SizedBox(height: 10),
          if (compact) ...[
            counters,
            const SizedBox(height: 12),
            SizedBox(height: 48, width: double.infinity, child: correctButton),
          ] else
            Row(
              children: [
                Expanded(child: counters),
                const SizedBox(width: 12),
                SizedBox(height: 40, child: correctButton),
              ],
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Save-as-card actions (unchanged behaviour)
  // ---------------------------------------------------------------------------

  Future<void> _saveIssueAsCard(WritingIssue issue) async {
    if (_isIssueAdded(issue)) return;
    final qa = ensureIssueQa(issue);
    await widget.controller.repository.addStudyCard(
      source: 'translation',
      sourceLabel: _sourceController.text.trim(),
      category: issue.category,
      front: qa.question,
      back: qa.answer,
      typingAnswer: qa.typingAnswer,
      originalText: issue.original,
      suggestionText: issue.suggestion,
      tags: [
        '翻译练习',
        _direction == 'zh2en' ? '中译英' : '英译中',
        issue.category.name,
      ],
    );
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    setState(() {
      _addedIssueKeys.add(_issueKey(issue));
      if (qa.question.trim().isNotEmpty) {
        _addedIssueKeys.add(qa.question.trim());
      }
    });
    showFToast(
      context: context,
      title: const Text('已收入卡片整理'),
      description: const Text('可在「卡片整理」中编辑并预留同步 Anki'),
    );
  }

  Future<void> _saveAllIssuesAsCards(List<WritingIssue> issues) async {
    final pending = issues.where((i) => !_isIssueAdded(i)).toList();
    if (pending.isEmpty) {
      if (!mounted) return;
      showFToast(context: context, title: const Text('这些问答均已加入卡片'));
      return;
    }
    for (final issue in pending) {
      final qa = ensureIssueQa(issue);
      await widget.controller.repository.addStudyCard(
        source: 'translation',
        sourceLabel: _sourceController.text.trim(),
        category: issue.category,
        front: qa.question,
        back: qa.answer,
        typingAnswer: qa.typingAnswer,
        originalText: issue.original,
        suggestionText: issue.suggestion,
        tags: [
          '翻译练习',
          _direction == 'zh2en' ? '中译英' : '英译中',
          issue.category.name,
        ],
      );
      _addedIssueKeys.add(_issueKey(issue));
      if (qa.question.trim().isNotEmpty) {
        _addedIssueKeys.add(qa.question.trim());
      }
    }
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    setState(() {});
    showFToast(
      context: context,
      title: Text('已将 ${pending.length} 条问答收入卡片'),
      description: const Text('可在「卡片整理」中统一管理'),
    );
  }

  // ---------------------------------------------------------------------------
  // Correction results
  // ---------------------------------------------------------------------------

  Widget _buildCorrectionPanel(BuildContext context) {
    final lx = LxColors.of(context);
    final correction = _correction!;
    final isStale =
        _correctedBodySnapshot != null &&
        _correctedBodySnapshot != _userController.text;
    final issueCount = correction.issues.length;
    final allAdded =
        correction.issues.isNotEmpty && correction.issues.every(_isIssueAdded);

    final yourSegments = annotateUserText(
      _correctedBodySnapshot ?? _userController.text,
      correction.issues,
    );
    final diffSegments = computeWordDiff(
      _correctedBodySnapshot ?? _userController.text,
      correction.corrected,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxCard(
          child: LxSelectable(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(FIcons.sparkles, size: 16, color: lx.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '批改结果',
                        style: _ts(
                          context,
                          size: 16,
                          color: lx.text,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                    _CountPill(
                      label: issueCount == 0
                          ? '零问题'
                          : '$issueCount 个问题 · $issueCount 条问答',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LxNoSelect(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FButton(
                        size: FButtonSizeVariant.sm,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.outline,
                        prefix: const Icon(FIcons.copy, size: 14),
                        onPress: () {
                          Clipboard.setData(
                            ClipboardData(text: correction.corrected),
                          );
                          showFToast(
                            context: context,
                            title: const Text('已复制修改版'),
                          );
                        },
                        child: const Text('复制'),
                      ),
                      FButton(
                        size: FButtonSizeVariant.sm,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.outline,
                        onPress: () {
                          setState(() {
                            _userController.text = correction.corrected;
                            _correctedBodySnapshot = correction.corrected;
                          });
                        },
                        child: const Text('采用此版本'),
                      ),
                    ],
                  ),
                ),
                if (isStale) ...[
                  const SizedBox(height: 12),
                  _buildStaleNotice(context, lx),
                ],
                if (correction.comment.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _buildFeedbackBox(context, lx, correction.comment),
                ],
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, c) {
                    final yourBox = _buildAnnotatedYourTextBox(
                      context,
                      lx,
                      yourSegments,
                    );
                    final diffBox = _buildDiffCorrectedBox(
                      context,
                      lx,
                      diffSegments,
                    );
                    if (c.maxWidth >= 500) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: yourBox),
                          const SizedBox(width: 10),
                          Expanded(child: diffBox),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [yourBox, const SizedBox(height: 10), diffBox],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        LxCard(
          child: LxSelectable(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LxSectionTitle(
                  '问题详情',
                  trailing: issueCount == 0
                      ? null
                      : LxNoSelect(
                          child: FButton(
                            size: FButtonSizeVariant.sm,
                            mainAxisSize: MainAxisSize.min,
                            variant: allAdded
                                ? FButtonVariant.secondary
                                : FButtonVariant.outline,
                            prefix: Icon(
                              allAdded ? FIcons.check : FIcons.plus,
                              size: 13,
                            ),
                            onPress: allAdded
                                ? null
                                : () =>
                                      _saveAllIssuesAsCards(correction.issues),
                            child: Text(allAdded ? '已全部加入卡片' : '全部收入卡片'),
                          ),
                        ),
                ),
                if (issueCount == 0)
                  _buildNoIssuesBox(context, lx)
                else
                  for (var i = 0; i < issueCount; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _buildIssueItem(
                        context,
                        lx,
                        i,
                        correction.issues[i],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStaleNotice(BuildContext context, LxColors lx) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: lx.warningSoft,
        border: Border.all(color: lx.warning.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '正文已修改，当前批改结果已过时',
              style: _ts(
                context,
                size: 13,
                color: lx.warning,
                weight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          LxNoSelect(
            child: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              prefix: const Icon(FIcons.rotateCw, size: 13),
              onPress: _requestCorrection,
              child: const Text('重新批改'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeedbackBox(BuildContext context, LxColors lx, String comment) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.accentSoft,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '总评',
            style: _ts(
              context,
              size: 12,
              color: lx.accent,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            comment,
            style: _ts(context, size: 14, color: lx.text, height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _buildNoIssuesBox(BuildContext context, LxColors lx) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.successSoft,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Row(
        children: [
          Icon(FIcons.check, size: 16, color: lx.success),
          const SizedBox(width: 8),
          Text(
            '未发现明显语法或表达问题',
            style: _ts(
              context,
              size: 14,
              color: lx.success,
              weight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBoxShell(
    BuildContext context,
    LxColors lx, {
    required String label,
    required Widget body,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        border: Border.all(color: lx.border),
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: _ts(
              context,
              size: 12,
              color: lx.textSubtle,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          body,
        ],
      ),
    );
  }

  Widget _buildAnnotatedYourTextBox(
    BuildContext context,
    LxColors lx,
    List<AnnotatedSegment> segments,
  ) {
    final base = _ts(context, size: 14, color: lx.text, height: 1.6);
    return _buildBoxShell(
      context,
      lx,
      label: '你的译文',
      body: RichText(
        text: TextSpan(
          style: base,
          children: [
            for (final seg in segments)
              if (seg.issueIndex == null)
                TextSpan(text: seg.text)
              else ...[
                TextSpan(
                  text: seg.text,
                  style: base.copyWith(
                    decoration: TextDecoration.underline,
                    decorationColor: lx.warning,
                    decorationThickness: 2,
                  ),
                ),
                TextSpan(
                  text: ' [${seg.issueIndex! + 1}] ',
                  style: _ts(
                    context,
                    size: 12,
                    color: lx.warning,
                    weight: FontWeight.w700,
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildDiffCorrectedBox(
    BuildContext context,
    LxColors lx,
    List<DiffSegment> segments,
  ) {
    final base = _ts(context, size: 14, color: lx.text, height: 1.6);
    return _buildBoxShell(
      context,
      lx,
      label: '批改后（差异高亮）',
      body: RichText(
        text: TextSpan(
          style: base,
          children: [
            for (final seg in segments)
              switch (seg.kind) {
                DiffKind.same => TextSpan(text: seg.text),
                DiffKind.removed => TextSpan(
                  text: seg.text,
                  style: base.copyWith(
                    decoration: TextDecoration.lineThrough,
                    decorationColor: lx.danger,
                    color: lx.danger,
                    backgroundColor: lx.dangerSoft,
                  ),
                ),
                DiffKind.added => TextSpan(
                  text: seg.text,
                  style: base.copyWith(
                    fontWeight: FontWeight.w600,
                    color: lx.success,
                    backgroundColor: lx.successSoft,
                  ),
                ),
              },
          ],
        ),
      ),
    );
  }

  /// Tone for an issue category: grammar-type errors danger, word choice
  /// warning, style accent, anything else neutral.
  ({Color fg, Color bg}) _categoryTone(LxColors lx, WritingIssueCategory c) {
    return switch (c) {
      WritingIssueCategory.grammar ||
      WritingIssueCategory.tense ||
      WritingIssueCategory.preposition ||
      WritingIssueCategory.spelling => (fg: lx.danger, bg: lx.dangerSoft),
      WritingIssueCategory.vocabulary => (fg: lx.warning, bg: lx.warningSoft),
      WritingIssueCategory.style => (fg: lx.accent, bg: lx.accentSoft),
      WritingIssueCategory.other => (fg: lx.textMuted, bg: lx.surface),
    };
  }

  Widget _buildIssueItem(
    BuildContext context,
    LxColors lx,
    int index,
    WritingIssue issue,
  ) {
    final qa = ensureIssueQa(issue);
    final added = _isIssueAdded(issue);
    final tone = _categoryTone(lx, issue.category);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${index + 1}',
                style: _ts(
                  context,
                  size: 13,
                  color: lx.textSubtle,
                  weight: FontWeight.w700,
                ),
              ),
              _Pill(label: issue.category.labelZh, fg: tone.fg, bg: tone.bg),
              Text(
                issue.kind.labelZh,
                style: _ts(context, size: 12, color: lx.textSubtle),
              ),
              LxNoSelect(
                child: FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: added
                      ? FButtonVariant.secondary
                      : FButtonVariant.ghost,
                  prefix: Icon(added ? FIcons.check : FIcons.plus, size: 13),
                  onPress: added ? null : () => _saveIssueAsCard(issue),
                  child: Text(added ? '已加入卡片' : '收入卡片'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (issue.original.isNotEmpty)
                Text(
                  issue.original,
                  style: _ts(context, size: 13, color: lx.danger).copyWith(
                    decoration: TextDecoration.lineThrough,
                    decorationColor: lx.danger,
                  ),
                ),
              Icon(FIcons.arrowRight, size: 13, color: lx.textSubtle),
              if (issue.suggestion.isNotEmpty)
                Text(
                  issue.suggestion,
                  style: _ts(
                    context,
                    size: 13,
                    color: lx.success,
                    weight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          if (issue.explanation.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              issue.explanation,
              style: _ts(context, size: 13, color: lx.textMuted, height: 1.5),
            ),
          ],
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: lx.surface,
              border: Border.all(color: lx.border),
              borderRadius: BorderRadius.circular(LxRadius.sm),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _qaLine(context, lx, '问', qa.question),
                const SizedBox(height: 4),
                _qaLine(context, lx, '答', qa.answer),
                if (qa.typingAnswer != null) ...[
                  const SizedBox(height: 6),
                  _Pill(
                    label: 'Anki 拼写答案：${qa.typingAnswer}',
                    fg: lx.accent,
                    bg: lx.accentSoft,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _qaLine(BuildContext context, LxColors lx, String tag, String text) {
    return Text.rich(
      TextSpan(
        style: _ts(context, size: 13, color: lx.text, height: 1.5),
        children: [
          TextSpan(
            text: '$tag  ',
            style: _ts(
              context,
              size: 13,
              color: lx.accent,
              weight: FontWeight.w700,
            ),
          ),
          TextSpan(text: text),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // History: desktop rail and phone sheet share the same list builders
  // ---------------------------------------------------------------------------

  Widget _buildHistoryRail(BuildContext context) {
    final lx = LxColors.of(context);
    return LxCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '练习历史 (${_filteredHistory.length})',
                  style: _ts(
                    context,
                    size: 15,
                    color: lx.text,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
              _historyFilterChips(context, update: setState),
            ],
          ),
          const SizedBox(height: 12),
          _historySearchField(update: setState),
          const SizedBox(height: 12),
          Expanded(
            child: _historyList(context, shrink: false, update: setState),
          ),
        ],
      ),
    );
  }

  Future<void> _openHistorySheet() async {
    var sheetOpen = true;
    await showLxSheet<void>(
      context,
      title: '练习历史',
      builder: (_) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          void update(VoidCallback fn) {
            setState(fn);
            if (sheetOpen) setSheetState(() {});
          }

          void close() => Navigator.of(sheetContext).maybePop();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: _historyFilterChips(
                  sheetContext,
                  update: update,
                  afterNew: close,
                ),
              ),
              const SizedBox(height: 12),
              _historySearchField(update: update),
              const SizedBox(height: 12),
              _historyList(
                sheetContext,
                shrink: true,
                update: update,
                afterOpen: close,
              ),
            ],
          );
        },
      ),
    );
    sheetOpen = false;
  }

  Widget _historyFilterChips(
    BuildContext context, {
    required void Function(VoidCallback) update,
    VoidCallback? afterNew,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LxChip(
          label: _onlyFavorites ? '仅收藏' : '全部',
          selected: _onlyFavorites,
          onTap: () => update(() => _onlyFavorites = !_onlyFavorites),
        ),
        const SizedBox(width: 6),
        LxChip(
          label: '新建',
          onTap: () {
            _newBlankDraft();
            afterNew?.call();
          },
        ),
      ],
    );
  }

  Widget _historySearchField({required void Function(VoidCallback) update}) {
    return FTextField(
      control: FTextFieldControl.managed(
        controller: _historySearchCtrl,
        onChange: (_) => update(() {}),
      ),
      hint: '搜索历史题目或译文...',
    );
  }

  Widget _historyList(
    BuildContext context, {
    required bool shrink,
    required void Function(VoidCallback) update,
    VoidCallback? afterOpen,
  }) {
    if (_history.isEmpty) {
      return const LxEmptyState(
        icon: FIcons.history,
        title: '还没有练习记录',
        message: '完成一次 AI 批改后，练习会自动保存在这里。',
      );
    }
    final items = _filteredHistory;
    if (items.isEmpty) {
      return const LxEmptyState(icon: FIcons.search, title: '暂无匹配历史记录');
    }

    Widget tile(TranslationRecord item) =>
        _historyTile(context, item, update: update, afterOpen: afterOpen);

    if (shrink) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            tile(items[i]),
          ],
        ],
      );
    }

    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) => tile(items[index]),
    );
  }

  Widget _historyTile(
    BuildContext context,
    TranslationRecord item, {
    required void Function(VoidCallback) update,
    VoidCallback? afterOpen,
  }) {
    final lx = LxColors.of(context);
    final selected = item.id == _selectedRecordId;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        _openRecord(item);
        afterOpen?.call();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 12),
        decoration: BoxDecoration(
          color: selected ? lx.accentSoft : lx.surfaceMuted,
          borderRadius: BorderRadius.circular(LxRadius.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _Pill(
                        label: item.direction == 'zh2en' ? '中译英' : '英译中',
                        fg: lx.accent,
                        bg: lx.surface,
                      ),
                      if (item.issues.isNotEmpty)
                        _Pill(
                          label: '${item.issues.length} 问答',
                          fg: lx.textMuted,
                          bg: lx.surface,
                        ),
                    ],
                  ),
                ),
                LxIconAction(
                  icon: FIcons.rotateCw,
                  tooltip: '重新练习',
                  onPress: () {
                    _openRecord(item, retryMode: true);
                    afterOpen?.call();
                  },
                ),
                LxIconAction(
                  icon: FIcons.star,
                  tooltip: item.isFavorite ? '取消收藏' : '收藏',
                  active: item.isFavorite,
                  onPress: () async {
                    await widget.controller.repository
                        .toggleFavoriteTranslation(item.id);
                    await _loadHistory();
                    update(() {});
                  },
                ),
                LxIconAction(
                  icon: FIcons.trash2,
                  tooltip: '删除',
                  onPress: () async {
                    await widget.controller.repository.deleteTranslationRecord(
                      item.id,
                    );
                    await _loadHistory();
                    update(() {});
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                item.sourceText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _ts(
                  context,
                  size: 14,
                  color: lx.text,
                  weight: FontWeight.w600,
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                item.userTranslation,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _ts(
                  context,
                  size: 13,
                  color: lx.textMuted,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small text tag used for direction, issue count and category labels.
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
        style: _ts(context, size: 12, color: fg, weight: FontWeight.w600),
      ),
    );
  }
}

/// Muted count label in the results header.
class _CountPill extends StatelessWidget {
  final String label;

  const _CountPill({required this.label});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return _Pill(label: label, fg: lx.textMuted, bg: lx.surfaceMuted);
  }
}

/// Text-style "show / hide reference" toggle in the task card header.
class _ReferenceToggle extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _ReferenceToggle({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: lx.accent),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: _ts(
                    context,
                    size: 13,
                    color: lx.accent,
                    weight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
