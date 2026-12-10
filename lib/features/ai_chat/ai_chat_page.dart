import 'dart:async' show Timer;
import 'dart:math' show min;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/chat_reply.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/ai_streaming.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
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

  /// Bumped on every session/message load so a stale load is dropped.
  int _loadToken = 0;

  String _selectedScenario = _scenarios.first;
  String _selectedGroup = '全部';
  List<ChatSession> _sessions = [];
  ChatSession? _activeSession;
  List<ChatMessage> _messages = [];

  bool _sending = false;

  /// Live assistant reply of the message being sent.
  final ValueNotifier<AiStreamUpdate?> _liveReply = ValueNotifier(null);

  /// Which parts of a reply are shown so far, with typing pauses between them.
  final ChatReplyReveal _reveal = ChatReplyReveal();

  /// Saved reply whose parts may still be revealed (see [_reveal]).
  int? _revealMsgId;

  /// Live result of 纠正 / 评估 / 接话 while [_assisting].
  final ValueNotifier<AiStreamUpdate?> _assistLive = ValueNotifier(null);

  /// Live translation per message id, while it is being translated.
  final Map<int, ValueNotifier<AiStreamUpdate?>> _translateLive = {};

  /// AI calls in flight; cancelled when the page closes.
  final Set<AiCancelToken> _liveCancels = {};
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
  int _lastDataVersion = 0;

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    widget.controller.addListener(_onControllerChanged);
    _reveal.addListener(_onRevealChanged);
    _syncAddedCards();
    _loadSessions();
  }

  void _onRevealChanged() {
    if (mounted) setState(() {});
  }

  void _onControllerChanged() {
    // Removing the 墨墨 token drops any words loaded from it.
    if (!widget.controller.settings.maimemoConfigured &&
        _maimemoTargetWords.isNotEmpty) {
      setState(() => _maimemoTargetWords = []);
    }
    final v = widget.controller.dataVersion;
    if (v != _lastDataVersion) {
      _lastDataVersion = v;
      _syncAddedCards();
      _loadSessions();
    }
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
    widget.controller.removeListener(_onControllerChanged);
    for (final cancel in _liveCancels) {
      cancel.cancel();
    }
    _reveal.removeListener(_onRevealChanged);
    _reveal.dispose();
    _liveReply.dispose();
    _assistLive.dispose();
    for (final live in _translateLive.values) {
      live.dispose();
    }
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Starts a streamed AI call: the cancel token is kept so leaving the page
  /// stops it.
  AiCancelToken _newCancel() {
    final cancel = AiCancelToken();
    _liveCancels.add(cancel);
    return cancel;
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
    final sessionTitle = (title != null && title.trim().isNotEmpty)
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
    final token = ++_loadToken;
    final msgs = await widget.controller.repository.getChatMessages(sessionId);
    if (!mounted || token != _loadToken) return;
    setState(() => _messages = msgs);
    _jumpToBottom();
  }

  /// The message list is reversed, so offset 0 is the newest message.
  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
  }

  Future<void> _deleteSession(ChatSession session) async {
    await widget.controller.repository.deleteChatSession(session.id);
    if (_activeSession?.id == session.id) _activeSession = null;
    await _loadSessions();
  }

  Future<void> _deleteCurrentSession() async {
    final current = _activeSession;
    if (current == null) return;
    await _deleteSession(current);
  }

  /// Desktop: right-click a session tile. Phone: long-press the same tile.
  /// Both open the same action sheet (bottom sheet on phone, dialog on desktop).
  Future<void> _showSessionActions(ChatSession session) async {
    final choice = await showLxSheet<String>(
      context,
      title: session.title,
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FButton(
            onPress: () => Navigator.of(sheetContext).pop('rename'),
            prefix: const Icon(FIcons.pencil, size: 16),
            child: const Text('重命名'),
          ),
          const SizedBox(height: 8),
          FButton(
            variant: FButtonVariant.outline,
            onPress: () => Navigator.of(sheetContext).pop('delete'),
            prefix: const Icon(FIcons.trash2, size: 16),
            child: const Text('删除对话'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'rename') {
      await _showRenameSheet(session);
    } else if (choice == 'delete') {
      await _deleteSession(session);
    }
  }

  Future<void> _showRenameSheet(ChatSession session) {
    final titleCtrl = TextEditingController(text: session.title);
    return showLxSheet<void>(
      context,
      title: '重命名对话',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FTextField(
            control: FTextFieldControl.managed(controller: titleCtrl),
            label: const Text('对话标题'),
            hint: '例如：外企技术面试模拟',
          ),
          const SizedBox(height: 12),
          FButton(
            onPress: () async {
              final title = titleCtrl.text.trim();
              if (title.isEmpty) return;
              final updated = await widget.controller.repository
                  .updateChatSession(session.copyWith(title: title));
              if (!mounted) return;
              setState(() {
                _sessions = _sessions
                    .map((s) => s.id == updated.id ? updated : s)
                    .toList();
                if (_activeSession?.id == updated.id) _activeSession = updated;
              });
              if (sheetContext.mounted) Navigator.of(sheetContext).pop();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ).whenComplete(titleCtrl.dispose);
  }

  Future<void> _showCustomSessionDialog({ChatSession? editing}) async {
    final isEdit = editing != null;
    final titleCtrl = TextEditingController(
      text: editing?.title ?? '自定义对话 · ${_sessions.length + 1}',
    );
    final groupCtrl = TextEditingController(
      text:
          editing?.groupName ??
          (_selectedGroup == '全部' ? '默认分组' : _selectedGroup),
    );
    final promptCtrl = TextEditingController(text: editing?.systemPrompt ?? '');
    var scenario = editing?.scenario ?? _selectedScenario;
    final existingGroups = _allGroups.where((g) => g != '全部').toList();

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
                  hint:
                      '例如：You are a senior backend interviewer at a US tech company. Ask follow-up questions one at a time.',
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
                  final list = await widget.controller.repository
                      .listChatSessions();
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
    final cancel = _newCancel();
    _liveReply.value = null;
    _reveal.reset();
    _reveal.reducedMotion = MediaQuery.disableAnimationsOf(context);
    _revealMsgId = null;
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
      onUpdate: (update) {
        if (!mounted) return;
        _liveReply.value = update;
        _reveal.setParts(liveChatParts(update.text));
      },
      cancel: cancel,
    );
    _liveCancels.remove(cancel);
    // The page closed mid-reply: a cancelled call returns offline fallback
    // text, which must not be saved.
    if (cancel.isCancelled) return;

    // Saving never waits for the typing pauses; they only pace what is shown.
    final saved = await widget.controller.repository.addChatMessage(
      sessionId: session.id,
      role: 'assistant',
      content: reply.reply,
      feedback: reply.feedback,
      issues: reply.issues,
    );

    if (!mounted) return;
    // Parts not yet shown (or all of them, with no stream) pace in from here.
    _revealMsgId = saved.id;
    final replyParts = splitChatReply(reply.reply);
    _reveal.setParts(replyParts);
    for (final part in replyParts) {
      final speech = TtsService.englishForSpeech(part);
      if (speech != null) TtsService.instance.prefetch(speech);
    }
    // Load the saved reply before the live bubble goes, so it never flickers.
    await _loadMessages(session.id);
    if (!mounted) return;
    setState(() => _sending = false);
    _liveReply.value = null;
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
    final cancel = _newCancel();
    _assistLive.value = null;
    setState(() {
      _assisting = true;
      _clearAssistantPanel();
    });
    final res = await widget.controller.aiClient.polishInput(
      settings: widget.controller.settings,
      draft: draft,
      onUpdate: (update) {
        if (mounted) _assistLive.value = update;
      },
      cancel: cancel,
    );
    _liveCancels.remove(cancel);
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
    final cancel = _newCancel();
    _assistLive.value = null;
    setState(() {
      _assisting = true;
      _clearAssistantPanel();
    });
    final res = await widget.controller.aiClient.evaluateInput(
      settings: widget.controller.settings,
      text: target,
      scenario: _selectedScenario,
      onUpdate: (update) {
        if (mounted) _assistLive.value = update;
      },
      cancel: cancel,
    );
    _liveCancels.remove(cancel);
    if (!mounted) return;
    setState(() {
      _assisting = false;
      _evalResult = res;
    });
  }

  Future<void> _runSuggestReplies() async {
    if (_assisting) return;
    final cancel = _newCancel();
    _assistLive.value = null;
    setState(() {
      _assisting = true;
      _clearAssistantPanel();
    });
    final list = await widget.controller.aiClient.suggestReplies(
      settings: widget.controller.settings,
      scenario: _selectedScenario,
      history: _messages,
      onUpdate: (update) {
        if (mounted) _assistLive.value = update;
      },
      cancel: cancel,
    );
    _liveCancels.remove(cancel);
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
    final cancel = _newCancel();
    final live = ValueNotifier<AiStreamUpdate?>(null);
    _translateLive[msg.id] = live;
    setState(() => _translatingIds.add(msg.id));
    final zh = await widget.controller.aiClient.translateToZh(
      settings: widget.controller.settings,
      englishText: chatReplyPlainText(msg.content),
      onUpdate: (update) {
        if (mounted) live.value = update;
      },
      cancel: cancel,
    );
    _liveCancels.remove(cancel);
    _translateLive.remove(msg.id);
    WidgetsBinding.instance.addPostFrameCallback((_) => live.dispose());
    if (cancel.isCancelled || !mounted) return;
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

  Future<void> _loadMaiMemoUpcomingWords() async {
    if (_loadingMaiMemoWords) return;
    setState(() => _loadingMaiMemoWords = true);
    try {
      final records = await widget.controller.maimemoClient.getUpcomingWords(
        widget.controller.settings,
        days: 3,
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
        title: Text(
          words.isEmpty ? '未来 3 天墨墨没有要复习的词' : '已载入 ${words.length} 个墨墨近期复习词',
        ),
        description: Text(
          words.isEmpty
              ? '若数据一直为 0，请在墨墨 App「我的 → 更多设置」中开启自动同步'
              : 'AI 将在对话中引导你使用：${words.join(", ")}',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMaiMemoWords = false);
      showFToast(
        context: context,
        title: const Text('读取墨墨近期复习词失败'),
        description: Text('$e'),
      );
    }
  }

  /// One-line plan summary for the picker; null when the request fails.
  Future<MaiMemoPlanSummary?> _fetchPickerPlanSummary() async {
    try {
      return await widget.controller.maimemoClient.getPlanSummary(
        widget.controller.settings,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _showQuickAddWordDialog(String contextSentence) async {
    final wordCtrl = TextEditingController();
    final meaningCtrl = TextEditingController();
    final maimemoOn = widget.controller.settings.maimemoConfigured;
    var syncToMaiMemo = maimemoOn;

    // The dictionary fills the meaning as the word is typed, but only an
    // empty meaning or the text it filled in last time is ever replaced.
    // The hit itself is kept for the saved card (phonetic, senses, examples).
    DictLookup? dictHit;
    var autoMeaning = '';
    var dialogOpen = true;
    Timer? lookupTimer;
    void onWordChanged() {
      lookupTimer?.cancel();
      lookupTimer = Timer(const Duration(milliseconds: 300), () async {
        final word = wordCtrl.text;
        final dict = dictionaryIfReady() ?? await OfflineDictionary.instance();
        if (!dialogOpen) return;
        final hit = OfflineDictionary.looksLikeEnglishTerm(word)
            ? dict.lookup(word)
            : null;
        dictHit = hit;
        final typed = meaningCtrl.text.trim();
        if (typed.isNotEmpty && typed != autoMeaning) return;
        autoMeaning = hit == null ? '' : dictSensesText(hit.entry);
        meaningCtrl.text = autoMeaning;
      });
    }

    wordCtrl.addListener(onWordChanged);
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
              if (maimemoOn) ...[
                const SizedBox(height: 10),
                FSwitch(
                  label: const Text('同步到墨墨学习计划并附带例句'),
                  value: syncToMaiMemo,
                  onChange: (v) => setDialogState(() => syncToMaiMemo = v),
                ),
              ],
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
                // Resolve the dictionary hit at save time in case the
                // debounced lookup has not fired yet.
                final readyHit = dictionaryIfReady()?.lookup(w);
                final hit =
                    readyHit ??
                    (dictHit != null &&
                            dictHit!.entry.word.toLowerCase() ==
                                w.toLowerCase()
                        ? dictHit
                        : null);
                final draft = buildWordCardDraft(
                  front: w,
                  dict: hit,
                  fallbackMeaning: m,
                  // A meaning the user typed over the dictionary's wins
                  // over the structured senses; an untouched auto-filled
                  // meaning keeps the bullet list instead.
                  preferFallbackMeaning:
                      hit != null && m.isNotEmpty && m != autoMeaning,
                  contextExample: contextSentence.trim().isEmpty
                      ? null
                      : WordCardExample(en: contextSentence.trim()),
                  source: 'chat',
                  sourceLabel: _activeSession?.title ?? _selectedScenario,
                  originApp: 'LingoX',
                  originTitle: _activeSession?.title ?? _selectedScenario,
                  originContext: contextSentence.trim(),
                );
                if (await addWordCard(widget.controller.repository, draft) ==
                    WordCardAddResult.exists) {
                  if (context.mounted) {
                    Navigator.of(context).pop();
                    showFToast(context: context, title: const Text('卡片已存在'));
                  }
                  return;
                }
                widget.controller.notifyCardsChanged();
                var desc = '已加入卡片，可在卡片复习中复习';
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

    dialogOpen = false;
    lookupTimer?.cancel();

    // The dialog's exit animation can still rebuild its fields after the
    // route pops, so dispose the controllers once the animation is over.
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      wordCtrl.dispose();
      meaningCtrl.dispose();
    });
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
    final fixCount = issues
        .where((i) => i.kind == WritingIssueKind.correction)
        .length;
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
          final lx = LxColors.of(context);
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
                        color: lx.surfaceMuted,
                        border: Border(
                          left: BorderSide(color: colors.primary, width: 3),
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: LxSelectable(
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
                    ),
                  if (feedback != null && feedback.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    LxSelectable(
                      child: Text(
                        '提示：$feedback',
                        style: typography.xs.copyWith(
                          color: colors.mutedForeground,
                          height: 1.45,
                        ),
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
                      child: RepaintBoundary(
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
    final added = await addIssueCard(
      widget.controller.repository,
      issue,
      source: 'chat',
      sourceLabel: _activeSession?.title ?? _selectedScenario,
      tags: ['AI对话', _selectedScenario, issue.category.name],
      originTitle: _activeSession?.title ?? _selectedScenario,
      originContext: issue.original,
    );
    if (!added) {
      if (!mounted) return;
      setState(() {
        _addedIssueKeys.add(_issueKey(issue));
        if (qa.question.trim().isNotEmpty) {
          _addedIssueKeys.add(qa.question.trim());
        }
      });
      showFToast(context: context, title: const Text('卡片已存在'));
      return;
    }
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
      description: Text(
        widget.controller.settings.ankiEnabled
            ? '可在「卡片整理」中编辑并预留同步 Anki'
            : '可在「卡片整理」中编辑',
      ),
    );
  }

  Future<void> _saveAllIssuesAsCards(List<WritingIssue> issues) async {
    final pending = issues.where((i) => !_isIssueAdded(i)).toList();
    if (pending.isEmpty) {
      if (!mounted) return;
      showFToast(context: context, title: const Text('这些问答均已加入卡片'));
      return;
    }
    var added = 0;
    for (final issue in pending) {
      final qa = ensureIssueQa(issue);
      // Already a card: mark it as added without counting it.
      if (await addIssueCard(
        widget.controller.repository,
        issue,
        source: 'chat',
        sourceLabel: _activeSession?.title ?? _selectedScenario,
        tags: ['AI对话', _selectedScenario, issue.category.name],
        originTitle: _activeSession?.title ?? _selectedScenario,
        originContext: issue.original,
      )) {
        added++;
      }
      _addedIssueKeys.add(_issueKey(issue));
      if (qa.question.trim().isNotEmpty) {
        _addedIssueKeys.add(qa.question.trim());
      }
    }
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    setState(() {});
    if (added == 0) {
      showFToast(context: context, title: const Text('卡片已存在'));
      return;
    }
    showFToast(
      context: context,
      title: Text('已将 $added 条问答收入卡片'),
      description: const Text('可在「卡片整理」中统一管理'),
    );
  }

  Future<void> _showMaiMemoPickerDialog() async {
    final planFuture = _fetchPickerPlanSummary();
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
            FutureBuilder<MaiMemoPlanSummary?>(
              future: planFuture,
              builder: (context, snapshot) {
                final plan = snapshot.data;
                if (plan == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '明天要复习 ${plan.dueTomorrow} 个 · 未来 7 天 ${plan.dueNext7Days} 个',
                    style: context.theme.typography.xs.copyWith(
                      color: context.theme.colors.primary,
                    ),
                  ),
                );
              },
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
              child: const Text('带入墨墨顽固词'),
            ),
            const SizedBox(height: 8),
            FButton(
              variant: FButtonVariant.outline,
              prefix: const Icon(FIcons.calendarClock, size: 14),
              onPress: () {
                Navigator.of(context).pop();
                _loadMaiMemoUpcomingWords();
              },
              child: const Text('带入墨墨近期复习词'),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '未来 3 天内要复习的词，最多 5 个',
                style: context.theme.typography.xs.copyWith(
                  color: context.theme.colors.mutedForeground,
                ),
              ),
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

  Future<void> _selectSession(ChatSession s) async {
    if (s.id == _activeSession?.id) return;
    final token = ++_loadToken;
    // Fetch first, so the header and messages switch together.
    final msgs = await widget.controller.repository.getChatMessages(s.id);
    if (!mounted || token != _loadToken) return;
    setState(() {
      _activeSession = s;
      _selectedScenario = s.scenario;
      _clearAssistantPanel();
      _messages = msgs;
    });
    _jumpToBottom();
  }

  Future<void> _quickStart(String scenario) => _createSession(
    scenario,
    groupName: _selectedGroup == '全部' ? '默认分组' : _selectedGroup,
  );

  int _groupCount(String group) => group == '全部'
      ? _sessions.length
      : _sessions.where((s) => s.groupName == group).length;

  Future<void> _showSessionSheet() {
    return showLxSheet<void>(
      context,
      title: '对话列表',
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final active = _activeSession;
          final sessions = _visibleSessions;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _groupChips(onChanged: () => setSheetState(() {})),
              const SizedBox(height: 12),
              SizedBox(
                height: 48,
                child: FButton(
                  onPress: () {
                    Navigator.of(sheetContext).pop();
                    _showCustomSessionDialog();
                  },
                  prefix: const Icon(FIcons.plus, size: 16),
                  child: const Text('新建对话'),
                ),
              ),
              const SizedBox(height: 12),
              for (final s in sessions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _SessionTile(
                    session: s,
                    selected: s.id == active?.id,
                    compact: true,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _selectSession(s);
                    },
                    onActions: () {
                      Navigator.of(sheetContext).pop();
                      _showSessionActions(s);
                    },
                    onDelete: s.id == active?.id && _sessions.length > 1
                        ? () {
                            Navigator.of(sheetContext).pop();
                            _deleteCurrentSession();
                          }
                        : null,
                  ),
                ),
              const SizedBox(height: 12),
              const LxSectionTitle('快速开局'),
              _scenarioChips(afterPick: () => Navigator.of(sheetContext).pop()),
            ],
          );
        },
      ),
    );
  }

  KeyEventResult _handleComposerKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (!isEnter || HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    // Let IME composition commit with Enter instead of sending.
    if (_inputController.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    _sendMessage();
    return KeyEventResult.handled;
  }

  Widget _groupChips({VoidCallback? onChanged}) {
    return LxChipBar(
      children: [
        for (final g in _allGroups)
          LxChip(
            label: g,
            count: _groupCount(g),
            selected: _selectedGroup == g,
            onTap: () {
              setState(() => _selectedGroup = g);
              onChanged?.call();
            },
          ),
      ],
    );
  }

  Widget _scenarioChips({VoidCallback? afterPick}) {
    return LxChipBar(
      children: [
        for (final sc in _scenarios)
          LxChip(
            label: sc,
            icon: FIcons.plus,
            onTap: () {
              afterPick?.call();
              _quickStart(sc);
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= _kSessionRailBreakpoint;
        final showRail = !compact && isWide && _showSessionRail;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: showRail
                  ? _buildSessionRail(context)
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, chat) => _buildChatColumn(
                  context,
                  width: chat.maxWidth,
                  compact: compact,
                  isWide: isWide,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildChatColumn(
    BuildContext context, {
    required double width,
    required bool compact,
    required bool isWide,
  }) {
    final pad = compact ? 16.0 : 28.0;
    final contentWidth = min(width - pad * 2, _kChatMaxWidth);
    final bubbleMaxWidth = compact ? contentWidth * 0.85 : contentWidth * 0.7;
    final level = widget.controller.settings.englishLevel;
    final session = _activeSession;
    final hasCustomPrompt = session?.systemPrompt.trim().isNotEmpty ?? false;
    final scenarioLabel =
        '${session?.scenario ?? _selectedScenario} · $level'
        '${hasCustomPrompt ? ' · Prompt' : ''}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(
          context,
          compact: compact,
          isWide: isWide,
          scenarioLabel: scenarioLabel,
        ),
        if (_maimemoTargetWords.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 4, pad, 8),
            child: _centered(_buildTargetWords(context)),
          ),
        Expanded(
          child: _messages.isEmpty
              ? _buildEmptyConversation(context, pad: pad)
              : ListView.separated(
                  // Reversed: index 0 is the bottom (newest) item.
                  reverse: true,
                  controller: _scrollController,
                  padding: EdgeInsets.symmetric(horizontal: pad, vertical: 16),
                  itemCount: _messages.length + (_sending ? 1 : 0),
                  separatorBuilder: (_, _) =>
                      SizedBox(height: compact ? 16 : 20),
                  itemBuilder: (context, index) {
                    if (_sending && index == 0) {
                      return _centered(
                        _buildLiveAiBubble(
                          context,
                          maxBubbleWidth: bubbleMaxWidth,
                        ),
                      );
                    }
                    final msgIndex =
                        _messages.length - 1 - (index - (_sending ? 1 : 0));
                    String? prevUser;
                    for (var k = msgIndex - 1; k >= 0; k--) {
                      if (_messages[k].role == 'user') {
                        prevUser = _messages[k].content;
                        break;
                      }
                    }
                    final msg = _messages[msgIndex];
                    // No token streaming here: the reply is appended once
                    // complete. While it is pending, the newest message's
                    // speaker is held back.
                    final canSpeak =
                        !(_sending && msgIndex == _messages.length - 1);
                    return _centered(
                      msg.role == 'user'
                          ? _buildUserMessage(
                              context,
                              msg,
                              maxBubbleWidth: bubbleMaxWidth,
                              canSpeak: canSpeak,
                            )
                          : _buildAiMessage(
                              context,
                              msg,
                              maxBubbleWidth: bubbleMaxWidth,
                              precedingUserText: prevUser,
                              canSpeak: canSpeak,
                            ),
                    );
                  },
                ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child:
              (_assisting ||
                  _polishResult != null ||
                  _evalResult != null ||
                  _suggestions.isNotEmpty)
              ? Padding(
                  padding: EdgeInsets.fromLTRB(pad, 6, pad, 4),
                  child: _centered(_buildAssistantPanel(context)),
                )
              : const SizedBox.shrink(),
        ),
        _buildComposer(context, compact: compact, pad: pad),
      ],
    );
  }

  Widget _centered(Widget child) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _kChatMaxWidth),
        child: child,
      ),
    );
  }

  /// "日常对话 · 1" + "日常对话 · B1" → "日常对话 · 1 · B1" (drops parts already in the title).
  static String _compactSubtitle(String sessionTitle, String scenarioLabel) {
    final extra = scenarioLabel
        .split(' · ')
        .where((p) => p.isNotEmpty && !sessionTitle.contains(p))
        .join(' · ');
    return extra.isEmpty ? sessionTitle : '$sessionTitle · $extra';
  }

  Widget _buildHeader(
    BuildContext context, {
    required bool compact,
    required bool isWide,
    required String scenarioLabel,
  }) {
    final session = _activeSession;
    final sessionTitle = session?.title ?? 'AI 英语对话';
    final hasWords = _maimemoTargetWords.isNotEmpty;
    final sheetMode = compact || !isWide;
    return LxPageHeader(
      title: compact ? 'AI对话' : sessionTitle,
      subtitle: compact
          ? _compactSubtitle(sessionTitle, scenarioLabel)
          : scenarioLabel,
      leading: LxIconAction(
        icon: FIcons.history,
        tooltip: '对话列表',
        onPress: sheetMode
            ? _showSessionSheet
            : () => setState(() => _showSessionRail = !_showSessionRail),
      ),
      actions: [
        if (widget.controller.settings.maimemoConfigured)
          LxIconAction(
            icon: FIcons.bookOpen,
            tooltip: '墨墨词',
            active: hasWords,
            badge: hasWords ? '${_maimemoTargetWords.length}' : null,
            onPress: _loadingMaiMemoWords ? null : _showMaiMemoPickerDialog,
          ),
        if (session != null)
          LxIconAction(
            icon: FIcons.settings2,
            tooltip: '编辑',
            onPress: () => _showCustomSessionDialog(editing: session),
          ),
        LxIconAction(
          icon: FIcons.plus,
          tooltip: '新对话',
          filled: true,
          onPress: () => _showCustomSessionDialog(),
        ),
      ],
    );
  }

  Widget _buildTargetWords(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return _Panel(
      radius: BorderRadius.circular(LxRadius.md),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      tone: lx.accentSoft,
      borderColor: lx.accentSoft,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('本轮目标词汇：', style: typography.xs.copyWith(color: lx.textMuted)),
          for (final w in _maimemoTargetWords)
            FBadge(variant: FBadgeVariant.outline, child: Text(w)),
        ],
      ),
    );
  }

  Widget _buildEmptyConversation(BuildContext context, {required double pad}) {
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(pad, 16, pad, 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LxEmptyState(
                icon: FIcons.botMessageSquare,
                title: '开始一段英语对话',
                message: '先选一个场景，AI 会用英语和你聊天，并在旁边给出纠错与表达建议。',
              ),
              const SizedBox(height: 8),
              const LxSectionTitle('快速开局'),
              _scenarioChips(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSessionRail(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final sessions = _visibleSessions;
    final active = _activeSession;

    return Container(
      key: const Key('chat-session-rail'),
      width: 232,
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: lx.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '对话列表',
                    style: typography.sm.copyWith(
                      fontWeight: FontWeight.w600,
                      color: lx.text,
                    ),
                  ),
                ),
                LxIconAction(
                  icon: FIcons.plus,
                  tooltip: '新建对话',
                  onPress: () => _showCustomSessionDialog(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: _groupChips(),
          ),
          Container(height: 1, color: lx.border),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(10),
              itemCount: sessions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final s = sessions[index];
                final selected = s.id == active?.id;
                return _SessionTile(
                  session: s,
                  selected: selected,
                  compact: false,
                  onTap: () => _selectSession(s),
                  onActions: () => _showSessionActions(s),
                  onDelete: selected && _sessions.length > 1
                      ? _deleteCurrentSession
                      : null,
                );
              },
            ),
          ),
          Container(height: 1, color: lx.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [const LxSectionTitle('快速开局'), _scenarioChips()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposer(
    BuildContext context, {
    required bool compact,
    required double pad,
  }) {
    final assist = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ComposerAssistButton(
          icon: FIcons.sparkles,
          tooltip: '纠正润色',
          compact: compact,
          onTap: _assisting ? null : _runPolish,
        ),
        const SizedBox(width: 4),
        _ComposerAssistButton(
          icon: FIcons.check,
          tooltip: '表达评估',
          compact: compact,
          onTap: _assisting ? null : _runEvaluate,
        ),
        const SizedBox(width: 4),
        _ComposerAssistButton(
          icon: FIcons.messageSquare,
          tooltip: '帮我接话',
          compact: compact,
          onTap: _assisting ? null : _runSuggestReplies,
        ),
      ],
    );
    final field = Focus(
      onKeyEvent: _handleComposerKey,
      child: FTextField.multiline(
        control: FTextFieldControl.managed(controller: _inputController),
        minLines: 1,
        maxLines: 5,
        hint: compact ? '输入英文或中英草稿...' : '输入英文或中英混合草稿，按 Enter 发送...',
        textInputAction: TextInputAction.send,
        onSubmit: (_) => _sendMessage(),
      ),
    );
    final send = _SendButton(
      busy: _sending,
      compact: compact,
      onTap: _sending ? null : _sendMessage,
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        SizedBox(height: compact ? 8 : 10),
        Row(children: [assist, const Spacer(), send]),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 6, pad, compact ? 10 : 14),
      child: _centered(
        _Panel(
          radius: BorderRadius.circular(LxRadius.xl),
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
          child: body,
        ),
      ),
    );
  }

  Widget _avatar(LxColors lx) {
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: lx.accentSoft, shape: BoxShape.circle),
      child: Icon(FIcons.botMessageSquare, size: 15, color: lx.accent),
    );
  }

  /// Speaker for the English in a message; null when it has none. User
  /// bubbles sit on the accent fill, so the icon renders light.
  Widget? _speakerFor(ChatMessage msg, {required bool canSpeak}) =>
      _speakerForText(
        msg.content,
        'chat:${msg.id}',
        canSpeak: canSpeak,
        lightIcon: true,
      );

  /// Speaker for one bubble's English. [id] keeps each bubble's playback apart.
  Widget? _speakerForText(
    String text,
    String id, {
    required bool canSpeak,
    bool lightIcon = false,
  }) {
    if (!canSpeak) return null;
    final speech = TtsService.englishForSpeech(text);
    if (speech == null) return null;
    return LxSpeakButton(text: speech, id: id, lightIcon: lightIcon);
  }

  Widget _buildUserMessage(
    BuildContext context,
    ChatMessage msg, {
    required double maxBubbleWidth,
    bool canSpeak = true,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final time = _formatTime(msg.createdAt);
    final extracted = _userMessagePoints[msg.id];
    final extracting = _extractingUserMsgIds.contains(msg.id);
    final allAdded =
        extracted != null &&
        extracted.isNotEmpty &&
        extracted.every(_isIssueAdded);
    final speaker = _speakerFor(msg, canSpeak: canSpeak);

    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: _Panel(
                radius: _userBubbleRadius,
                tone: lx.accentFill,
                borderColor: lx.accentFill,
                padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                child: LxSelectable(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: msg.content),
                        if (speaker != null)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 2),
                              child: LxNoSelect(child: speaker),
                            ),
                          ),
                      ],
                    ),
                    style: typography.sm.copyWith(
                      color: lx.onAccent,
                      height: 1.55,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                _PillAction(
                  icon: FIcons.sparkles,
                  label: extracting
                      ? '拆解中...'
                      : (extracted == null
                            ? '拆解知识点'
                            : '重新拆解 (${extracted.length})'),
                  onTap: extracting
                      ? null
                      : () => _extractUserKnowledgePoints(msg),
                ),
                if (time.isNotEmpty)
                  Text(
                    time,
                    style: typography.xs.copyWith(color: lx.textSubtle),
                  ),
              ],
            ),
            if (extracted != null && extracted.isNotEmpty) ...[
              const SizedBox(height: 8),
              if (extracted.length >= 2)
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _PillAction(
                      icon: FIcons.eye,
                      label: '对照原句查看 ${extracted.length} 个知识点',
                      onTap: () => _showIssuesInspectorDialog(
                        originalSentence: msg.content,
                        issues: extracted,
                      ),
                    ),
                    _PillAction(
                      icon: allAdded ? FIcons.check : FIcons.plus,
                      label: allAdded ? '已全部加入卡片' : '全部收入卡片',
                      active: allAdded,
                      onTap: allAdded
                          ? null
                          : () => _saveAllIssuesAsCards(extracted),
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

  Widget _buildAiMessage(
    BuildContext context,
    ChatMessage msg, {
    required double maxBubbleWidth,
    String? precedingUserText,
    bool canSpeak = true,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final translated = _translations[msg.id];
    final isTranslating = _translatingIds.contains(msg.id);
    final hasCorrection =
        msg.issues.isNotEmpty || (msg.feedback?.trim().isNotEmpty ?? false);
    final showCorrections = !_collapsedCorrectionIds.contains(msg.id);
    final time = _formatTime(msg.createdAt);
    final correctionLabel = msg.issues.isNotEmpty
        ? (showCorrections
              ? '收起纠错 (${msg.issues.length})'
              : '纠错 (${msg.issues.length})')
        : (showCorrections ? '收起提示' : '提示');

    // One reply can hold several chat messages: each part is its own bubble.
    final parts = splitChatReply(msg.content);
    final lastPart = parts.length - 1;
    final revealing = _revealMsgId == msg.id && _reveal.hidingParts;
    final shown = revealing
        ? min(_reveal.visibleCount, parts.length)
        : parts.length;
    final lastSpeaker = lastPart >= 0
        ? _speakerForText(
            parts[lastPart],
            'chat:${msg.id}:$lastPart',
            canSpeak: canSpeak && shown == parts.length,
          )
        : null;

    Widget? translationBox;
    if (translated != null || _translateLive[msg.id] != null) {
      translationBox = Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: lx.surfaceMuted,
          borderRadius: BorderRadius.circular(10),
        ),
        child: translated != null
            ? Text(
                translated,
                style: typography.sm.copyWith(color: lx.textMuted, height: 1.5),
              )
            : _buildLiveTranslation(lx, typography, _translateLive[msg.id]!),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < shown; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              _aiBubbleRow(
                lx,
                first: i == 0,
                // Immersive English only; translation is opt-in.
                bubble: _aiBubble(
                  lx,
                  typography,
                  parts[i],
                  extra: i == lastPart ? translationBox : null,
                  // Every bubble's speaker rides at the end of its sentence.
                  speaker: i == lastPart
                      ? lastSpeaker
                      : _speakerForText(
                          parts[i],
                          'chat:${msg.id}:$i',
                          canSpeak: canSpeak,
                        ),
                ),
              ),
            ],
            if (revealing && _reveal.typing) ...[
              if (shown > 0) const SizedBox(height: 6),
              _aiBubbleRow(
                lx,
                first: shown == 0,
                bubble: _typingBubble(context, lx),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(left: 36, top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _PillAction(
                    icon: FIcons.languages,
                    label: isTranslating
                        ? '翻译中...'
                        : (translated == null ? '译文' : '收起译文'),
                    active: translated != null,
                    onTap: isTranslating
                        ? null
                        : () => _toggleTranslateMessage(msg),
                  ),
                  _PillAction(
                    icon: FIcons.bookPlus,
                    label: '收词',
                    onTap: () => _showQuickAddWordDialog(
                      chatReplyPlainText(msg.content),
                    ),
                  ),
                  if (hasCorrection)
                    _PillAction(
                      icon: FIcons.circleAlert,
                      label: correctionLabel,
                      active: showCorrections,
                      onTap: () => setState(() {
                        if (showCorrections) {
                          _collapsedCorrectionIds.add(msg.id);
                        } else {
                          _collapsedCorrectionIds.remove(msg.id);
                        }
                      }),
                    ),
                  if (time.isNotEmpty)
                    Text(
                      time,
                      style: typography.xs.copyWith(color: lx.textSubtle),
                    ),
                ],
              ),
            ),
            if (hasCorrection && showCorrections)
              Padding(
                padding: const EdgeInsets.only(left: 36, top: 8),
                child: _buildCorrectionDetails(
                  context,
                  msg,
                  precedingUserText: precedingUserText,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// One assistant bubble. The avatar sits on the first bubble of a reply
  /// only.
  Widget _aiBubbleRow(
    LxColors lx, {
    required bool first,
    required Widget bubble,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (first) _avatar(lx) else const SizedBox(width: 28),
        const SizedBox(width: 8),
        Flexible(child: bubble),
      ],
    );
  }

  Widget _aiBubble(
    LxColors lx,
    FTypography typography,
    String text, {
    Widget? extra,
    bool caret = false,
    Widget? speaker,
  }) {
    final style = typography.sm.copyWith(height: 1.6, color: lx.text);
    return _Panel(
      radius: _aiBubbleRadius,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: LxSelectable(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (caret)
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
                style: style,
              )
            else if (speaker != null)
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: text),
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: LxNoSelect(child: speaker),
                      ),
                    ),
                  ],
                ),
                style: style,
              )
            else
              Text(text, style: style),
            if (extra != null) ...[const SizedBox(height: 10), extra],
          ],
        ),
      ),
    );
  }

  /// Bubble holding three dots while the next message of a reply is typed.
  Widget _typingBubble(BuildContext context, LxColors lx) {
    return _Panel(
      radius: _aiBubbleRadius,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: _TypingDots(
        key: const ValueKey('chat-typing-dots'),
        color: lx.textMuted,
        animate: !MediaQuery.disableAnimationsOf(context),
      ),
    );
  }

  /// The assistant reply that is still being written, after the last message.
  /// Each finished part is its own bubble; a typing pause comes before the next.
  Widget _buildLiveAiBubble(
    BuildContext context, {
    required double maxBubbleWidth,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
        child: ListenableBuilder(
          listenable: Listenable.merge([_liveReply, _reveal]),
          builder: (context, _) {
            final parts = liveChatParts(_liveReply.value?.text ?? '');
            if (parts.isEmpty) {
              return _aiBubbleRow(
                lx,
                first: true,
                bubble: _Panel(
                  radius: _aiBubbleRadius,
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: const SizedBox(
                    width: 18,
                    height: 18,
                    child: FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    ),
                  ),
                ),
              );
            }
            final shown = min(_reveal.visibleCount, parts.length);
            final streaming = !_reveal.typing && shown == parts.length;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < shown; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  _aiBubbleRow(
                    lx,
                    first: i == 0,
                    bubble: _aiBubble(
                      lx,
                      typography,
                      parts[i],
                      caret: streaming && i == shown - 1,
                    ),
                  ),
                ],
                if (_reveal.typing) ...[
                  if (shown > 0) const SizedBox(height: 6),
                  _aiBubbleRow(
                    lx,
                    first: shown == 0,
                    bubble: _typingBubble(context, lx),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  /// A translation while it streams in (a spinner until the first token).
  Widget _buildLiveTranslation(
    LxColors lx,
    FTypography typography,
    ValueNotifier<AiStreamUpdate?> live,
  ) {
    return ValueListenableBuilder<AiStreamUpdate?>(
      valueListenable: live,
      builder: (context, update, _) {
        final text = update?.text ?? '';
        final style = typography.sm.copyWith(color: lx.textMuted, height: 1.5);
        if (text.isEmpty) return Text('翻译中...', style: style);
        return Text.rich(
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
          style: style,
        );
      },
    );
  }

  /// The 纠正 / 评估 / 接话 panel while the call runs: items as they arrive
  /// (接话), else the text as it streams in (纠正, 评估), else a spinner.
  Widget _buildLiveAssistBody(LxColors lx, FTypography typography) {
    return ValueListenableBuilder<AiStreamUpdate?>(
      valueListenable: _assistLive,
      builder: (context, update, _) {
        final text = update?.text ?? '';
        final items = update?.items ?? const <Map<String, dynamic>>[];
        if (items.isEmpty && text.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: FCircularProgress(size: FCircularProgressSizeVariant.sm),
          );
        }
        if (items.isNotEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${item['level'] ?? ''}  ${item['text'] ?? ''}',
                    style: typography.sm.copyWith(color: lx.text),
                  ),
                ),
            ],
          );
        }
        return Text.rich(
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
          style: typography.sm.copyWith(color: lx.text, height: 1.5),
        );
      },
    );
  }

  Widget _buildCorrectionDetails(
    BuildContext context,
    ChatMessage msg, {
    String? precedingUserText,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final feedback = msg.feedback?.trim() ?? '';
    final fixCount = msg.issues
        .where((i) => i.kind == WritingIssueKind.correction)
        .length;
    final impCount = msg.issues.length - fixCount;
    final summary = (fixCount > 0 && impCount > 0)
        ? '共 $fixCount 处纠正 · $impCount 处改进'
        : (fixCount > 0 ? '共 $fixCount 处纠正' : '共 $impCount 处改进');
    final allAdded = msg.issues.every(_isIssueAdded);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (feedback.isNotEmpty) ...[
          _Panel(
            radius: BorderRadius.circular(LxRadius.md),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            tone: lx.surfaceMuted,
            child: LxSelectable(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(FIcons.lightbulb, size: 14, color: lx.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '提示：$feedback',
                      style: typography.xs.copyWith(
                        color: lx.textMuted,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (msg.issues.length >= 2)
          _Panel(
            radius: BorderRadius.circular(LxRadius.lg),
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      summary,
                      style: typography.xs.copyWith(
                        color: lx.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    _PillAction(
                      icon: FIcons.eye,
                      label: '对照原句查看 (${msg.issues.length})',
                      onTap: () => _showIssuesInspectorDialog(
                        originalSentence: precedingUserText ?? '',
                        issues: msg.issues,
                        feedback: msg.feedback,
                      ),
                    ),
                    _PillAction(
                      icon: allAdded ? FIcons.check : FIcons.plus,
                      label: allAdded ? '已全部加入卡片' : '全部收入卡片',
                      active: allAdded,
                      onTap: allAdded
                          ? null
                          : () => _saveAllIssuesAsCards(msg.issues),
                    ),
                  ],
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < msg.issues.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _buildChatIssueBox(context, i, msg.issues[i]),
            ),
      ],
    );
  }

  Widget _buildAssistantPanel(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final title = _assisting
        ? 'AI 正在分析...'
        : _polishResult != null
        ? '纠正 / 润色结果'
        : _evalResult != null
        ? '表达评估报告'
        : '接话灵感建议（点击填入）';

    return _Panel(
      radius: BorderRadius.circular(LxRadius.lg),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: typography.sm.copyWith(
                    fontWeight: FontWeight.w600,
                    color: lx.text,
                  ),
                ),
              ),
              LxIconAction(
                icon: FIcons.x,
                tooltip: '关闭',
                onPress: () => setState(_clearAssistantPanel),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _buildAssistantBody(context),
        ],
      ),
    );
  }

  Widget _buildAssistantBody(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;

    if (_assisting) return _buildLiveAssistBody(lx, typography);

    if (_polishResult != null) {
      final polish = _polishResult!;
      return LxSelectable(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              polish.polished,
              style: typography.sm.copyWith(
                fontWeight: FontWeight.w600,
                color: lx.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              polish.explanation,
              style: typography.xs.copyWith(color: lx.textMuted, height: 1.5),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _panelButton(
                  context,
                  label: '一键替换到输入框',
                  onPress: () {
                    _inputController.text = polish.polished;
                    setState(() => _polishResult = null);
                  },
                ),
                _panelButton(
                  context,
                  label: '存为问答卡片',
                  outline: true,
                  onPress: () => _saveIssueAsCard(
                    WritingIssue(
                      category: WritingIssueCategory.style,
                      original: _inputController.text.trim(),
                      suggestion: polish.polished,
                      explanation: polish.explanation,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (_evalResult != null) {
      final eval = _evalResult!;
      return LxSelectable(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _Tag(
                  label: '语法 ${eval.grammarScore}',
                  fg: lx.accent,
                  bg: lx.accentSoft,
                ),
                _Tag(
                  label: '地道度 ${eval.naturalnessScore}',
                  fg: lx.accent,
                  bg: lx.accentSoft,
                ),
                _Tag(
                  label: '词汇 ${eval.vocabScore}',
                  fg: lx.accent,
                  bg: lx.accentSoft,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '地道改写：${eval.idiomaticRewrite}',
              style: typography.sm.copyWith(
                fontWeight: FontWeight.w600,
                color: lx.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              eval.critique,
              style: typography.xs.copyWith(color: lx.textMuted, height: 1.5),
            ),
            const SizedBox(height: 10),
            _panelButton(
              context,
              label: '存为问答卡片',
              outline: true,
              onPress: () => _saveIssueAsCard(
                WritingIssue(
                  category: WritingIssueCategory.style,
                  original: _inputController.text.trim(),
                  suggestion: eval.idiomaticRewrite,
                  explanation: eval.critique,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in _suggestions)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _inputController.text = item.text;
                  setState(() => _suggestions = []);
                },
                child: _Panel(
                  radius: BorderRadius.circular(LxRadius.md),
                  padding: const EdgeInsets.all(12),
                  tone: lx.surfaceMuted,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '[${item.level}] ${item.text}',
                        style: typography.sm.copyWith(color: lx.text),
                      ),
                      if (item.translationZh.isNotEmpty)
                        Text(
                          item.translationZh,
                          style: typography.xs.copyWith(color: lx.textMuted),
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

  Widget _panelButton(
    BuildContext context, {
    required String label,
    required VoidCallback? onPress,
    bool outline = false,
  }) {
    final compact = LxScope.of(context).compact;
    return LxNoSelect(
      child: FButton(
        size: compact ? FButtonSizeVariant.md : FButtonSizeVariant.xs,
        mainAxisSize: MainAxisSize.min,
        variant: outline ? FButtonVariant.outline : FButtonVariant.primary,
        onPress: onPress,
        child: Text(label),
      ),
    );
  }

  Widget _buildChatIssueBox(
    BuildContext context,
    int index,
    WritingIssue issue, {
    VoidCallback? onSaved,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final qa = ensureIssueQa(issue);
    final isFix = issue.kind == WritingIssueKind.correction;
    final tone = isFix ? lx.danger : lx.warning;
    final toneSoft = isFix ? lx.dangerSoft : lx.warningSoft;
    final added = _isIssueAdded(issue);

    return _Panel(
      radius: BorderRadius.circular(LxRadius.md),
      padding: const EdgeInsets.all(12),
      tone: toneSoft,
      borderColor: tone.withValues(alpha: 0.3),
      child: LxSelectable(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The tags wrap when the bubble is narrow, so the row never
                // overflows.
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _Tag(label: '${index + 1}', fg: tone, bg: lx.surface),
                      _Tag(label: issue.kind.labelZh, fg: tone, bg: lx.surface),
                      _Tag(
                        label: issue.category.labelZh,
                        fg: lx.textMuted,
                        bg: lx.surface,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _PillAction(
                  icon: added ? FIcons.check : FIcons.plus,
                  label: added ? '已加入卡片' : '收入卡片',
                  active: added,
                  onTap: added
                      ? null
                      : () async {
                          await _saveIssueAsCard(issue);
                          onSaved?.call();
                        },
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
                    style: typography.xs.copyWith(
                      decoration: TextDecoration.lineThrough,
                      color: lx.textMuted,
                    ),
                  ),
                Icon(FIcons.arrowRight, size: 12, color: lx.textSubtle),
                Text(
                  issue.suggestion,
                  style: typography.xs.copyWith(
                    fontWeight: FontWeight.w700,
                    color: lx.success,
                    height: 1.4,
                  ),
                ),
              ],
            ),
            if (issue.explanation.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                issue.explanation,
                style: typography.xs.copyWith(color: lx.textMuted, height: 1.5),
              ),
            ],
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: lx.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: lx.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      style: typography.xs.copyWith(
                        height: 1.55,
                        color: lx.text,
                      ),
                      children: [
                        TextSpan(
                          text: '问：',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: tone,
                          ),
                        ),
                        TextSpan(text: qa.question),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text.rich(
                    TextSpan(
                      style: typography.xs.copyWith(
                        height: 1.55,
                        color: lx.text,
                      ),
                      children: [
                        TextSpan(
                          text: '答：',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: tone,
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
    );
  }
}

const double _kChatMaxWidth = 860;
// The session rail (232) plus a comfortable chat column; at the default
// window size the list must be visible.
const double _kSessionRailBreakpoint = 840;

const _aiBubbleRadius = BorderRadius.only(
  topLeft: Radius.circular(6),
  topRight: Radius.circular(18),
  bottomLeft: Radius.circular(18),
  bottomRight: Radius.circular(18),
);

const _userBubbleRadius = BorderRadius.only(
  topLeft: Radius.circular(18),
  topRight: Radius.circular(18),
  bottomLeft: Radius.circular(18),
  bottomRight: Radius.circular(6),
);

/// Surface card with a 1 px border and light shadow. Supports per-corner radii
/// (LxCard is fixed to one radius) and tinted issue tones. Glass adds a blur.
class _Panel extends StatelessWidget {
  final Widget child;
  final BorderRadius radius;
  final EdgeInsetsGeometry padding;
  final Color? tone;
  final Color? borderColor;

  const _Panel({
    required this.child,
    required this.radius,
    this.padding = const EdgeInsets.all(16),
    this.tone,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: tone ?? lx.surface,
        borderRadius: radius,
        border: Border.all(color: borderColor ?? lx.border),
        boxShadow: lx.isDark ? null : lxCardShadow,
      ),
      child: child,
    );
    if (!lx.glass) return box;
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: box,
      ),
    );
  }
}

/// Small pill action under a message: 28 px high, 12 px text, icon + label.
class _PillAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;

  const _PillAction({
    required this.icon,
    required this.label,
    this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final fg = active ? lx.accent : lx.textMuted;
    final typography = context.theme.typography;
    final pill = Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: active ? lx.accentSoft : lx.surface,
        borderRadius: BorderRadius.circular(LxRadius.pill),
        border: Border.all(color: active ? lx.accentSoft : lx.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            maxLines: 1,
            style: typography.xs.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: fg,
            ),
          ),
        ],
      ),
    );
    return LxNoSelect(
      child: MouseRegion(
        cursor: onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null && !active ? 0.5 : 1,
            child: pill,
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;

  const _Tag({required this.label, required this.fg, required this.bg});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: context.theme.typography.xs.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

/// Session row used by the phone session sheet and the desktop rail.
class _SessionTile extends StatelessWidget {
  final ChatSession session;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;
  final VoidCallback? onDelete;
  final VoidCallback? onActions;

  const _SessionTile({
    required this.session,
    required this.selected,
    required this.compact,
    required this.onTap,
    this.onDelete,
    this.onActions,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onSecondaryTap: onActions,
        onLongPress: onActions,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: BoxConstraints(minHeight: compact ? 56 : 52),
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          decoration: BoxDecoration(
            color: selected
                ? lx.accentSoft
                : lx.accentSoft.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(LxRadius.md),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typography.sm.copyWith(
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected ? lx.accent : lx.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${session.scenario} · ${session.groupName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typography.xs.copyWith(color: lx.textMuted),
                    ),
                  ],
                ),
              ),
              if (onDelete != null)
                LxIconAction(
                  icon: FIcons.trash2,
                  tooltip: '删除对话',
                  onPress: onDelete,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact icon-only assist button (纠正润色 / 表达评估 / 帮我接话) in the composer.
class _ComposerAssistButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool compact;

  const _ComposerAssistButton({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.compact = false,
  });

  @override
  State<_ComposerAssistButton> createState() => _ComposerAssistButtonState();
}

class _ComposerAssistButtonState extends State<_ComposerAssistButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final size = widget.compact ? 34.0 : 30.0;
    final enabled = widget.onTap != null;
    final highlighted = enabled && (_hovered || _pressed);

    return FTooltip(
      tipBuilder: (context, _) => Text(widget.tooltip),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: highlighted
                    ? lx.surfaceMuted
                    : lx.surfaceMuted.withAlpha(0),
                borderRadius: BorderRadius.circular(LxRadius.pill),
              ),
              child: Opacity(
                opacity: enabled ? 1.0 : 0.4,
                child: Icon(widget.icon, size: 16, color: lx.textMuted),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Circular send button. Shows a spinner while a reply is pending.
class _SendButton extends StatelessWidget {
  final bool busy;
  final bool compact;
  final VoidCallback? onTap;

  const _SendButton({required this.busy, this.compact = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final size = compact ? 36.0 : 38.0;
    final iconSize = compact ? 16.0 : 17.0;
    final Color bg;
    if (busy) {
      bg = lx.surfaceMuted;
    } else {
      bg = onTap == null ? lx.accentFill.withValues(alpha: 0.5) : lx.accentFill;
    }
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: busy ? '回复中' : '发送',
      child: MouseRegion(
        cursor: onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: busy
                ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
                : Icon(FIcons.send, size: iconSize, color: lx.onAccent),
          ),
        ),
      ),
    );
  }
}

/// Three dots that rise in turn while the next chat message is being typed.
/// With [animate] false they stay still.
class _TypingDots extends StatefulWidget {
  const _TypingDots({super.key, required this.color, required this.animate});

  final Color color;
  final bool animate;

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _TypingDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate == oldWidget.animate) return;
    if (widget.animate) {
      _controller.repeat();
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 0 at rest, 1 at the top of a bounce. Each dot lags the one before it.
  double _lift(int dot) {
    final phase = (_controller.value + dot * 0.2) % 1.0;
    return phase < 0.5 ? phase * 2 : (1 - phase) * 2;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 14,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Padding(
                padding: EdgeInsets.only(right: i < 2 ? 5 : 0),
                child: Transform.translate(
                  offset: Offset(0, widget.animate ? -3 * _lift(i) : 0),
                  child: Opacity(
                    opacity: widget.animate ? 0.35 + 0.65 * _lift(i) : 0.7,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: widget.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
