import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/ai_streaming.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/translation/translation_diff.dart';

const _builtInPrompts = [
  TranslationPrompt(
    id: 'builtin-0',
    level: 'B1',
    direction: 'zh2en',
    source: '每天坚持十五分钟的沉浸式练习，比周末突击三小时更有效。',
    reference:
        'Committing to fifteen minutes of immersive practice every day is more effective than cramming for three hours on the weekend.',
  ),
  TranslationPrompt(
    id: 'builtin-1',
    level: 'B2',
    direction: 'zh2en',
    source: '请详细说明一下你们是如何精简这个工作流程的。',
    reference:
        'Could you elaborate on how your team streamlined this workflow?',
  ),
  TranslationPrompt(
    id: 'builtin-2',
    level: 'B2',
    direction: 'en2zh',
    source:
        'Understanding cultural nuances helps you sound much more natural in daily conversations.',
    reference: '理解文化上的细微差别，能让你在日常对话中听起来更地道自然。',
  ),
  TranslationPrompt(
    id: 'builtin-3',
    level: 'B1',
    direction: 'en2zh',
    source:
        'Making mistakes is an inevitable part of building fluency, so keep your momentum alive.',
    reference: '犯错是提升流利度过程中不可避免的一部分，因此要保持学习势头。',
  ),
  TranslationPrompt(
    id: 'builtin-4',
    level: 'C1',
    direction: 'zh2en',
    source: '把数据保存在本地数据库里，可以明显降低网络延迟并保护用户隐私。',
    reference:
        'Storing data in a local database noticeably reduces network latency and protects user privacy.',
  ),
  TranslationPrompt(
    id: 'builtin-5',
    level: 'A2',
    direction: 'zh2en',
    source: '我每天早上喝完咖啡后都会复习二十个英文单词。',
    reference:
        'I review twenty English words every morning after drinking coffee.',
  ),
];

const _genLevels = ['A2', 'B1', 'B2', 'C1'];
const _genCounts = [1, 3, 5, 10];

/// Options chosen in the "AI 出题" sheet.
class _GenOptions {
  final String direction;
  final String level;
  final int count;
  final String topic;

  const _GenOptions({
    required this.direction,
    required this.level,
    required this.count,
    required this.topic,
  });
}

/// One question inside a 题组 (multi-question set), with its own answer box
/// and grading state.
class _SetItem {
  final TranslationPrompt prompt;
  final TextEditingController ctrl = TextEditingController();

  /// Answer-box focus, so Tab can jump between questions' blanks.
  final FocusNode focusNode = FocusNode(debugLabel: 'translation-set-item');
  WritingCorrectionResult? result;
  String? gradedText; // raw text that produced [result]
  bool grading = false;
  bool failed = false;

  /// Live feedback while [grading] (streamed comment and issues).
  final ValueNotifier<AiStreamUpdate?> stream = ValueNotifier(null);

  _SetItem(this.prompt);
}

/// Form shown in the "AI 出题" sheet. Pops with the chosen [_GenOptions].
class _GenerateSheet extends StatefulWidget {
  final _GenOptions initial;

  const _GenerateSheet({required this.initial});

  @override
  State<_GenerateSheet> createState() => _GenerateSheetState();
}

class _GenerateSheetState extends State<_GenerateSheet> {
  late String _direction = widget.initial.direction;
  late String _level = widget.initial.level;
  late int _count = widget.initial.count;
  late final TextEditingController _topicCtrl = TextEditingController(
    text: widget.initial.topic,
  );

  @override
  void dispose() {
    _topicCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const LxSectionTitle('方向'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            LxChip(
              label: '中译英',
              selected: _direction == 'zh2en',
              onTap: () => setState(() => _direction = 'zh2en'),
            ),
            LxChip(
              label: '英译中',
              selected: _direction == 'en2zh',
              onTap: () => setState(() => _direction = 'en2zh'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const LxSectionTitle('难度'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final level in _genLevels)
              LxChip(
                label: level,
                selected: _level == level,
                onTap: () => setState(() => _level = level),
              ),
          ],
        ),
        const SizedBox(height: 14),
        const LxSectionTitle('题数'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final count in _genCounts)
              LxChip(
                label: '$count',
                selected: _count == count,
                onTap: () => setState(() => _count = count),
              ),
          ],
        ),
        const SizedBox(height: 14),
        const LxSectionTitle('主题（可选）'),
        FTextField(
          control: FTextFieldControl.managed(controller: _topicCtrl),
          hint: '留空则每题随机主题，如：职场、旅行、科技',
        ),
        const SizedBox(height: 10),
        Text(
          '每次会参考你练过和生成过的题目，避免重复',
          style: _ts(context, size: 12, color: lx.textSubtle),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 48,
          width: double.infinity,
          child: FButton(
            onPress: () => Navigator.of(context).pop(
              _GenOptions(
                direction: _direction,
                level: _level,
                count: _count,
                topic: _topicCtrl.text.trim(),
              ),
            ),
            child: const Text('生成题目'),
          ),
        ),
      ],
    );
  }
}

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

  /// When set (inside 英语练习), the header shows a back button to the hub.
  final VoidCallback? onBack;

  const TranslationPage({super.key, required this.controller, this.onBack});

  @override
  State<TranslationPage> createState() => _TranslationPageState();
}

class _TranslationPageState extends State<TranslationPage> {
  static const _levels = ['全部', 'A2', 'B1', 'B2', 'C1', '自定义'];

  final TextEditingController _sourceController = TextEditingController();
  final TextEditingController _userController = TextEditingController();
  final TextEditingController _historySearchCtrl = TextEditingController();

  /// Single-question answer box focus (Tab to the next question refocuses).
  final FocusNode _userFocus = FocusNode(debugLabel: 'translation-user');

  String _selectedLevel = '全部';
  String _direction = 'zh2en';
  int _promptIndex = 0;
  String _currentTopic = '';

  bool _referenceRevealed = false;
  bool _correcting = false;

  /// Live feedback of the single-question correction in flight.
  final ValueNotifier<AiStreamUpdate?> _correctionStream = ValueNotifier(null);

  /// Live generated questions of the 出题 request in flight.
  final ValueNotifier<AiStreamUpdate?> _genStream = ValueNotifier(null);

  /// AI calls in flight; cancelled when the page closes.
  final Set<AiCancelToken> _liveCancels = {};
  bool _onlyFavorites = false;

  String? _currentReference;
  WritingCorrectionResult? _correction;
  String? _correctedBodySnapshot;
  int? _selectedRecordId;
  List<TranslationRecord> _history = [];
  final Set<String> _addedIssueKeys = {};
  int _lastDataVersion = 0;

  /// AI-generated question bank, newest first.
  List<TranslationPrompt> _generated = [];
  bool _generating = false;
  _GenOptions? _lastGenOptions;

  /// Open 题组 (multi-question set), or null in single-question mode.
  List<_SetItem>? _set;
  bool _setRevealAll = false;
  bool _setGrading = false;
  int _setGradeDone = 0;
  int _setGradeTotal = 0;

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
    for (final cancel in _liveCancels) {
      cancel.cancel();
    }
    _correctionStream.dispose();
    _genStream.dispose();
    _sourceController.dispose();
    _userController.dispose();
    _historySearchCtrl.dispose();
    _userFocus.dispose();
    if (_set != null) _retireItems(_set!);
    super.dispose();
  }

  /// Disposes the controllers of a closed set after the current frame, so the
  /// text fields that still reference them are unmounted first.
  void _retireItems(List<_SetItem> items) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final item in items) {
        item.ctrl.dispose();
        item.focusNode.dispose();
        item.stream.dispose();
      }
    });
  }

  /// Question pool for 换一题: AI-generated bank first (newest first), then
  /// built-ins, filtered by direction and level.
  List<TranslationPrompt> get _filteredPrompts {
    final all = [..._generated, ..._builtInPrompts];
    final byDirection = all.where((p) => p.direction == _direction).toList();
    final pool = byDirection.isNotEmpty ? byDirection : all;
    if (_selectedLevel == '全部' || _selectedLevel == '自定义') {
      return pool;
    }
    final byLevel = pool.where((p) => p.level == _selectedLevel).toList();
    return byLevel.isNotEmpty ? byLevel : pool;
  }

  /// Sources the AI must not repeat for [direction]: generated bank, then
  /// practice history (newest first), then built-ins. Deduplicated.
  List<String> _avoidSources(String direction) {
    final seen = <String>{};
    final out = <String>[];
    void add(String source) {
      final key = TranslationPrompt.normalizeSource(source);
      if (key.isEmpty || !seen.add(key)) return;
      out.add(source);
    }

    for (final p in _generated) {
      if (p.direction == direction) add(p.source);
    }
    for (final r in _history) {
      if (r.direction == direction) add(r.sourceText);
    }
    for (final p in _builtInPrompts) {
      if (p.direction == direction) add(p.source);
    }
    return out;
  }

  bool _needsGrading(_SetItem item) =>
      item.ctrl.text.trim().isNotEmpty &&
      (item.result == null || item.ctrl.text != item.gradedText);

  /// True when leaving the set would drop typed text that was never graded.
  bool _setHasUngraded() => _set != null && _set!.any(_needsGrading);

  List<TranslationRecord> get _filteredHistory {
    final query = _historySearchCtrl.text.trim().toLowerCase();
    return _history.where((item) {
      if (_onlyFavorites && !item.isFavorite) return false;
      if (query.isEmpty) return true;
      return item.sourceText.toLowerCase().contains(query) ||
          item.userTranslation.toLowerCase().contains(query);
    }).toList();
  }

  void _applyPrompt(TranslationPrompt prompt) {
    _sourceController.text = prompt.source;
    _currentReference = prompt.reference;
    _currentTopic = prompt.topic;
    _userController.clear();
    _referenceRevealed = false;
    _correction = null;
    _correctedBodySnapshot = null;
  }

  Future<void> _loadHistory() async {
    await _syncAddedCards();
    final records = await widget.controller.repository.listTranslationRecords();
    final bank = await widget.controller.repository.listGeneratedPrompts();
    if (!mounted) return;
    setState(() {
      _history = records;
      _generated = bank;
    });
  }

  void _selectLevel(String level) {
    setState(() {
      _selectedLevel = level;
      _promptIndex = 0;
      if (level == '自定义') {
        _sourceController.clear();
        _currentReference = null;
        _currentTopic = '';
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

  void _newPrompt() => _stepPrompt(1);

  /// Moves [delta] questions through the pool (Tab/Shift+Tab in the answer
  /// box), wrapping around the ends.
  void _stepPrompt(int delta) {
    final pool = _filteredPrompts;
    if (pool.isEmpty) return;
    setState(() {
      // Continue from the question on screen, so the pool can change under us
      // (bank reloads, direction switches) without skipping or repeating.
      final current = pool.indexWhere(
        (p) => p.source == _sourceController.text,
      );
      final from = current >= 0 ? current : _promptIndex;
      _promptIndex = (from + delta) % pool.length;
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
      _currentTopic = '';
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

  /// Ctrl/Cmd+Enter in an answer box means "grade now" instead of the
  /// newline a plain Enter inserts.
  static bool _isGradeShortcut(KeyDownEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    return keys.isControlPressed || keys.isMetaPressed;
  }

  /// Single-question answer box keys: Ctrl+Enter starts AI 批改， Tab jumps
  /// to the next question's blank (Shift+Tab back), plain Enter stays a
  /// newline. During IME composition Enter commits instead.
  KeyEventResult _handleEditorKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_isGradeShortcut(event)) {
      if (_userController.value.composing.isValid) {
        return KeyEventResult.ignored;
      }
      unawaited(_requestCorrection());
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      // Tabbing away mid-correction would orphan the in-flight result.
      if (_correcting) return KeyEventResult.handled;
      final backward = HardwareKeyboard.instance.isShiftPressed;
      _stepPrompt(backward ? -1 : 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _userFocus.requestFocus();
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 题组 answer box keys: Ctrl+Enter grades the set （全部批改）, Tab moves
  /// focus to the next question's blank (Shift+Tab back), wrapping around.
  KeyEventResult _handleSetItemKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final set = _set;
    if (set == null || index < 0 || index >= set.length) {
      return KeyEventResult.ignored;
    }
    if (_isGradeShortcut(event)) {
      if (set[index].ctrl.value.composing.isValid) {
        return KeyEventResult.ignored;
      }
      unawaited(_gradeAll());
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      final backward = HardwareKeyboard.instance.isShiftPressed;
      final next = (index + (backward ? -1 : 1)) % set.length;
      final target = set[next];
      target.focusNode.requestFocus();
      final targetContext = target.focusNode.context;
      if (targetContext != null) {
        unawaited(
          Scrollable.ensureVisible(
            targetContext,
            alignment: 0.15,
            duration: const Duration(milliseconds: 200),
          ),
        );
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _requestCorrection() async {
    final source = _sourceController.text.trim();
    final userBody = _userController.text.trim();
    if (source.isEmpty || userBody.isEmpty || _correcting) return;

    final cancel = AiCancelToken();
    _liveCancels.add(cancel);
    _correctionStream.value = null;
    setState(() => _correcting = true);

    final result = await widget.controller.aiClient.correctTranslation(
      settings: widget.controller.settings,
      direction: _direction,
      sourceText: source,
      userTranslation: userBody,
      referenceTranslation: _currentReference,
      onUpdate: (update) {
        if (mounted) _correctionStream.value = update;
      },
      cancel: cancel,
    );
    _liveCancels.remove(cancel);
    // The page closed mid-request: a cancelled call returns offline fallback
    // text, which must not be saved as a correction.
    if (cancel.isCancelled) return;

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
  // AI question generation
  // ---------------------------------------------------------------------------

  _GenOptions _defaultGenOptions() {
    final settingsLevel = widget.controller.settings.englishLevel;
    final level = _genLevels.contains(_selectedLevel)
        ? _selectedLevel
        : _genLevels.contains(settingsLevel)
        ? settingsLevel
        : 'B1';
    return _GenOptions(
      direction: _direction,
      level: level,
      count: _lastGenOptions?.count ?? 5,
      topic: _lastGenOptions?.topic ?? '',
    );
  }

  Future<_GenOptions?> _pickGenOptions(_GenOptions initial) {
    return showLxSheet<_GenOptions>(
      context,
      title: 'AI 出题',
      builder: (_) => _GenerateSheet(initial: initial),
    );
  }

  Future<void> _openGenerateSheet() async {
    if (_generating) return;
    final options = await _pickGenOptions(_defaultGenOptions());
    if (options != null) await _generate(options);
  }

  /// "再来一组": same options as last time, after confirming any ungraded text.
  Future<void> _startAnotherSet() async {
    if (_generating) return;
    if (!await _confirmDiscardSet()) return;
    final options = await _pickGenOptions(
      _lastGenOptions ?? _defaultGenOptions(),
    );
    if (options != null) await _generate(options);
  }

  Future<void> _generate(_GenOptions o) async {
    if (_generating) return;
    final cancel = AiCancelToken();
    _liveCancels.add(cancel);
    _genStream.value = null;
    setState(() {
      _generating = true;
      _lastGenOptions = o;
    });
    final result = await widget.controller.aiClient.generateTranslationPrompts(
      settings: widget.controller.settings,
      direction: o.direction,
      level: o.level,
      count: o.count,
      topic: o.topic,
      avoid: _avoidSources(o.direction),
      onUpdate: (update) {
        if (mounted) _genStream.value = update;
      },
      cancel: cancel,
    );
    _liveCancels.remove(cancel);
    if (cancel.isCancelled || !mounted) return;
    if (result.error != null || result.prompts.isEmpty) {
      setState(() => _generating = false);
      showFToast(context: context, title: Text(result.error ?? '生成失败，请重试'));
      return;
    }

    final prompts = result.prompts;
    await widget.controller.repository.addGeneratedPrompts(prompts);
    await _loadHistory();
    if (!mounted) return;
    setState(() => _generating = false);

    if (prompts.length < o.count) {
      showFToast(context: context, title: Text('已生成 ${prompts.length} 题'));
    }
    if (prompts.length == 1) {
      _showSingleGenerated(prompts.first);
    } else {
      _openSet(prompts);
    }
  }

  /// Loads one generated question into the normal single-question view.
  void _showSingleGenerated(TranslationPrompt prompt) {
    final old = _set;
    setState(() {
      _set = null;
      _setGrading = false;
      _setRevealAll = false;
      _direction = prompt.direction;
      _selectedLevel = prompt.level;
      final index = _filteredPrompts.indexWhere((p) => p.id == prompt.id);
      _promptIndex = index < 0 ? 0 : index;
      _selectedRecordId = null;
      _applyPrompt(prompt);
    });
    if (old != null) _retireItems(old);
  }

  void _openSet(List<TranslationPrompt> prompts) {
    final old = _set;
    setState(() {
      _set = [for (final p in prompts) _SetItem(p)];
      _setRevealAll = false;
      _setGrading = false;
      _setGradeDone = 0;
      _setGradeTotal = 0;
    });
    if (old != null) _retireItems(old);
  }

  void _exitSet() {
    final old = _set;
    if (old == null) return;
    setState(() {
      _set = null;
      _setRevealAll = false;
      _setGrading = false;
    });
    _retireItems(old);
  }

  /// Asks before dropping ungraded text. Resolves true when nothing would be
  /// lost or the user confirmed.
  Future<bool> _confirmDiscardSet() async {
    if (!_setHasUngraded()) return true;
    final leave = await showLxSheet<bool>(
      context,
      title: '退出题组？',
      builder: (sheetContext) {
        final lx = LxColors.of(sheetContext);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '还有未批改的译文，退出后不会保存。',
              style: _ts(
                sheetContext,
                size: 14,
                color: lx.textMuted,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FButton(
                    variant: FButtonVariant.outline,
                    onPress: () => Navigator.of(sheetContext).pop(false),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FButton(
                    variant: FButtonVariant.destructive,
                    onPress: () => Navigator.of(sheetContext).pop(true),
                    child: const Text('退出'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
    return leave == true;
  }

  /// Confirms, then leaves the set. Resolves false if the user cancelled.
  Future<bool> _prepareToLeaveSet() async {
    if (_set == null) return true;
    if (!await _confirmDiscardSet()) return false;
    _exitSet();
    return true;
  }

  /// Grades every answered item that is new or edited since its last grading.
  /// Up to three requests run at once; each result is saved as a record.
  Future<void> _gradeAll() async {
    final set = _set;
    if (set == null || _setGrading) return;
    final todo = set.where(_needsGrading).toList();
    if (todo.isEmpty) {
      showFToast(context: context, title: const Text('先写下至少一题的译文'));
      return;
    }

    setState(() {
      _setGrading = true;
      _setGradeDone = 0;
      _setGradeTotal = todo.length;
      for (final item in todo) {
        item.grading = true;
        item.failed = false;
      }
    });

    final queue = List<_SetItem>.of(todo);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        await _gradeItem(set, queue.removeAt(0));
      }
    }

    final workers = todo.length < 3 ? todo.length : 3;
    await Future.wait([for (var n = 0; n < workers; n++) worker()]);

    if (!mounted) return;
    if (identical(_set, set)) {
      setState(() => _setGrading = false);
      if (todo.every((item) => item.failed)) {
        showFToast(context: context, title: const Text('批改失败，请检查 AI 配置后重试'));
      }
    }
    await _loadHistory();
  }

  Future<void> _gradeItem(List<_SetItem> set, _SetItem item) async {
    final raw = item.ctrl.text;
    final body = raw.trim();
    final prompt = item.prompt;
    WritingCorrectionResult? result;
    final cancel = AiCancelToken();
    _liveCancels.add(cancel);
    item.stream.value = null;
    try {
      result = await widget.controller.aiClient.correctTranslation(
        settings: widget.controller.settings,
        direction: prompt.direction,
        sourceText: prompt.source,
        userTranslation: body,
        referenceTranslation: prompt.reference,
        onUpdate: (update) {
          if (mounted && identical(_set, set)) item.stream.value = update;
        },
        cancel: cancel,
      );
      _liveCancels.remove(cancel);
      if (cancel.isCancelled) return;
      await widget.controller.repository.saveTranslationRecord(
        direction: prompt.direction,
        sourceText: prompt.source,
        userTranslation: body,
        referenceTranslation: prompt.reference.isNotEmpty
            ? prompt.reference
            : result.corrected,
        correctedText: result.corrected,
        feedback: result.comment,
        issues: result.issues,
      );
    } catch (_) {
      result = null;
    }

    if (!mounted || !identical(_set, set)) return;
    setState(() {
      item.grading = false;
      _setGradeDone++;
      if (result != null) {
        item.result = result;
        item.gradedText = raw;
        item.failed = false;
      } else {
        item.failed = true;
      }
    });
  }

  int _pendingSetIssueCount(List<_SetItem> set) {
    var count = 0;
    for (final item in set) {
      final r = item.result;
      if (r == null) continue;
      count += r.issues.where((i) => !_isIssueAdded(i)).length;
    }
    return count;
  }

  Future<void> _saveAllSetIssues(List<_SetItem> set) async {
    var total = 0;
    var skipped = 0;
    for (final item in set) {
      final r = item.result;
      if (r == null) continue;
      for (final issue in r.issues) {
        if (_isIssueAdded(issue)) continue;
        final added = await _addCardFor(
          issue,
          sourceText: item.prompt.source,
          direction: item.prompt.direction,
        );
        if (added) {
          total++;
        } else {
          skipped++;
        }
      }
    }
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    if (total == 0) {
      showFToast(
        context: context,
        title: Text(skipped == 0 ? '这些问答均已加入卡片' : '这些卡片都已存在'),
      );
      return;
    }
    setState(() {});
    showFToast(
      context: context,
      title: Text('已将 $total 条问答收入卡片'),
      description: const Text('可在「卡片整理」中统一管理'),
    );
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
    final set = _set;
    final inSet = set != null;
    final shownDirection = set != null
        ? set.first.prompt.direction
        : _direction;
    final directionLabel = shownDirection == 'zh2en' ? '中译英' : '英译中';
    final levelLabel = set != null
        ? set.first.prompt.level
        : _selectedLevel == '全部'
        ? '全部级别'
        : _selectedLevel;
    final canShuffle = _selectedLevel != '自定义';
    final history = LxIconAction(
      icon: FIcons.history,
      tooltip: '练习历史',
      badge: _history.isEmpty ? null : '${_history.length}',
      onPress: _openHistorySheet,
    );

    final List<Widget> actions;
    if (compact) {
      actions = [
        if (!inSet) ...[
          _generateAction(compact: true),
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
        ],
        history,
      ];
    } else {
      actions = [
        if (!inSet) ...[
          _generateAction(compact: false),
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
        ],
        if (!wide) history,
      ];
    }

    return LxPageHeader(
      title: '翻译练习',
      leading: widget.onBack == null
          ? null
          : LxIconAction(
              icon: FIcons.arrowLeft,
              tooltip: '返回英语练习',
              onPress: widget.onBack,
            ),
      subtitle: set != null
          ? '题组 · $directionLabel · $levelLabel · ${set.length} 题'
          : '$directionLabel · $levelLabel',
      actions: actions,
      bottom: inSet
          ? null
          : LxChipBar(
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

  /// "AI 出题" header action: icon on phone, labelled button on desktop.
  Widget _generateAction({required bool compact}) {
    if (compact) {
      return LxIconAction(
        icon: FIcons.sparkles,
        tooltip: _generating ? '出题中...' : 'AI 出题',
        onPress: _generating ? null : _openGenerateSheet,
      );
    }
    return FButton(
      size: FButtonSizeVariant.sm,
      mainAxisSize: MainAxisSize.min,
      variant: FButtonVariant.outline,
      prefix: _generating
          ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
          : const Icon(FIcons.sparkles, size: 15),
      onPress: _generating ? null : _openGenerateSheet,
      child: Text(_generating ? '出题中...' : 'AI 出题'),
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
      child: RepaintBoundary(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_generating) ...[
                  _buildGeneratingCard(context),
                  const SizedBox(height: 12),
                ],
                if (_set != null)
                  _buildSetWorkspace(context, _set!)
                else ...[
                  _buildTaskCard(context),
                  const SizedBox(height: 12),
                  _buildEditorCard(context, compact: compact),
                  if (_correcting) ...[
                    const SizedBox(height: 12),
                    _buildStreamingCorrection(context),
                  ] else if (_correction != null) ...[
                    const SizedBox(height: 12),
                    _buildCorrectionPanel(context),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The 出题 progress: each question appears as soon as it has arrived.
  Widget _buildGeneratingCard(BuildContext context) {
    final lx = LxColors.of(context);
    return LxCard(
      muted: true,
      child: ValueListenableBuilder<AiStreamUpdate?>(
        valueListenable: _genStream,
        builder: (context, update, _) {
          final items = update?.items ?? const <Map<String, dynamic>>[];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      items.isEmpty
                          ? 'AI 正在出题…'
                          : 'AI 正在出题…已完成 ${items.length} 题',
                      style: _ts(
                        context,
                        size: 14,
                        color: lx.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              for (final item in items) ...[
                const SizedBox(height: 8),
                _StreamedQuestionPreview(item: item),
              ],
            ],
          );
        },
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
    final topicPill = _currentTopic.isEmpty || _selectedLevel == '自定义'
        ? null
        : _Pill(label: _currentTopic, fg: lx.textMuted, bg: lx.surfaceMuted);
    final refToggle = hasReference && !hasCorrection
        ? _ReferenceToggle(
            label: showReference ? '隐藏参考' : '显示参考',
            icon: showReference ? FIcons.eyeOff : FIcons.eye,
            onTap: () =>
                setState(() => _referenceRevealed = !_referenceRevealed),
          )
        : null;

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LxSectionTitle(
            '题目',
            trailing: topicPill == null && refToggle == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (topicPill != null) topicPill,
                      if (topicPill != null && refToggle != null)
                        const SizedBox(width: 6),
                      if (refToggle != null) refToggle,
                    ],
                  ),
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
              child: LxSelectable(
                child: _buildPromptBlock(context, lx, _sourceController.text),
              ),
            ),
          if (showReference) ...[
            const SizedBox(height: 12),
            LxSelectable(
              child: _buildReferenceBox(
                context,
                lx,
                _currentReference!,
                speakId: 'tr-ref:single',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPromptBlock(BuildContext context, LxColors lx, String text) {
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
              text,
              style: _ts(context, size: 15, color: lx.text, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReferenceBox(
    BuildContext context,
    LxColors lx,
    String text, {
    String label = '参考译文',
    required String speakId,
  }) {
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
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: _ts(context, size: 12, color: lx.textSubtle),
                ),
              ),
              // Speaks the English part of the reference; none for Chinese.
              LxSpeakInline(
                text: TtsService.englishForSpeech(text) ?? '',
                id: speakId,
                lineHeight: 18,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            text,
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
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _handleEditorKey,
            child: FTextField.multiline(
              control: FTextFieldControl.managed(
                controller: _userController,
                onChange: (_) => setState(() {}),
              ),
              focusNode: _userFocus,
              minLines: 6,
              maxLines: 10,
              hint: _direction == 'zh2en'
                  ? '在这里输入你的英文译文（Ctrl+Enter 批改，Tab 下一题）...'
                  : '在这里输入你的中文译文（Ctrl+Enter 批改，Tab 下一题）...',
            ),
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

  /// Stores one issue as a study card. [sourceText] and [direction] default to
  /// the single-question view; 题组 items pass their own.
  /// Returns false when a card with the same front already existed.
  Future<bool> _addCardFor(
    WritingIssue issue, {
    required String sourceText,
    required String direction,
  }) async {
    final qa = ensureIssueQa(issue);
    final added = await addIssueCard(
      widget.controller.repository,
      issue,
      source: 'translation',
      sourceLabel: sourceText,
      tags: ['翻译练习', direction == 'zh2en' ? '中译英' : '英译中', issue.category.name],
      originTitle: '翻译练习',
      originContext: sourceText,
    );
    _addedIssueKeys.add(_issueKey(issue));
    if (qa.question.trim().isNotEmpty) {
      _addedIssueKeys.add(qa.question.trim());
    }
    return added;
  }

  Future<void> _saveIssueAsCard(
    WritingIssue issue, {
    String? sourceText,
    String? direction,
  }) async {
    if (_isIssueAdded(issue)) return;
    final added = await _addCardFor(
      issue,
      sourceText: sourceText ?? _sourceController.text.trim(),
      direction: direction ?? _direction,
    );
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    setState(() {});
    if (!added) {
      showFToast(context: context, title: const Text('卡片已存在'));
      return;
    }
    showFToast(
      context: context,
      title: const Text('已收入卡片整理'),
      description: Text(
        widget.controller.settings.ankiEnabled
            ? '可在「卡片整理」中编辑并预留同步 Anki'
            : '可在「卡片整理」中编辑',
      ),
    );
  }

  Future<void> _saveAllIssuesAsCards(
    List<WritingIssue> issues, {
    String? sourceText,
    String? direction,
  }) async {
    final pending = issues.where((i) => !_isIssueAdded(i)).toList();
    if (pending.isEmpty) {
      if (!mounted) return;
      showFToast(context: context, title: const Text('这些问答均已加入卡片'));
      return;
    }
    var added = 0;
    for (final issue in pending) {
      if (await _addCardFor(
        issue,
        sourceText: sourceText ?? _sourceController.text.trim(),
        direction: direction ?? _direction,
      )) {
        added++;
      }
    }
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    setState(() {});
    if (added == 0) {
      showFToast(context: context, title: const Text('这些卡片都已存在'));
      return;
    }
    showFToast(
      context: context,
      title: Text(
        added == pending.length
            ? '已将 $added 条问答收入卡片'
            : '已将 $added 条问答收入卡片，跳过 ${pending.length - added} 条已存在的',
      ),
      description: const Text('可在「卡片整理」中统一管理'),
    );
  }

  // ---------------------------------------------------------------------------
  // Correction results
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // 题组 (multi-question set): set card plus one card per question
  // ---------------------------------------------------------------------------

  Widget _buildSetWorkspace(BuildContext context, List<_SetItem> set) {
    final setGraded = set.any((i) => i.result != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSetCard(context, set),
        for (var i = 0; i < set.length; i++) ...[
          const SizedBox(height: 12),
          _buildSetItemCard(context, i, set[i], setGraded),
        ],
      ],
    );
  }

  Widget _buildSetCard(BuildContext context, List<_SetItem> set) {
    final lx = LxColors.of(context);
    final answered = set.where((i) => i.ctrl.text.trim().isNotEmpty).length;
    final graded = set.where((i) => i.result != null).toList();
    final totalIssues = graded.fold<int>(
      0,
      (n, i) => n + i.result!.issues.length,
    );
    final pending = _pendingSetIssueCount(set);
    final canGrade = !_setGrading && set.any(_needsGrading);

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LxSectionTitle(
            '题组练习',
            trailing: _CountPill(label: '已作答 $answered/${set.length}'),
          ),
          LxNoSelect(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  onPress: canGrade ? _gradeAll : null,
                  prefix: _setGrading
                      ? const FCircularProgress(
                          size: FCircularProgressSizeVariant.sm,
                        )
                      : const Icon(FIcons.sparkles, size: 15),
                  child: Text(
                    _setGrading
                        ? '批改中 $_setGradeDone/$_setGradeTotal...'
                        : '全部批改',
                  ),
                ),
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  prefix: Icon(
                    _setRevealAll ? FIcons.eyeOff : FIcons.eye,
                    size: 14,
                  ),
                  onPress: () => setState(() => _setRevealAll = !_setRevealAll),
                  child: Text(_setRevealAll ? '隐藏答案' : '显示全部答案'),
                ),
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  prefix: const Icon(FIcons.rotateCw, size: 13),
                  onPress: _generating || _setGrading ? null : _startAnotherSet,
                  child: const Text('再来一组'),
                ),
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  onPress: _prepareToLeaveSet,
                  child: const Text('退出题组'),
                ),
              ],
            ),
          ),
          if (graded.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '已批改 ${graded.length} 题 · 共 $totalIssues 个问题',
                    style: _ts(context, size: 13, color: lx.textMuted),
                  ),
                ),
                if (totalIssues > 0)
                  LxNoSelect(
                    child: FButton(
                      size: FButtonSizeVariant.sm,
                      mainAxisSize: MainAxisSize.min,
                      variant: pending == 0
                          ? FButtonVariant.secondary
                          : FButtonVariant.outline,
                      prefix: Icon(
                        pending == 0 ? FIcons.check : FIcons.plus,
                        size: 13,
                      ),
                      onPress: pending == 0
                          ? null
                          : () => _saveAllSetIssues(set),
                      child: Text(pending == 0 ? '已全部加入卡片' : '全部问题收入卡片'),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  ({String label, Color fg, Color bg}) _itemStatus(LxColors lx, _SetItem item) {
    final result = item.result;
    if (item.grading) {
      return (label: '批改中', fg: lx.accent, bg: lx.accentSoft);
    }
    if (item.failed) {
      return (label: '批改失败', fg: lx.danger, bg: lx.dangerSoft);
    }
    if (result != null) {
      if (item.ctrl.text != item.gradedText) {
        return (label: '已修改', fg: lx.warning, bg: lx.warningSoft);
      }
      if (result.issues.isEmpty) {
        return (label: '零问题', fg: lx.success, bg: lx.successSoft);
      }
      return (
        label: '${result.issues.length} 个问题',
        fg: lx.warning,
        bg: lx.warningSoft,
      );
    }
    if (item.ctrl.text.trim().isEmpty) {
      return (label: '未作答', fg: lx.textSubtle, bg: lx.surfaceMuted);
    }
    return (label: '已作答', fg: lx.textMuted, bg: lx.surfaceMuted);
  }

  Widget _buildSetItemCard(
    BuildContext context,
    int index,
    _SetItem item,
    bool setGraded,
  ) {
    final lx = LxColors.of(context);
    final prompt = item.prompt;
    final answered = item.ctrl.text.trim().isNotEmpty;
    final result = item.result;
    final showReference =
        _setRevealAll || result != null || (setGraded && !answered);
    final status = _itemStatus(lx, item);

    return LxCard(
      key: ValueKey('set-item-$index'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '第 ${index + 1} 题',
                style: _ts(
                  context,
                  size: 14,
                  color: lx.text,
                  weight: FontWeight.w700,
                ),
              ),
              if (prompt.topic.isNotEmpty) ...[
                const SizedBox(width: 8),
                _Pill(label: prompt.topic, fg: lx.accent, bg: lx.accentSoft),
              ],
              const Spacer(),
              _Pill(label: status.label, fg: status.fg, bg: status.bg),
            ],
          ),
          const SizedBox(height: 10),
          LxSelectable(child: _buildPromptBlock(context, lx, prompt.source)),
          const SizedBox(height: 10),
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (node, event) => _handleSetItemKey(index, event),
            child: FTextField.multiline(
              control: FTextFieldControl.managed(
                controller: item.ctrl,
                onChange: (_) => setState(() {}),
              ),
              focusNode: item.focusNode,
              minLines: 3,
              maxLines: 8,
              hint: prompt.direction == 'zh2en'
                  ? '输入英文译文…（Tab 下一题）'
                  : '输入中文译文…（Tab 下一题）',
            ),
          ),
          if (showReference) ...[
            const SizedBox(height: 10),
            LxSelectable(
              child: _buildReferenceBox(
                context,
                lx,
                prompt.reference,
                label: !answered && setGraded ? '未作答 · 参考答案' : '参考译文',
                speakId: 'tr-ref:$index',
              ),
            ),
          ],
          if (item.grading) ...[
            const SizedBox(height: 12),
            ValueListenableBuilder<AiStreamUpdate?>(
              valueListenable: item.stream,
              builder: (context, update, _) => _StreamingFeedback(
                text: update?.text ?? '',
                items: update?.items ?? const <Map<String, dynamic>>[],
                waitingLabel: '批改中…',
              ),
            ),
          ] else if (result != null) ...[
            const SizedBox(height: 12),
            LxSelectable(child: _buildSetItemResult(context, lx, item, result)),
          ],
        ],
      ),
    );
  }

  /// Feedback, your-text vs corrected diff and issue list for one 题组 item.
  Widget _buildSetItemResult(
    BuildContext context,
    LxColors lx,
    _SetItem item,
    WritingCorrectionResult result,
  ) {
    final prompt = item.prompt;
    final graded = item.gradedText ?? '';
    final yourSegments = annotateUserText(graded, result.issues);
    final diffSegments = computeWordDiff(graded, result.corrected);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (result.comment.isNotEmpty) ...[
          _buildFeedbackBox(context, lx, result.comment),
          const SizedBox(height: 10),
        ],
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
              corrected: result.corrected,
              speakId: 'tr-corr:${prompt.id}',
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
        const SizedBox(height: 10),
        if (result.issues.isEmpty)
          _buildNoIssuesBox(context, lx)
        else
          for (var i = 0; i < result.issues.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _buildIssueItem(
                context,
                lx,
                i,
                result.issues[i],
                sourceText: prompt.source,
                direction: prompt.direction,
              ),
            ),
      ],
    );
  }

  /// The correction while it streams in: the comment with a caret, then each
  /// issue as it is complete. Swapped for the full panel in the same place.
  Widget _buildStreamingCorrection(BuildContext context) {
    return LxCard(
      child: ValueListenableBuilder<AiStreamUpdate?>(
        valueListenable: _correctionStream,
        builder: (context, update, _) {
          final text = update?.text ?? '';
          final items = update?.items ?? const <Map<String, dynamic>>[];
          return _StreamingFeedback(
            text: text,
            items: items,
            waitingLabel: '正在批改，通常需要几秒钟…',
          );
        },
      ),
    );
  }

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
                      corrected: correction.corrected,
                      speakId: 'tr-corr:single',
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
    Widget? trailing,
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
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: _ts(
                    context,
                    size: 12,
                    color: lx.textSubtle,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailing != null) trailing,
            ],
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
    List<DiffSegment> segments, {
    required String corrected,
    required String speakId,
  }) {
    final base = _ts(context, size: 14, color: lx.text, height: 1.6);
    return _buildBoxShell(
      context,
      lx,
      label: '批改后（差异高亮）',
      trailing: LxSpeakInline(
        text: TtsService.englishForSpeech(corrected) ?? '',
        id: speakId,
        lineHeight: 18,
      ),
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
    WritingIssue issue, {
    String? sourceText,
    String? direction,
  }) {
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
                  onPress: added
                      ? null
                      : () => _saveIssueAsCard(
                          issue,
                          sourceText: sourceText,
                          direction: direction,
                        ),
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
                    label: widget.controller.settings.ankiEnabled
                        ? 'Anki 拼写答案：${qa.typingAnswer}'
                        : '拼写答案：${qa.typingAnswer}',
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
          onTap: () async {
            if (!await _prepareToLeaveSet()) return;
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
      onTap: () async {
        if (!await _prepareToLeaveSet()) return;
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
                  onPress: () async {
                    if (!await _prepareToLeaveSet()) return;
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

/// Live feedback text plus the issues that have arrived so far.
class _StreamingFeedback extends StatelessWidget {
  final String text;
  final List<Map<String, dynamic>> items;
  final String waitingLabel;

  const _StreamingFeedback({
    required this.text,
    required this.items,
    required this.waitingLabel,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final body = _ts(
      context,
      size: 14,
      color: lx.text,
      weight: FontWeight.w400,
    );
    if (text.isEmpty && items.isEmpty) {
      return Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: FCircularProgress(size: FCircularProgressSizeVariant.sm),
          ),
          const SizedBox(width: 10),
          Text(
            waitingLabel,
            style: _ts(context, size: 14, color: lx.textMuted),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (text.isNotEmpty)
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: text),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 2),
                    child: AiStreamingCaret(color: lx.accent),
                  ),
                ),
              ],
            ),
            style: body,
          ),
        for (final item in items) ...[
          const SizedBox(height: 8),
          _StreamedIssuePreview(item: item),
        ],
      ],
    );
  }
}

/// One issue that has arrived: the learner's words, the suggestion and why.
class _StreamedIssuePreview extends StatelessWidget {
  final Map<String, dynamic> item;

  const _StreamedIssuePreview({required this.item});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final original = item['original']?.toString().trim() ?? '';
    final suggestion = item['suggestion']?.toString().trim() ?? '';
    final explanation = item['explanation']?.toString().trim() ?? '';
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
            [original, if (suggestion.isNotEmpty) '→ $suggestion'].join('  '),
            style: _ts(
              context,
              size: 14,
              color: lx.text,
              weight: FontWeight.w600,
            ),
          ),
          if (explanation.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              explanation,
              style: _ts(context, size: 13, color: lx.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// One generated question that has arrived: its source sentence and topic.
class _StreamedQuestionPreview extends StatelessWidget {
  final Map<String, dynamic> item;

  const _StreamedQuestionPreview({required this.item});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final source = item['source']?.toString().trim() ?? '';
    final topic = item['topic']?.toString().trim() ?? '';
    return Text(
      topic.isEmpty ? source : '$source  · $topic',
      style: _ts(context, size: 13, color: lx.textMuted),
    );
  }
}
