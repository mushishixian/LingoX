import 'package:flutter/material.dart' show Colors;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/glass.dart';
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
  bool _mobileHistoryExpanded = false;

  String? _currentReference;
  WritingCorrectionResult? _correction;
  String? _correctedBodySnapshot;
  int? _selectedRecordId;
  List<TranslationRecord> _history = [];
  final Set<String> _addedIssueKeys = {};

  @override
  void initState() {
    super.initState();
    _applyPrompt(_builtInPrompts.first);
    _syncAddedCards();
    _loadHistory();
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
    _sourceController.dispose();
    _userController.dispose();
    _historySearchCtrl.dispose();
    super.dispose();
  }

  List<_TranslationPrompt> get _filteredPrompts {
    final byDirection =
        _builtInPrompts.where((p) => p.direction == _direction).toList();
    final pool = byDirection.isNotEmpty ? byDirection : _builtInPrompts;
    if (_selectedLevel == '全部' || _selectedLevel == '自定义') {
      return pool;
    }
    final byLevel = pool.where((p) => p.level == _selectedLevel).toList();
    return byLevel.isNotEmpty ? byLevel : pool;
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
      _mobileHistoryExpanded = false;
    });
  }

  void _openRecord(TranslationRecord record, {bool retryMode = false}) {
    setState(() {
      _selectedRecordId = record.id;
      _mobileHistoryExpanded = false;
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
      _mobileHistoryExpanded = false;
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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 1024;
        if (isWide) {
          return Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassSurface(
                  glass: isGlassMode(widget.controller.settings),
                  blur: 14,
                  radius: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: _buildTopPicker(context),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 264,
                        child: _buildHistoryPanel(context, maxListHeight: null),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0.015, 0),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                          child: _correction == null
                              ? Column(
                                  key: const ValueKey('editor-only'),
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _buildTaskCard(context),
                                    const SizedBox(height: 12),
                                    Expanded(child: _buildEditorCard(context)),
                                  ],
                                )
                              : Row(
                                  key: ValueKey(
                                    'split-${identityHashCode(_correction)}',
                                  ),
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          _buildTaskCard(context),
                                          const SizedBox(height: 12),
                                          Expanded(
                                            child: _buildEditorCard(context),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: _buildCorrectionPanel(context),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        // Mobile / narrow tablet stacked layout
        final isPhone = constraints.maxWidth < 640;
        return SingleChildScrollView(
          padding: EdgeInsets.all(isPhone ? 10 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              isPhone
                  ? SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: _buildTopPicker(context),
                    )
                  : _buildTopPicker(context),
              const SizedBox(height: 12),
              _buildTaskCard(context),
              const SizedBox(height: 12),
              _buildEditorCard(context, minHeight: isPhone ? 150 : 190),
              if (_correction != null) ...[
                const SizedBox(height: 12),
                _buildCorrectionPanel(context, scrollable: false),
              ],
              const SizedBox(height: 12),
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: isPhone ? MainAxisSize.max : MainAxisSize.min,
                variant: _mobileHistoryExpanded
                    ? FButtonVariant.primary
                    : FButtonVariant.outline,
                prefix: const Icon(FIcons.history, size: 15),
                onPress: () => setState(
                  () => _mobileHistoryExpanded = !_mobileHistoryExpanded,
                ),
                child: Text(
                  _mobileHistoryExpanded
                      ? '收起练习历史 (${_history.length})'
                      : '展开练习历史 (${_history.length})',
                ),
              ),
              if (_mobileHistoryExpanded) ...[
                const SizedBox(height: 10),
                _buildHistoryPanel(context, maxListHeight: 280),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopPicker(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final level in _levels)
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: _selectedLevel == level
                ? FButtonVariant.primary
                : FButtonVariant.outline,
            onPress: () => _selectLevel(level),
            child: Text(level),
          ),
        const SizedBox(width: 4),
        FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          variant: FButtonVariant.outline,
          prefix: const Icon(FIcons.arrowLeftRight, size: 15),
          onPress: () => setState(() {
            _direction = _direction == 'zh2en' ? 'en2zh' : 'zh2en';
            if (_selectedLevel != '自定义') {
              _promptIndex = 0;
              final pool = _filteredPrompts;
              if (pool.isNotEmpty) {
                _applyPrompt(pool.first);
              }
            }
          }),
          child: Text(_direction == 'zh2en' ? '中译英' : '英译中'),
        ),
        if (_selectedLevel != '自定义')
          FButton(
            size: FButtonSizeVariant.sm,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.secondary,
            prefix: const Icon(FIcons.shuffle, size: 15),
            onPress: _newPrompt,
            child: const Text('换一题'),
          ),
      ],
    );
  }

  Widget _buildTaskCard(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final hasCorrection = _correction != null;
    final showReference =
        (_referenceRevealed || hasCorrection) &&
        _currentReference != null &&
        _currentReference!.isNotEmpty;

    return FCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(FIcons.languages, size: 15),
              const SizedBox(width: 6),
              Text(
                '翻译练习题目',
                style: typography.xs.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
              const Spacer(),
              if (_currentReference != null &&
                  _currentReference!.isNotEmpty &&
                  !hasCorrection)
                FButton(
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.ghost,
                  prefix: Icon(
                    showReference ? FIcons.eyeOff : FIcons.eye,
                    size: 13,
                  ),
                  onPress: () =>
                      setState(() => _referenceRevealed = !_referenceRevealed),
                  child: Text(showReference ? '隐藏参考' : '显示参考'),
                ),
            ],
          ),
          const SizedBox(height: 8),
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
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colors.secondary.withValues(alpha: 0.45),
                  border: Border(
                    left: BorderSide(color: colors.primary, width: 3),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _sourceController.text,
                  style: typography.md.copyWith(height: 1.5),
                ),
              ),
            ),
          if (showReference) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.secondary.withValues(alpha: 0.6),
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '参考译文',
                    style: typography.xs.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _currentReference!,
                    style: typography.sm.copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEditorCard(BuildContext context, {double? minHeight}) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final glass = isGlassMode(widget.controller.settings);
    final stats = computeTextStats(_userController.text);
    final canCorrect =
        _sourceController.text.trim().isNotEmpty &&
        _userController.text.trim().isNotEmpty &&
        !_correcting;

    return GlassSurface(
      glass: glass,
      blur: 14,
      radius: 12,
      constraints: minHeight != null ? BoxConstraints(minHeight: minHeight) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.secondary.withValues(alpha: 0.35),
              border: Border(bottom: BorderSide(color: colors.border)),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(11),
              ),
            ),
            child: Row(
              children: [
                Text(
                  '译文编辑区',
                  style: typography.xs.copyWith(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                FButton(
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  onPress: canCorrect ? _requestCorrection : null,
                  prefix: _correcting
                      ? const FCircularProgress(
                          size: FCircularProgressSizeVariant.sm,
                        )
                      : const Icon(FIcons.sparkles, size: 13),
                  child: Text(_correcting ? '批改中...' : 'AI 批改'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: FTextField.multiline(
              control: FTextFieldControl.managed(
                controller: _userController,
                onChange: (_) => setState(() {}),
              ),
              minLines: 5,
              maxLines: 10,
              hint: _direction == 'zh2en'
                  ? '在这里输入你的英文译文，然后点击右上角「AI 批改」...'
                  : '在这里输入你的中文译文，然后点击右上角「AI 批改」...',
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: colors.secondary.withValues(alpha: 0.35),
              border: Border(top: BorderSide(color: colors.border)),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(11),
              ),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  '词数 ${stats.words}',
                  style: typography.xs.copyWith(color: colors.mutedForeground),
                ),
                Text(
                  '字符 ${stats.characters}',
                  style: typography.xs.copyWith(color: colors.mutedForeground),
                ),
                Text(
                  '句数 ${stats.sentences}',
                  style: typography.xs.copyWith(color: colors.mutedForeground),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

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
      tags: ['翻译练习', _direction == 'zh2en' ? '中译英' : '英译中', issue.category.name],
    );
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
        tags: ['翻译练习', _direction == 'zh2en' ? '中译英' : '英译中', issue.category.name],
      );
      _addedIssueKeys.add(_issueKey(issue));
      if (qa.question.trim().isNotEmpty) {
        _addedIssueKeys.add(qa.question.trim());
      }
    }
    if (!mounted) return;
    setState(() {});
    showFToast(
      context: context,
      title: Text('已将 ${pending.length} 条问答收入卡片'),
      description: const Text('可在「卡片整理」中统一管理'),
    );
  }

  Widget _buildCorrectionPanel(BuildContext context, {bool scrollable = true}) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final correction = _correction!;
    final isStale =
        _correctedBodySnapshot != null &&
        _correctedBodySnapshot != _userController.text;

    final yourSegments = annotateUserText(
      _correctedBodySnapshot ?? _userController.text,
      correction.issues,
    );
    final diffSegments = computeWordDiff(
      _correctedBodySnapshot ?? _userController.text,
      correction.corrected,
    );

    final bodyContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isStale) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.12),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '正文已修改，当前批改结果已过时',
                    style: typography.xs.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                FButton(
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  prefix: const Icon(FIcons.rotateCw, size: 12),
                  onPress: _requestCorrection,
                  child: const Text('重新批改'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (correction.comment.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.secondary.withValues(alpha: 0.5),
              border: Border.all(color: colors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '总评',
                  style: typography.xs.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.mutedForeground,
                  ),
                ),
                const SizedBox(height: 4),
                Text(correction.comment, style: typography.sm),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        // Side-by-side: Your text (underlined issues) vs Corrected diff
        LayoutBuilder(
          builder: (context, c) {
            final twoCol = c.maxWidth >= 500;
            final yourBox = _buildAnnotatedYourTextBox(
              context,
              yourSegments,
            );
            final diffBox = _buildDiffCorrectedBox(context, diffSegments);
            if (twoCol) {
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
              children: [
                yourBox,
                const SizedBox(height: 10),
                diffBox,
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Text(
              '问题详情',
              style: typography.xs.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(width: 6),
            FBadge(
              variant: FBadgeVariant.secondary,
              child: Text('${correction.issues.length}'),
            ),
            const Spacer(),
            if (correction.issues.isNotEmpty)
              FButton(
                size: FButtonSizeVariant.xs,
                mainAxisSize: MainAxisSize.min,
                variant: correction.issues.every(_isIssueAdded)
                    ? FButtonVariant.secondary
                    : FButtonVariant.outline,
                prefix: Icon(
                  correction.issues.every(_isIssueAdded)
                      ? FIcons.check
                      : FIcons.plus,
                  size: 12,
                ),
                onPress: correction.issues.every(_isIssueAdded)
                    ? null
                    : () => _saveAllIssuesAsCards(correction.issues),
                child: Text(
                  correction.issues.every(_isIssueAdded)
                      ? '已全部加入卡片'
                      : '全部收入卡片',
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (correction.issues.isEmpty)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.1),
              border: Border.all(color: Colors.green.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                const Icon(FIcons.check, size: 15),
                const SizedBox(width: 6),
                Text('未发现明显语法或表达问题', style: typography.xs),
              ],
            ),
          )
        else
          for (var i = 0; i < correction.issues.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _buildIssueItem(context, i, correction.issues[i]),
            ),
        // Note: "加入卡片" is intentionally omitted; Anki integration will be added later.
      ],
    );

    return GlassSurface(
      glass: isGlassMode(widget.controller.settings),
      blur: 16,
      radius: 12,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(FIcons.sparkles, size: 15),
              const SizedBox(width: 6),
              Text(
                '批改结果',
                style: typography.xs.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 6),
              FBadge(
                variant: FBadgeVariant.secondary,
                child: Text(
                  correction.issues.isEmpty
                      ? '零问题'
                      : '${correction.issues.length} 个问题 · ${correction.issues.length} 条问答',
                ),
              ),
              const Spacer(),
              FButton(
                size: FButtonSizeVariant.xs,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: () {
                  Clipboard.setData(ClipboardData(text: correction.corrected));
                  showFToast(
                    context: context,
                    title: const Text('已复制修改版'),
                  );
                },
                child: const Text('复制'),
              ),
              const SizedBox(width: 6),
              FButton(
                size: FButtonSizeVariant.xs,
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
          const SizedBox(height: 10),
          const FDivider(),
          const SizedBox(height: 10),
          if (scrollable)
            Expanded(child: SingleChildScrollView(child: bodyContent))
          else
            bodyContent,
        ],
      ),
    );
  }

  Widget _buildAnnotatedYourTextBox(
    BuildContext context,
    List<AnnotatedSegment> segments,
  ) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.secondary.withValues(alpha: 0.3),
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '你的译文',
            style: typography.xs.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 6),
          RichText(
            text: TextSpan(
              style: typography.sm.copyWith(height: 1.6),
              children: [
                for (final seg in segments)
                  if (seg.issueIndex == null)
                    TextSpan(text: seg.text)
                  else ...[
                    TextSpan(
                      text: seg.text,
                      style: typography.sm.copyWith(
                        height: 1.6,
                        decoration: TextDecoration.underline,
                        decorationColor: Colors.amber.shade700,
                        decorationThickness: 2,
                      ),
                    ),
                    TextSpan(
                      text: ' [${seg.issueIndex! + 1}] ',
                      style: typography.xs.copyWith(
                        fontWeight: FontWeight.w700,
                        color: Colors.amber.shade700,
                      ),
                    ),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDiffCorrectedBox(
    BuildContext context,
    List<DiffSegment> segments,
  ) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.secondary.withValues(alpha: 0.3),
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '批改后（差异高亮）',
            style: typography.xs.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 6),
          RichText(
            text: TextSpan(
              style: typography.sm.copyWith(height: 1.6),
              children: [
                for (final seg in segments)
                  switch (seg.kind) {
                    DiffKind.same => TextSpan(text: seg.text),
                    DiffKind.removed => TextSpan(
                      text: seg.text,
                      style: typography.sm.copyWith(
                        height: 1.6,
                        decoration: TextDecoration.lineThrough,
                        color: Colors.red.shade600,
                        backgroundColor: Colors.red.withValues(alpha: 0.12),
                      ),
                    ),
                    DiffKind.added => TextSpan(
                      text: seg.text,
                      style: typography.sm.copyWith(
                        height: 1.6,
                        fontWeight: FontWeight.w600,
                        color: Colors.green.shade700,
                        backgroundColor: Colors.green.withValues(alpha: 0.15),
                      ),
                    ),
                  },
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIssueItem(
    BuildContext context,
    int index,
    WritingIssue issue,
  ) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final qa = ensureIssueQa(issue);
    final isLight = colors.brightness == Brightness.light;
    final isFix = issue.kind == WritingIssueKind.correction;
    final kindBg = isFix
        ? (isLight ? const Color(0xFFFFF1F2) : const Color(0x33E11D48))
        : (isLight ? const Color(0xFFEEF2FF) : const Color(0x336366F1));
    final kindText = isFix
        ? (isLight ? const Color(0xFFBE123C) : const Color(0xFFFDA4AF))
        : (isLight ? const Color(0xFF4338CA) : const Color(0xFFA5B4FC));

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.secondary.withValues(alpha: 0.3),
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FBadge(
                variant: FBadgeVariant.secondary,
                child: Text('${index + 1}'),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: kindBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  issue.kind.labelZh,
                  style: typography.xs.copyWith(
                    fontWeight: FontWeight.w600,
                    color: kindText,
                  ),
                ),
              ),
              FBadge(
                variant: FBadgeVariant.outline,
                child: Text(issue.category.labelZh),
              ),
              if (issue.original.isNotEmpty)
                Text(
                  issue.original,
                  style: typography.xs.copyWith(
                    decoration: TextDecoration.lineThrough,
                    color: colors.mutedForeground,
                  ),
                ),
              const Icon(FIcons.arrowRight, size: 12),
              if (issue.suggestion.isNotEmpty)
                Text(
                  issue.suggestion,
                  style: typography.xs.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.green.shade700,
                  ),
                ),
              FButton(
                size: FButtonSizeVariant.xs,
                mainAxisSize: MainAxisSize.min,
                variant: _isIssueAdded(issue)
                    ? FButtonVariant.secondary
                    : FButtonVariant.ghost,
                prefix: Icon(
                  _isIssueAdded(issue) ? FIcons.check : FIcons.plus,
                  size: 12,
                ),
                onPress:
                    _isIssueAdded(issue) ? null : () => _saveIssueAsCard(issue),
                child: Text(_isIssueAdded(issue) ? '已加入卡片' : '收入卡片'),
              ),
            ],
          ),
          if (issue.explanation.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              issue.explanation,
              style: typography.xs.copyWith(color: colors.mutedForeground),
            ),
          ],
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.deepPurple.withValues(alpha: 0.06),
              border: Border.all(
                color: Colors.deepPurple.withValues(alpha: 0.25),
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    style: typography.xs,
                    children: [
                      TextSpan(
                        text: '问  ',
                        style: typography.xs.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Colors.deepPurple,
                        ),
                      ),
                      TextSpan(text: qa.question),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                Text.rich(
                  TextSpan(
                    style: typography.xs,
                    children: [
                      TextSpan(
                        text: '答  ',
                        style: typography.xs.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Colors.deepPurple,
                        ),
                      ),
                      TextSpan(text: qa.answer),
                    ],
                  ),
                ),
                if (qa.typingAnswer != null) ...[
                  const SizedBox(height: 6),
                  FBadge(
                    variant: FBadgeVariant.outline,
                    child: Text('Anki 拼写答案：${qa.typingAnswer}'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryPanel(
    BuildContext context, {
    required double? maxListHeight,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final query = _historySearchCtrl.text.trim().toLowerCase();

    final filtered = _history.where((item) {
      if (_onlyFavorites && !item.isFavorite) return false;
      if (query.isEmpty) return true;
      return item.sourceText.toLowerCase().contains(query) ||
          item.userTranslation.toLowerCase().contains(query);
    }).toList();

    final listWidget = filtered.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: Text(
                '暂无匹配历史记录',
                style: typography.xs.copyWith(color: colors.mutedForeground),
              ),
            ),
          )
        : ListView.separated(
            shrinkWrap: maxListHeight != null,
            itemCount: filtered.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = filtered[index];
              final isSelected = item.id == _selectedRecordId;
              return GestureDetector(
                onTap: () => _openRecord(item),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? colors.primary.withValues(alpha: 0.12)
                        : colors.secondary.withValues(alpha: 0.28),
                    border: Border.all(
                      color: isSelected ? colors.primary : colors.border,
                    ),
                    borderRadius: BorderRadius.circular(10),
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
                              children: [
                                FBadge(
                                  variant: FBadgeVariant.secondary,
                                  child: Text(
                                    item.direction == 'zh2en' ? '中译英' : '英译中',
                                  ),
                                ),
                                if (item.issues.isNotEmpty)
                                  FBadge(
                                    variant: FBadgeVariant.outline,
                                    child: Text('${item.issues.length}问答'),
                                  ),
                              ],
                            ),
                          ),
                          FButton.icon(
                            size: FButtonSizeVariant.xs,
                            variant: FButtonVariant.ghost,
                            onPress: () => _openRecord(item, retryMode: true),
                            child: const Icon(FIcons.rotateCw, size: 13),
                          ),
                          const SizedBox(width: 2),
                          FButton.icon(
                            size: FButtonSizeVariant.xs,
                            variant: item.isFavorite
                                ? FButtonVariant.primary
                                : FButtonVariant.ghost,
                            onPress: () async {
                              await widget.controller.repository
                                  .toggleFavoriteTranslation(item.id);
                              await _loadHistory();
                            },
                            child: const Icon(FIcons.star, size: 13),
                          ),
                          const SizedBox(width: 2),
                          FButton.icon(
                            size: FButtonSizeVariant.xs,
                            variant: FButtonVariant.ghost,
                            onPress: () async {
                              await widget.controller.repository
                                  .deleteTranslationRecord(item.id);
                              await _loadHistory();
                            },
                            child: const Icon(FIcons.trash2, size: 13),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        item.sourceText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typography.xs.copyWith(
                          fontWeight: FontWeight.w600,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        item.userTranslation,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typography.xs.copyWith(
                          color: colors.mutedForeground,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );

    return GlassSurface(
      glass: isGlassMode(widget.controller.settings),
      blur: 16,
      radius: 12,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '练习历史 (${filtered.length})',
                style: typography.xs.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              FButton(
                size: FButtonSizeVariant.xs,
                mainAxisSize: MainAxisSize.min,
                variant: _onlyFavorites
                    ? FButtonVariant.primary
                    : FButtonVariant.ghost,
                onPress: () => setState(() => _onlyFavorites = !_onlyFavorites),
                child: Text(_onlyFavorites ? '仅收藏' : '全部'),
              ),
              const SizedBox(width: 4),
              FButton(
                size: FButtonSizeVariant.xs,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _newBlankDraft,
                child: const Text('新建'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FTextField(
            control: FTextFieldControl.managed(
              controller: _historySearchCtrl,
              onChange: (_) => setState(() {}),
            ),
            hint: '搜索历史题目或译文...',
          ),
          const SizedBox(height: 8),
          if (maxListHeight != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxListHeight),
              child: listWidget,
            )
          else
            Expanded(child: listWidget),
        ],
      ),
    );
  }
}
