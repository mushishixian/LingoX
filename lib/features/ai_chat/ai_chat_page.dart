import 'package:flutter/material.dart' show Colors;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/features/translation/translation_diff.dart';

class AiChatPage extends StatefulWidget {
  final AppController controller;

  const AiChatPage({super.key, required this.controller});

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> {
  static const _scenarios = ['日常对话', '职场面试', '旅游出行', '雅思口语'];

  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String _selectedScenario = _scenarios.first;
  String _selectedGroup = '全部';
  List<ChatSession> _sessions = [];
  ChatSession? _activeSession;
  List<ChatMessage> _messages = [];

  bool _sending = false;
  bool _assisting = false;
  bool _loadingMaiMemoWords = false;
  bool _showSessionRail = true;
  List<String> _maimemoTargetWords = [];

  AiPolishResult? _polishResult;
  AiInputEvaluation? _evalResult;
  List<AiReplySuggestion> _suggestions = [];

  final Map<int, String> _translations = {};
  final Set<int> _translatingIds = {};
  final Set<int> _collapsedCorrectionIds = {};
  final Map<int, List<WritingIssue>> _userMessagePoints = {};
  final Set<int> _extractingUserMsgIds = {};
  final Set<String> _addedIssueKeys = {};

  @override
  void initState() {
    super.initState();
    _syncAddedCards();
    _loadSessions();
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

  bool _isIssueAdded(WritingIssue issue) {
    if (_addedIssueKeys.contains(_issueKey(issue))) return true;
    final q = ensureIssueQa(issue).question.trim();
    return q.isNotEmpty && _addedIssueKeys.contains(q);
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<String> get _allGroups {
    final set = <String>{'默认分组'};
    for (final s in _sessions) {
      if (s.groupName.trim().isNotEmpty) set.add(s.groupName.trim());
    }
    return ['全部', ...set];
  }

  List<ChatSession> get _visibleSessions {
    if (_selectedGroup == '全部') return _sessions;
    return _sessions.where((s) => s.groupName == _selectedGroup).toList();
  }

  Future<void> _loadSessions() async {
    await _syncAddedCards();
    final list = await widget.controller.repository.listChatSessions();
    if (!mounted) return;
    if (list.isEmpty) {
      await _createSession(_selectedScenario);
      return;
    }
    setState(() {
      _sessions = list;
      _activeSession ??= list.first;
      _selectedScenario = _activeSession!.scenario;
    });
    if (_activeSession != null) {
      await _loadMessages(_activeSession!.id);
    }
  }

  Future<void> _createSession(
    String scenario, {
    String? title,
    String groupName = '默认分组',
    String systemPrompt = '',
  }) async {
    final sessionTitle =
        (title != null && title.trim().isNotEmpty)
            ? title.trim()
            : '$scenario · ${_sessions.length + 1}';
    final session = await widget.controller.repository.createChatSession(
      sessionTitle,
      scenario,
      groupName: groupName,
      systemPrompt: systemPrompt,
    );
    await widget.controller.repository.addChatMessage(
      sessionId: session.id,
      role: 'assistant',
      content: _openingPrompt(scenario, customPrompt: systemPrompt),
    );
    final updated = await widget.controller.repository.listChatSessions();
    if (!mounted) return;
    setState(() {
      _sessions = updated;
      _activeSession = session;
      _selectedScenario = scenario;
      if (_selectedGroup != '全部' && _selectedGroup != session.groupName) {
        _selectedGroup = session.groupName;
      }
      _clearAssistantPanel();
    });
    await _loadMessages(session.id);
  }

  String _openingPrompt(String scenario, {String customPrompt = ''}) {
    if (customPrompt.trim().isNotEmpty) {
      return "Hi! I'm ready for our custom session. Go ahead and start the conversation whenever you're ready!";
    }
    return switch (scenario) {
      '职场面试' =>
        "Hi there! Thanks for joining today's interview. Could you briefly introduce yourself and your recent project?",
      '旅游出行' =>
        "Welcome to London! Are you looking for recommendations on local food, transit, or places to visit?",
      '雅思口语' =>
        "Let's practice IELTS Speaking Part 2. Describe a skill you learned recently that you found very useful.",
      _ =>
        "Hey! Good to see you. How has your day been going so far? Anything interesting happened today?",
    };
  }

  void _clearAssistantPanel() {
    _polishResult = null;
    _evalResult = null;
    _suggestions = [];
  }

  Future<void> _loadMessages(int sessionId) async {
    final msgs = await widget.controller.repository.getChatMessages(sessionId);
    if (!mounted) return;
    setState(() => _messages = msgs);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  Future<void> _deleteCurrentSession() async {
    final current = _activeSession;
    if (current == null) return;
    await widget.controller.repository.deleteChatSession(current.id);
    _activeSession = null;
    await _loadSessions();
  }

  Future<void> _showCustomSessionDialog({ChatSession? editing}) async {
    final isEdit = editing != null;
    final titleCtrl = TextEditingController(
      text: editing?.title ?? '自定义对话 · ${_sessions.length + 1}',
    );
    final groupCtrl = TextEditingController(
      text: editing?.groupName ??
          (_selectedGroup == '全部' ? '默认分组' : _selectedGroup),
    );
    final promptCtrl = TextEditingController(
      text: editing?.systemPrompt ?? '',
    );
    var scenario = editing?.scenario ?? _selectedScenario;
    final existingGroups =
        _allGroups.where((g) => g != '全部').toList();

    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => StatefulBuilder(
        builder: (context, setDialogState) => FDialog(
          style: style,
          animation: animation,
          title: Text(isEdit ? '编辑对话与 Prompt' : '新建自定义对话'),
          body: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FTextField(
                  control: FTextFieldControl.managed(controller: titleCtrl),
                  label: const Text('对话标题'),
                  hint: '例如：外企技术面试模拟',
                ),
                const SizedBox(height: 10),
                FTextField(
                  control: FTextFieldControl.managed(controller: groupCtrl),
                  label: const Text('所属分组'),
                  hint: '例如：工作 / 雅思 / 日常',
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final g in existingGroups)
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: groupCtrl.text.trim() == g
                            ? FButtonVariant.primary
                            : FButtonVariant.outline,
                        onPress: () => setDialogState(() => groupCtrl.text = g),
                        child: Text(g),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text('基础场景', style: context.theme.typography.xs),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final sc in _scenarios)
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: scenario == sc
                            ? FButtonVariant.primary
                            : FButtonVariant.outline,
                        onPress: () => setDialogState(() => scenario = sc),
                        child: Text(sc),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                FTextField.multiline(
                  control: FTextFieldControl.managed(controller: promptCtrl),
                  label: const Text('自定义角色 / Prompt（可选）'),
                  minLines: 3,
                  maxLines: 5,
                  hint: '例如：You are a senior backend interviewer at a US tech company. Ask follow-up questions one at a time.',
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
                final title = titleCtrl.text.trim();
                final group = groupCtrl.text.trim().isEmpty
                    ? '默认分组'
                    : groupCtrl.text.trim();
                final prompt = promptCtrl.text.trim();
                if (title.isEmpty) return;

                if (isEdit) {
                  final updated = await widget.controller.repository
                      .updateChatSession(
                        editing.copyWith(
                          title: title,
                          scenario: scenario,
                          groupName: group,
                          systemPrompt: prompt,
                        ),
                      );
                  final list =
                      await widget.controller.repository.listChatSessions();
                  if (!mounted) return;
                  setState(() {
                    _sessions = list;
                    _activeSession = updated;
                    _selectedScenario = updated.scenario;
                  });
                } else {
                  await _createSession(
                    scenario,
                    title: title,
                    groupName: group,
                    systemPrompt: prompt,
                  );
                }
                if (context.mounted) Navigator.of(context).pop();
              },
              child: Text(isEdit ? '保存' : '创建'),
            ),
          ],
        ),
      ),
    );

    titleCtrl.dispose();
    groupCtrl.dispose();
    promptCtrl.dispose();
  }

  Future<void> _sendMessage() async {
    final text = _inputController.text.trim();
    final session = _activeSession;
    if (text.isEmpty || session == null || _sending) return;

    _inputController.clear();
    setState(() {
      _sending = true;
      _clearAssistantPanel();
    });

    await widget.controller.repository.addChatMessage(
      sessionId: session.id,
      role: 'user',
      content: text,
    );
    await _loadMessages(session.id);

    final reply = await widget.controller.aiClient.sendChatMessage(
      settings: widget.controller.settings,
      scenario: session.scenario,
      history: _messages,
      userInput: text,
      targetWords: _maimemoTargetWords,
      customSystemPrompt: session.systemPrompt,
    );

    await widget.controller.repository.addChatMessage(
      sessionId: session.id,
      role: 'assistant',
      content: reply.reply,
      feedback: reply.feedback,
      issues: reply.issues,
    );

    if (!mounted) return;
    setState(() => _sending = false);
    await _loadMessages(session.id);
  }

  Future<void> _runPolish() async {
    final draft = _inputController.text.trim();
    if (draft.isEmpty) {
      showFToast(
        context: context,
        title: const Text('请先输入内容'),
        description: const Text('在输入框写一句英文或中英混合草稿后再点「纠正」'),
      );
      return;
    }
    if (_assisting) return;
    setState(() {
      _assisting = true;
      _clearAssistantPanel();
    });
    final res = await widget.controller.aiClient.polishInput(
      settings: widget.controller.settings,
      draft: draft,
    );
    if (!mounted) return;
    setState(() {
      _assisting = false;
      _polishResult = res;
    });
  }

  Future<void> _runEvaluate() async {
    var target = _inputController.text.trim();
    if (target.isEmpty) {
      target =
          _messages.where((m) => m.role == 'user').lastOrNull?.content ?? '';
    }
    if (target.isEmpty) {
      showFToast(
        context: context,
        title: const Text('暂无可评估的句子'),
        description: const Text('请先输入内容或发送一条消息后再点击「评估」'),
      );
      return;
    }
    if (_assisting) return;
    setState(() {
      _assisting = true;
      _clearAssistantPanel();
    });
    final res = await widget.controller.aiClient.evaluateInput(
      settings: widget.controller.settings,
      text: target,
      scenario: _selectedScenario,
    );
    if (!mounted) return;
    setState(() {
      _assisting = false;
      _evalResult = res;
    });
  }

  Future<void> _runSuggestReplies() async {
    if (_assisting) return;
    setState(() {
      _assisting = true;
      _clearAssistantPanel();
    });
    final list = await widget.controller.aiClient.suggestReplies(
      settings: widget.controller.settings,
      scenario: _selectedScenario,
      history: _messages,
    );
    if (!mounted) return;
    setState(() {
      _assisting = false;
      _suggestions = list;
    });
  }

  Future<void> _toggleTranslateMessage(ChatMessage msg) async {
    if (_translations.containsKey(msg.id)) {
      setState(() => _translations.remove(msg.id));
      return;
    }
    if (_translatingIds.contains(msg.id)) return;
    setState(() => _translatingIds.add(msg.id));
    final zh = await widget.controller.aiClient.translateToZh(
      settings: widget.controller.settings,
      englishText: msg.content,
    );
    if (!mounted) return;
    setState(() {
      _translatingIds.remove(msg.id);
      _translations[msg.id] = zh;
    });
  }

  Future<void> _toggleMaiMemoTargetWords() async {
    if (_maimemoTargetWords.isNotEmpty) {
      setState(() => _maimemoTargetWords = []);
      return;
    }
    if (_loadingMaiMemoWords) return;
    setState(() => _loadingMaiMemoWords = true);
    try {
      final items = await widget.controller.maimemoClient.getTodayItems(
        widget.controller.settings,
        limit: 5,
      );
      if (!mounted) return;
      final words = items.map((e) => e.spelling).toList();
      setState(() {
        _loadingMaiMemoWords = false;
        _maimemoTargetWords = words;
      });
      showFToast(
        context: context,
        title: Text(words.isEmpty ? '墨墨今日待学词为空' : '已载入 ${words.length} 个墨墨今日词'),
        description: Text(
          words.isEmpty
              ? '你在墨墨今日学习队列暂无未完成单词'
              : 'AI 将在对话中引导你使用：${words.join(", ")}',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMaiMemoWords = false);
      showFToast(
        context: context,
        title: const Text('读取墨墨今日词失败'),
        description: Text('$e'),
      );
    }
  }

  Future<void> _loadMaiMemoStickingWords() async {
    if (_loadingMaiMemoWords) return;
    setState(() => _loadingMaiMemoWords = true);
    try {
      final records = await widget.controller.maimemoClient.queryStudyRecords(
        widget.controller.settings,
        tag: 'STICKING',
        limit: 5,
      );
      if (!mounted) return;
      final words = records.map((e) => e.spelling).toList();
      setState(() {
        _loadingMaiMemoWords = false;
        _maimemoTargetWords = words;
      });
      showFToast(
        context: context,
        title: Text(words.isEmpty ? '暂无墨墨顽固词' : '已载入 ${words.length} 个墨墨顽固词'),
        description: Text(
          words.isEmpty
              ? '你在墨墨中暂无标记为 STICKING 的顽固词'
              : 'AI 将优先引导你造句练习：${words.join(", ")}',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMaiMemoWords = false);
      showFToast(
        context: context,
        title: const Text('读取墨墨顽固词失败'),
        description: Text('$e'),
      );
    }
  }

  Future<void> _showQuickAddWordDialog(String contextSentence) async {
    final wordCtrl = TextEditingController();
    final meaningCtrl = TextEditingController();
    var syncToMaiMemo = widget.controller.settings.maimemoToken.trim().isNotEmpty;

    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => StatefulBuilder(
        builder: (context, setDialogState) => FDialog(
          style: style,
          animation: animation,
          title: const Text('收藏生词'),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FTextField(
                control: FTextFieldControl.managed(controller: wordCtrl),
                label: const Text('单词或短语'),
                hint: '从对话中摘录生词...',
              ),
              const SizedBox(height: 8),
              FTextField(
                control: FTextFieldControl.managed(controller: meaningCtrl),
                label: const Text('中文释义'),
                hint: '例如：流畅地表达',
              ),
              const SizedBox(height: 10),
              FSwitch(
                label: const Text('同步到墨墨学习计划并附带例句'),
                value: syncToMaiMemo,
                onChange: (v) => setDialogState(() => syncToMaiMemo = v),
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
                final w = wordCtrl.text.trim();
                final m = meaningCtrl.text.trim();
                if (w.isEmpty || m.isEmpty) return;
                await widget.controller.repository.addVocabWord(
                  word: w,
                  phonetic: '',
                  partOfSpeech: 'phrase',
                  meaningZh: m,
                  exampleEn: contextSentence,
                  exampleZh: '',
                );
                var desc = '已保存到本地词库';
                if (syncToMaiMemo) {
                  final syncRes = await widget.controller.maimemoClient
                      .syncWordWithExample(
                        widget.controller.settings,
                        word: w,
                        exampleEn: contextSentence,
                        exampleZh: m,
                      );
                  desc = syncRes.message;
                }
                if (context.mounted) {
                  Navigator.of(context).pop();
                  showFToast(
                    context: context,
                    title: Text('已收藏 "$w"'),
                    description: Text(desc),
                  );
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    wordCtrl.dispose();
    meaningCtrl.dispose();
  }

  String _formatTime(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _issueKey(WritingIssue issue) =>
      '${issue.original.trim()}=>${issue.suggestion.trim()}';

  Future<void> _extractUserKnowledgePoints(ChatMessage msg) async {
    if (_extractingUserMsgIds.contains(msg.id)) return;
    setState(() => _extractingUserMsgIds.add(msg.id));
    final points = await widget.controller.aiClient.extractChatKnowledgePoints(
      settings: widget.controller.settings,
      scenario: _selectedScenario,
      userMessage: msg.content,
    );
    if (!mounted) return;
    setState(() {
      _extractingUserMsgIds.remove(msg.id);
      _userMessagePoints[msg.id] = points;
    });
    if (points.length >= 2) {
      await _showIssuesInspectorDialog(
        originalSentence: msg.content,
        issues: points,
      );
    }
  }

  Future<void> _showIssuesInspectorDialog({
    required String originalSentence,
    required List<WritingIssue> issues,
    String? feedback,
  }) async {
    final fixCount =
        issues.where((i) => i.kind == WritingIssueKind.correction).length;
    final impCount = issues.length - fixCount;
    final summary = (fixCount > 0 && impCount > 0)
        ? '共 $fixCount 处纠正 · $impCount 处改进'
        : (fixCount > 0 ? '共 $fixCount 处纠正' : '共 $impCount 处改进');

    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => StatefulBuilder(
        builder: (context, setDialogState) {
          final colors = context.theme.colors;
          final typography = context.theme.typography;
          final isLight = colors.brightness == Brightness.light;
          final maxH = MediaQuery.sizeOf(context).height * 0.78;

          return FDialog(
            style: style,
            animation: animation,
            title: Row(
              children: [
                const Expanded(child: Text('纠错与问答对照')),
                FButton.icon(
                  size: FButtonSizeVariant.xs,
                  variant: FButtonVariant.ghost,
                  onPress: () => Navigator.of(context).pop(),
                  child: const Icon(FIcons.x, size: 15),
                ),
              ],
            ),
            body: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 560, maxHeight: maxH),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Pinned original sentence header (never scrolls away)
                  if (originalSentence.trim().isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: isLight ? kLightSubtleFill : colors.secondary,
                        border: Border(
                          left: BorderSide(color: colors.primary, width: 3),
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '原句对照',
                            style: typography.xs.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colors.primary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            originalSentence,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: typography.sm.copyWith(height: 1.45),
                          ),
                        ],
                      ),
                    ),
                  if (feedback != null && feedback.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      '提示：$feedback',
                      style: typography.xs.copyWith(
                        color: colors.mutedForeground,
                        height: 1.45,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        summary,
                        style: typography.xs.copyWith(
                          color: colors.mutedForeground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (issues.length > 1)
                        FButton(
                          size: FButtonSizeVariant.xs,
                          mainAxisSize: MainAxisSize.min,
                          variant: issues.every(_isIssueAdded)
                              ? FButtonVariant.secondary
                              : FButtonVariant.outline,
                          prefix: Icon(
                            issues.every(_isIssueAdded)
                                ? FIcons.check
                                : FIcons.plus,
                            size: 12,
                          ),
                          onPress: issues.every(_isIssueAdded)
                              ? null
                              : () async {
                                  await _saveAllIssuesAsCards(issues);
                                  setDialogState(() {});
                                },
                          child: Text(
                            issues.every(_isIssueAdded) ? '已全部加入卡片' : '全部收入卡片',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < issues.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _buildChatIssueBox(
                                context,
                                i,
                                issues[i],
                                onSaved: () => setDialogState(() {}),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              FButton(
                variant: FButtonVariant.outline,
                onPress: () => Navigator.of(context).pop(),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _saveIssueAsCard(WritingIssue issue) async {
    if (_isIssueAdded(issue)) return;
    final qa = ensureIssueQa(issue);
    await widget.controller.repository.addStudyCard(
      source: 'chat',
      sourceLabel: _activeSession?.title ?? _selectedScenario,
      category: issue.category,
      front: qa.question,
      back: qa.answer,
      typingAnswer: qa.typingAnswer,
      originalText: issue.original,
      suggestionText: issue.suggestion,
      tags: ['AI对话', _selectedScenario, issue.category.name],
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
      showFToast(
        context: context,
        title: const Text('这些问答均已加入卡片'),
      );
      return;
    }
    for (final issue in pending) {
      final qa = ensureIssueQa(issue);
      await widget.controller.repository.addStudyCard(
        source: 'chat',
        sourceLabel: _activeSession?.title ?? _selectedScenario,
        category: issue.category,
        front: qa.question,
        back: qa.answer,
        typingAnswer: qa.typingAnswer,
        originalText: issue.original,
        suggestionText: issue.suggestion,
        tags: ['AI对话', _selectedScenario, issue.category.name],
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

  Future<void> _showMaiMemoPickerDialog() async {
    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => FDialog(
        style: style,
        animation: animation,
        title: const Text('墨墨词汇联动'),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '载入墨墨词汇后，AI 会在对话中自然引导你使用这些词造句。',
              style: context.theme.typography.xs.copyWith(
                color: context.theme.colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 12),
            FButton(
              variant: FButtonVariant.outline,
              prefix: const Icon(FIcons.bookOpen, size: 14),
              onPress: () {
                Navigator.of(context).pop();
                if (_maimemoTargetWords.isNotEmpty) {
                  setState(() => _maimemoTargetWords = []);
                }
                _toggleMaiMemoTargetWords();
              },
              child: const Text('带入墨墨今日词（最多 5 个）'),
            ),
            const SizedBox(height: 8),
            FButton(
              variant: FButtonVariant.outline,
              prefix: const Icon(FIcons.flame, size: 14),
              onPress: () {
                Navigator.of(context).pop();
                _loadMaiMemoStickingWords();
              },
              child: const Text('带入墨墨顽固词（STICKING）'),
            ),
            if (_maimemoTargetWords.isNotEmpty) ...[
              const SizedBox(height: 8),
              FButton(
                variant: FButtonVariant.ghost,
                prefix: const Icon(FIcons.x, size: 14),
                onPress: () {
                  setState(() => _maimemoTargetWords = []);
                  Navigator.of(context).pop();
                },
                child: const Text('清空当前目标词'),
              ),
            ],
          ],
        ),
        actions: [
          FButton(
            variant: FButtonVariant.outline,
            onPress: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _showSessionSwitcherDialog() async {
    await showFDialog<void>(
      context: context,
      builder: (context, style, animation) => StatefulBuilder(
        builder: (context, setDialogState) => FDialog(
          style: style,
          animation: animation,
          title: const Text('切换或新建对话'),
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('快速开局', style: context.theme.typography.xs),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final sc in _scenarios)
                        FButton(
                          size: FButtonSizeVariant.xs,
                          mainAxisSize: MainAxisSize.min,
                          variant: FButtonVariant.outline,
                          onPress: () {
                            Navigator.of(context).pop();
                            _createSession(
                              sc,
                              groupName: _selectedGroup == '全部'
                                  ? '默认分组'
                                  : _selectedGroup,
                            );
                          },
                          child: Text('+ $sc'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final g in _allGroups)
                        FButton(
                          size: FButtonSizeVariant.xs,
                          mainAxisSize: MainAxisSize.min,
                          variant: _selectedGroup == g
                              ? FButtonVariant.primary
                              : FButtonVariant.ghost,
                          onPress: () {
                            setState(() => _selectedGroup = g);
                            setDialogState(() {});
                          },
                          child: Text(g),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (final s in _visibleSessions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: FButton(
                        size: FButtonSizeVariant.sm,
                        variant: s.id == _activeSession?.id
                            ? FButtonVariant.primary
                            : FButtonVariant.outline,
                        mainAxisAlignment: MainAxisAlignment.start,
                        onPress: () {
                          setState(() {
                            _activeSession = s;
                            _selectedScenario = s.scenario;
                            _clearAssistantPanel();
                          });
                          _loadMessages(s.id);
                          Navigator.of(context).pop();
                        },
                        child: Expanded(
                          child: Text(
                            '${s.title} · ${s.scenario}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
            FButton(
              onPress: () {
                Navigator.of(context).pop();
                _showCustomSessionDialog();
              },
              child: const Text('自定义对话'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final glass = isGlassMode(widget.controller.settings);
    final isLight = isLightSurface(context, glass);
    final level = widget.controller.settings.englishLevel;
    final hasCustomPrompt =
        (_activeSession?.systemPrompt.trim().isNotEmpty ?? false);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 960;
        final isMobile = constraints.maxWidth < 640;
        final streamPadH = isWide ? 24.0 : 12.0;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: isWide && _showSessionRail
                  ? _buildSessionRail(context, glass: glass, isLight: isLight)
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildTopHeader(
                    context,
                    isWide: isWide,
                    isMobile: isMobile,
                    glass: glass,
                    isLight: isLight,
                    level: level,
                    hasCustomPrompt: hasCustomPrompt,
                  ),
                  if (_maimemoTargetWords.isNotEmpty)
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: streamPadH,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isLight
                            ? const Color(0xFFF8FAFC)
                            : colors.secondary.withValues(alpha: 0.25),
                        border: Border(
                          bottom: BorderSide(
                            color: isLight ? kLightBorder : colors.border,
                          ),
                        ),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 780),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '本轮目标词汇：',
                                style: typography.xs.copyWith(
                                  color: colors.mutedForeground,
                                ),
                              ),
                              for (final w in _maimemoTargetWords)
                                FBadge(
                                  variant: FBadgeVariant.outline,
                                  child: Text(w),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(_activeSession?.id ?? -1),
                      tween: Tween(begin: 0.0, end: 1.0),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      builder: (context, value, child) => Opacity(
                        opacity: value,
                        child: Transform.translate(
                          offset: Offset(0, (1 - value) * 10),
                          child: child,
                        ),
                      ),
                      child: ListView.separated(
                        controller: _scrollController,
                        padding: EdgeInsets.symmetric(
                          horizontal: streamPadH,
                          vertical: 20,
                        ),
                        itemCount: _messages.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 18),
                        itemBuilder: (context, index) {
                          String? prevUser;
                          for (var k = index - 1; k >= 0; k--) {
                            if (_messages[k].role == 'user') {
                              prevUser = _messages[k].content;
                              break;
                            }
                          }
                          return Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 780),
                              child: _buildBubble(
                                context,
                                _messages[index],
                                isMobile: isMobile,
                                viewportWidth: constraints.maxWidth,
                                precedingUserText: prevUser,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.bottomCenter,
                    child: (_assisting ||
                            _polishResult != null ||
                            _evalResult != null ||
                            _suggestions.isNotEmpty)
                        ? Padding(
                            padding: EdgeInsets.fromLTRB(
                              streamPadH,
                              6,
                              streamPadH,
                              4,
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 780),
                                child: _buildAssistantPanel(
                                  context,
                                  colors,
                                  typography,
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      streamPadH,
                      6,
                      streamPadH,
                      16,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 780),
                        child: _buildComposer(
                          context,
                          glass: glass,
                          isLight: isLight,
                          isMobile: isMobile,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSessionRail(
    BuildContext context, {
    required bool glass,
    required bool isLight,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final visibleSessions = _visibleSessions;
    final borderColor = isLight ? kLightBorder : colors.border;

    return Container(
      width: 232,
      decoration: BoxDecoration(
        color: glass
            ? Colors.transparent
            : (isLight ? const Color(0xFFFAFBFD) : colors.background),
        border: Border(right: BorderSide(color: borderColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 10),
            child: Row(
              children: [
                Text(
                  '对话列表',
                  style: typography.sm.copyWith(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                FButton(
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  prefix: const Icon(FIcons.plus, size: 12),
                  onPress: () => _showCustomSessionDialog(),
                  child: const Text('新建'),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final g in _allGroups)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: FButton(
                      size: FButtonSizeVariant.xs,
                      mainAxisSize: MainAxisSize.min,
                      variant: _selectedGroup == g
                          ? FButtonVariant.secondary
                          : FButtonVariant.ghost,
                      onPress: () => setState(() => _selectedGroup = g),
                      child: Text(g),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(height: 1, color: borderColor),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(10),
              itemCount: visibleSessions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final s = visibleSessions[index];
                final selected = s.id == _activeSession?.id;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _activeSession = s;
                        _selectedScenario = s.scenario;
                        _clearAssistantPanel();
                      });
                      _loadMessages(s.id);
                    },
                    behavior: HitTestBehavior.opaque,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? (isLight
                                ? const Color(0xFFEEF4FF)
                                : colors.secondary)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: typography.sm.copyWith(
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: selected && isLight
                                        ? const Color(0xFF1D4ED8)
                                        : colors.foreground,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${s.scenario} · ${s.groupName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: typography.xs.copyWith(
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (selected && _sessions.length > 1)
                            FButton.icon(
                              size: FButtonSizeVariant.xs,
                              variant: FButtonVariant.ghost,
                              onPress: _deleteCurrentSession,
                              child: Icon(
                                FIcons.trash2,
                                size: 13,
                                color: colors.mutedForeground,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Container(height: 1, color: borderColor),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '快速开局',
                  style: typography.xs.copyWith(
                    color: colors.mutedForeground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final sc in _scenarios)
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.outline,
                        onPress: () => _createSession(
                          sc,
                          groupName: _selectedGroup == '全部'
                              ? '默认分组'
                              : _selectedGroup,
                        ),
                        child: Text(sc),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopHeader(
    BuildContext context, {
    required bool isWide,
    required bool isMobile,
    required bool glass,
    required bool isLight,
    required String level,
    required bool hasCustomPrompt,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final borderColor = isLight ? kLightBorder : colors.border;

    if (isMobile) {
      return Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: glass
              ? Colors.transparent
              : (isLight ? kLightCard : colors.background),
          border: Border(bottom: BorderSide(color: borderColor)),
        ),
        child: Row(
          children: [
            FButton.icon(
              size: FButtonSizeVariant.xs,
              variant: FButtonVariant.ghost,
              onPress: _showSessionSwitcherDialog,
              child: const Icon(FIcons.history, size: 16),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _activeSession?.title ?? 'AI 英语对话',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typography.sm.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${_activeSession?.scenario ?? _selectedScenario} · $level',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typography.xs.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            FButton(
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              variant: _maimemoTargetWords.isNotEmpty
                  ? FButtonVariant.primary
                  : FButtonVariant.ghost,
              prefix: const Icon(FIcons.bookOpen, size: 13),
              onPress: _loadingMaiMemoWords ? null : _showMaiMemoPickerDialog,
              child: Text(
                _maimemoTargetWords.isEmpty
                    ? '词'
                    : '${_maimemoTargetWords.length}',
              ),
            ),
            if (_activeSession != null)
              FButton.icon(
                size: FButtonSizeVariant.xs,
                variant: FButtonVariant.ghost,
                onPress: () => _showCustomSessionDialog(editing: _activeSession),
                child: const Icon(FIcons.settings, size: 15),
              ),
            FButton.icon(
              size: FButtonSizeVariant.xs,
              variant: FButtonVariant.outline,
              onPress: () => _showCustomSessionDialog(),
              child: const Icon(FIcons.plus, size: 15),
            ),
          ],
        ),
      );
    }

    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: glass
            ? Colors.transparent
            : (isLight ? kLightCard : colors.background),
        border: Border(bottom: BorderSide(color: borderColor)),
      ),
      child: Row(
        children: [
          FButton.icon(
            size: FButtonSizeVariant.xs,
            variant: FButtonVariant.ghost,
            onPress: isWide
                ? () => setState(() => _showSessionRail = !_showSessionRail)
                : _showSessionSwitcherDialog,
            child: const Icon(FIcons.history, size: 16),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              _activeSession?.title ?? 'AI 英语对话',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typography.md.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          FBadge(
            variant: FBadgeVariant.secondary,
            child: Text('${_activeSession?.scenario ?? _selectedScenario} · $level'),
          ),
          if (hasCustomPrompt) ...[
            const SizedBox(width: 6),
            FBadge(
              variant: FBadgeVariant.outline,
              child: const Text('Prompt'),
            ),
          ],
          const Spacer(),
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: _maimemoTargetWords.isNotEmpty
                ? FButtonVariant.primary
                : FButtonVariant.ghost,
            prefix: const Icon(FIcons.bookOpen, size: 13),
            onPress: _loadingMaiMemoWords ? null : _showMaiMemoPickerDialog,
            child: Text(
              _loadingMaiMemoWords
                  ? '读取中...'
                  : (_maimemoTargetWords.isEmpty
                      ? '墨墨词'
                      : '墨墨词 (${_maimemoTargetWords.length})'),
            ),
          ),
          if (_activeSession != null) ...[
            const SizedBox(width: 4),
            FButton(
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.ghost,
              onPress: () => _showCustomSessionDialog(editing: _activeSession),
              child: const Text('编辑'),
            ),
          ],
          const SizedBox(width: 6),
          FButton(
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            prefix: const Icon(FIcons.plus, size: 13),
            onPress: () => _showCustomSessionDialog(),
            child: const Text('新对话'),
          ),
        ],
      ),
    );
  }

  Widget _buildComposer(
    BuildContext context, {
    required bool glass,
    required bool isLight,
    required bool isMobile,
  }) {
    final colors = context.theme.colors;
    return GlassSurface(
      glass: glass,
      blur: 16,
      radius: isMobile ? 16 : 20,
      padding: isMobile
          ? const EdgeInsets.fromLTRB(10, 8, 8, 8)
          : const EdgeInsets.fromLTRB(14, 10, 10, 10),
      tint: glass
          ? const Color(0x99171B2B)
          : (isLight ? kLightCard : colors.secondary.withValues(alpha: 0.45)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FTextField(
            control: FTextFieldControl.managed(controller: _inputController),
            hint: isMobile
                ? '输入英文或中英草稿...'
                : '输入英文或中英混合草稿，按 Enter 发送...',
            onSubmit: (_) => _sendMessage(),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: isMobile ? 2 : 4,
                  runSpacing: 4,
                  children: [
                    FButton(
                      size: FButtonSizeVariant.xs,
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.ghost,
                      onPress: _assisting ? null : _runPolish,
                      prefix: const Icon(FIcons.sparkles, size: 13),
                      child: Text(isMobile ? '润色' : '纠正润色'),
                    ),
                    FButton(
                      size: FButtonSizeVariant.xs,
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.ghost,
                      onPress: _assisting ? null : _runEvaluate,
                      prefix: const Icon(FIcons.check, size: 13),
                      child: Text(isMobile ? '评估' : '表达评估'),
                    ),
                    FButton(
                      size: FButtonSizeVariant.xs,
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.ghost,
                      onPress: _assisting ? null : _runSuggestReplies,
                      prefix: const Icon(FIcons.messageSquare, size: 13),
                      child: Text(isMobile ? '接话' : '帮我接话'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: _sending ? null : _sendMessage,
                prefix: _sending
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.send, size: 14),
                child: Text(_sending ? '回复中' : '发送'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBubble(
    BuildContext context,
    ChatMessage msg, {
    required bool isMobile,
    required double viewportWidth,
    String? precedingUserText,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final glass = isGlassMode(widget.controller.settings);
    final isLight = isLightSurface(context, glass);
    final isUser = msg.role == 'user';
    final time = _formatTime(msg.createdAt);
    final translated = _translations[msg.id];
    final isTranslating = _translatingIds.contains(msg.id);
    final hasCorrectionSection =
        msg.issues.isNotEmpty ||
        (msg.feedback != null && msg.feedback!.trim().isNotEmpty);
    final showCorrections = !_collapsedCorrectionIds.contains(msg.id);
    final bubbleMaxW = isMobile
        ? (viewportWidth - 44).clamp(240.0, 340.0)
        : 560.0;

    if (isUser) {
      final extracted = _userMessagePoints[msg.id];
      final extracting = _extractingUserMsgIds.contains(msg.id);

      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: bubbleMaxW),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: isLight ? const Color(0xFF1E293B) : colors.primary,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(18),
                    topRight: Radius.circular(18),
                    bottomLeft: Radius.circular(18),
                    bottomRight: Radius.circular(6),
                  ),
                ),
                child: Text(
                  msg.content,
                  style: typography.md.copyWith(
                    color: isLight ? Colors.white : colors.primaryForeground,
                    height: 1.55,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FButton(
                    size: FButtonSizeVariant.xs,
                    mainAxisSize: MainAxisSize.min,
                    variant: FButtonVariant.ghost,
                    onPress: extracting
                        ? null
                        : () => _extractUserKnowledgePoints(msg),
                    prefix: extracting
                        ? const FCircularProgress(
                            size: FCircularProgressSizeVariant.sm,
                          )
                        : Icon(
                            FIcons.sparkles,
                            size: 12,
                            color: colors.mutedForeground,
                          ),
                    child: Text(
                      extracting
                          ? '拆解中...'
                          : (extracted == null
                              ? '拆解知识点'
                              : '重新拆解 (${extracted.length})'),
                      style: typography.xs.copyWith(
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                  if (time.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      time,
                      style: typography.xs.copyWith(
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ],
              ),
              if (extracted != null && extracted.isNotEmpty) ...[
                const SizedBox(height: 8),
                if (extracted.length >= 2)
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    alignment: WrapAlignment.end,
                    children: [
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.outline,
                        prefix: const Icon(FIcons.eye, size: 12),
                        onPress: () => _showIssuesInspectorDialog(
                          originalSentence: msg.content,
                          issues: extracted,
                        ),
                        child: Text('对照原句查看 ${extracted.length} 个知识点'),
                      ),
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.secondary,
                        prefix: Icon(
                          extracted.every(_isIssueAdded)
                              ? FIcons.check
                              : FIcons.plus,
                          size: 12,
                        ),
                        onPress: extracted.every(_isIssueAdded)
                            ? null
                            : () => _saveAllIssuesAsCards(extracted),
                        child: Text(
                          extracted.every(_isIssueAdded)
                              ? '已全部加入卡片'
                              : '全部收入卡片',
                        ),
                      ),
                    ],
                  )
                else
                  _buildChatIssueBox(context, 0, extracted.first),
              ],
            ],
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: isLight
                        ? const Color(0xFFEEF2FF)
                        : colors.secondary,
                    borderRadius: BorderRadius.circular(10),
                    border: isLight ? null : Border.all(color: colors.border),
                  ),
                  child: Icon(
                    FIcons.botMessageSquare,
                    size: 15,
                    color: isLight
                        ? const Color(0xFF4F46E5)
                        : colors.foreground,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: GlassSurface(
                    glass: glass,
                    blur: 12,
                    radius: 16,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                    tint: glass
                        ? const Color(0x8A171B2A)
                        : (isLight ? kLightCard : colors.background),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Pure immersive English conversation ONLY
                        Text(
                          msg.content,
                          style: typography.md.copyWith(height: 1.6),
                        ),
                        if (translated != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isLight
                                  ? kLightSubtleFill
                                  : colors.secondary,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              translated,
                              style: typography.sm.copyWith(
                                color: colors.mutedForeground,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FButton(
                              size: FButtonSizeVariant.xs,
                              mainAxisSize: MainAxisSize.min,
                              variant: FButtonVariant.ghost,
                              onPress: () => _toggleTranslateMessage(msg),
                              child: Text(
                                isTranslating
                                    ? '翻译中...'
                                    : (translated == null ? '译文' : '收起译文'),
                              ),
                            ),
                            FButton(
                              size: FButtonSizeVariant.xs,
                              mainAxisSize: MainAxisSize.min,
                              variant: FButtonVariant.ghost,
                              onPress: () =>
                                  _showQuickAddWordDialog(msg.content),
                              child: const Text('收词'),
                            ),
                            if (hasCorrectionSection)
                              FButton(
                                size: FButtonSizeVariant.xs,
                                mainAxisSize: MainAxisSize.min,
                                variant: showCorrections
                                    ? FButtonVariant.secondary
                                    : FButtonVariant.ghost,
                                onPress: () => setState(() {
                                  if (showCorrections) {
                                    _collapsedCorrectionIds.add(msg.id);
                                  } else {
                                    _collapsedCorrectionIds.remove(msg.id);
                                  }
                                }),
                                child: Text(
                                  msg.issues.isNotEmpty
                                      ? (showCorrections
                                          ? '收起纠错 (${msg.issues.length})'
                                          : '纠错 (${msg.issues.length})')
                                      : (showCorrections ? '收起提示' : '提示'),
                                ),
                              ),
                            if (time.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Text(
                                  time,
                                  style: typography.xs.copyWith(
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            // Separate correction & Q&A drawer below the immersive bubble
            if (hasCorrectionSection && showCorrections) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (msg.feedback != null &&
                        msg.feedback!.trim().isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: isLight
                              ? kLightSubtleFill
                              : colors.secondary.withValues(alpha: 0.55),
                          border: Border.all(
                            color: isLight ? kLightBorder : colors.border,
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '提示：${msg.feedback!}',
                          style: typography.xs.copyWith(
                            color: colors.mutedForeground,
                            height: 1.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (msg.issues.length >= 2)
                      Builder(
                        builder: (context) {
                          final fixCount = msg.issues
                              .where(
                                (i) => i.kind == WritingIssueKind.correction,
                              )
                              .length;
                          final impCount = msg.issues.length - fixCount;
                          final summary = (fixCount > 0 && impCount > 0)
                              ? '共 $fixCount 处纠正 · $impCount 处改进'
                              : (fixCount > 0
                                  ? '共 $fixCount 处纠正'
                                  : '共 $impCount 处改进');
                          return GlassSurface(
                            glass: glass,
                            elevated: false,
                            radius: 12,
                            padding: const EdgeInsets.all(12),
                            tint: glass
                                ? const Color(0x88171B2B)
                                : (isLight
                                    ? kLightCard
                                    : colors.secondary.withValues(alpha: 0.35)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$summary（问答条目较多，弹窗顶部固定原句对照）',
                                  style: typography.xs.copyWith(
                                    color: colors.mutedForeground,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    FButton(
                                      size: FButtonSizeVariant.xs,
                                      mainAxisSize: MainAxisSize.min,
                                      prefix: const Icon(FIcons.eye, size: 12),
                                      onPress: () => _showIssuesInspectorDialog(
                                        originalSentence:
                                            precedingUserText ?? '',
                                        issues: msg.issues,
                                        feedback: msg.feedback,
                                      ),
                                      child: Text(
                                        '对照原句查看 (${msg.issues.length})',
                                      ),
                                    ),
                                    FButton(
                                      size: FButtonSizeVariant.xs,
                                      mainAxisSize: MainAxisSize.min,
                                      variant: msg.issues.every(_isIssueAdded)
                                          ? FButtonVariant.secondary
                                          : FButtonVariant.outline,
                                      prefix: Icon(
                                        msg.issues.every(_isIssueAdded)
                                            ? FIcons.check
                                            : FIcons.plus,
                                        size: 12,
                                      ),
                                      onPress: msg.issues.every(_isIssueAdded)
                                          ? null
                                          : () => _saveAllIssuesAsCards(
                                                msg.issues,
                                              ),
                                      child: Text(
                                        msg.issues.every(_isIssueAdded)
                                            ? '已全部加入卡片'
                                            : '全部收入卡片',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      )
                    else
                      for (var i = 0; i < msg.issues.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: _buildChatIssueBox(context, i, msg.issues[i]),
                        ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAssistantPanel(
    BuildContext context,
    FColors colors,
    FTypography typography,
  ) {
    return FCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _assisting
                    ? 'AI 正在分析...'
                    : _polishResult != null
                        ? '纠正 / 润色结果'
                        : _evalResult != null
                            ? '表达评估报告'
                            : '接话灵感建议（点击填入）',
                style: typography.sm.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              FButton.icon(
                size: FButtonSizeVariant.xs,
                variant: FButtonVariant.ghost,
                onPress: () => setState(_clearAssistantPanel),
                child: const Icon(FIcons.x, size: 14),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_assisting)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: FCircularProgress(size: FCircularProgressSizeVariant.sm),
            )
          else if (_polishResult != null) ...[
            Text(
              _polishResult!.polished,
              style: typography.md.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              _polishResult!.explanation,
              style: typography.xs.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FButton(
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () {
                    _inputController.text = _polishResult!.polished;
                    setState(() => _polishResult = null);
                  },
                  child: const Text('一键替换到输入框'),
                ),
                FButton(
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  onPress: () => _saveIssueAsCard(
                    WritingIssue(
                      category: WritingIssueCategory.style,
                      original: _inputController.text.trim(),
                      suggestion: _polishResult!.polished,
                      explanation: _polishResult!.explanation,
                    ),
                  ),
                  child: const Text('存为问答卡片'),
                ),
              ],
            ),
          ] else if (_evalResult != null) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                FBadge(
                  variant: FBadgeVariant.secondary,
                  child: Text('语法 ${_evalResult!.grammarScore}'),
                ),
                FBadge(
                  variant: FBadgeVariant.secondary,
                  child: Text('地道度 ${_evalResult!.naturalnessScore}'),
                ),
                FBadge(
                  variant: FBadgeVariant.secondary,
                  child: Text('词汇 ${_evalResult!.vocabScore}'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '地道改写：${_evalResult!.idiomaticRewrite}',
              style: typography.sm.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              _evalResult!.critique,
              style: typography.xs.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 8),
            FButton(
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: () => _saveIssueAsCard(
                WritingIssue(
                  category: WritingIssueCategory.style,
                  original: _inputController.text.trim(),
                  suggestion: _evalResult!.idiomaticRewrite,
                  explanation: _evalResult!.critique,
                ),
              ),
              child: const Text('存为问答卡片'),
            ),
          ] else if (_suggestions.isNotEmpty) ...[
            for (final item in _suggestions)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: FButton(
                  size: FButtonSizeVariant.sm,
                  variant: FButtonVariant.outline,
                  mainAxisAlignment: MainAxisAlignment.start,
                  onPress: () {
                    _inputController.text = item.text;
                    setState(() => _suggestions = []);
                  },
                  child: Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '[${item.level}] ${item.text}',
                          style: typography.sm,
                        ),
                        if (item.translationZh.isNotEmpty)
                          Text(
                            item.translationZh,
                            style: typography.xs.copyWith(
                              color: colors.mutedForeground,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildChatIssueBox(
    BuildContext context,
    int index,
    WritingIssue issue, {
    VoidCallback? onSaved,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final glass = isGlassMode(widget.controller.settings);
    final isLight = isLightSurface(context, glass);
    final qa = ensureIssueQa(issue);
    final isFix = issue.kind == WritingIssueKind.correction;
    final kindAccent =
        isFix ? const Color(0xFFE11D48) : const Color(0xFF4F46E5);
    final kindBg = isFix
        ? (isLight ? const Color(0xFFFFF1F2) : const Color(0x33E11D48))
        : (isLight ? const Color(0xFFEEF2FF) : const Color(0x336366F1));
    final kindText = isFix
        ? (isLight ? const Color(0xFFBE123C) : const Color(0xFFFDA4AF))
        : (isLight ? const Color(0xFF4338CA) : const Color(0xFFA5B4FC));

    return GlassSurface(
      glass: glass,
      elevated: false,
      radius: 12,
      padding: const EdgeInsets.all(12),
      tint: glass
          ? const Color(0x88171B2B)
          : (isLight ? kLightCard : colors.secondary.withValues(alpha: 0.35)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 3,
            height: 48,
            margin: const EdgeInsets.only(top: 2, right: 10),
            decoration: BoxDecoration(
              color: kindAccent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    FBadge(
                      variant: FBadgeVariant.secondary,
                      child: Text('${index + 1}'),
                    ),
                    const SizedBox(width: 6),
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
                    const SizedBox(width: 6),
                    FBadge(
                      variant: FBadgeVariant.outline,
                      child: Text(issue.category.labelZh),
                    ),
                    const Spacer(),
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
                      onPress: _isIssueAdded(issue)
                          ? null
                          : () async {
                              await _saveIssueAsCard(issue);
                              onSaved?.call();
                            },
                      child: Text(_isIssueAdded(issue) ? '已加入卡片' : '收入卡片'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (issue.original.isNotEmpty)
                      Text(
                        issue.original,
                        style: typography.xs.copyWith(
                          decoration: TextDecoration.lineThrough,
                          color: colors.mutedForeground,
                        ),
                      ),
                    const Icon(FIcons.arrowRight, size: 11),
                    Text(
                      issue.suggestion,
                      style: typography.xs.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isLight
                            ? Colors.green.shade700
                            : Colors.green.shade400,
                      ),
                    ),
                  ],
                ),
                if (issue.explanation.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    issue.explanation,
                    style: typography.xs.copyWith(
                      color: colors.mutedForeground,
                      height: 1.45,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: isLight
                        ? kLightSubtleFill
                        : colors.secondary.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          style: typography.xs.copyWith(height: 1.55),
                          children: [
                            TextSpan(
                              text: '问：',
                              style: typography.xs.copyWith(
                                fontWeight: FontWeight.w700,
                                color: kindText,
                              ),
                            ),
                            TextSpan(text: qa.question),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text.rich(
                        TextSpan(
                          style: typography.xs.copyWith(height: 1.55),
                          children: [
                            TextSpan(
                              text: '答：',
                              style: typography.xs.copyWith(
                                fontWeight: FontWeight.w700,
                                color: kindText,
                              ),
                            ),
                            TextSpan(text: qa.answer),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
