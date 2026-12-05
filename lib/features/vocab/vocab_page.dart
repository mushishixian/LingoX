import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';

class VocabPage extends StatefulWidget {
  final AppController controller;

  const VocabPage({super.key, required this.controller});

  @override
  State<VocabPage> createState() => _VocabPageState();
}

class _VocabPageState extends State<VocabPage> {
  final TextEditingController _spellingCtrl = TextEditingController();

  List<VocabWord> _queue = [];
  List<VocabWord> _allWords = [];
  VocabStats _stats = const VocabStats(
    totalWords: 0,
    dueToday: 0,
    masteredWords: 0,
    reviewedToday: 0,
  );
  MaiMemoStudyProgress? _maimemoProgress;

  bool _revealed = false;
  bool _loading = true;
  bool _spellingMode = false;
  bool? _spellingCorrect;

  bool _syncingMaiMemo = false;
  bool _exportingNotepad = false;
  bool _generatingMnemonic = false;
  bool _syncingNote = false;

  int _sessionCompleted = 0;
  int _sessionTotal = 0;

  final Map<int, AiMnemonicResult> _mnemonicCache = {};
  int _lastDataVersion = 0;

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    widget.controller.addListener(_onControllerChanged);
    _loadSession();
  }

  void _onControllerChanged() {
    final v = widget.controller.dataVersion;
    if (v != _lastDataVersion) {
      _lastDataVersion = v;
      _loadSession();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _spellingCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSession() async {
    setState(() => _loading = true);
    final limit = widget.controller.settings.dailyNewWords.clamp(5, 100);
    final queue = await widget.controller.repository.getTodayVocabQueue(
      limit: limit,
    );
    final all = await widget.controller.repository.listVocabWords();
    final stats = await widget.controller.repository.getVocabStats();
    if (!mounted) return;
    setState(() {
      _queue = queue;
      _allWords = all;
      _stats = stats;
      _sessionTotal = queue.length;
      _sessionCompleted = 0;
      _revealed = false;
      _spellingCorrect = null;
      _spellingCtrl.clear();
      _loading = false;
    });
  }

  Future<void> _submitRating(ReviewRating rating) async {
    if (_queue.isEmpty) return;
    final current = _queue.first;
    final res = await widget.controller.repository.submitVocabReview(
      current.id,
      rating,
    );
    final all = await widget.controller.repository.listVocabWords();
    final stats = await widget.controller.repository.getVocabStats();
    if (!mounted) return;

    setState(() {
      _queue = _queue.sublist(1);
      if (res.requeueInSession) {
        final insertAt = _queue.length >= 2 ? 2 : _queue.length;
        _queue.insert(insertAt, res.word);
      } else {
        _sessionCompleted++;
      }
      _allWords = all;
      _stats = stats;
      _revealed = false;
      _spellingCorrect = null;
      _spellingCtrl.clear();
    });
  }

  Future<void> _pullFromMaiMemo() async {
    if (_syncingMaiMemo) return;
    setState(() => _syncingMaiMemo = true);
    try {
      final settings = widget.controller.settings;
      final test = await widget.controller.maimemoClient.testConnection(
        settings,
      );
      if (!test.ok) {
        if (!mounted) return;
        setState(() => _syncingMaiMemo = false);
        showFToast(
          context: context,
          title: const Text('墨墨连接失败'),
          description: Text(test.message),
        );
        return;
      }

      final todayItems = await widget.controller.maimemoClient.getTodayItems(
        settings,
        limit: 20,
      );
      final existing = await widget.controller.repository.listVocabWords();
      final existingSet = existing.map((w) => w.word.toLowerCase()).toSet();

      var imported = 0;
      for (final item in todayItems) {
        if (!existingSet.contains(item.spelling.toLowerCase())) {
          await widget.controller.repository.addVocabWord(
            word: item.spelling,
            phonetic: '',
            partOfSpeech: item.isNew ? '墨墨新词' : '墨墨复习',
            meaningZh: '点击下方「AI 生成助记与例句」可自动补全释义与例句',
            exampleEn: '',
            exampleZh: '',
          );
          imported++;
        }
      }

      if (!mounted) return;
      setState(() {
        _maimemoProgress = test.progress;
        _syncingMaiMemo = false;
      });
      await _loadSession();
      if (!mounted) return;
      showFToast(
        context: context,
        title: Text('已同步墨墨今日学习 (${todayItems.length} 词)'),
        description: Text(
          imported > 0 ? '新增导入 $imported 个词到训练队列' : '今日墨墨词已在本地队列中',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _syncingMaiMemo = false);
      showFToast(
        context: context,
        title: const Text('拉取墨墨失败'),
        description: Text('$e'),
      );
    }
  }

  Future<void> _pullStickingFromMaiMemo() async {
    if (_syncingMaiMemo) return;
    setState(() => _syncingMaiMemo = true);
    try {
      final records = await widget.controller.maimemoClient.queryStudyRecords(
        widget.controller.settings,
        tag: 'STICKING',
        limit: 20,
      );
      final existing = await widget.controller.repository.listVocabWords();
      final existingSet = existing.map((w) => w.word.toLowerCase()).toSet();

      var imported = 0;
      for (final item in records) {
        if (!existingSet.contains(item.spelling.toLowerCase())) {
          await widget.controller.repository.addVocabWord(
            word: item.spelling,
            phonetic: '',
            partOfSpeech: '墨墨顽固词 (已学${item.studyCount}次)',
            meaningZh: '点击下方「AI 生成助记与例句」可自动补全释义与例句',
            exampleEn: '',
            exampleZh: '',
          );
          imported++;
        }
      }

      if (!mounted) return;
      setState(() => _syncingMaiMemo = false);
      await _loadSession();
      if (!mounted) return;
      showFToast(
        context: context,
        title: Text(records.isEmpty ? '暂无墨墨顽固词' : '已拉取 ${records.length} 个顽固词'),
        description: Text(
          records.isEmpty
              ? '墨墨账号中暂无 STICKING 顽固词记录'
              : (imported > 0 ? '新增导入 $imported 个词到训练队列' : '顽固词已在本地队列中'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _syncingMaiMemo = false);
      showFToast(
        context: context,
        title: const Text('拉取顽固词失败'),
        description: Text('$e'),
      );
    }
  }

  Future<void> _exportToMaiMemoNotepad() async {
    if (_exportingNotepad || _allWords.isEmpty) return;
    setState(() => _exportingNotepad = true);
    try {
      final content = _allWords.map((w) => w.word).join('\n');
      final now = DateTime.now();
      final title =
          'LingoX 词库 (${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')})';
      final notepad = await widget.controller.maimemoClient.createNotepad(
        widget.controller.settings,
        title: title,
        content: content,
      );
      if (!mounted) return;
      setState(() => _exportingNotepad = false);
      showFToast(
        context: context,
        title: Text('已导出云词本「${notepad.title}」'),
        description: Text('共导出 ${_allWords.length} 个单词到墨墨'),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _exportingNotepad = false);
      showFToast(
        context: context,
        title: const Text('导出到墨墨失败'),
        description: Text('$e'),
      );
    }
  }

  Future<void> _generateAiMnemonic(VocabWord word) async {
    if (_generatingMnemonic) return;
    setState(() => _generatingMnemonic = true);
    final res = await widget.controller.aiClient.generateMnemonic(
      settings: widget.controller.settings,
      word: word.word,
      meaningZh: word.meaningZh,
    );
    if (!mounted) return;
    setState(() {
      _generatingMnemonic = false;
      _mnemonicCache[word.id] = res;
    });
  }

  Future<void> _writeMnemonicToMaiMemo(VocabWord word, String note) async {
    if (_syncingNote) return;
    setState(() => _syncingNote = true);
    final res = await widget.controller.maimemoClient.syncMnemonicNote(
      widget.controller.settings,
      word: word.word,
      note: note,
    );
    if (!mounted) return;
    setState(() => _syncingNote = false);
    showFToast(
      context: context,
      title: Text(res.ok ? '助记已同步墨墨' : '同步失败'),
      description: Text(res.message),
    );
  }

  Future<void> _advanceInMaiMemo(VocabWord word) async {
    final res = await widget.controller.maimemoClient.advanceWordBySpelling(
      widget.controller.settings,
      word.word,
    );
    if (!mounted) return;
    showFToast(
      context: context,
      title: Text(res.ok ? '墨墨提前复习' : '操作提示'),
      description: Text(res.message),
    );
  }

  void _checkSpelling(VocabWord word) {
    final input = _spellingCtrl.text.trim().toLowerCase();
    final target = word.word.trim().toLowerCase();
    setState(() {
      _spellingCorrect = input == target;
      _revealed = true;
    });
  }

  Future<void> _showAddWordDialog() async {
    final wordCtrl = TextEditingController();
    final phoneticCtrl = TextEditingController();
    final posCtrl = TextEditingController(text: 'n. / v.');
    final meaningCtrl = TextEditingController();
    final exEnCtrl = TextEditingController();
    final exZhCtrl = TextEditingController();

    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => FDialog(
        style: style,
        animation: animation,
        title: const Text('添加生词到词库'),
        body: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FTextField(
                control: FTextFieldControl.managed(controller: wordCtrl),
                label: const Text('单词'),
                hint: '例如：ephemeral',
              ),
              const SizedBox(height: 8),
              FTextField(
                control: FTextFieldControl.managed(controller: phoneticCtrl),
                label: const Text('音标'),
                hint: '例如：/ɪˈfemərəl/',
              ),
              const SizedBox(height: 8),
              FTextField(
                control: FTextFieldControl.managed(controller: posCtrl),
                label: const Text('词性'),
              ),
              const SizedBox(height: 8),
              FTextField(
                control: FTextFieldControl.managed(controller: meaningCtrl),
                label: const Text('中文释义'),
                hint: '例如：短暂的；瞬息的',
              ),
              const SizedBox(height: 8),
              FTextField(
                control: FTextFieldControl.managed(controller: exEnCtrl),
                label: const Text('英文例句'),
              ),
              const SizedBox(height: 8),
              FTextField(
                control: FTextFieldControl.managed(controller: exZhCtrl),
                label: const Text('例句翻译'),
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
              final w = wordCtrl.text.trim();
              final m = meaningCtrl.text.trim();
              if (w.isEmpty || m.isEmpty) return;
              await widget.controller.repository.addVocabWord(
                word: w,
                phonetic: phoneticCtrl.text.trim(),
                partOfSpeech: posCtrl.text.trim(),
                meaningZh: m,
                exampleEn: exEnCtrl.text.trim(),
                exampleZh: exZhCtrl.text.trim(),
              );
              if (context.mounted) Navigator.of(context).pop();
              await _loadSession();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );

    wordCtrl.dispose();
    phoneticCtrl.dispose();
    posCtrl.dispose();
    meaningCtrl.dispose();
    exEnCtrl.dispose();
    exZhCtrl.dispose();
  }

  Future<void> _showBatchImportDialog() async {
    final batchCtrl = TextEditingController();

    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => FDialog(
        style: style,
        animation: animation,
        title: const Text('批量导入单词'),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '每行一个词，支持「word - 中文释义」或纯英文单词：',
              style: context.theme.typography.xs.copyWith(
                color: context.theme.colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 8),
            FTextField.multiline(
              control: FTextFieldControl.managed(controller: batchCtrl),
              minLines: 5,
              maxLines: 8,
              hint: 'ephemeral - 短暂的\nserendipity - 意外之喜\nubiquitous',
            ),
          ],
        ),
        actions: [
          FButton(
            variant: FButtonVariant.outline,
            onPress: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FButton(
            onPress: () async {
              final lines = batchCtrl.text
                  .split('\n')
                  .map((l) => l.trim())
                  .where((l) => l.isNotEmpty);
              var added = 0;
              for (final line in lines) {
                final parts = line.split(RegExp(r'\s*[-:：]\s*'));
                final word = parts.first.trim();
                final meaning = parts.length > 1
                    ? parts.sublist(1).join(' ').trim()
                    : '待补充释义';
                if (word.isEmpty) continue;
                await widget.controller.repository.addVocabWord(
                  word: word,
                  phonetic: '',
                  partOfSpeech: 'vocab',
                  meaningZh: meaning,
                  exampleEn: '',
                  exampleZh: '',
                );
                added++;
              }
              if (context.mounted) {
                Navigator.of(context).pop();
                showFToast(context: context, title: Text('已导入 $added 个单词'));
              }
              await _loadSession();
            },
            child: const Text('导入'),
          ),
        ],
      ),
    );

    batchCtrl.dispose();
  }

  bool get _hasMaiMemoToken =>
      widget.controller.settings.maimemoToken.trim().isNotEmpty;

  void _setSpellingMode(bool spelling) {
    setState(() {
      _spellingMode = spelling;
      if (spelling) _revealed = false;
      _spellingCorrect = null;
    });
  }

  void _openAddSheet() {
    showLxSheet<void>(
      context,
      title: '添加与同步',
      builder: (sheetContext) {
        final hasToken = _hasMaiMemoToken;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SheetAction(
              icon: FIcons.plus,
              label: '加词',
              description: '手动录入单词、音标、释义与例句',
              onPress: () => _runFromSheet(sheetContext, _showAddWordDialog),
            ),
            _SheetAction(
              icon: FIcons.fileUp,
              label: '批量导入',
              description: '每行一个词，支持「word - 中文释义」',
              onPress: () =>
                  _runFromSheet(sheetContext, _showBatchImportDialog),
            ),
            _SheetAction(
              icon: FIcons.refreshCw,
              label: '拉取墨墨今日词',
              description: '把墨墨今日学习的单词加入训练队列',
              onPress: _syncingMaiMemo
                  ? null
                  : () => _runFromSheet(sheetContext, _pullFromMaiMemo),
            ),
            _SheetAction(
              icon: FIcons.flame,
              label: '拉取顽固词',
              description: '导入墨墨标记为 STICKING 的顽固词',
              onPress: _syncingMaiMemo
                  ? null
                  : () => _runFromSheet(sheetContext, _pullStickingFromMaiMemo),
            ),
            if (hasToken)
              _SheetAction(
                icon: FIcons.bookOpen,
                label: '导出到墨墨云词本',
                description: '把全部词库导出为一个云词本',
                onPress: _exportingNotepad
                    ? null
                    : () =>
                          _runFromSheet(sheetContext, _exportToMaiMemoNotepad),
              ),
          ],
        );
      },
    );
  }

  void _runFromSheet(BuildContext sheetContext, VoidCallback action) {
    Navigator.of(sheetContext).pop();
    action();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final hasToken = _hasMaiMemoToken;
    final gap = compact ? 12.0 : 16.0;
    final pad = compact ? 16.0 : 28.0;

    final newCount = _allWords.where((w) => w.familiarity == 0).length;
    final learningCount = _allWords
        .where((w) => w.familiarity >= 1 && w.familiarity <= 3)
        .length;
    final masteredCount = _allWords.where((w) => w.familiarity >= 4).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: _buildHeader(context, compact: compact, hasToken: hasToken),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, 4, pad, pad),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildStats(context),
                    SizedBox(height: gap),
                    _buildModeSwitch(compact),
                    SizedBox(height: gap),
                    _buildBody(context, compact: compact, hasToken: hasToken),
                    SizedBox(height: gap),
                    _buildDistribution(
                      context,
                      newCount: newCount,
                      learningCount: learningCount,
                      masteredCount: masteredCount,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required bool compact,
    required bool hasToken,
  }) {
    final lx = LxColors.of(context);
    final header = LxPageHeader(
      title: '墨墨背词',
      subtitle: hasToken ? '墨墨已连接' : '未连接墨墨 · 去设置',
      subtitleLeading: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: hasToken ? lx.success : lx.warning,
        ),
      ),
      actions: compact
          ? [
              LxIconAction(
                icon: FIcons.plus,
                tooltip: '添加单词',
                filled: true,
                onPress: _openAddSheet,
              ),
            ]
          : [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.primary,
                prefix: const Icon(FIcons.plus, size: 14),
                onPress: _showAddWordDialog,
                child: const Text('加词'),
              ),
            ],
      bottom: compact ? null : _buildDesktopToolbar(hasToken),
    );
    if (hasToken) return header;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.controller.setTab(LxTabs.settings),
      child: header,
    );
  }

  Widget _buildDesktopToolbar(bool hasToken) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          variant: FButtonVariant.outline,
          onPress: _showBatchImportDialog,
          child: const Text('批量导入'),
        ),
        FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          variant: FButtonVariant.outline,
          onPress: _syncingMaiMemo ? null : _pullFromMaiMemo,
          prefix: _syncingMaiMemo
              ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
              : const Icon(FIcons.refreshCw, size: 14),
          child: Text(_syncingMaiMemo ? '同步中...' : '拉取今日词'),
        ),
        FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          variant: FButtonVariant.outline,
          onPress: _syncingMaiMemo ? null : _pullStickingFromMaiMemo,
          prefix: const Icon(FIcons.flame, size: 14),
          child: const Text('拉取顽固词'),
        ),
        if (hasToken)
          FButton(
            size: FButtonSizeVariant.sm,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            onPress: _exportingNotepad ? null : _exportToMaiMemoNotepad,
            prefix: const Icon(FIcons.bookOpen, size: 14),
            child: Text(_exportingNotepad ? '导出中...' : '导出到墨墨云词本'),
          ),
      ],
    );
  }

  Widget _buildStats(BuildContext context) {
    final lx = LxColors.of(context);
    final maimemo = _maimemoProgress;
    final sessionProgress = _sessionTotal == 0
        ? 1.0
        : (_sessionCompleted / _sessionTotal).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxStatRow(
          tiles: [
            LxStatTile(label: '今日待学', value: '${_stats.dueToday}'),
            LxStatTile(
              label: '今日已学',
              value: '${_stats.reviewedToday}',
              tone: lx.success,
            ),
            LxStatTile(
              label: '已掌握',
              value: '${_stats.masteredWords}/${_stats.totalWords}',
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                '本轮 $_sessionCompleted/$_sessionTotal',
                style: _textStyle(context, 12, lx.textMuted),
              ),
            ),
            if (maimemo != null)
              Text(
                '墨墨进度 ${maimemo.finished}/${maimemo.total}',
                style: _textStyle(context, 12, lx.textMuted),
              ),
          ],
        ),
        const SizedBox(height: 6),
        _ThinProgressBar(
          value: sessionProgress.toDouble(),
          color: lx.accentFill,
          track: lx.surfaceMuted,
        ),
      ],
    );
  }

  Widget _buildModeSwitch(bool compact) {
    final switcher = LxSegmented<bool>(
      segments: const [
        LxSegment(false, '闪卡记忆', icon: FIcons.layers),
        LxSegment(true, '拼写巩固', icon: FIcons.keyboard),
      ],
      value: _spellingMode,
      onChanged: _setSpellingMode,
      expand: compact,
    );
    return compact ? switcher : Center(child: switcher);
  }

  Widget _buildBody(
    BuildContext context, {
    required bool compact,
    required bool hasToken,
  }) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: FCircularProgress()),
      );
    }
    if (_queue.isEmpty) {
      return _buildQueueEmpty(context, done: _stats.totalWords > 0);
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [...previousChildren, if (currentChild != null) currentChild],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.02, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(_queue.first.id),
        child: _buildStudyCard(
          context,
          compact: compact,
          word: _queue.first,
          hasToken: hasToken,
        ),
      ),
    );
  }

  Widget _buildQueueEmpty(BuildContext context, {required bool done}) {
    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LxEmptyState(
            icon: done ? FIcons.partyPopper : FIcons.bookOpen,
            title: done ? '今日任务完成' : '还没有单词',
            message: done
                ? '你已完成当前队列中的所有到期词汇，墨墨会按记忆曲线安排下次复习。'
                : '添加单词，或拉取墨墨今日词后即可开始训练。',
            actionLabel: '添加单词',
            onAction: _openAddSheet,
          ),
          Center(
            child: FButton(
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              prefix: const Icon(FIcons.rotateCcw, size: 16),
              onPress: _loadSession,
              child: const Text('刷新词表'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStudyCard(
    BuildContext context, {
    required bool compact,
    required VocabWord word,
    required bool hasToken,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 260 : 300),
          child: LxCard(
            child: LxSelectable(
              child: _buildCardContent(
                context,
                compact: compact,
                word: word,
                hasToken: hasToken,
              ),
            ),
          ),
        ),
        SizedBox(height: compact ? 12 : 16),
        _buildRatingRow(context, compact: compact),
      ],
    );
  }

  Widget _buildCardContent(
    BuildContext context, {
    required bool compact,
    required VocabWord word,
    required bool hasToken,
  }) {
    final lx = LxColors.of(context);
    final firstLetter = word.word.isNotEmpty ? word.word[0] : '';
    final spellingPrompt = _spellingMode && !_revealed;
    final correct = _spellingCorrect;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _Pill(
              label: '熟悉度 Lv.${word.familiarity}',
              background: lx.surfaceMuted,
              foreground: lx.text,
            ),
            if (word.lapseCount > 0) ...[
              const SizedBox(width: 8),
              _Pill(
                label: '遗忘 ${word.lapseCount} 次',
                background: lx.dangerSoft,
                foreground: lx.danger,
              ),
            ],
            const Spacer(),
            Text(
              '剩余 ${_queue.length} 词',
              style: _textStyle(context, 12, lx.textSubtle),
            ),
          ],
        ),
        SizedBox(height: compact ? 24 : 36),
        if (spellingPrompt) ...[
          Text(
            word.meaningZh,
            textAlign: TextAlign.center,
            style: _textStyle(context, 20, lx.text, weight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            '提示：首字母 "$firstLetter"，共 ${word.word.length} 个字母',
            textAlign: TextAlign.center,
            style: _textStyle(context, 12, lx.textSubtle),
          ),
          const SizedBox(height: 20),
          FTextField(
            control: FTextFieldControl.managed(controller: _spellingCtrl),
            hint: '输入对应的英文单词...',
            textAlign: TextAlign.center,
            style: FTextFieldStyleDelta.delta(
              contentTextStyle: FVariantsDelta.delta([
                FVariantOperation.base(TextStyleDelta.delta(fontSize: 20)),
              ]),
            ),
            onSubmit: (_) => _checkSpelling(word),
          ),
          const SizedBox(height: 12),
          LxNoSelect(
            child: SizedBox(
              height: 48,
              child: FButton(
                mainAxisSize: MainAxisSize.max,
                onPress: () => _checkSpelling(word),
                child: const Text('核对拼写'),
              ),
            ),
          ),
        ] else ...[
          Text(
            word.word,
            textAlign: TextAlign.center,
            style: _textStyle(
              context,
              compact ? 34 : 40,
              lx.text,
              weight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 8),
          if (word.phonetic.isNotEmpty || word.partOfSpeech.isNotEmpty)
            Text(
              '${word.phonetic}  ${word.partOfSpeech}',
              textAlign: TextAlign.center,
              style: _textStyle(context, 14, lx.textMuted),
            ),
          if (correct != null) ...[
            const SizedBox(height: 12),
            Center(
              child: _Pill(
                label: correct
                    ? '拼写完全正确！'
                    : '你的拼写：${_spellingCtrl.text.trim()}',
                background: correct ? lx.successSoft : lx.dangerSoft,
                foreground: correct ? lx.success : lx.danger,
              ),
            ),
          ],
        ],
        SizedBox(height: compact ? 20 : 24),
        if (!_revealed && !_spellingMode)
          LxNoSelect(
            child: Center(
              child: FButton(
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                prefix: const Icon(FIcons.eye, size: 16),
                onPress: () => setState(() => _revealed = true),
                child: const Text('点击查看释义与例句'),
              ),
            ),
          )
        else if (_revealed)
          _buildRevealed(context, word: word, hasToken: hasToken),
      ],
    );
  }

  Widget _buildRevealed(
    BuildContext context, {
    required VocabWord word,
    required bool hasToken,
  }) {
    final lx = LxColors.of(context);
    final mnemonic = _mnemonicCache[word.id];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, color: lx.border),
        const SizedBox(height: 16),
        const LxSectionTitle('释义'),
        Text(
          word.meaningZh,
          style: _textStyle(context, 17, lx.text, weight: FontWeight.w600),
        ),
        if (word.exampleEn.isNotEmpty) ...[
          const SizedBox(height: 16),
          const LxSectionTitle('例句'),
          _InsetBox(
            children: [
              Text(
                word.exampleEn,
                style: _textStyle(context, 15, lx.text, height: 1.4),
              ),
              if (word.exampleZh.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  word.exampleZh,
                  style: _textStyle(context, 13, lx.textMuted),
                ),
              ],
            ],
          ),
        ],
        const SizedBox(height: 16),
        LxNoSelect(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FButton(
                size: FButtonSizeVariant.md,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _generatingMnemonic
                    ? null
                    : () => _generateAiMnemonic(word),
                prefix: _generatingMnemonic
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.sparkles, size: 14),
                child: Text(_generatingMnemonic ? '生成中...' : 'AI 生成助记与例句'),
              ),
              if (hasToken)
                FButton(
                  size: FButtonSizeVariant.md,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.ghost,
                  onPress: () => _advanceInMaiMemo(word),
                  child: const Text('墨墨安排提前复习'),
                ),
            ],
          ),
        ),
        if (mnemonic != null) ...[
          const SizedBox(height: 16),
          const LxSectionTitle('AI 助记'),
          _InsetBox(
            children: [
              Text(
                mnemonic.mnemonic,
                style: _textStyle(context, 14, lx.text, height: 1.5),
              ),
              if (mnemonic.exampleEn.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  mnemonic.exampleEn,
                  style: _textStyle(
                    context,
                    13,
                    lx.text,
                    weight: FontWeight.w600,
                  ),
                ),
                Text(
                  mnemonic.exampleZh,
                  style: _textStyle(context, 12, lx.textMuted),
                ),
              ],
            ],
          ),
          if (hasToken) ...[
            const SizedBox(height: 10),
            LxNoSelect(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FButton(
                  size: FButtonSizeVariant.md,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  onPress: _syncingNote
                      ? null
                      : () => _writeMnemonicToMaiMemo(word, mnemonic.mnemonic),
                  child: Text(_syncingNote ? '写入中...' : '将此助记写回墨墨'),
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildRatingRow(BuildContext context, {required bool compact}) {
    final lx = LxColors.of(context);
    final height = compact ? 52.0 : 48.0;
    return Row(
      children: [
        Expanded(
          child: _RatingButton(
            label: '忘记',
            icon: FIcons.x,
            background: lx.dangerSoft,
            foreground: lx.danger,
            height: height,
            onTap: () => _submitRating(ReviewRating.forgot),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _RatingButton(
            label: '模糊',
            icon: FIcons.minus,
            background: lx.surface,
            foreground: lx.text,
            borderColor: lx.border,
            height: height,
            onTap: () => _submitRating(ReviewRating.fuzzy),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _RatingButton(
            label: '认识',
            icon: FIcons.check,
            background: lx.accentFill,
            foreground: lx.onAccent,
            height: height,
            onTap: () => _submitRating(ReviewRating.known),
          ),
        ),
      ],
    );
  }

  Widget _buildDistribution(
    BuildContext context, {
    required int newCount,
    required int learningCount,
    required int masteredCount,
  }) {
    final lx = LxColors.of(context);
    final total = newCount + learningCount + masteredCount;
    final levels = <_Level>[
      _Level('新词 (Lv.0)', newCount, lx.textSubtle),
      _Level('巩固中 (Lv.1-3)', learningCount, lx.warning),
      _Level('已掌握 (Lv.4-5)', masteredCount, lx.success),
    ];

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LxSectionTitle('词库熟练度分布'),
          ClipRRect(
            borderRadius: BorderRadius.circular(LxRadius.pill),
            child: SizedBox(
              height: 10,
              child: total == 0
                  ? ColoredBox(color: lx.surfaceMuted)
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final level in levels)
                          if (level.count > 0)
                            Expanded(
                              flex: level.count,
                              child: ColoredBox(color: level.color),
                            ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              for (final level in levels)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: level.color,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      level.label,
                      style: _textStyle(context, 12, lx.textMuted),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${level.count}',
                      style: _textStyle(
                        context,
                        12,
                        lx.text,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

TextStyle _textStyle(
  BuildContext context,
  double size,
  Color color, {
  FontWeight weight = FontWeight.w400,
  double? letterSpacing,
  double? height,
}) {
  return context.theme.typography.sm.copyWith(
    fontSize: size,
    color: color,
    fontWeight: weight,
    letterSpacing: letterSpacing,
    height: height,
  );
}

class _Level {
  final String label;
  final int count;
  final Color color;

  const _Level(this.label, this.count, this.color);
}

class _Pill extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const _Pill({
    required this.label,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        label,
        style: _textStyle(context, 12, foreground, weight: FontWeight.w600),
      ),
    );
  }
}

class _InsetBox extends StatelessWidget {
  final List<Widget> children;

  const _InsetBox({required this.children});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _ThinProgressBar extends StatelessWidget {
  final double value;
  final Color color;
  final Color track;

  const _ThinProgressBar({
    required this.value,
    required this.color,
    required this.track,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(LxRadius.pill),
      child: Container(
        height: 6,
        color: track,
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: value.clamp(0.0, 1.0),
          heightFactor: 1,
          child: ColoredBox(color: color),
        ),
      ),
    );
  }
}

class _RatingButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color background;
  final Color foreground;
  final Color? borderColor;
  final double height;
  final VoidCallback onTap;

  const _RatingButton({
    required this.label,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.height,
    required this.onTap,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(14),
            border: borderColor == null
                ? null
                : Border.all(color: borderColor!),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: foreground),
              const SizedBox(width: 6),
              Text(
                label,
                style: _textStyle(
                  context,
                  15,
                  foreground,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;
  final VoidCallback? onPress;

  const _SheetAction({
    required this.icon,
    required this.label,
    required this.description,
    this.onPress,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Opacity(
      opacity: onPress == null ? 0.5 : 1,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPress,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: lx.accentSoft,
                    borderRadius: BorderRadius.circular(LxRadius.md),
                  ),
                  child: Icon(icon, size: 20, color: lx.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: _textStyle(
                          context,
                          15,
                          lx.text,
                          weight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        description,
                        style: _textStyle(context, 12, lx.textMuted),
                      ),
                    ],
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
