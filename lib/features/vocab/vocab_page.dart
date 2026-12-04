import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/state/app_controller.dart';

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

  @override
  void initState() {
    super.initState();
    _loadSession();
  }

  @override
  void dispose() {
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
      final test = await widget.controller.maimemoClient.testConnection(settings);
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
      final existingSet =
          existing.map((w) => w.word.toLowerCase()).toSet();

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
      final existingSet =
          existing.map((w) => w.word.toLowerCase()).toSet();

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
        title: Text(
          records.isEmpty ? '暂无墨墨顽固词' : '已拉取 ${records.length} 个顽固词',
        ),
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
                final meaning =
                    parts.length > 1 ? parts.sublist(1).join(' ').trim() : '待补充释义';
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
                showFToast(
                  context: context,
                  title: Text('已导入 $added 个单词'),
                );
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

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;

    final progress = _sessionTotal == 0
        ? 1.0
        : (_sessionCompleted / _sessionTotal).clamp(0.0, 1.0);
    final hasMaiMemoToken =
        widget.controller.settings.maimemoToken.trim().isNotEmpty;

    final newCount = _allWords.where((w) => w.familiarity == 0).length;
    final learningCount =
        _allWords.where((w) => w.familiarity >= 1 && w.familiarity <= 3).length;
    final masteredCount = _allWords.where((w) => w.familiarity >= 4).length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isPhone = constraints.maxWidth < 640;
        final actionButtons = [
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: _spellingMode
                ? FButtonVariant.outline
                : FButtonVariant.primary,
            onPress: () => setState(() {
              _spellingMode = false;
              _spellingCorrect = null;
            }),
            child: const Text('闪卡记忆'),
          ),
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: _spellingMode
                ? FButtonVariant.primary
                : FButtonVariant.outline,
            onPress: () => setState(() {
              _spellingMode = true;
              _revealed = false;
              _spellingCorrect = null;
            }),
            child: const Text('拼写巩固'),
          ),
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            prefix: const Icon(FIcons.plus, size: 13),
            onPress: _showAddWordDialog,
            child: const Text('加词'),
          ),
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            onPress: _showBatchImportDialog,
            child: const Text('批量导入'),
          ),
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.secondary,
            onPress: _syncingMaiMemo ? null : _pullFromMaiMemo,
            prefix: _syncingMaiMemo
                ? const FCircularProgress(
                    size: FCircularProgressSizeVariant.sm,
                  )
                : const Icon(FIcons.refreshCw, size: 13),
            child: Text(_syncingMaiMemo ? '同步中...' : '拉取墨墨今日词'),
          ),
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            onPress: _syncingMaiMemo ? null : _pullStickingFromMaiMemo,
            prefix: const Icon(FIcons.flame, size: 13),
            child: const Text('拉取顽固词'),
          ),
          if (hasMaiMemoToken)
            FButton(
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: _exportingNotepad ? null : _exportToMaiMemoNotepad,
              prefix: const Icon(FIcons.bookOpen, size: 13),
              child: Text(_exportingNotepad ? '导出中...' : '导出到墨墨云词本'),
            ),
        ];

        return SingleChildScrollView(
          padding: EdgeInsets.all(isPhone ? 12 : 18),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Stats + Action Bar
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FBadge(
                        variant: FBadgeVariant.secondary,
                        child: Text('今日待学 ${_stats.dueToday}'),
                      ),
                      FBadge(
                        variant: FBadgeVariant.outline,
                        child: Text('今日已学 ${_stats.reviewedToday}'),
                      ),
                      FBadge(
                        variant: FBadgeVariant.outline,
                        child: Text(
                          '已掌握 ${_stats.masteredWords}/${_stats.totalWords}',
                        ),
                      ),
                      if (_maimemoProgress != null)
                        FBadge(
                          variant: FBadgeVariant.primary,
                          child: Text(
                            '墨墨进度 ${_maimemoProgress!.finished}/${_maimemoProgress!.total}',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (isPhone)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final btn in actionButtons)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: btn,
                            ),
                        ],
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: actionButtons,
                    ),
              const SizedBox(height: 12),
              FDeterminateProgress(value: progress),
              const SizedBox(height: 18),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: FCircularProgress()),
                )
              else if (_queue.isEmpty)
                FCard(
                  title: const Text('今日训练已完成'),
                  subtitle: const Text('你已经完成了当前队列中的所有到期词汇'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '墨墨记忆算法会根据你的熟练度自动安排下次复习时间。你可以点击「拉取墨墨今日词」或「刷新词表」继续练习。',
                        style: typography.sm.copyWith(
                          color: colors.mutedForeground,
                        ),
                      ),
                      const SizedBox(height: 16),
                      FButton(
                        mainAxisSize: MainAxisSize.min,
                        prefix: const Icon(FIcons.rotateCcw, size: 16),
                        onPress: _loadSession,
                        child: const Text('刷新词表'),
                      ),
                    ],
                  ),
                )
              else
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      ...previousChildren,
                      if (currentChild != null) currentChild,
                    ],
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
                    child: _buildCard(context, _queue.first, hasMaiMemoToken),
                  ),
                ),
              const SizedBox(height: 18),
              FCard(
                title: const Text('词库熟练度分布'),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FBadge(
                      variant: FBadgeVariant.outline,
                      child: Text('新词 (Lv.0)：$newCount'),
                    ),
                    FBadge(
                      variant: FBadgeVariant.secondary,
                      child: Text('巩固中 (Lv.1-3)：$learningCount'),
                    ),
                    FBadge(
                      variant: FBadgeVariant.primary,
                      child: Text('已掌握 (Lv.4-5)：$masteredCount'),
                    ),
                  ],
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

  Widget _buildCard(
    BuildContext context,
    VocabWord word,
    bool hasMaiMemoToken,
  ) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final cachedMnemonic = _mnemonicCache[word.id];
    final firstLetter = word.word.isNotEmpty ? word.word[0] : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FCard(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    FBadge(
                      variant: FBadgeVariant.secondary,
                      child: Text('熟悉度 Lv.${word.familiarity}'),
                    ),
                    const SizedBox(width: 8),
                    if (word.lapseCount > 0)
                      FBadge(
                        variant: FBadgeVariant.destructive,
                        child: Text('遗忘 ${word.lapseCount} 次'),
                      ),
                    const Spacer(),
                    Text(
                      '剩余 ${_queue.length} 词',
                      style: typography.xs.copyWith(
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                if (_spellingMode && !_revealed) ...[
                  Center(
                    child: Column(
                      children: [
                        Text(
                          word.meaningZh,
                          style: typography.xl.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '提示：首字母 "$firstLetter"，共 ${word.word.length} 个字母',
                          style: typography.xs.copyWith(
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: FTextField(
                          control: FTextFieldControl.managed(
                            controller: _spellingCtrl,
                          ),
                          hint: '输入对应的英文单词...',
                          onSubmit: (_) => _checkSpelling(word),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FButton(
                        mainAxisSize: MainAxisSize.min,
                        onPress: () => _checkSpelling(word),
                        child: const Text('核对拼写'),
                      ),
                    ],
                  ),
                ] else ...[
                  Center(
                    child: Column(
                      children: [
                        Text(
                          word.word,
                          style: typography.xl3.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (word.phonetic.isNotEmpty ||
                            word.partOfSpeech.isNotEmpty)
                          Text(
                            '${word.phonetic}  ${word.partOfSpeech}',
                            style: typography.sm.copyWith(
                              color: colors.mutedForeground,
                            ),
                          ),
                        if (_spellingCorrect != null) ...[
                          const SizedBox(height: 8),
                          FBadge(
                            variant: _spellingCorrect!
                                ? FBadgeVariant.primary
                                : FBadgeVariant.destructive,
                            child: Text(
                              _spellingCorrect!
                                  ? '拼写完全正确！'
                                  : '你的拼写：${_spellingCtrl.text.trim()}',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                if (!_revealed && !_spellingMode)
                  Center(
                    child: FButton(
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.outline,
                      prefix: const Icon(FIcons.eye, size: 16),
                      onPress: () => setState(() => _revealed = true),
                      child: const Text('点击查看释义与例句'),
                    ),
                  )
                else if (_revealed) ...[
                  const FDivider(),
                  const SizedBox(height: 14),
                  Text(
                    word.meaningZh,
                    style: typography.lg.copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (word.exampleEn.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.secondary,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(word.exampleEn, style: typography.sm),
                          if (word.exampleZh.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              word.exampleZh,
                              style: typography.xs.copyWith(
                                color: colors.mutedForeground,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.outline,
                        onPress: _generatingMnemonic
                            ? null
                            : () => _generateAiMnemonic(word),
                        prefix: _generatingMnemonic
                            ? const FCircularProgress(
                                size: FCircularProgressSizeVariant.sm,
                              )
                            : const Icon(FIcons.sparkles, size: 13),
                        child: Text(
                          _generatingMnemonic ? '生成中...' : 'AI 生成助记与例句',
                        ),
                      ),
                      if (hasMaiMemoToken)
                        FButton(
                          size: FButtonSizeVariant.xs,
                          mainAxisSize: MainAxisSize.min,
                          variant: FButtonVariant.ghost,
                          onPress: () => _advanceInMaiMemo(word),
                          child: const Text('墨墨安排提前复习'),
                        ),
                    ],
                  ),
                  if (cachedMnemonic != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.secondary.withValues(alpha: 0.7),
                        border: Border.all(color: colors.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'AI 助记：${cachedMnemonic.mnemonic}',
                            style: typography.sm,
                          ),
                          if (cachedMnemonic.exampleEn.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              cachedMnemonic.exampleEn,
                              style: typography.xs.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              cachedMnemonic.exampleZh,
                              style: typography.xs.copyWith(
                                color: colors.mutedForeground,
                              ),
                            ),
                          ],
                          if (hasMaiMemoToken) ...[
                            const SizedBox(height: 8),
                            FButton(
                              size: FButtonSizeVariant.xs,
                              mainAxisSize: MainAxisSize.min,
                              onPress: _syncingNote
                                  ? null
                                  : () => _writeMnemonicToMaiMemo(
                                      word,
                                      cachedMnemonic.mnemonic,
                                    ),
                              child: Text(
                                _syncingNote ? '写入中...' : '将此助记写回墨墨',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FButton(
                variant: FButtonVariant.destructive,
                onPress: () => _submitRating(ReviewRating.forgot),
                prefix: const Icon(FIcons.x, size: 16),
                child: const Text('忘记'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FButton(
                variant: FButtonVariant.outline,
                onPress: () => _submitRating(ReviewRating.fuzzy),
                child: const Text('模糊'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FButton(
                variant: FButtonVariant.primary,
                onPress: () => _submitRating(ReviewRating.known),
                prefix: const Icon(FIcons.check, size: 16),
                child: const Text('认识'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
