import 'dart:async' show Timer;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show
        GestureDisposition,
        GestureMultiDragStartCallback,
        MultiDragGestureRecognizer,
        MultiDragPointerState,
        PointerDeviceKind,
        PointerDownEvent,
        computeHitSlop;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:animated_reorderable/animated_reorderable.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/audio/listening_aligner.dart';
import 'package:lingox/core/cards/listening_card.dart';
import 'package:lingox/core/dictionary/word_detail_blocks.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/storage/listening_audio.dart';
import 'package:lingox/core/tts/local_tts_backend.dart';
import 'package:lingox/core/tts/local_tts_catalog.dart';
import 'package:lingox/core/tts/local_tts_models.dart';
import 'package:lingox/core/tts/tts_text.dart';
import 'package:lingox/core/update/changelog_sheet.dart';
import 'package:lingox/core/platform/capture_channel.dart';
import 'package:lingox/core/storage/local_data.dart';
import 'package:lingox/core/storage/local_state_format.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/chat_reply.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_fields.dart';
import 'package:lingox/core/services/anki_lingox_model.dart';
import 'package:lingox/core/services/haptics.dart';
import 'package:lingox/core/services/maimemo_client.dart';
import 'package:lingox/core/services/pocketbase_client.dart';
import 'package:lingox/core/srs/easy_days.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/fsrs_optimizer.dart';
import 'package:lingox/core/srs/review_queue.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/font_options.dart';
import 'package:lingox/core/ui/smooth_scroll.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/theme_reveal.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/update/update_service.dart';
import 'package:lingox/core/update/update_sheet.dart';

part 'anki_settings_section.dart';
part 'pocketbase_settings_section.dart';
part 'local_data_settings_section.dart';
part 'offline_voice_section.dart';
part 'maimemo_sticking_section.dart';

class _AiPreset {
  final String label;
  final String baseUrl;
  final String model;

  const _AiPreset({
    required this.label,
    required this.baseUrl,
    required this.model,
  });
}

const _aiPresets = [
  _AiPreset(
    label: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1',
    model: 'deepseek-chat',
  ),
  _AiPreset(
    label: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
  ),
  _AiPreset(
    label: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    model: 'openai/gpt-4o-mini',
  ),
  _AiPreset(
    label: 'Gemini 兼容',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    model: 'gemini-2.5-flash',
  ),
  _AiPreset(
    label: 'Ollama 本地',
    baseUrl: 'http://localhost:11434/v1',
    model: 'qwen2.5:7b',
  ),
];

/// Starts a parameter optimization; widget tests replace it with a fake.
@visibleForTesting
FsrsOptimizerJob Function(FsrsOptimizeRequest) fsrsOptimizerStarter =
    startFsrsOptimizer;

class SettingsPage extends StatefulWidget {
  final AppController controller;

  const SettingsPage({super.key, required this.controller});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _profileNameCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _newWordsCtrl;
  late final TextEditingController _reviewLimitCtrl;
  late final TextEditingController _maimemoTokenCtrl;
  late final TextEditingController _maimemoBaseUrlCtrl;
  late final TextEditingController _correctionPromptCtrl;
  late final TextEditingController _qaPromptCtrl;
  late final TextEditingController _chatPromptCtrl;
  late final TextEditingController _srsNewPerDayCtrl;
  late final TextEditingController _srsReviewsPerDayCtrl;
  late final TextEditingController _srsDayStartCtrl;
  late final TextEditingController _srsRetentionCtrl;
  late final TextEditingController _srsMaxIntervalCtrl;
  late final TextEditingController _srsStepsCtrl;
  late final TextEditingController _srsRelearnStepsCtrl;
  late final TextEditingController _srsParamsCtrl;
  late final TextEditingController _srsIgnoreBeforeCtrl;
  late final TextEditingController _srsLearnAheadCtrl;
  late final TextEditingController _srsLeechCtrl;
  late final TextEditingController _srsMaxAnswerCtrl;
  late final TextEditingController _srsAutoShowCtrl;
  late final TextEditingController _srsAutoAnswerCtrl;

  /// Last stored review values pushed into the controllers above, per key.
  /// Only fields whose stored value changed are refreshed, so unsaved typing
  /// in other fields survives a save or an external (cloud sync) update.
  final Map<String, String> _srsSynced = {};

  /// Whether the 高级 (timer, auto advance, easy days) cards are expanded.
  bool _srsAdvancedOpen = false;

  bool _obscureKey = true;
  bool _obscureMaiMemoToken = true;
  int _selectedTab = 0;

  /// Shared hover state for the desktop nav tiles: only one may be highlighted,
  /// and a notifier lets each tile update itself without rebuilding the page.
  final ValueNotifier<int?> _hoveredNavIndex = ValueNotifier<int?>(null);
  int? _mobileSection;
  bool _testingConnection = false;
  bool _fetchingModels = false;
  bool _testingMaiMemo = false;
  bool _loadingNotepads = false;
  AiConnectionTestResult? _testResult;
  List<String> _fetchedModels = [];
  MaiMemoTestResult? _maimemoTestResult;
  List<MaiMemoNotepad> _notepads = [];
  MaiMemoPlanSummary? _maimemoPlan;
  String? _maimemoPlanError;
  bool _loadingMaiMemoPlan = false;
  ({String version, int build})? _appInfo;

  /// Windows OCR status for the 指针取词 note; null off Windows.
  late final Future<({bool available, bool english, String language})>?
  _ocrStatusFuture;

  @override
  void initState() {
    super.initState();
    _ocrStatusFuture = CaptureChannel.isSupported
        ? CaptureChannel.ocrStatus()
        : null;
    widget.controller.update
        .currentVersion()
        .then((v) {
          if (mounted) setState(() => _appInfo = v);
        })
        .catchError((Object error, StackTrace stack) {});
    final s = widget.controller.settings;
    final active = s.activeProfile;
    _profileNameCtrl = TextEditingController(text: active.name);
    _baseUrlCtrl = TextEditingController(text: s.aiBaseUrl);
    _apiKeyCtrl = TextEditingController(text: s.aiApiKey);
    _modelCtrl = TextEditingController(text: s.aiModel);
    _newWordsCtrl = TextEditingController(text: s.dailyNewWords.toString());
    _reviewLimitCtrl = TextEditingController(
      text: s.dailyReviewLimit.toString(),
    );
    _maimemoTokenCtrl = TextEditingController(text: s.maimemoToken);
    _maimemoBaseUrlCtrl = TextEditingController(text: s.maimemoBaseUrl);
    _correctionPromptCtrl = TextEditingController(
      text: s.customCorrectionPrompt,
    );
    _qaPromptCtrl = TextEditingController(text: s.customQaPrompt);
    _chatPromptCtrl = TextEditingController(
      text: effectiveChatGlobalPrompt(s.chatGlobalPrompt),
    );
    _srsNewPerDayCtrl = TextEditingController();
    _srsReviewsPerDayCtrl = TextEditingController();
    _srsDayStartCtrl = TextEditingController();
    _srsRetentionCtrl = TextEditingController();
    _srsMaxIntervalCtrl = TextEditingController();
    _srsStepsCtrl = TextEditingController();
    _srsRelearnStepsCtrl = TextEditingController();
    _srsParamsCtrl = TextEditingController();
    _srsIgnoreBeforeCtrl = TextEditingController();
    _srsLearnAheadCtrl = TextEditingController();
    _srsLeechCtrl = TextEditingController();
    _srsMaxAnswerCtrl = TextEditingController();
    _srsAutoShowCtrl = TextEditingController();
    _srsAutoAnswerCtrl = TextEditingController();
    _refreshSrsFields(s);
    widget.controller.addBackHandler(_handleBack);
    widget.controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _refreshSrsFields(widget.controller.settings);
  }

  /// Display text of every settings text field, keyed by the field it fills.
  /// Used to refresh fields when settings change outside the page (cloud
  /// sync): a field is only overwritten when its stored value changed, so
  /// unsaved typing in other fields survives.
  Map<String, String> _srsValuesOf(AppSettings s) => {
    'profileName': s.activeProfile.name,
    'baseUrl': s.aiBaseUrl,
    'apiKey': s.aiApiKey,
    'model': s.aiModel,
    'newWords': '${s.dailyNewWords}',
    'reviewLimit': '${s.dailyReviewLimit}',
    'maimemoToken': s.maimemoToken,
    'maimemoBaseUrl': s.maimemoBaseUrl,
    'correctionPrompt': s.customCorrectionPrompt,
    'qaPrompt': s.customQaPrompt,
    'chatPrompt': effectiveChatGlobalPrompt(s.chatGlobalPrompt),
    'newPerDay': '${s.srsNewPerDay}',
    'reviewsPerDay': '${s.srsReviewsPerDay}',
    'dayStart': '${s.srsDayStartHour}',
    'retention': s.srsDesiredRetention.toStringAsFixed(2),
    'maxInterval': '${s.srsMaxIntervalDays}',
    'steps': s.srsLearningSteps,
    'relearn': s.srsRelearningSteps,
    'params': s.srsParams,
    'ignoreBefore': s.srsOptimizeIgnoreBefore,
    'learnAhead': '${s.srsLearnAheadMinutes}',
    'leech': '${s.srsLeechThreshold}',
    'maxAnswer': '${s.srsMaxAnswerSeconds}',
    'autoShow': _secondsText(s.srsAutoShowAnswerSeconds),
    'autoAnswer': _secondsText(s.srsAutoAnswerSeconds),
  };

  static String _secondsText(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : '$v';

  void _refreshSrsFields(AppSettings s) {
    final controllers = {
      'profileName': _profileNameCtrl,
      'baseUrl': _baseUrlCtrl,
      'apiKey': _apiKeyCtrl,
      'model': _modelCtrl,
      'newWords': _newWordsCtrl,
      'reviewLimit': _reviewLimitCtrl,
      'maimemoToken': _maimemoTokenCtrl,
      'maimemoBaseUrl': _maimemoBaseUrlCtrl,
      'correctionPrompt': _correctionPromptCtrl,
      'qaPrompt': _qaPromptCtrl,
      'chatPrompt': _chatPromptCtrl,
      'newPerDay': _srsNewPerDayCtrl,
      'reviewsPerDay': _srsReviewsPerDayCtrl,
      'dayStart': _srsDayStartCtrl,
      'retention': _srsRetentionCtrl,
      'maxInterval': _srsMaxIntervalCtrl,
      'steps': _srsStepsCtrl,
      'relearn': _srsRelearnStepsCtrl,
      'params': _srsParamsCtrl,
      'ignoreBefore': _srsIgnoreBeforeCtrl,
      'learnAhead': _srsLearnAheadCtrl,
      'leech': _srsLeechCtrl,
      'maxAnswer': _srsMaxAnswerCtrl,
      'autoShow': _srsAutoShowCtrl,
      'autoAnswer': _srsAutoAnswerCtrl,
    };
    _srsValuesOf(s).forEach((key, text) {
      if (_srsSynced[key] == text) return;
      _srsSynced[key] = text;
      controllers[key]!.text = text;
    });
  }

  /// System back on a phone while a settings section is open: return to the
  /// settings menu instead of leaving the page (or the app).
  bool _handleBack() {
    if (!mounted ||
        _mobileSection == null ||
        widget.controller.currentTab != LxTabs.settings) {
      return false;
    }
    setState(() => _mobileSection = null);
    return true;
  }

  @override
  void dispose() {
    widget.controller.removeBackHandler(_handleBack);
    widget.controller.removeListener(_onControllerChanged);
    _srsNewPerDayCtrl.dispose();
    _srsReviewsPerDayCtrl.dispose();
    _srsDayStartCtrl.dispose();
    _srsRetentionCtrl.dispose();
    _srsMaxIntervalCtrl.dispose();
    _srsStepsCtrl.dispose();
    _srsRelearnStepsCtrl.dispose();
    _srsParamsCtrl.dispose();
    _srsIgnoreBeforeCtrl.dispose();
    _srsLearnAheadCtrl.dispose();
    _srsLeechCtrl.dispose();
    _srsMaxAnswerCtrl.dispose();
    _srsAutoShowCtrl.dispose();
    _srsAutoAnswerCtrl.dispose();
    _profileNameCtrl.dispose();
    _baseUrlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    _newWordsCtrl.dispose();
    _reviewLimitCtrl.dispose();
    _maimemoTokenCtrl.dispose();
    _maimemoBaseUrlCtrl.dispose();
    _correctionPromptCtrl.dispose();
    _qaPromptCtrl.dispose();
    _chatPromptCtrl.dispose();
    _hoveredNavIndex.dispose();
    super.dispose();
  }

  void _syncControllersFromProfile(AiProfile profile) {
    _profileNameCtrl.text = profile.name;
    _baseUrlCtrl.text = profile.baseUrl;
    _apiKeyCtrl.text = profile.apiKey;
    _modelCtrl.text = profile.model;
  }

  AppSettings _buildUpdatedActiveProfileSettings() {
    final s = widget.controller.settings;
    final baseUrl = _baseUrlCtrl.text.trim().isEmpty
        ? 'https://api.openai.com/v1'
        : _baseUrlCtrl.text.trim();
    final apiKey = _apiKeyCtrl.text.trim();
    final model = _modelCtrl.text.trim().isEmpty
        ? 'gpt-4o-mini'
        : _modelCtrl.text.trim();
    final name = _profileNameCtrl.text.trim().isEmpty
        ? '自定义配置'
        : _profileNameCtrl.text.trim();

    final updatedProfiles = [
      for (final p in s.aiProfiles)
        if (p.id == s.activeProfileId)
          p.copyWith(name: name, baseUrl: baseUrl, apiKey: apiKey, model: model)
        else
          p,
    ];

    return s.copyWith(
      aiBaseUrl: baseUrl,
      aiApiKey: apiKey,
      aiModel: model,
      aiProfiles: updatedProfiles,
    );
  }

  Future<void> _saveSettings(AppSettings next, {bool showToast = true}) async {
    await widget.controller.updateSettings(next);
    if (!mounted) return;
    setState(() {});
    if (!showToast) return;
    showFToast(
      context: context,
      title: const Text('设置已保存'),
      description: const Text('配置已更新并持久化到本地'),
    );
  }

  Future<void> _saveAiConfig() async {
    await _saveSettings(_buildUpdatedActiveProfileSettings());
  }

  Future<void> _saveAsNewProfile() async {
    final s = widget.controller.settings;
    final id = 'profile_${DateTime.now().millisecondsSinceEpoch}';
    final baseUrl = _baseUrlCtrl.text.trim().isEmpty
        ? 'https://api.openai.com/v1'
        : _baseUrlCtrl.text.trim();
    final apiKey = _apiKeyCtrl.text.trim();
    final model = _modelCtrl.text.trim().isEmpty
        ? 'gpt-4o-mini'
        : _modelCtrl.text.trim();
    final rawName = _profileNameCtrl.text.trim();
    final name = rawName.isEmpty
        ? '配置 ${s.aiProfiles.length + 1}'
        : '$rawName (新)';

    final newProfile = AiProfile(
      id: id,
      name: name,
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
    );
    _profileNameCtrl.text = name;
    await _saveSettings(
      s.copyWith(
        aiBaseUrl: baseUrl,
        aiApiKey: apiKey,
        aiModel: model,
        aiProfiles: [...s.aiProfiles, newProfile],
        activeProfileId: id,
      ),
    );
  }

  Future<void> _switchProfile(AiProfile profile) async {
    final s = widget.controller.settings;
    _syncControllersFromProfile(profile);
    setState(() {
      _testResult = null;
      _fetchedModels = [];
    });
    await _saveSettings(
      s.copyWith(
        activeProfileId: profile.id,
        aiBaseUrl: profile.baseUrl,
        aiApiKey: profile.apiKey,
        aiModel: profile.model,
      ),
      showToast: false,
    );
  }

  Future<void> _deleteActiveProfile() async {
    final s = widget.controller.settings;
    if (s.aiProfiles.length <= 1) return;
    final remaining = s.aiProfiles
        .where((p) => p.id != s.activeProfileId)
        .toList();
    final nextActive = remaining.first;
    _syncControllersFromProfile(nextActive);
    await _saveSettings(
      s.copyWith(
        aiProfiles: remaining,
        activeProfileId: nextActive.id,
        aiBaseUrl: nextActive.baseUrl,
        aiApiKey: nextActive.apiKey,
        aiModel: nextActive.model,
      ),
    );
  }

  Future<void> _testConnection() async {
    if (_testingConnection) return;
    setState(() {
      _testingConnection = true;
      _testResult = null;
    });
    final candidate = _buildUpdatedActiveProfileSettings();
    final result = await widget.controller.aiClient.testConnection(candidate);
    if (!mounted) return;
    setState(() {
      _testingConnection = false;
      _testResult = result;
    });
  }

  Future<void> _fetchModels() async {
    if (_fetchingModels) return;
    setState(() => _fetchingModels = true);
    final candidate = _buildUpdatedActiveProfileSettings();
    final models = await widget.controller.aiClient.fetchModels(candidate);
    if (!mounted) return;
    setState(() {
      _fetchingModels = false;
      _fetchedModels = models;
    });
    if (models.isEmpty) {
      showFToast(
        context: context,
        title: const Text('未获取到模型列表'),
        description: const Text('请确认 Base URL、API Key 正确且服务商支持 GET /models'),
      );
    }
  }

  Future<void> _saveLearningGoals() async {
    final s = widget.controller.settings;
    final newWords = int.tryParse(_newWordsCtrl.text.trim()) ?? s.dailyNewWords;
    final reviewLimit =
        int.tryParse(_reviewLimitCtrl.text.trim()) ?? s.dailyReviewLimit;
    await _saveSettings(
      s.copyWith(
        dailyNewWords: newWords.clamp(5, 200),
        dailyReviewLimit: reviewLimit.clamp(10, 500),
      ),
    );
  }

  void _reviewError(String message) {
    showFToast(
      context: context,
      title: const Text('设置未保存'),
      description: Text(message),
    );
  }

  Future<void> _saveReviewLimits() async {
    final s = widget.controller.settings;
    final newPerDay = int.tryParse(_srsNewPerDayCtrl.text.trim());
    final reviewsPerDay = int.tryParse(_srsReviewsPerDayCtrl.text.trim());
    final dayStart = int.tryParse(_srsDayStartCtrl.text.trim());
    if (newPerDay == null || newPerDay < 0 || newPerDay > 9999) {
      _reviewError('每日新卡需在 0–9999 之间');
      return;
    }
    if (reviewsPerDay == null || reviewsPerDay < 0 || reviewsPerDay > 9999) {
      _reviewError('每日复习上限需在 0–9999 之间');
      return;
    }
    if (dayStart == null || dayStart < 0 || dayStart > 23) {
      _reviewError('新一天开始时间需在 0–23 点之间');
      return;
    }
    await _saveSettings(
      s.copyWith(
        srsNewPerDay: newPerDay,
        srsReviewsPerDay: reviewsPerDay,
        srsDayStartHour: dayStart,
      ),
    );
  }

  Future<void> _saveFsrsSettings() async {
    final s = widget.controller.settings;
    final retentionText = _srsRetentionCtrl.text.trim();
    var retention = s.srsDesiredRetention;
    if (retentionText.isNotEmpty) {
      final v = double.tryParse(retentionText);
      if (v == null || v < 0.70 || v > 0.99) {
        _reviewError('目标记忆保留率需在 0.70–0.99 之间');
        return;
      }
      retention = v;
    }
    final maxInterval = int.tryParse(_srsMaxIntervalCtrl.text.trim());
    if (maxInterval == null || maxInterval < 1 || maxInterval > 36500) {
      _reviewError('最大间隔需在 1–36500 天之间');
      return;
    }
    var params = '';
    try {
      final parsed = parseFsrsParams(_srsParamsCtrl.text);
      if (parsed != null) params = parsed.map((v) => '$v').join(', ');
    } on FormatException catch (e) {
      _reviewError(e.message);
      return;
    }
    final ignoreBefore = _srsIgnoreBeforeCtrl.text.trim();
    if (!_isOptionalIsoDate(ignoreBefore)) {
      _reviewError('忽略日期需为 YYYY-MM-DD 格式');
      return;
    }
    await _saveFsrsChange(
      s.copyWith(
        srsDesiredRetention: retention,
        srsMaxIntervalDays: maxInterval,
        srsParams: params,
        srsOptimizeIgnoreBefore: ignoreBefore,
      ),
    );
  }

  /// Saves FSRS settings. With "reschedule on change" on, a new retention or
  /// new params first asks to recompute the due date of every review card.
  Future<void> _saveFsrsChange(
    AppSettings next, {
    bool showToast = true,
  }) async {
    final current = widget.controller.settings;
    final changed =
        next.srsDesiredRetention != current.srsDesiredRetention ||
        next.srsParams != current.srsParams;
    if (!changed || !next.srsRescheduleOnChange) {
      await _saveSettings(next, showToast: showToast);
      return;
    }
    final cards = await widget.controller.repository.listStudyCards();
    if (!mounted) return;
    final plan = reschedulePlan(cards, FsrsConfig.fromSettings(next));
    if (plan.isEmpty) {
      await _saveSettings(next, showToast: showToast);
      return;
    }
    final ok = await showLxSheet<bool>(
      context,
      title: '重新计算到期时间？',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '将按新设置重新计算 ${plan.length} 张卡片的到期时间',
            style: _ts(
              sheetContext,
              size: 14,
              color: LxColors.of(sheetContext).textMuted,
            ),
          ),
          const SizedBox(height: 16),
          FButton(
            onPress: () => Navigator.of(sheetContext).pop(true),
            child: const Text('重新计算'),
          ),
          const SizedBox(height: 8),
          FButton(
            variant: FButtonVariant.ghost,
            onPress: () => Navigator.of(sheetContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _saveSettings(next, showToast: false);
    await widget.controller.repository.applyCardSchedules(plan);
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    showFToast(
      context: context,
      title: const Text('设置已保存'),
      description: Text('已重新计算 ${plan.length} 张卡片的到期时间'),
    );
  }

  Future<void> _saveLearningSteps() async {
    final s = widget.controller.settings;
    final steps = _srsStepsCtrl.text.trim();
    final relearnSteps = _srsRelearnStepsCtrl.text.trim();
    final learnAhead = int.tryParse(_srsLearnAheadCtrl.text.trim());
    try {
      parseLearningSteps(steps);
      parseLearningSteps(relearnSteps);
    } on FormatException catch (e) {
      _reviewError(e.message);
      return;
    }
    if (learnAhead == null || learnAhead < 0 || learnAhead > 1440) {
      _reviewError('学习提前时间需在 0–1440 分钟之间');
      return;
    }
    await _saveSettings(
      s.copyWith(
        srsLearningSteps: steps,
        srsRelearningSteps: relearnSteps,
        srsLearnAheadMinutes: learnAhead,
      ),
    );
  }

  Future<void> _saveLeech() async {
    final threshold = int.tryParse(_srsLeechCtrl.text.trim());
    if (threshold == null || threshold < 0 || threshold > 999) {
      _reviewError('难记阈值需在 0–999 之间（0 为关闭）');
      return;
    }
    await _saveSettings(
      widget.controller.settings.copyWith(srsLeechThreshold: threshold),
    );
  }

  Future<void> _saveTimer() async {
    final seconds = int.tryParse(_srsMaxAnswerCtrl.text.trim());
    if (seconds == null || seconds < 5 || seconds > 3600) {
      _reviewError('单题最长计时需在 5–3600 秒之间');
      return;
    }
    await _saveSettings(
      widget.controller.settings.copyWith(srsMaxAnswerSeconds: seconds),
    );
  }

  Future<void> _saveAutoAdvance() async {
    final show = double.tryParse(_srsAutoShowCtrl.text.trim());
    final answer = double.tryParse(_srsAutoAnswerCtrl.text.trim());
    if (show == null || show < 0 || show > 600) {
      _reviewError('自动显示答案的秒数需在 0–600 之间（0 为关闭）');
      return;
    }
    if (answer == null || answer < 0 || answer > 600) {
      _reviewError('自动作答的秒数需在 0–600 之间（0 为关闭）');
      return;
    }
    await _saveSettings(
      widget.controller.settings.copyWith(
        srsAutoShowAnswerSeconds: show,
        srsAutoAnswerSeconds: answer,
      ),
    );
  }

  void _setEasyDay(int index, EasyDayLoad load) {
    final s = widget.controller.settings;
    final days = parseEasyDays(s.srsEasyDays);
    days[index] = load;
    _saveSettings(
      s.copyWith(srsEasyDays: formatEasyDays(days)),
      showToast: false,
    );
  }

  static final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Empty, or a valid `YYYY-MM-DD` date.
  bool _isOptionalIsoDate(String text) =>
      text.isEmpty ||
      (_isoDate.hasMatch(text) && DateTime.tryParse(text) != null);

  /// The cards' review logs as optimizer input (plain data).
  List<List<FsrsReviewRecord>> _fsrsReviewHistory(List<StudyCard> cards) => [
    for (final card in cards)
      [for (final log in card.reviewLogs) FsrsReviewRecord.fromLog(log)],
  ];

  /// Optimize: runs in a background isolate with a progress sheet (cancelable),
  /// then shows the before/after numbers. Apply goes through [_saveFsrsChange].
  Future<void> _optimizeFsrs() async {
    final ignoreBefore = _srsIgnoreBeforeCtrl.text.trim();
    if (!_isOptionalIsoDate(ignoreBefore)) {
      _reviewError('忽略日期需为 YYYY-MM-DD 格式');
      return;
    }
    final s = widget.controller.settings;
    final cards = await widget.controller.repository.listStudyCards();
    if (!mounted) return;
    final job = fsrsOptimizerStarter(
      FsrsOptimizeRequest(
        cards: _fsrsReviewHistory(cards),
        currentParams: FsrsConfig.fromSettings(s).params,
        dayStartHour: s.srsDayStartHour,
        ignoreBefore: ignoreBefore.isEmpty ? null : ignoreBefore,
      ),
    );
    final progress = ValueNotifier<(int, int)?>(null);
    final progressSub = job.progress.listen((e) => progress.value = e);
    Object? error;
    // Registered before the sheet, so it runs before the sheet closes itself.
    job.result.then<void>((_) {}, onError: (Object e) => error = e);
    final result = await showLxSheet<FsrsOptimizeResult>(
      context,
      title: '优化参数',
      builder: (_) => _FsrsOptimizeProgress(
        progress: progress,
        result: job.result,
        onCancel: job.cancel,
      ),
    );
    await progressSub.cancel();
    progress.dispose();
    if (!mounted) return;
    if (result == null) {
      if (error != null) {
        showFToast(
          context: context,
          title: const Text('参数优化失败'),
          description: Text('$error'),
        );
      } else {
        // Dismissed by the user: stop the run in the background.
        job.cancel();
      }
      return;
    }
    await _showOptimizeResult(result);
  }

  Future<void> _showOptimizeResult(FsrsOptimizeResult r) async {
    if (r.cancelled) {
      showFToast(context: context, title: const Text('已取消优化'));
      return;
    }
    if (r.mode == FsrsOptimizeMode.refused) {
      await showLxSheet<void>(
        context,
        title: '无法优化',
        builder: (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '复习记录不足（需要至少 $kFsrsOptimizeMinItems 次跨天复习）',
              style: _ts(ctx, size: 14, color: LxColors.of(ctx).textMuted),
            ),
            const SizedBox(height: 8),
            Text(
              '当前可用 ${r.itemCount} 次跨天复习，来自 ${r.cardCount} 张卡片',
              style: _ts(ctx, size: 14, color: LxColors.of(ctx).textMuted),
            ),
            const SizedBox(height: 16),
            FButton(
              onPress: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return;
    }
    final before = r.before!;
    final after = r.after!;
    final apply = await showLxSheet<bool>(
      context,
      title: '优化结果',
      builder: (ctx) {
        final muted = LxColors.of(ctx).textMuted;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _resultRow(
              ctx,
              '模式',
              r.mode == FsrsOptimizeMode.full ? '完整训练（21 个参数）' : '仅预训练（w0–w3）',
            ),
            _resultRow(ctx, '复习次数', '${r.itemCount}'),
            _resultRow(
              ctx,
              '卡片',
              '${r.cardCount} 张（跳过 ${r.skippedCards} 张，首次记录不是新卡）',
            ),
            _resultRow(
              ctx,
              '对数损失',
              '${before.logLoss.toStringAsFixed(4)} → '
                  '${after.logLoss.toStringAsFixed(4)}',
            ),
            _resultRow(
              ctx,
              'RMSE',
              '${before.rmse.toStringAsFixed(4)} → '
                  '${after.rmse.toStringAsFixed(4)}',
            ),
            const SizedBox(height: 8),
            Text(
              r.improved ? '新参数降低了对数损失' : '新参数没有降低对数损失，保留当前参数',
              style: _ts(ctx, size: 14, color: muted),
            ),
            const SizedBox(height: 16),
            FButton(
              onPress: r.improved ? () => Navigator.of(ctx).pop(true) : null,
              child: const Text('应用'),
            ),
            const SizedBox(height: 8),
            FButton(
              variant: FButtonVariant.ghost,
              onPress: () => Navigator.of(ctx).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
    if (apply != true || !mounted) return;
    await _saveFsrsChange(
      widget.controller.settings.copyWith(
        srsParams: r.params.map((v) => '$v').join(', '),
      ),
    );
  }

  Widget _resultRow(BuildContext context, String label, String value) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              child: Text(
                label,
                style: _ts(
                  context,
                  size: 14,
                  color: LxColors.of(context).textMuted,
                ),
              ),
            ),
            Expanded(child: Text(value, style: _ts(context, size: 14))),
          ],
        ),
      );

  /// Evaluate: log loss and RMSE of the current parameters on the history.
  Future<void> _evaluateFsrs() async {
    final ignoreBefore = _srsIgnoreBeforeCtrl.text.trim();
    if (!_isOptionalIsoDate(ignoreBefore)) {
      _reviewError('忽略日期需为 YYYY-MM-DD 格式');
      return;
    }
    final s = widget.controller.settings;
    final cards = await widget.controller.repository.listStudyCards();
    if (!mounted) return;
    final e = evaluateFsrsParams(
      _fsrsReviewHistory(cards),
      FsrsConfig.fromSettings(s).params,
      dayStartHour: s.srsDayStartHour,
      ignoreBefore: ignoreBefore.isEmpty ? null : ignoreBefore,
    );
    showFToast(
      context: context,
      title: const Text('当前参数评估'),
      description: Text(
        e.itemCount == 0
            ? '没有可用的跨天复习记录'
            : '对数损失 ${e.logLoss.toStringAsFixed(4)}，'
                  'RMSE ${e.rmse.toStringAsFixed(4)}'
                  '（基于 ${e.itemCount} 次复习）',
      ),
    );
  }

  Future<void> _resetFsrsParams() async {
    _srsParamsCtrl.clear();
    await _saveFsrsChange(widget.controller.settings.copyWith(srsParams: ''));
  }

  AppSettings _buildMaiMemoSettings() => widget.controller.settings.copyWith(
    maimemoToken: _maimemoTokenCtrl.text.trim(),
    maimemoBaseUrl: _maimemoBaseUrlCtrl.text.trim(),
  );

  Future<void> _saveMaiMemoConfig() async {
    await _saveSettings(_buildMaiMemoSettings());
    _maybeLoadMaiMemoPlan();
  }

  /// Loads the 墨墨 plan card each time the 墨墨 tab is opened, when 墨墨 is set up.
  void _maybeLoadMaiMemoPlan() {
    if (_selectedTab != _maimemoTab ||
        !widget.controller.settings.maimemoConfigured) {
      return;
    }
    _loadMaiMemoPlan();
  }

  Future<void> _loadMaiMemoPlan() async {
    if (_loadingMaiMemoPlan) return;
    setState(() {
      _loadingMaiMemoPlan = true;
      _maimemoPlanError = null;
    });
    try {
      final plan = await widget.controller.maimemoClient.getPlanSummary(
        widget.controller.settings,
      );
      if (!mounted) return;
      setState(() {
        _loadingMaiMemoPlan = false;
        _maimemoPlan = plan;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMaiMemoPlan = false;
        _maimemoPlanError = '$e';
      });
    }
  }

  Future<void> _testMaiMemo() async {
    if (_testingMaiMemo) return;
    setState(() {
      _testingMaiMemo = true;
      _maimemoTestResult = null;
    });
    final res = await widget.controller.maimemoClient.testConnection(
      _buildMaiMemoSettings(),
    );
    if (!mounted) return;
    setState(() {
      _testingMaiMemo = false;
      _maimemoTestResult = res;
    });
  }

  Future<void> _loadMaiMemoNotepads() async {
    if (_loadingNotepads) return;
    setState(() => _loadingNotepads = true);
    try {
      final list = await widget.controller.maimemoClient.listNotepads(
        _buildMaiMemoSettings(),
      );
      if (!mounted) return;
      setState(() {
        _loadingNotepads = false;
        _notepads = list;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingNotepads = false);
      showFToast(
        context: context,
        title: const Text('获取云词本失败'),
        description: Text('$e'),
      );
    }
  }

  static const _tabs = [
    ('AI 配置', FIcons.botMessageSquare),
    ('学习目标', FIcons.flame),
    ('卡片复习', FIcons.calendarClock),
    ('卡片设置', FIcons.listOrdered),
    ('通用外观', FIcons.sun),
    ('划词翻译', FIcons.textCursorInput),
    ('墨墨 API', FIcons.bookOpen),
    ('Anki 同步', FIcons.layers),
    ('云同步', FIcons.cloud),
    ('语音与本地数据', FIcons.database),
    ('关于软件', FIcons.info),
  ];

  /// Index of the Anki tab in [_tabs]. Shown only where AnkiConnect runs.
  static const _ankiTab = 7;
  static const _syncTab = 8;
  static const _reviewTab = 2;
  static const _cardTab = 3;
  static const _captureTab = 5;
  static const _aboutTab = 10;
  static const _maimemoTab = 6;
  static const _storageTab = 9;

  /// Phone list groups: (group title, indexes into [_tabs]).
  static const _menuGroups = <(String, List<int>)>[
    ('学习', [0, 1, _reviewTab, _cardTab, _captureTab]),
    ('连接', [_maimemoTab, _ankiTab, _syncTab]),
    ('通用', [4, _storageTab, _aboutTab]),
  ];

  bool _tabVisible(int index) =>
      (index != _ankiTab || AnkiConnectClient.isSupportedPlatform) &&
      (index != _captureTab || CaptureChannel.isSupported);

  List<(String, List<int>)> get _visibleMenuGroups => [
    for (final group in _menuGroups)
      if (group.$2.any(_tabVisible))
        (group.$1, group.$2.where(_tabVisible).toList()),
  ];

  Widget _rowValue(BuildContext context, int index) {
    final s = widget.controller.settings;
    if (index == _syncTab) {
      final loggedIn = widget.controller.isPbLoggedIn;
      return _StatusPill(
        label: loggedIn ? '已连接' : '未登录',
        tone: loggedIn ? _Tone.success : _Tone.warning,
        dense: true,
      );
    }
    if (index == _reviewTab) {
      return _StatusPill(
        label: '保留率 ${(s.srsDesiredRetention * 100).round()}%',
        tone: _Tone.success,
        dense: true,
      );
    }
    if (index == _ankiTab) {
      if (!s.ankiEnabled) {
        return const _StatusPill(
          label: '已关闭',
          tone: _Tone.neutral,
          dense: true,
        );
      }
      final configured =
          s.ankiDeck.trim().isNotEmpty &&
          s.ankiModel.isNotEmpty &&
          s.ankiFieldMap.values.any((v) => v.isNotEmpty);
      return _StatusPill(
        label: configured ? '已配置' : '未配置',
        tone: configured ? _Tone.success : _Tone.warning,
        dense: true,
      );
    }
    if (index == _maimemoTab) {
      final connected = s.maimemoToken.trim().isNotEmpty;
      return _StatusPill(
        label: connected ? '已连接' : '未配置',
        tone: connected ? _Tone.success : _Tone.warning,
        dense: true,
      );
    }
    final text = switch (index) {
      0 => '${s.activeProfile.name} · ${s.aiModel}',
      4 =>
        '${switch (s.themeMode) {
          'dark' || 'glass' => '深色模式',
          _ => '干净浅色',
        }} · ${(s.uiScale * 100).round()}%',
      1 => '每日 ${s.dailyNewWords} 新词 / ${s.dailyReviewLimit} 复习',
      _cardTab =>
        '详情区块显示 '
            '${resolveWordDetailOrder(s.wordDetailOrder).where((k) => !s.wordDetailHiddenBlocks.contains(k)).length}'
            '/${resolveWordDetailOrder(s.wordDetailOrder).length} 项',
      _aboutTab => _appInfo == null ? '' : 'v${_appInfo!.version}',
      _captureTab =>
        '${displayAccelerator(s.captureHotkey)}${s.captureEnabled ? '' : ' · 已关闭'}',
      _storageTab => '本机文件',
      _ => '',
    };
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _ts(context, size: 13, color: LxColors.of(context).textMuted),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final compact = LxScope.of(context).compact;
        return compact ? _buildPhone(context) : _buildDesktop(context);
      },
    );
  }

  Widget _buildPhone(BuildContext context) {
    final lx = LxColors.of(context);
    final active = _mobileSection;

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
            begin: const Offset(0.03, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: active == null
          ? SingleChildScrollView(
              key: const ValueKey('mobile-menu'),
              padding: const EdgeInsets.only(bottom: 24),
              child: RepaintBoundary(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const LxPageHeader(title: '设置'),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final group in _visibleMenuGroups) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
                              child: Text(
                                group.$1,
                                style: _ts(
                                  context,
                                  size: 12.5,
                                  weight: FontWeight.w600,
                                  color: lx.textMuted,
                                ),
                              ),
                            ),
                            LxCard(
                              padding: EdgeInsets.zero,
                              child: Column(
                                children: [
                                  for (var i = 0; i < group.$2.length; i++) ...[
                                    if (i > 0)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          left: 56,
                                        ),
                                        child: Container(
                                          height: 1,
                                          color: lx.border,
                                        ),
                                      ),
                                    _MenuRow(
                                      icon: _tabs[group.$2[i]].$2,
                                      title: _tabs[group.$2[i]].$1,
                                      value: _rowValue(context, group.$2[i]),
                                      onTap: () {
                                        setState(() {
                                          _selectedTab = group.$2[i];
                                          _mobileSection = group.$2[i];
                                        });
                                        _maybeLoadMaiMemoPlan();
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'LingoX v0.1.0',
                              textAlign: TextAlign.center,
                              style: _ts(
                                context,
                                size: 12,
                                color: lx.textSubtle,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            )
          : SingleChildScrollView(
              key: ValueKey('mobile-detail-$active'),
              padding: const EdgeInsets.only(bottom: 24),
              child: RepaintBoundary(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LxPageHeader(
                      leading: LxIconAction(
                        icon: FIcons.chevronLeft,
                        tooltip: '返回',
                        onPress: () => setState(() => _mobileSection = null),
                      ),
                      title: _tabs[active].$1,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _buildTabContent(context, active),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LxPageHeader(title: '设置', subtitle: '偏好与接口管理'),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 220,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 12, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < _tabs.length; i++)
                        if (_tabVisible(i))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: _NavTile(
                              icon: _tabs[i].$2,
                              label: _tabs[i].$1,
                              selected: _selectedTab == i,
                              navIndex: i,
                              hoveredNav: _hoveredNavIndex,
                              onTap: () {
                                setState(() => _selectedTab = i);
                                _maybeLoadMaiMemoPlan();
                              },
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(8, 0, 28, 28),
                  child: RepaintBoundary(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          layoutBuilder: (currentChild, previousChildren) =>
                              Stack(
                                alignment: Alignment.topCenter,
                                children: [
                                  ...previousChildren,
                                  if (currentChild != null) currentChild,
                                ],
                              ),
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.025),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                          child: KeyedSubtree(
                            key: ValueKey(_selectedTab),
                            child: _buildTabContent(context, _selectedTab),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTabContent(BuildContext context, int index) {
    final cards = switch (index) {
      0 => _aiCards(context),
      1 => _goalCards(context),
      _reviewTab => _reviewCards(context),
      _cardTab => _cardSettingsCards(context),
      4 => _appearanceCards(context),
      _maimemoTab => _maimemoCards(context),
      _storageTab => _storageCards(context),
      _syncTab => [_PocketBaseSettingsSection(controller: widget.controller)],
      _captureTab => _captureCards(context),
      _aboutTab => _aboutCards(context),
      _ => [_AnkiSettingsSection(controller: widget.controller)],
    };
    final gap = LxScope.of(context).compact ? 12.0 : 16.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          if (i > 0) SizedBox(height: gap),
          cards[i],
        ],
      ],
    );
  }

  static const _qaPresets = <(String, String)>[
    (
      '深度解析 + 双语例句',
      '问答正面给出清晰的中文语境提问；背面分点列出：① 推荐表达 ② 核心语法/中式英语避坑 ③ 2 个高复用中英双语例句。',
    ),
    (
      '中式英语对比避坑',
      '正面直接问“某中文意思用地道英文怎么说，不能直译成什么”；背面对比常见中式误译 vs 地道表达，并附 1 个口语对话例句。',
    ),
    ('极简 Anki 速记卡', '正面一句话精准提问（<=25字），背面只保留核心答案、1 句核心规则和 1 个简短英文例句，适合快速刷卡。'),
  ];

  List<Widget> _aiCards(BuildContext context) {
    final settings = widget.controller.settings;

    return [
      _FormCard(
        title: '多配置档案（Profiles）',
        description: '可保存多套第三方 API 或中转站配置并随时切换',
        children: [
          Row(
            children: [
              Expanded(
                child: LxChipBar(
                  children: [
                    for (final p in settings.aiProfiles)
                      LxChip(
                        label: p.name,
                        selected: p.id == settings.activeProfileId,
                        onTap: () => _switchProfile(p),
                      ),
                    LxChip(
                      label: '另存为新配置',
                      icon: FIcons.plus,
                      onTap: _saveAsNewProfile,
                    ),
                  ],
                ),
              ),
              if (settings.aiProfiles.length > 1) ...[
                const SizedBox(width: 8),
                LxIconAction(
                  icon: FIcons.trash2,
                  tooltip: '删除当前配置',
                  onPress: _deleteActiveProfile,
                ),
              ],
            ],
          ),
        ],
      ),
      _FormCard(
        title: '第三方 OpenAI 兼容接口',
        description: '支持 DeepSeek、OpenRouter、Gemini 兼容接口、各类中转站或本地 Ollama',
        children: [
          _Labeled(
            label: '一键服务商预设',
            child: LxChipBar(
              children: [
                for (final preset in _aiPresets)
                  LxChip(
                    label: preset.label,
                    selected: _baseUrlCtrl.text.trim() == preset.baseUrl,
                    onTap: () => setState(() {
                      _profileNameCtrl.text = preset.label;
                      _baseUrlCtrl.text = preset.baseUrl;
                      _modelCtrl.text = preset.model;
                      _testResult = null;
                    }),
                  ),
              ],
            ),
          ),
          FTextField(
            control: FTextFieldControl.managed(controller: _profileNameCtrl),
            label: _fieldLabel(context, '配置名称'),
            hint: '例如：DeepSeek 对话 / 中转站主力',
          ),
          FTextField(
            control: FTextFieldControl.managed(controller: _baseUrlCtrl),
            label: _fieldLabel(context, 'API Base URL'),
            hint: 'https://api.openai.com/v1',
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: FTextField(
                  control: FTextFieldControl.managed(controller: _apiKeyCtrl),
                  label: _fieldLabel(context, 'API Key'),
                  hint: 'sk-...（本地 Ollama 可留空）',
                  obscureText: _obscureKey,
                ),
              ),
              const SizedBox(width: 8),
              LxIconAction(
                icon: _obscureKey ? FIcons.eye : FIcons.eyeOff,
                tooltip: _obscureKey ? '显示 API Key' : '隐藏 API Key',
                onPress: () => setState(() => _obscureKey = !_obscureKey),
              ),
            ],
          ),
          FTextField(
            control: FTextFieldControl.managed(controller: _modelCtrl),
            label: _fieldLabel(context, '模型名称（Model）'),
            hint: 'gpt-4o-mini / deepseek-chat / gemini-2.5-flash',
          ),
          if (_fetchedModels.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _help(context, '可用模型（点击选择）：'),
                const SizedBox(height: 8),
                LxChipBar(
                  children: [
                    for (final m in _fetchedModels)
                      LxChip(
                        label: m,
                        selected: _modelCtrl.text.trim() == m,
                        onTap: () => setState(() => _modelCtrl.text = m),
                      ),
                  ],
                ),
              ],
            ),
          if (_testResult != null)
            _ResultBanner(
              tone: _testResult!.ok ? _Tone.success : _Tone.danger,
              label: _testResult!.ok ? '可用' : '失败',
              message: _testResult!.message,
            ),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _testingConnection ? null : _testConnection,
                prefix: _testingConnection
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.sparkles, size: 15),
                child: Text(_testingConnection ? '测试中...' : '测试连接'),
              ),
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _fetchingModels ? null : _fetchModels,
                prefix: _fetchingModels
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.refreshCw, size: 15),
                child: Text(_fetchingModels ? '拉取中...' : '拉取模型'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveAiConfig,
              prefix: const Icon(FIcons.check, size: 15),
              child: const Text('保存 AI 配置'),
            ),
          ),
        ],
      ),
      _FormCard(
        title: 'AI 教学偏好',
        description: '影响 AI 对话与卡片生成的难度和纠错风格',
        children: [
          _Labeled(
            label: '目标英语难度',
            child: LxSegmented<String>(
              segments: const [
                LxSegment('A2', 'A2 基础'),
                LxSegment('B1', 'B1 进阶'),
                LxSegment('B2', 'B2 流利'),
                LxSegment('C1', 'C1 高阶'),
              ],
              value: settings.englishLevel,
              onChanged: (v) => _saveSettings(
                settings.copyWith(englishLevel: v),
                showToast: false,
              ),
              expand: LxScope.of(context).compact,
            ),
          ),
          _Labeled(
            label: '纠错与评估风格',
            child: LxSegmented<String>(
              segments: const [
                LxSegment('gentle', '温和鼓励'),
                LxSegment('strict', '严格挑刺'),
              ],
              value: settings.correctionStyle,
              onChanged: (v) => _saveSettings(
                settings.copyWith(correctionStyle: v),
                showToast: false,
              ),
              expand: LxScope.of(context).compact,
            ),
          ),
          FTextField.multiline(
            control: FTextFieldControl.managed(
              controller: _correctionPromptCtrl,
            ),
            label: _fieldLabel(context, '自定义纠错与改进 Prompt（全局生效）'),
            minLines: 3,
            maxLines: 5,
            hint: '例如：优先指出中式英语并给出美式口语替代表达；严格区分硬性错误与地道润色建议。',
          ),
          FTextField.multiline(
            control: FTextFieldControl.managed(controller: _qaPromptCtrl),
            label: _fieldLabel(
              context,
              settings.ankiEnabled
                  ? '自定义问答卡片（Anki）Prompt（全局生效）'
                  : '自定义问答卡片 Prompt（全局生效）',
            ),
            minLines: 3,
            maxLines: 5,
            hint: '留空将使用内置深度结构化模板（场景提问 + 推荐表达 + 中式英语避坑 + 1-2 个双语例句）。',
          ),
          _Labeled(
            label: '问答卡片预设',
            child: LxChipBar(
              children: [
                for (final preset in _qaPresets)
                  LxChip(
                    label: !settings.ankiEnabled && preset.$1 == '极简 Anki 速记卡'
                        ? '极简速记卡'
                        : preset.$1,
                    onTap: () => setState(() => _qaPromptCtrl.text = preset.$2),
                  ),
              ],
            ),
          ),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.ghost,
                onPress: () {
                  _correctionPromptCtrl.clear();
                  _qaPromptCtrl.clear();
                  _saveSettings(
                    settings.copyWith(
                      customCorrectionPrompt: '',
                      customQaPrompt: '',
                    ),
                  );
                },
                child: const Text('恢复默认'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: () => _saveSettings(
                settings.copyWith(
                  customCorrectionPrompt: _correctionPromptCtrl.text.trim(),
                  customQaPrompt: _qaPromptCtrl.text.trim(),
                ),
              ),
              child: const Text('保存 Prompt'),
            ),
          ),
          FTextField.multiline(
            control: FTextFieldControl.managed(controller: _chatPromptCtrl),
            label: _fieldLabel(context, '全局对话提示词'),
            minLines: 3,
            maxLines: 6,
            hint: '加在每个对话的最前面，影响所有 AI 对话的说话风格',
          ),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.ghost,
                onPress: () {
                  _chatPromptCtrl.text = kDefaultChatGlobalPrompt;
                  _saveSettings(settings.copyWith(chatGlobalPrompt: ''));
                },
                child: const Text('恢复默认'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: () {
                final text = _chatPromptCtrl.text.trim();
                // The default is stored as '' so later default changes reach
                // users who never edited it.
                final stored = text == kDefaultChatGlobalPrompt ? '' : text;
                if (stored.isEmpty) {
                  _chatPromptCtrl.text = kDefaultChatGlobalPrompt;
                }
                _saveSettings(settings.copyWith(chatGlobalPrompt: stored));
              },
              child: const Text('保存对话提示词'),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _maimemoPlanCard(BuildContext context) {
    final lx = LxColors.of(context);
    final plan = _maimemoPlan;
    final allZero =
        plan != null &&
        plan.todayFinished == 0 &&
        plan.todayTotal == 0 &&
        plan.dueTomorrow == 0 &&
        plan.dueNext7Days == 0 &&
        plan.planTotal == 0;
    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '墨墨复习计划',
                  style: _ts(context, size: 16, weight: FontWeight.w700),
                ),
              ),
              LxIconAction(
                icon: FIcons.refreshCw,
                tooltip: '刷新',
                onPress: _loadingMaiMemoPlan ? null : _loadMaiMemoPlan,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_loadingMaiMemoPlan && plan == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: FCircularProgress(size: FCircularProgressSizeVariant.sm),
              ),
            )
          else if (_maimemoPlanError != null)
            _ResultBanner(
              tone: _Tone.danger,
              label: '读取失败',
              message: _maimemoPlanError!,
            )
          else if (plan == null)
            Text(
              '点击刷新读取复习计划',
              style: _ts(context, size: 13, color: lx.textMuted),
            )
          else ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final tiles = [
                  LxStatTile(
                    label: '今日已完成',
                    value: '${plan.todayFinished}/${plan.todayTotal}',
                  ),
                  LxStatTile(label: '明天要复习', value: '${plan.dueTomorrow}'),
                  LxStatTile(label: '未来 7 天', value: '${plan.dueNext7Days}'),
                  LxStatTile(label: '规划总量', value: '${plan.planTotal}'),
                ];
                if (constraints.maxWidth >= 480) {
                  return LxStatRow(tiles: tiles);
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LxStatRow(tiles: tiles.sublist(0, 2)),
                    const SizedBox(height: 8),
                    LxStatRow(tiles: tiles.sublist(2)),
                  ],
                );
              },
            ),
            if (allZero) ...[
              const SizedBox(height: 12),
              Text(
                '若数据一直为 0，请在墨墨 App「我的 → 更多设置」中开启自动同步',
                style: _ts(context, size: 13, color: lx.textMuted),
              ),
            ],
          ],
        ],
      ),
    );
  }

  List<Widget> _maimemoCards(BuildContext context) {
    final lx = LxColors.of(context);
    final resolvedUrl = widget.controller.maimemoClient.resolveBaseUrl(
      _buildMaiMemoSettings(),
    );

    return [
      _FormCard(
        title: '墨墨背单词开放 API',
        description: '接入后可在 AI 对话带入今日待学词汇，并把生词与例句一键同步到墨墨',
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: FTextField(
                  control: FTextFieldControl.managed(
                    controller: _maimemoTokenCtrl,
                  ),
                  label: _fieldLabel(context, 'Open API Token'),
                  hint: '在墨墨 App：我的 -> 更多设置 -> 实验功能 -> 开放 API 获取',
                  obscureText: _obscureMaiMemoToken,
                ),
              ),
              const SizedBox(width: 8),
              LxIconAction(
                icon: _obscureMaiMemoToken ? FIcons.eye : FIcons.eyeOff,
                tooltip: _obscureMaiMemoToken ? '显示 Token' : '隐藏 Token',
                onPress: () => setState(
                  () => _obscureMaiMemoToken = !_obscureMaiMemoToken,
                ),
              ),
            ],
          ),
          FTextField(
            control: FTextFieldControl.managed(controller: _maimemoBaseUrlCtrl),
            label: _fieldLabel(context, 'API 代理 / Base URL（可选）'),
            hint: '留空自动使用：$resolvedUrl',
          ),
          if (_maimemoTestResult != null)
            _ResultBanner(
              tone: _maimemoTestResult!.ok ? _Tone.success : _Tone.danger,
              label: _maimemoTestResult!.ok ? '已连通' : '失败',
              message: _maimemoTestResult!.message,
            ),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _testingMaiMemo ? null : _testMaiMemo,
                prefix: _testingMaiMemo
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.sparkles, size: 15),
                child: Text(_testingMaiMemo ? '测试中...' : '测试连接 & 今日进度'),
              ),
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _loadingNotepads ? null : _loadMaiMemoNotepads,
                prefix: _loadingNotepads
                    ? const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      )
                    : const Icon(FIcons.bookOpen, size: 15),
                child: Text(_loadingNotepads ? '读取中...' : '查看云词本'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveMaiMemoConfig,
              prefix: const Icon(FIcons.check, size: 15),
              child: const Text('保存墨墨配置'),
            ),
          ),
        ],
      ),
      if (_notepads.isNotEmpty)
        _FormCard(
          title: '我的墨墨云词本 (${_notepads.length})',
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final np in _notepads)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                np.title,
                                style: _ts(
                                  context,
                                  size: 14,
                                  weight: FontWeight.w600,
                                ),
                              ),
                              if (np.brief.isNotEmpty)
                                Text(
                                  np.brief,
                                  style: _ts(
                                    context,
                                    size: 12,
                                    color: lx.textMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (np.tags.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          _TagPill(label: np.tags.first),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      if (widget.controller.settings.maimemoConfigured)
        _maimemoPlanCard(context),
      if (widget.controller.settings.maimemoConfigured)
        _MaiMemoStickingSection(controller: widget.controller),
    ];
  }

  Future<void> _applyFontFamily(
    BuildContext sheetContext,
    String family,
  ) async {
    await _saveSettings(
      widget.controller.settings.copyWith(fontFamily: family.trim()),
      showToast: false,
    );
    if (sheetContext.mounted) Navigator.of(sheetContext).pop();
  }

  List<Widget> _appearanceCards(BuildContext context) {
    final scope = LxScope.of(context);
    final compact = scope.compact;
    final settings = widget.controller.settings;

    final themes = [
      (
        mode: 'light',
        title: '干净浅色',
        subtitle: 'Notion 风格柔和灰白',
        palette: LxColors.build(
          isDark: false,
          glass: false,
          accent: scope.accent,
        ),
      ),
      (
        mode: 'dark',
        title: '深色模式',
        subtitle: '沉稳低对比暗色',
        palette: LxColors.build(
          isDark: true,
          glass: false,
          accent: scope.accent,
        ),
      ),
    ];

    final effectiveMode = settings.themeMode == 'glass'
        ? 'dark'
        : settings.themeMode;

    const scales = [0.75, 0.85, 1.0, 1.15];

    const palettes = [
      ('indigo', 'Indigo 灵感紫', Color(0xFF4F46E5)),
      ('zinc', 'Zinc 极简黑', Color(0xFF18181B)),
      ('slate', 'Slate 岩灰', Color(0xFF475569)),
      ('blue', 'Blue 学院蓝', Color(0xFF2563EB)),
    ];

    return [
      _FormCard(
        title: '界面模式',
        description: '选择你喜欢的视觉风格，支持干净浅色与深色护眼',
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < themes.length; i++) ...[
                  if (i > 0) SizedBox(width: compact ? 8 : 12),
                  Expanded(
                    child: Builder(
                      builder: (cardContext) => _ThemeOptionCard(
                        title: themes[i].title,
                        subtitle: themes[i].subtitle,
                        palette: themes[i].palette,
                        selected: effectiveMode == themes[i].mode,
                        onTap: () {
                          if (effectiveMode == themes[i].mode) return;
                          void apply() => _saveSettings(
                            settings.copyWith(themeMode: themes[i].mode),
                            showToast: false,
                          );
                          final reveal = ThemeRevealHost.maybeOf(cardContext);
                          if (reveal != null) {
                            reveal.switchTheme(
                              origin: ThemeRevealHost.centerOf(cardContext),
                              apply: apply,
                            );
                          } else {
                            apply();
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      _FormCard(
        title: '主题色板',
        description: '选择应用的主色调',
        children: [
          Row(
            children: [
              for (final item in palettes)
                Expanded(
                  child: Center(
                    child: _PaletteSwatch(
                      label: item.$2,
                      color: item.$3,
                      selected: settings.themeColor == item.$1,
                      onTap: () => _saveSettings(
                        settings.copyWith(themeColor: item.$1),
                        showToast: false,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      _FormCard(
        title: '字体缩放',
        description: '适配高分屏或手机预览尺寸',
        children: [
          LxChipBar(
            children: [
              for (final scale in scales)
                LxChip(
                  label: '${(scale * 100).round()}%',
                  selected: (settings.uiScale - scale).abs() < 0.03,
                  onTap: () => _saveSettings(
                    settings.copyWith(uiScale: scale),
                    showToast: false,
                  ),
                ),
            ],
          ),
        ],
      ),
      if (lxFontPickerSupported(defaultTargetPlatform))
        _FormCard(
          title: '界面字体',
          description: '使用系统已安装的字体，切换后立即生效',
          children: [
            _FontPickerRow(
              family: settings.fontFamily,
              onTap: () => showLxSheet<void>(
                context,
                title: '选择界面字体',
                builder: (sheetContext) => _FontSheet(
                  current: widget.controller.settings.fontFamily,
                  onSelect: (family) => _applyFontFamily(sheetContext, family),
                ),
              ),
            ),
          ],
        ),
      if (lxSmoothScrollSupported(defaultTargetPlatform))
        _FormCard(
          title: '平滑滚动',
          description: '鼠标滚轮滚动时平滑过渡，而不是逐格跳动',
          children: [
            FSwitch(
              label: const Text('启用平滑滚动'),
              value: settings.smoothScroll,
              onChange: (v) => _saveSettings(
                settings.copyWith(smoothScroll: v),
                showToast: false,
              ),
            ),
          ],
        ),
      _FormCard(
        title: '崩溃日志上报',
        description: '崩溃时自动将错误堆栈、版本和最近操作日志脱敏后上报，不包含聊天内容、密钥和账号信息',
        children: [
          FSwitch(
            label: const Text('自动上报崩溃日志'),
            value: settings.crashReportingEnabled,
            onChange: (v) => _saveSettings(
              settings.copyWith(crashReportingEnabled: v),
              showToast: false,
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _goalCards(BuildContext context) {
    final compact = LxScope.of(context).compact;

    final newWordsField = FTextField(
      control: FTextFieldControl.managed(controller: _newWordsCtrl),
      label: _fieldLabel(context, '每日新词（引入上限）'),
      keyboardType: TextInputType.number,
    );
    final reviewField = FTextField(
      control: FTextFieldControl.managed(controller: _reviewLimitCtrl),
      label: _fieldLabel(context, '每日复习触达'),
      keyboardType: TextInputType.number,
    );

    return [
      _FormCard(
        title: '每日学习目标',
        description: '新词引入节奏：每日新词 5–200，复习触达 10–500（不控制卡片复习队列，详见「卡片复习」）',
        children: [
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                newWordsField,
                const SizedBox(height: 16),
                reviewField,
              ],
            )
          else
            Row(
              children: [
                Expanded(child: newWordsField),
                const SizedBox(width: 12),
                Expanded(child: reviewField),
              ],
            ),
          _ActionRow(
            secondary: const [],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveLearningGoals,
              child: const Text('保存学习目标'),
            ),
          ),
        ],
      ),
    ];
  }

  /// One AI助记 preset row in 设置 → 卡片设置： tapping the text activates
  /// the preset (saved immediately, synced); the full prompt is shown and
  /// every preset (incl. the built-in default) gets an edit button —
  /// custom presets additionally get delete.
  Widget _mnemonicPresetRow(
    BuildContext context,
    AppSettings settings,
    AiMnemonicPromptPreset preset,
  ) {
    final lx = LxColors.of(context);
    final isActive = preset.id == settings.aiMnemonicActivePromptId;
    final isCustom = preset.id != kDefaultAiMnemonicPromptPreset.id;

    Widget iconButton(IconData icon, Color color, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(child: Icon(icon, size: 18, color: color)),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: lx.surface,
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: isActive ? lx.accent : lx.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (isActive) return;
                _saveSettings(
                  settings.copyWith(aiMnemonicActivePromptId: preset.id),
                  showToast: false,
                );
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          preset.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _ts(
                            context,
                            size: 15,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (isActive) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: lx.accentSoft,
                            borderRadius: BorderRadius.circular(LxRadius.md),
                          ),
                          child: Text(
                            '使用中',
                            style: _ts(context, size: 12, color: lx.accent),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    preset.prompt.trim().isEmpty
                        ? '（空提示词）'
                        : preset.prompt.trim(),
                    style: _ts(context, size: 13, color: lx.textMuted),
                  ),
                ],
              ),
            ),
          ),
          iconButton(
            FIcons.pencil,
            lx.textMuted,
            () => _editAiMnemonicPreset(preset: preset),
          ),
          if (isCustom)
            iconButton(
              FIcons.trash2,
              lx.danger,
              () => _deleteAiMnemonicPreset(context, preset),
            ),
        ],
      ),
    );
  }

  /// Add/edit one AI助记 prompt preset in a sheet (a custom one, or the
  /// built-in default whose prompt is stored as a synced override). A
  /// blank name becomes 「自定义 N」; a blank prompt is rejected with a
  /// toast. The sheet's 优化提示词 button rewrites the draft with AI.
  Future<void> _editAiMnemonicPreset({AiMnemonicPromptPreset? preset}) async {
    final isDefault = preset?.id == kDefaultAiMnemonicPromptPreset.id;
    final nameCtrl = TextEditingController(text: preset?.name ?? '');
    final promptCtrl = TextEditingController(text: preset?.prompt ?? '');
    var optimizing = false;
    try {
      final saved = await showLxSheet<bool>(
        context,
        title: preset == null
            ? '添加 AI 助记提示'
            : isDefault
            ? '编辑默认提示'
            : '编辑 AI 助记提示',
        builder: (sheetContext) => StatefulBuilder(
          builder: (ctx, setSheet) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!isDefault) ...[
                FTextField(
                  control: FTextFieldControl.managed(controller: nameCtrl),
                  label: const Text('名称'),
                  hint: '自定义 1',
                ),
                const SizedBox(height: 12),
              ],
              FTextField(
                control: FTextFieldControl.managed(controller: promptCtrl),
                label: const Text('提示词'),
                hint: '写给 AI 的助记策略，例如：只用谐音编口诀…',
                minLines: 4,
                maxLines: 8,
              ),
              const SizedBox(height: 8),
              Text(
                '提示词替换现有的策略部分；JSON 输出格式固定不变。',
                style: _ts(
                  sheetContext,
                  size: 13,
                  color: LxColors.of(sheetContext).textMuted,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isDefault)
                    FButton(
                      variant: FButtonVariant.ghost,
                      onPress: () {
                        promptCtrl.text = kDefaultAiMnemonicPromptPreset.prompt;
                      },
                      child: const Text('恢复内置提示'),
                    ),
                  FButton(
                    variant: FButtonVariant.outline,
                    prefix: optimizing
                        ? const FCircularProgress(
                            size: FCircularProgressSizeVariant.sm,
                          )
                        : const Icon(FIcons.sparkles, size: 15),
                    onPress: optimizing
                        ? null
                        : () async {
                            final draft = promptCtrl.text.trim();
                            if (draft.isEmpty) {
                              showFToast(
                                context: sheetContext,
                                title: const Text('先写一点提示词草稿'),
                              );
                              return;
                            }
                            final settings = widget.controller.settings;
                            if (!widget.controller.aiClient.isConfigured(
                              settings,
                            )) {
                              showFToast(
                                context: sheetContext,
                                title: const Text('AI 未配置'),
                                description: const Text(
                                  '在设置里填写 AI API Key 后可用',
                                ),
                              );
                              return;
                            }
                            setSheet(() => optimizing = true);
                            final optimized = await widget.controller.aiClient
                                .optimizeMnemonicPrompt(
                                  settings: settings,
                                  draft: draft,
                                );
                            if (!ctx.mounted) return;
                            setSheet(() => optimizing = false);
                            if (optimized == null || optimized.isEmpty) {
                              showFToast(
                                context: sheetContext,
                                title: const Text('优化失败'),
                                description: const Text('检查 AI 设置后重试，草稿未改动'),
                              );
                              return;
                            }
                            promptCtrl.text = optimized;
                          },
                    child: Text(optimizing ? '优化中…' : '优化提示词'),
                  ),
                  const SizedBox(width: 8),
                  FButton(
                    variant: FButtonVariant.outline,
                    onPress: () => Navigator.of(sheetContext).pop(false),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FButton(
                    onPress: () {
                      if (promptCtrl.text.trim().isEmpty) {
                        showFToast(
                          context: sheetContext,
                          title: const Text('提示词不能为空'),
                        );
                        return;
                      }
                      Navigator.of(sheetContext).pop(true);
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      if (saved != true || !mounted) return;
      final current = widget.controller.settings;
      final prompt = promptCtrl.text.trim();
      final name = nameCtrl.text.trim().isEmpty
          ? '自定义 ${current.aiMnemonicCustomPrompts.length + 1}'
          : nameCtrl.text.trim();
      if (preset == null) {
        if (current.aiMnemonicCustomPrompts.length >=
            kMaxAiMnemonicCustomPrompts) {
          return;
        }
        final created = AiMnemonicPromptPreset(
          id: 'custom_${DateTime.now().microsecondsSinceEpoch}',
          name: name,
          prompt: prompt,
        );
        await _saveSettings(
          current.copyWith(
            aiMnemonicCustomPrompts: [
              ...current.aiMnemonicCustomPrompts,
              created,
            ],
          ),
          showToast: false,
        );
      } else if (isDefault) {
        // Editing the built-in default stores a synced override; saving
        // the shipped text unchanged clears it back to the built-in.
        await _saveSettings(
          current.copyWith(
            aiMnemonicDefaultPrompt:
                prompt == kDefaultAiMnemonicPromptPreset.prompt ? '' : prompt,
          ),
          showToast: false,
        );
      } else {
        await _saveSettings(
          current.copyWith(
            aiMnemonicCustomPrompts: [
              for (final p in current.aiMnemonicCustomPrompts)
                if (p.id == preset.id)
                  p.copyWith(name: name, prompt: prompt)
                else
                  p,
            ],
          ),
          showToast: false,
        );
      }
    } finally {
      nameCtrl.dispose();
      promptCtrl.dispose();
    }
  }

  /// Deletes a custom AI助记 preset after confirmation; deleting the
  /// active preset falls back to the built-in default.
  Future<void> _deleteAiMnemonicPreset(
    BuildContext context,
    AiMnemonicPromptPreset preset,
  ) async {
    final confirmed = await showLxSheet<bool>(
      context,
      title: '删除自定义提示？',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '确定删除「${preset.name}」吗？删除后无法恢复。',
            style: _ts(
              sheetContext,
              size: 14,
              color: LxColors.of(sheetContext).text,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FButton(
                variant: FButtonVariant.outline,
                onPress: () => Navigator.of(sheetContext).pop(false),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FButton(
                onPress: () => Navigator.of(sheetContext).pop(true),
                child: const Text('删除'),
              ),
            ],
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final current = widget.controller.settings;
    await _saveSettings(
      current.copyWith(
        aiMnemonicCustomPrompts: [
          for (final p in current.aiMnemonicCustomPrompts)
            if (p.id != preset.id) p,
        ],
        aiMnemonicActivePromptId: current.aiMnemonicActivePromptId == preset.id
            ? kDefaultAiMnemonicPromptPreset.id
            : current.aiMnemonicActivePromptId,
      ),
      showToast: false,
    );
  }

  /// 卡片设置： the word-detail block order. Each move saves immediately
  /// (synced), so the detail pages pick the new order up on next display.
  List<Widget> _cardSettingsCards(BuildContext context) {
    final lx = LxColors.of(context);
    final settings = widget.controller.settings;
    final order = resolveWordDetailOrder(settings.wordDetailOrder);
    final hidden = settings.wordDetailHiddenBlocks.toSet();

    void toggleVisible(String key, bool visible) {
      final next = {...hidden};
      if (visible) {
        next.remove(key);
      } else {
        next.add(key);
      }
      _saveSettings(
        settings.copyWith(wordDetailHiddenBlocks: next.toList()),
        showToast: false,
      );
    }

    return [
      _FormCard(
        title: '音频',
        description: '卡片复习与墨墨单词的朗读行为；朗读声音（系统/离线）在「语音与本地数据」里设置',
        children: [
          FSwitch(
            label: const Text('自动播放音频'),
            description: const Text('显示卡片和答案时自动朗读英文（卡片复习与墨墨单词，仅纯英文单词/词组）'),
            value: settings.ttsAutoPlayReview,
            onChange: (v) => _saveSettings(
              settings.copyWith(ttsAutoPlayReview: v),
              showToast: false,
            ),
          ),
        ],
      ),
      _FormCard(
        title: '单词详情区块顺序',
        description:
            '单词详情（墨墨复习揭晓、单词详情弹窗、AI 查询词典卡等）中区块的显示顺序，从上到下排列；'
            '单词标题、变形说明固定在最上方，AI 完善/AI 助记按钮固定在最下方。'
            '拖动整行调整顺序（鼠标直接拖动，触摸设备上长按拖动），右侧开关控制该项是否展示——'
            '隐藏仅是不显示，AI 仍照常生成并存储全部内容，重新打开即可看到。同一类别不分词典/AI 来源，合并为一项；'
            '词形、搭配、近义、反义、词族相邻时共用一个面板，分开后各自成面板。调整立即生效并同步到其他设备。',
        children: [
          AnimatedReorderable.list(
            keyGetter: (index) => ValueKey(order[index]),
            reorder: ReorderOptions(
              onReorder: (moves) {
                final next = List.of(order);
                moves.apply(next);
                _saveSettings(
                  settings.copyWith(wordDetailOrder: next),
                  showToast: false,
                );
              },
              gestureRecognizerFactory: (context) =>
                  _KindAwareReorderDragRecognizer()
                    ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                      context,
                    ),
            ),
            listView: ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: order.length,
              itemBuilder: (context, index) {
                final key = order[index];
                final isHidden = hidden.contains(key);
                return MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Container(
                    margin: EdgeInsets.only(
                      bottom: index == order.length - 1 ? 0 : 8,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: lx.surface,
                      borderRadius: BorderRadius.circular(LxRadius.md),
                      border: Border.all(color: lx.border),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: lx.surfaceMuted,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${index + 1}',
                            style: _ts(context, size: 12, color: lx.textMuted),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            wordDetailBlockLabel(key),
                            style: _ts(
                              context,
                              size: 14,
                              color: isHidden ? lx.textSubtle : lx.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FSwitch(
                          value: !isHidden,
                          semanticsLabel: wordDetailBlockLabel(key),
                          onChange: (v) => toggleVisible(key, v),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          FIcons.gripVertical,
                          size: 18,
                          color: lx.textSubtle,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              variant: FButtonVariant.outline,
              size: FButtonSizeVariant.sm,
              onPress: () => _saveSettings(
                settings.copyWith(wordDetailOrder: const <String>[]),
                showToast: false,
              ),
              child: const Text('恢复默认顺序'),
            ),
          ),
        ],
      ),
      _FormCard(
        title: 'AI 自动生成',
        description:
            '卡片复习与墨墨背词翻开背面时的自动生成行为（墨墨拼写题缺例句时也受「自动生成 AI 完善」控制）；生成后会自动同步到词典例句与卡片背面。'
            '已有内容不重复生成，'
            '手动编辑过的助记不会被自动覆盖。',
        children: [
          FSwitch(
            label: const Text('自动生成 AI 完善'),
            description: const Text('单词卡翻开背面时，自动补全词典缺失的类别（音标/释义/例句等）'),
            value: settings.autoAiEnrich,
            onChange: (v) => _saveSettings(
              settings.copyWith(autoAiEnrich: v),
              showToast: false,
            ),
          ),
          FSwitch(
            label: const Text('自动生成 AI 助记'),
            description: const Text('单词/词组卡翻开背面时，自动生成一条助记'),
            value: settings.autoAiMnemonic,
            onChange: (v) => _saveSettings(
              settings.copyWith(autoAiMnemonic: v),
              showToast: false,
            ),
          ),
        ],
      ),
      _FormCard(
        title: 'AI 助记提示',
        description:
            'AI 助记按当前选中的提示预设生成（自动生成也一样）。'
            '「默认」是内置策略（易混词组句优先，其次词根/场景，谐音兜底；易混词由 AI 自行挑选，不限于词典收录的清单），提示词点铅笔可编辑（弹层里可恢复内置版本）；'
            '自定义预设最多 $kMaxAiMnemonicCustomPrompts 个。'
            '在复习页长按（桌面右键）AI 助记按钮可切换预设，点下方任意一项即可设为当前预设，'
            '配置与切换都会同步到其他设备。',
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, preset)
                  in settings.aiMnemonicPrompts.indexed) ...[
                _mnemonicPresetRow(context, settings, preset),
                if (index < settings.aiMnemonicPrompts.length - 1)
                  const SizedBox(height: 8),
              ],
              const SizedBox(height: 12),
              FButton(
                variant: FButtonVariant.outline,
                prefix: const Icon(FIcons.plus, size: 15),
                onPress:
                    settings.aiMnemonicCustomPrompts.length >=
                        kMaxAiMnemonicCustomPrompts
                    ? null
                    : () => _editAiMnemonicPreset(),
                child: Text(
                  '添加自定义提示（${settings.aiMnemonicCustomPrompts.length}/$kMaxAiMnemonicCustomPrompts）',
                ),
              ),
            ],
          ),
        ],
      ),
    ];
  }

  List<Widget> _reviewCards(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final settings = widget.controller.settings;

    Widget pair(Widget a, Widget b) => compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [a, const SizedBox(height: 16), b],
          )
        : Row(
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          );

    const retentionOptions = [0.80, 0.85, 0.90, 0.95];
    const weekdayLabels = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final easyDays = parseEasyDays(settings.srsEasyDays);

    return [
      _FormCard(
        title: '每日上限（复习队列）',
        description: '卡片复习每天最多学多少新卡、复习多少张旧卡（FSRS 队列）；墨墨单词的每日节奏在「学习目标」里',
        children: [
          pair(
            FTextField(
              control: FTextFieldControl.managed(controller: _srsNewPerDayCtrl),
              label: _fieldLabel(context, '每日新卡'),
              hint: '0–9999',
              description: _help(context, '每天最多新学的卡片数'),
              keyboardType: TextInputType.number,
            ),
            FTextField(
              control: FTextFieldControl.managed(
                controller: _srsReviewsPerDayCtrl,
              ),
              label: _fieldLabel(context, '每日复习上限'),
              hint: '0–9999',
              description: _help(context, '每天最多复习的旧卡片数'),
              keyboardType: TextInputType.number,
            ),
          ),
          FSwitch(
            label: const Text('新卡不计入复习上限'),
            description: _help(context, '关闭时，新卡与复习共用「每日复习上限」，与 Anki 相同'),
            value: settings.srsNewIgnoreReviewLimit,
            onChange: (v) => _saveSettings(
              settings.copyWith(srsNewIgnoreReviewLimit: v),
              showToast: false,
            ),
          ),
          FTextField(
            control: FTextFieldControl.managed(controller: _srsDayStartCtrl),
            label: _fieldLabel(context, '新一天开始于'),
            hint: '0–23 点',
            description: _help(context, '凌晨的学习仍算作前一天，默认 4 点'),
            keyboardType: TextInputType.number,
          ),
          _ActionRow(
            secondary: const [],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveReviewLimits,
              child: const Text('保存每日上限'),
            ),
          ),
        ],
      ),
      _FormCard(
        title: '学习步骤',
        description: '新卡和遗忘后的重新学习，按步长依次出现',
        children: [
          pair(
            FTextField(
              control: FTextFieldControl.managed(controller: _srsStepsCtrl),
              label: _fieldLabel(context, '学习步长'),
              hint: '1m 10m',
              description: _help(context, '新卡依次经过的间隔，1m 10m 即 1 分钟、再 10 分钟后毕业'),
            ),
            FTextField(
              control: FTextFieldControl.managed(
                controller: _srsRelearnStepsCtrl,
              ),
              label: _fieldLabel(context, '重新学习步长'),
              hint: '10m',
              description: _help(context, '遗忘后重新学习的间隔'),
            ),
          ),
          FTextField(
            control: FTextFieldControl.managed(controller: _srsLearnAheadCtrl),
            label: _fieldLabel(context, '学习提前时间（分钟）'),
            hint: '0–1440',
            description: _help(context, '没有其他卡片时，这么多分钟内到期的学习卡会提前显示，而不是显示「完成」'),
            keyboardType: TextInputType.number,
          ),
          _ActionRow(
            secondary: const [],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveLearningSteps,
              child: const Text('保存学习步骤'),
            ),
          ),
        ],
      ),
      _FormCard(
        title: '显示顺序',
        description: '决定复习时卡片出现的先后；学习中和已到期的学习卡始终优先',
        children: [
          _Labeled(
            label: '新卡与复习',
            child: LxSegmented<String>(
              segments: const [
                LxSegment('mixed', '混合'),
                LxSegment('newFirst', '新卡优先'),
                LxSegment('reviewsFirst', '复习优先'),
              ],
              value: settings.srsNewReviewMix,
              onChanged: (v) => _saveSettings(
                settings.copyWith(srsNewReviewMix: v),
                showToast: false,
              ),
              expand: compact,
            ),
          ),
          _help(context, '混合：新卡穿插在复习之间，尽量均匀分布'),
          _Labeled(
            label: '复习排序',
            child: LxSegmented<String>(
              segments: const [
                LxSegment('due', '到期'),
                LxSegment('random', '随机'),
                LxSegment('retrievability', '记忆率低'),
                LxSegment('difficulty', '难度高'),
              ],
              value: settings.srsReviewSort,
              onChanged: (v) => _saveSettings(
                settings.copyWith(srsReviewSort: v),
                showToast: false,
              ),
              expand: compact,
            ),
          ),
          _help(context, '记忆率低：先复习最可能忘记的卡片；难度高：先复习最难的卡片'),
          _Labeled(
            label: '新卡顺序',
            child: LxSegmented<String>(
              segments: const [
                LxSegment('oldest', '最早创建'),
                LxSegment('newest', '最新创建'),
                LxSegment('random', '随机'),
              ],
              value: settings.srsNewOrder,
              onChanged: (v) => _saveSettings(
                settings.copyWith(srsNewOrder: v),
                showToast: false,
              ),
              expand: compact,
            ),
          ),
          _help(context, '决定先学哪些新卡'),
        ],
      ),
      _FormCard(
        title: '遗忘',
        description: '卡片多次遗忘时的处理，与 Anki 的「难记卡」相同',
        children: [
          FTextField(
            control: FTextFieldControl.managed(controller: _srsLeechCtrl),
            label: _fieldLabel(context, '难记阈值（次）'),
            hint: '0 为关闭',
            description: _help(context, '遗忘次数达到此值即为难记卡，之后每隔半个阈值再判定一次'),
            keyboardType: TextInputType.number,
          ),
          _Labeled(
            label: '难记卡处理',
            child: LxSegmented<String>(
              segments: const [
                LxSegment('tag', '加「难记」标签'),
                LxSegment('suspend', '暂停'),
              ],
              value: settings.srsLeechAction,
              onChanged: (v) => _saveSettings(
                settings.copyWith(srsLeechAction: v),
                showToast: false,
              ),
              expand: compact,
            ),
          ),
          _help(context, '暂停的卡片不再出现在复习中，可在卡片列表里恢复'),
          _ActionRow(
            secondary: const [],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveLeech,
              child: const Text('保存遗忘设置'),
            ),
          ),
        ],
      ),
      _FormCard(
        title: 'FSRS 算法',
        description: '使用 FSRS-6 算法安排复习间隔',
        children: [
          _Labeled(
            label: '目标记忆保留率',
            child: LxChipBar(
              children: [
                for (final v in retentionOptions)
                  LxChip(
                    label: v.toStringAsFixed(2),
                    selected: (settings.srsDesiredRetention - v).abs() < 0.001,
                    onTap: () => _saveFsrsChange(
                      settings.copyWith(srsDesiredRetention: v),
                      showToast: false,
                    ),
                  ),
              ],
            ),
          ),
          _help(context, '越高复习越频繁；一般 0.85–0.95，推荐 0.90'),
          pair(
            FTextField(
              control: FTextFieldControl.managed(controller: _srsRetentionCtrl),
              label: _fieldLabel(context, '自定义保留率'),
              hint: '0.70–0.99',
              description: _help(context, '留空则使用上面的选择'),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),
            FTextField(
              control: FTextFieldControl.managed(
                controller: _srsMaxIntervalCtrl,
              ),
              label: _fieldLabel(context, '最大间隔（天）'),
              hint: '1–36500',
              description: _help(context, '单张卡片的最长复习间隔'),
              keyboardType: TextInputType.number,
            ),
          ),
          FSwitch(
            label: const Text('间隔随机化'),
            description: _help(context, '避免同一天到期的卡片扎堆'),
            value: settings.srsFuzz,
            onChange: (v) =>
                _saveSettings(settings.copyWith(srsFuzz: v), showToast: false),
          ),
          FSwitch(
            label: const Text('修改设置时重新计算到期时间'),
            description: _help(
              context,
              '修改保留率或参数时，按新设置重新计算所有复习卡的到期时间；稳定度与难度保持不变',
            ),
            value: settings.srsRescheduleOnChange,
            onChange: (v) => _saveSettings(
              settings.copyWith(srsRescheduleOnChange: v),
              showToast: false,
            ),
          ),
          FTextField(
            control: FTextFieldControl.managed(
              controller: _srsIgnoreBeforeCtrl,
            ),
            label: _fieldLabel(context, '忽略此日期之前的复习'),
            hint: 'YYYY-MM-DD',
            description: _help(context, '可选；优化时不使用此日期之前的复习记录'),
          ),
          FTextField.multiline(
            control: FTextFieldControl.managed(controller: _srsParamsCtrl),
            label: _fieldLabel(context, 'FSRS 参数'),
            description: _help(
              context,
              settings.ankiEnabled
                  ? '可粘贴 Anki「FSRS 优化」得到的参数（21 个 FSRS-6 参数，或 19 个 FSRS-5 参数）'
                  : '可粘贴 FSRS 优化得到的参数（21 个 FSRS-6 参数，或 19 个 FSRS-5 参数）',
            ),
            minLines: 3,
            maxLines: 4,
            hint: '留空使用默认参数',
          ),
          _help(context, '根据你的复习记录计算个人参数；建议每月优化一次'),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.ghost,
                onPress: _evaluateFsrs,
                child: const Text('评估'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _optimizeFsrs,
              child: const Text('优化参数'),
            ),
          ),
          _ActionRow(
            secondary: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.ghost,
                onPress: _resetFsrsParams,
                child: const Text('恢复默认'),
              ),
            ],
            primary: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _saveFsrsSettings,
              child: const Text('保存 FSRS 设置'),
            ),
          ),
        ],
      ),
      _FormCard(
        title: '复习界面',
        description: '控制复习时卡片背面与答题方式的显示',
        children: [
          FSwitch(
            label: const Text('显示各按钮的下次间隔'),
            value: settings.srsShowIntervals,
            onChange: (v) => _saveSettings(
              settings.copyWith(srsShowIntervals: v),
              showToast: false,
            ),
          ),
          if (Haptics.supportedOn(defaultTargetPlatform))
            FSwitch(
              label: const Text('按钮振动反馈'),
              value: settings.reviewHaptics,
              onChange: (v) => _saveSettings(
                settings.copyWith(reviewHaptics: v),
                showToast: false,
              ),
            ),
          FSwitch(
            label: const Text('有拼写答案时显示输入框'),
            value: settings.srsTypeAnswer,
            onChange: (v) => _saveSettings(
              settings.copyWith(srsTypeAnswer: v),
              showToast: false,
            ),
          ),
          FSwitch(
            label: const Text('单词/词组显示例句'),
            description: const Text('看问题时在正面下方展示该卡的全部例句（仅英文，不含翻译）'),
            value: settings.reviewShowExamples,
            onChange: (v) => _saveSettings(
              settings.copyWith(reviewShowExamples: v),
              showToast: false,
            ),
          ),
        ],
      ),
      _FormCard(
        title: '高级',
        description: '计时器、自动前进和轻松日，较少用到',
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: () =>
                  setState(() => _srsAdvancedOpen = !_srsAdvancedOpen),
              child: Text(_srsAdvancedOpen ? '收起高级设置' : '展开高级设置'),
            ),
          ),
        ],
      ),
      if (_srsAdvancedOpen) ...[
        _FormCard(
          title: '计时器',
          description: '记录每张卡片的答题时间，与 Anki 的计时器相同',
          children: [
            FTextField(
              control: FTextFieldControl.managed(controller: _srsMaxAnswerCtrl),
              label: _fieldLabel(context, '单题最长计时（秒）'),
              hint: '5–3600',
              description: _help(context, '超过此时间的部分不计入记录，默认 60 秒'),
              keyboardType: TextInputType.number,
            ),
            FSwitch(
              label: const Text('显示计时'),
              description: _help(context, '在卡片上方显示本题已用的时间'),
              value: settings.srsShowTimer,
              onChange: (v) => _saveSettings(
                settings.copyWith(srsShowTimer: v),
                showToast: false,
              ),
            ),
            _ActionRow(
              secondary: const [],
              primary: FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: _saveTimer,
                child: const Text('保存计时设置'),
              ),
            ),
          ],
        ),
        _FormCard(
          title: '自动前进',
          description: '按时自动显示答案并自动作答，默认关闭',
          children: [
            pair(
              FTextField(
                control: FTextFieldControl.managed(
                  controller: _srsAutoShowCtrl,
                ),
                label: _fieldLabel(context, '自动显示答案（秒）'),
                hint: '0 为关闭',
                description: _help(context, '输入了拼写答案时不会自动显示'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
              ),
              FTextField(
                control: FTextFieldControl.managed(
                  controller: _srsAutoAnswerCtrl,
                ),
                label: _fieldLabel(context, '自动作答（秒）'),
                hint: '0 为关闭',
                description: _help(context, '答案显示这么久后自动作答'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
              ),
            ),
            _Labeled(
              label: '自动作答的按钮',
              child: LxSegmented<String>(
                segments: const [
                  LxSegment('again', '重来'),
                  LxSegment('hard', '困难'),
                  LxSegment('good', '良好'),
                ],
                value: settings.srsAutoAnswerAction,
                onChanged: (v) => _saveSettings(
                  settings.copyWith(srsAutoAnswerAction: v),
                  showToast: false,
                ),
                expand: compact,
              ),
            ),
            _help(context, 'Anki 默认是「埋藏」，LingoX 暂无该功能，因此默认使用「重来」'),
            _ActionRow(
              secondary: const [],
              primary: FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: _saveAutoAdvance,
                child: const Text('保存自动前进'),
              ),
            ),
          ],
        ),
        _FormCard(
          title: '轻松日',
          description: '按星期减少某些天的到期量',
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < 7; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          child: Text(
                            weekdayLabels[i],
                            style: _ts(
                              context,
                              size: 13,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Expanded(
                          child: LxSegmented<String>(
                            segments: const [
                              LxSegment('normal', '正常'),
                              LxSegment('reduced', '减少'),
                              LxSegment('minimum', '最少'),
                            ],
                            value: easyDays[i].name,
                            onChanged: (v) =>
                                _setEasyDay(i, EasyDayLoad.fromName(v)),
                            expand: true,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            _help(context, '减少约为正常的一半，最少尽量不安排复习；间隔 3 天以上的卡片会避开这些日子'),
          ],
        ),
      ],
      if (settings.ankiEnabled)
        _FormCard(
          title: '与 Anki 的关系',
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(FIcons.info, size: 18, color: lx.textMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'LingoX 的复习进度单独保存在本机，并会随云同步在设备间同步。'
                    'Anki 同步只把卡片内容上传到 Anki，不会改动任何一方的复习进度，两边可以同时使用。',
                    style: _ts(context, size: 13, color: lx.textMuted),
                  ),
                ),
              ],
            ),
          ],
        ),
    ];
  }

  // ---------------------------------------------------------------------------
  // 划词翻译
  // ---------------------------------------------------------------------------

  static const _hotkeyIds = ['selection', 'cursor', 'clipboard', 'input'];

  /// Every hotkey id, including the AI查询 popup's 'query' (its own card).
  /// Conflict checks run over all of them.
  static const _allHotkeyIds = [..._hotkeyIds, 'query'];

  static const _hotkeyLabels = {
    'selection': '翻译选中文本',
    'cursor': '指针取词（无需选中）',
    'clipboard': '翻译剪贴板',
    'input': '打开输入框',
    'query': '打开 / 关闭查询窗口',
  };

  String _hotkeyOf(AppSettings s, String id) => switch (id) {
    'selection' => s.captureHotkey,
    'cursor' => s.captureCursorHotkey,
    'clipboard' => s.captureClipboardHotkey,
    'query' => s.queryPopupHotkey,
    _ => s.captureInputHotkey,
  };

  AppSettings _withHotkey(AppSettings s, String id, String value) =>
      switch (id) {
        'selection' => s.copyWith(captureHotkey: value),
        'cursor' => s.copyWith(captureCursorHotkey: value),
        'clipboard' => s.copyWith(captureClipboardHotkey: value),
        'query' => s.copyWith(queryPopupHotkey: value),
        _ => s.copyWith(captureInputHotkey: value),
      };

  List<Widget> _captureCards(BuildContext context) {
    final settings = widget.controller.settings;
    final capture = widget.controller.capture;

    void save(AppSettings next) => _saveSettings(next, showToast: false);

    return [
      ListenableBuilder(
        listenable: capture,
        builder: (context, _) => _hotkeyCard(context),
      ),
      ListenableBuilder(
        listenable: capture,
        builder: (context, _) => _queryPopupCard(context),
      ),
      _doubleClickCard(context),
      _FormCard(
        title: '取词与弹窗',
        description: '选中文本后，翻译窗口的显示方式',
        children: [
          FSwitch(
            label: const Text('取词后恢复剪贴板'),
            description: _help(context, '关闭后，选中的文本会留在剪贴板中'),
            value: settings.captureRestoreClipboard,
            onChange: (v) =>
                save(settings.copyWith(captureRestoreClipboard: v)),
          ),
          _Labeled(
            label: '弹窗位置',
            child: LxChipBar(
              children: [
                LxChip(
                  label: '跟随鼠标',
                  selected: settings.capturePosition == 'cursor',
                  onTap: () =>
                      save(settings.copyWith(capturePosition: 'cursor')),
                ),
                LxChip(
                  label: '屏幕中央',
                  selected: settings.capturePosition == 'center',
                  onTap: () =>
                      save(settings.copyWith(capturePosition: 'center')),
                ),
              ],
            ),
          ),
          FSwitch(
            label: const Text('点击别处自动关闭'),
            description: _help(context, '可在弹窗中点图钉临时固定'),
            value: settings.captureCloseOnBlur,
            onChange: (v) => save(settings.copyWith(captureCloseOnBlur: v)),
          ),
        ],
      ),
      _FormCard(
        title: '翻译',
        description: '选中文本或剪贴板内容的翻译方式',
        children: [
          _Labeled(
            label: '译文方向',
            // Wrap, not LxChipBar: the longest label must not scroll off on
            // phone.
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (value, label) in const [
                  ('auto', '自动（中→英，其他→中）'),
                  ('zh', '总是译成中文'),
                  ('en', '总是译成英文'),
                ])
                  LxChip(
                    label: label,
                    selected: settings.captureTarget == value,
                    onTap: () => save(settings.copyWith(captureTarget: value)),
                  ),
              ],
            ),
          ),
          FSwitch(
            label: const Text('显示单词详情'),
            description: _help(context, '单词或短语会显示音标、释义和例句'),
            value: settings.captureShowDetails,
            onChange: (v) => save(settings.copyWith(captureShowDetails: v)),
          ),
          FSwitch(
            label: const Text('自动复制译文'),
            value: settings.captureAutoCopy,
            onChange: (v) => save(settings.copyWith(captureAutoCopy: v)),
          ),
        ],
      ),
      _FormCard(
        title: '浏览器扩展',
        description: 'Chrome / Edge 扩展设置（监听 127.0.0.1:38471，修改后数秒内自动同步到浏览器）',
        children: [
          FSwitch(
            label: const Text('YouTube 字幕点词'),
            description: _help(context, '点击字幕英文词自动暂停并唤起 LingoX 弹窗，存卡带时间戳'),
            value: settings.browserExtYtCaptions,
            onChange: (v) => save(settings.copyWith(browserExtYtCaptions: v)),
          ),
          _Labeled(
            label: '网页单词取词',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (value, label) in const [
                      ('ctrl_hover', '悬停单按 Ctrl'),
                      ('ctrl_click', 'Ctrl + 点击'),
                      ('alt_click', 'Alt + 点击'),
                      ('off', '关闭'),
                    ])
                      LxChip(
                        label: label,
                        selected: settings.browserExtWordTrigger == value,
                        onTap: () => save(
                          settings.copyWith(browserExtWordTrigger: value),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                _help(
                  context,
                  '高亮英文词并唤起 LingoX 弹窗；悬停单按 Ctrl 不会触发浏览器菜单，也不会误点链接',
                ),
              ],
            ),
          ),
          FSwitch(
            label: const Text('按 Shift 翻译鼠标所在段落'),
            description: _help(
              context,
              '鼠标指向段落单按 Shift，在下方插入双语译文（优先浏览器内置翻译，不可用时回退 LingoX AI）',
            ),
            value: settings.browserExtShiftTranslate,
            onChange: (v) =>
                save(settings.copyWith(browserExtShiftTranslate: v)),
          ),
          FSwitch(
            label: const Text('划词自动弹窗'),
            description: _help(
              context,
              '网页选中英文松手后自动唤起 LingoX 弹窗；关闭时可按 Alt+L 手动触发',
            ),
            value: settings.browserExtAutoSelect,
            onChange: (v) => save(settings.copyWith(browserExtAutoSelect: v)),
          ),
          FSwitch(
            label: const Text('开发自动热重载'),
            description: _help(context, '修改扩展源码后自动重载扩展，无需重新安装'),
            value: settings.browserExtAutoReload,
            onChange: (v) => save(settings.copyWith(browserExtAutoReload: v)),
          ),
        ],
      ),
    ];
  }

  /// 快捷键 card. Rebuilt on capture changes so the hotkey status lines follow
  /// the registration results.
  Widget _hotkeyCard(BuildContext context) {
    final lx = LxColors.of(context);
    final capture = widget.controller.capture;
    final settings = widget.controller.settings;
    final status = capture.hotkeyStatus;

    return _FormCard(
      title: '快捷键',
      description: '在任意应用中选中文本后按下快捷键',
      children: [
        FSwitch(
          label: const Text('启用划词翻译'),
          value: settings.captureEnabled,
          onChange: (v) => _saveSettings(
            settings.copyWith(captureEnabled: v),
            showToast: false,
          ),
        ),
        for (final id in _hotkeyIds)
          _HotkeyRow(
            label: _hotkeyLabels[id]!,
            accelerator: _hotkeyOf(settings, id),
            status: settings.captureEnabled
                ? _hotkeyStatusText(lx, _hotkeyOf(settings, id), status[id])
                : null,
            onEdit: () => _editHotkey(id),
            onClear: _hotkeyOf(settings, id).isEmpty
                ? null
                : () => _saveSettings(
                    _withHotkey(settings, id, ''),
                    showToast: false,
                  ),
          ),
        if (_ocrStatusFuture != null)
          FutureBuilder<({bool available, bool english, String language})>(
            future: _ocrStatusFuture,
            builder: (context, snapshot) {
              final status = snapshot.data;
              if (status == null || status.english) {
                return const SizedBox.shrink();
              }
              return Text(
                '指针取词在读不到文字的地方（图片、视频等）会用 Windows OCR 识别。当前没有英文 OCR，识别英文可能不准：在 Windows 设置 → 时间和语言 → 语言和区域 中添加「英语(美国)」即可。',
                style: _ts(context, size: 13, color: lx.textMuted),
              );
            },
          ),
        _help(
          context,
          '先在其他应用中选中文本，再按快捷键。LingoX 会临时复制选中内容（之后恢复剪贴板），并在鼠标旁弹出翻译窗口；按 Esc 或点击别处关闭。',
        ),
        _ActionRow(
          secondary: [
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.ghost,
              onPress: _restoreDefaultHotkeys,
              child: const Text('恢复默认快捷键'),
            ),
          ],
          primary: FButton(
            size: FButtonSizeVariant.sm,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            onPress: () => capture.open(),
            child: const Text('试一试'),
          ),
        ),
      ],
    );
  }

  /// AI查询 popup card: one hotkey, independent of the 划词翻译 switch.
  Widget _queryPopupCard(BuildContext context) {
    final lx = LxColors.of(context);
    final capture = widget.controller.capture;
    final settings = widget.controller.settings;
    final accelerator = settings.queryPopupHotkey;

    return _FormCard(
      title: 'AI 查询浮窗',
      description: '在任意程序中按快捷键打开 AI 查询小窗，随时查词、问语法',
      children: [
        _HotkeyRow(
          label: _hotkeyLabels['query']!,
          accelerator: accelerator,
          status: _hotkeyStatusText(
            lx,
            accelerator,
            capture.hotkeyStatus['query'],
          ),
          onEdit: () => _editHotkey('query'),
          onClear: accelerator.isEmpty
              ? null
              : () => _saveSettings(
                  _withHotkey(settings, 'query', ''),
                  showToast: false,
                ),
        ),
        _help(context, '与划词翻译开关无关，清除快捷键即关闭'),
      ],
    );
  }

  /// 双击取词 card: a double-click on a word in another app opens the popup.
  /// Off while capture is disabled (the switch and modifier chips are inert).
  Widget _doubleClickCard(BuildContext context) {
    final settings = widget.controller.settings;
    final enabled = settings.captureEnabled;
    const modifiers = [
      ('none', '不需要'),
      ('ctrl', 'Ctrl'),
      ('alt', 'Alt'),
      ('shift', 'Shift'),
    ];

    return _FormCard(
      title: '双击取词',
      description: '在其他应用中双击单词，直接弹出翻译',
      children: [
        FSwitch(
          label: const Text('双击单词即翻译'),
          value: settings.captureDoubleClick,
          onChange: enabled
              ? (v) => _saveSettings(
                  settings.copyWith(captureDoubleClick: v),
                  showToast: false,
                )
              : null,
        ),
        _Labeled(
          label: '需同时按住',
          child: LxChipBar(
            children: [
              for (final (value, label) in modifiers)
                LxChip(
                  label: label,
                  selected: settings.captureDoubleClickModifier == value,
                  onTap: enabled
                      ? () => _saveSettings(
                          settings.copyWith(captureDoubleClickModifier: value),
                          showToast: false,
                        )
                      : null,
                ),
            ],
          ),
        ),
        _help(context, '在其他程序中双击选中单词后自动弹出翻译。命令行窗口、资源管理器和桌面中不会触发。'),
      ],
    );
  }

  /// Status line under a hotkey row; null while unknown or capture is off.
  (String, Color)? _hotkeyStatusText(
    LxColors lx,
    String accelerator,
    bool? registered,
  ) {
    if (accelerator.trim().isEmpty) return ('未设置', lx.textMuted);
    if (registered == true) return ('已生效', lx.success);
    if (registered == false) return ('被其他程序占用，请换一个', lx.danger);
    return null;
  }

  Future<void> _restoreDefaultHotkeys() => _saveSettings(
    widget.controller.settings.copyWith(
      captureHotkey: 'Alt+Q',
      captureClipboardHotkey: 'Alt+Shift+Q',
      captureInputHotkey: 'Alt+W',
      captureCursorHotkey: 'Alt+X',
      queryPopupHotkey: 'Alt+A',
    ),
  );

  /// Opens the "press your shortcut" sheet for [id]. Global hotkeys are
  /// unregistered meanwhile so the key press reaches the sheet.
  Future<void> _editHotkey(String id) async {
    final capture = widget.controller.capture;
    final settings = widget.controller.settings;
    final current = _hotkeyOf(settings, id);
    final taken = [
      for (final other in _allHotkeyIds)
        if (other != id) _hotkeyOf(settings, other),
    ];

    await capture.suspendHotkeys();
    String? picked;
    try {
      if (!mounted) return;
      picked = await showLxSheet<String>(
        context,
        title: '设置快捷键 · ${_hotkeyLabels[id]}',
        builder: (_) => _HotkeyRecorder(current: current, taken: taken),
      );
    } finally {
      await capture.resumeHotkeys();
    }
    if (picked == null || !mounted) return;
    await _saveSettings(
      _withHotkey(widget.controller.settings, id, picked),
      showToast: false,
    );
  }

  /// 关于软件: app identity and version, the update card (Android/Windows
  /// only), the download page link and the offline-dictionary / TTS credits.
  List<Widget> _aboutCards(BuildContext context) {
    final lx = LxColors.of(context);
    final info = _appInfo;
    final service = widget.controller.update;
    return [
      LxCard(
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.asset(
                'assets/brand/lingox_logo.png',
                width: 48,
                height: 48,
                filterQuality: FilterQuality.medium,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'LingoX',
                    style: _ts(context, size: 18, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    info == null ? '' : '版本 ${info.version} (${info.build})',
                    style: _ts(context, size: 13, color: lx.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (service.supported) _AboutCard(controller: widget.controller),
      LxCard(
        muted: true,
        onTap: () {
          Clipboard.setData(
            const ClipboardData(text: 'https://pb.mushishixian.space/lingox'),
          );
          showFToast(context: context, title: const Text('已复制下载链接'));
        },
        child: Row(
          children: [
            Text(
              '下载页面',
              style: _ts(context, size: 13.5, weight: FontWeight.w600),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'pb.mushishixian.space/lingox',
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _ts(
                  context,
                  size: 12.5,
                  color: lx.textMuted,
                ).copyWith(decoration: TextDecoration.underline),
              ),
            ),
          ],
        ),
      ),
      LxCard(
        muted: true,
        onTap: () => showChangelogSheet(context, widget.controller.update),
        child: Row(
          children: [
            Icon(FIcons.history, size: 16, color: lx.textSubtle),
            const SizedBox(width: 10),
            Text(
              '更新日志',
              style: _ts(context, size: 13.5, weight: FontWeight.w600),
            ),
            const Spacer(),
            Icon(FIcons.chevronRight, size: 16, color: lx.textSubtle),
          ],
        ),
      ),
      LxCard(
        muted: true,
        child: Row(
          children: [
            Icon(FIcons.bookOpen, size: 16, color: lx.textSubtle),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '离线词典',
                    style: _ts(context, size: 13.5, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'ECDICT · 约 8.6 万词条 · MIT 许可',
                    style: _ts(context, size: 12.5, color: lx.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '朗读：系统语音',
                    style: _ts(context, size: 12.5, color: lx.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      LxCard(
        muted: true,
        child: Row(
          children: [
            Icon(FIcons.bookOpen, size: 16, color: lx.textSubtle),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '致谢',
                    style: _ts(context, size: 13.5, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '易混词：LanguageTool（LGPL）',
                    style: _ts(context, size: 12.5, color: lx.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '例句：Tatoeba（CC BY 2.0 FR）',
                    style: _ts(context, size: 12.5, color: lx.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '短语：common-english-phrasal-verbs、'
                    'generated-english-phrasal-verbs、'
                    'Oxford Phrase List（nalgeon/words）',
                    style: _ts(context, size: 12.5, color: lx.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _storageCards(BuildContext context) {
    final settings = widget.controller.settings;
    return [
      _LocalDataSection(controller: widget.controller),
      _TtsSettingsCard(
        key: const ValueKey('tts-settings'),
        settings: settings,
        onSave: (next) => _saveSettings(next, showToast: false),
      ),
      if (localTtsPlatformKey() != null)
        _OfflineVoiceSection(controller: widget.controller),
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.linux))
        _ListeningAlignerSection(controller: widget.controller),
    ];
  }
}

/// Text style helper: forui small typography (keeps the CJK fallback).
TextStyle _ts(
  BuildContext context, {
  double size = 14,
  FontWeight weight = FontWeight.w400,
  Color? color,
}) {
  return context.theme.typography.sm.copyWith(
    fontSize: size,
    fontWeight: weight,
    color: color ?? LxColors.of(context).text,
  );
}

Text _fieldLabel(BuildContext context, String text) =>
    Text(text, style: _ts(context, size: 13, weight: FontWeight.w600));

Text _help(BuildContext context, String text) => Text(
  text,
  style: _ts(context, size: 12, color: LxColors.of(context).textMuted),
);

const _fontPreviewText = 'LingoX 学英语 Aa 123';

/// Style for a font preview line: the theme's md step, rendered in [family]
/// (the default Inter when [family] is empty).
TextStyle _fontPreviewStyle(
  BuildContext context,
  String family, {
  required double size,
  Color? color,
}) {
  return context.theme.typography.md.copyWith(
    fontSize: size,
    fontFamily: family.isEmpty ? FTypography.defaultFontFamily : family,
    color: color ?? LxColors.of(context).text,
  );
}

/// Tappable row in the appearance card showing the current UI font.
class _FontPickerRow extends StatelessWidget {
  final String family;
  final VoidCallback onTap;

  const _FontPickerRow({required this.family, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final current = family.trim();
    final option = lxFontOptionsFor(
      defaultTargetPlatform,
    ).where((o) => o.family == current).firstOrNull;
    final label = option?.label ?? (current.isEmpty ? '默认' : '自定义：$current');

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 48 : 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: lx.surfaceMuted,
              borderRadius: BorderRadius.circular(LxRadius.md),
              border: Border.all(color: lx.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: _ts(context, size: 13, color: lx.textMuted),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _fontPreviewText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _fontPreviewStyle(context, current, size: 16),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(FIcons.chevronRight, size: 18, color: lx.textSubtle),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sheet body: the platform's font presets plus a custom installed-font name.
class _FontSheet extends StatefulWidget {
  final String current;
  final ValueChanged<String> onSelect;

  const _FontSheet({required this.current, required this.onSelect});

  @override
  State<_FontSheet> createState() => _FontSheetState();
}

class _FontSheetState extends State<_FontSheet> {
  late final TextEditingController _customCtrl;

  @override
  void initState() {
    super.initState();
    final current = widget.current.trim();
    final isPreset = lxFontOptionsFor(
      defaultTargetPlatform,
    ).any((o) => o.family == current);
    _customCtrl = TextEditingController(text: isPreset ? '' : current);
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final current = widget.current.trim();
    final options = lxFontOptionsFor(defaultTargetPlatform);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final option in options) ...[
          _FontOptionTile(
            option: option,
            selected: option.family == current,
            onTap: () => widget.onSelect(option.family),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 12),
        Text('自定义字体', style: _ts(context, size: 14, weight: FontWeight.w600)),
        const SizedBox(height: 8),
        FTextField(
          control: FTextFieldControl.managed(controller: _customCtrl),
          hint: '输入已安装字体名称，例如 LXGW WenKai',
        ),
        const SizedBox(height: 12),
        if (compact)
          SizedBox(
            height: 48,
            child: FButton(
              onPress: () => widget.onSelect(_customCtrl.text.trim()),
              child: const Text('应用'),
            ),
          )
        else
          Align(
            alignment: Alignment.centerRight,
            child: FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: () => widget.onSelect(_customCtrl.text.trim()),
              child: const Text('应用'),
            ),
          ),
      ],
    );
  }
}

/// One preset in [_FontSheet]: label, family/note, and a preview line.
class _FontOptionTile extends StatelessWidget {
  final LxFontOption option;
  final bool selected;
  final VoidCallback onTap;

  const _FontOptionTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 48 : 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? lx.accentSoft : lx.surface,
              borderRadius: BorderRadius.circular(LxRadius.md),
              border: Border.all(
                color: selected ? lx.accent : lx.border,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        option.label,
                        style: _ts(context, size: 14, weight: FontWeight.w600),
                      ),
                      Text(
                        option.note ?? option.family,
                        style: _ts(context, size: 12, color: lx.textMuted),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _fontPreviewText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _fontPreviewStyle(
                          context,
                          option.family,
                          size: 15,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 8),
                  Icon(FIcons.check, size: 18, color: lx.accent),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings card: title (16 w700), optional description (13 muted), then
/// children separated by 16 px.
/// One 快捷键 row: label, shortcut, status line, 修改 / 清除.
class _HotkeyRow extends StatelessWidget {
  final String label;
  final String accelerator;
  final (String, Color)? status;
  final VoidCallback onEdit;
  final VoidCallback? onClear;

  const _HotkeyRow({
    required this.label,
    required this.accelerator,
    required this.status,
    required this.onEdit,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final empty = accelerator.trim().isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fieldLabel(context, label),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // Empty shortcuts show only the status line ('未设置').
            if (!empty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: lx.surfaceMuted,
                  border: Border.all(color: lx.border),
                  borderRadius: BorderRadius.circular(LxRadius.sm),
                ),
                child: Text(
                  displayAccelerator(accelerator),
                  style: _ts(context, size: 14, weight: FontWeight.w600),
                ),
              ),
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: onEdit,
              child: const Text('修改'),
            ),
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.ghost,
              onPress: onClear,
              child: const Text('清除'),
            ),
          ],
        ),
        if (status case (final text, final color)) ...[
          const SizedBox(height: 6),
          Text(
            text,
            style: _ts(
              context,
              size: 12,
              weight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ],
    );
  }
}

/// Body of the 设置快捷键 sheet: records the next key press as an accelerator.
/// Esc without modifiers cancels; 保存 returns the accelerator.
class _HotkeyRecorder extends StatefulWidget {
  final String current;
  final List<String> taken;

  const _HotkeyRecorder({required this.current, required this.taken});

  @override
  State<_HotkeyRecorder> createState() => _HotkeyRecorderState();
}

class _HotkeyRecorderState extends State<_HotkeyRecorder> {
  static final _modifierKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.meta,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  String? _candidate;
  String? _error;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.handled;
    final keyboard = HardwareKeyboard.instance;
    final anyModifier =
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed;
    if (event.logicalKey == LogicalKeyboardKey.escape && !anyModifier) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (_modifierKeys.contains(event.logicalKey)) {
      return KeyEventResult.handled;
    }
    final accelerator = acceleratorFromKeyEvent(event);
    setState(() {
      if (accelerator == null) {
        _candidate = null;
        _error = anyModifier ? '不支持该按键' : '需要包含 Ctrl / Alt / Shift / Win';
      } else if (widget.taken.contains(accelerator)) {
        _candidate = accelerator;
        _error = '已被另一条快捷键使用';
      } else {
        _candidate = accelerator;
        _error = null;
      }
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final candidate = _candidate;
    final canSave = candidate != null && _error == null;
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '当前：${displayAccelerator(widget.current)}',
            style: _ts(context, size: 13, color: lx.textMuted),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
            decoration: BoxDecoration(
              color: lx.surfaceMuted,
              border: Border.all(color: lx.border),
              borderRadius: BorderRadius.circular(LxRadius.md),
            ),
            child: Text(
              candidate == null ? '请按下新的快捷键' : displayAccelerator(candidate),
              textAlign: TextAlign.center,
              style: candidate == null
                  ? _ts(context, size: 16, color: lx.textMuted)
                  : _ts(context, size: 28, weight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _error ?? '需要包含 Ctrl / Alt / Shift / Win 之一；按 Esc 取消',
            style: _ts(
              context,
              size: 12,
              color: _error == null ? lx.textMuted : lx.danger,
            ),
          ),
          const SizedBox(height: 20),
          _ActionRow(
            secondary: [
              FButton(
                variant: FButtonVariant.ghost,
                onPress: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
            ],
            primary: FButton(
              onPress: canSave
                  ? () => Navigator.of(context).pop(candidate)
                  : null,
              child: const Text('保存'),
            ),
          ),
        ],
      ),
    );
  }
}

class _FormCard extends StatelessWidget {
  final String title;
  final String? description;
  final List<Widget> children;

  const _FormCard({
    required this.title,
    this.description,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: _ts(context, size: 16, weight: FontWeight.w700)),
          if (description != null) ...[
            const SizedBox(height: 4),
            Text(
              description!,
              style: _ts(context, size: 13, color: lx.textMuted),
            ),
          ],
          const SizedBox(height: 16),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 16),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Label (13 w600) above a control, 8 px gap.
class _Labeled extends StatelessWidget {
  final String label;
  final Widget child;

  const _Labeled({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_fieldLabel(context, label), const SizedBox(height: 8), child],
    );
  }
}

/// Action buttons: phone stacks secondary buttons in a row above a full-width
/// 48 px primary; desktop right-aligns everything in one wrap.
/// Progress sheet of a running optimization, with a cancel button. Closes
/// itself with the result when [result] completes.
class _FsrsOptimizeProgress extends StatefulWidget {
  final ValueListenable<(int, int)?> progress;
  final Future<FsrsOptimizeResult> result;
  final VoidCallback onCancel;

  const _FsrsOptimizeProgress({
    required this.progress,
    required this.result,
    required this.onCancel,
  });

  @override
  State<_FsrsOptimizeProgress> createState() => _FsrsOptimizeProgressState();
}

class _FsrsOptimizeProgressState extends State<_FsrsOptimizeProgress> {
  @override
  void initState() {
    super.initState();
    widget.result.then<void>(
      (r) {
        if (mounted) Navigator.of(context).pop(r);
      },
      onError: (Object _) {
        if (mounted) Navigator.of(context).pop();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final onCancel = widget.onCancel;
    final muted = LxColors.of(context).textMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<(int, int)?>(
          valueListenable: progress,
          builder: (context, p, _) {
            final value = p == null ? null : (p.$1 - 1) / p.$2;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  p == null ? '正在准备复习记录…' : '训练中：第 ${p.$1}/${p.$2} 轮',
                  style: _ts(context, size: 14, color: muted),
                ),
                const SizedBox(height: 12),
                FDeterminateProgress(value: value ?? 0),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        FButton(
          variant: FButtonVariant.ghost,
          onPress: onCancel,
          child: const Text('取消'),
        ),
      ],
    );
  }
}

class _ActionRow extends StatelessWidget {
  final List<Widget> secondary;
  final Widget primary;

  const _ActionRow({required this.secondary, required this.primary});

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    if (!compact) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [...secondary, primary],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final button in secondary) ...[
          SizedBox(height: 44, child: button),
          const SizedBox(height: 8),
        ],
        SizedBox(height: 48, child: primary),
      ],
    );
  }
}

enum _Tone { success, warning, danger, neutral }

class _StatusPill extends StatelessWidget {
  final String label;
  final _Tone tone;
  final bool dense;

  const _StatusPill({
    required this.label,
    required this.tone,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final (Color fg, Color bg) = switch (tone) {
      _Tone.success => (lx.success, lx.successSoft),
      _Tone.warning => (lx.warning, lx.warningSoft),
      _Tone.danger => (lx.danger, lx.dangerSoft),
      _Tone.neutral => (lx.textMuted, lx.surfaceMuted),
    };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 7 : 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        label,
        style: _ts(
          context,
          size: dense ? 11.5 : 12,
          weight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

class _ResultBanner extends StatelessWidget {
  final _Tone tone;
  final String label;
  final String message;

  const _ResultBanner({
    required this.tone,
    required this.label,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: lx.border),
      ),
      child: Row(
        children: [
          _StatusPill(label: label, tone: tone),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: _ts(context, size: 12, color: lx.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  final String label;

  const _TagPill({required this.label});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(label, style: _ts(context, size: 12, color: lx.textMuted)),
    );
  }
}

/// Phone list row, iOS-Settings style: 48 px tall, 28 px accent icon tile,
/// title on the left and a muted value or status pill on the right.
class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget value;
  final VoidCallback onTap;

  const _MenuRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: lx.accentSoft,
                  borderRadius: BorderRadius.circular(LxRadius.sm),
                ),
                child: Icon(icon, size: 16, color: lx.accent),
              ),
              const SizedBox(width: 12),
              // The title is laid out first at its natural width, so the value
              // (in the Expanded below) is the part that ellipsizes.
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _ts(context, size: 15, weight: FontWeight.w500),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(alignment: Alignment.centerRight, child: value),
              ),
              const SizedBox(width: 4),
              Icon(FIcons.chevronRight, size: 16, color: lx.textSubtle),
            ],
          ),
        ),
      ),
    );
  }
}

/// Desktop nav tile, styled like the main sidebar tiles.
class _NavTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final int navIndex;
  final ValueNotifier<int?> hoveredNav;
  final VoidCallback onTap;

  const _NavTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.navIndex,
    required this.hoveredNav,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final isSelected = selected;

    return ValueListenableBuilder<int?>(
      valueListenable: hoveredNav,
      builder: (context, hoveredIndex, _) {
        final bg = isSelected
            ? lx.accentSoft
            : (hoveredIndex == navIndex
                  ? lx.surfaceMuted
                  : const Color(0x00000000));
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            if (hoveredNav.value != navIndex) hoveredNav.value = navIndex;
          },
          onExit: (_) {
            if (hoveredNav.value == navIndex) hoveredNav.value = null;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(LxRadius.md),
              ),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: isSelected ? lx.accent : lx.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _ts(
                        context,
                        size: 14,
                        weight: isSelected ? FontWeight.w600 : FontWeight.w500,
                        color: isSelected ? lx.accent : lx.text,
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
}

/// Theme option: a 56 px preview tile plus label. Accent border when selected.
class _ThemeOptionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final LxColors palette;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeOptionCard({
    required this.title,
    required this.subtitle,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: selected ? lx.accentSoft : lx.surface,
            borderRadius: BorderRadius.circular(LxRadius.md),
            border: Border.all(
              color: selected ? lx.accent : lx.border,
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ThemePreviewTile(palette: palette, selected: selected),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                style: _ts(context, size: 13, weight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _ts(context, size: 12, color: lx.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mini preview painted with a theme's own canvas and surface colors.
class _ThemePreviewTile extends StatelessWidget {
  final LxColors palette;
  final bool selected;

  const _ThemePreviewTile({required this.palette, required this.selected});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return SizedBox(
      height: 56,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: p.canvas,
          borderRadius: BorderRadius.circular(LxRadius.sm),
          border: Border.all(color: p.border),
        ),
        child: Stack(
          children: [
            if (p.glass)
              Positioned(
                right: -12,
                top: -14,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.accent.withValues(alpha: 0.45),
                  ),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 22,
                  color: p.surface,
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 10,
                        height: 4,
                        decoration: BoxDecoration(
                          color: p.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: 12,
                        height: 3,
                        color: p.textSubtle.withValues(alpha: 0.5),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      children: [
                        Container(
                          height: 14,
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const Spacer(),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            width: 22,
                            height: 7,
                            decoration: BoxDecoration(
                              color: p.accent,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (selected)
              Positioned(
                right: 5,
                top: 5,
                child: Container(
                  width: 16,
                  height: 16,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.accent,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(FIcons.check, size: 10, color: p.onAccent),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Accent swatch: 36 px circle with check when selected. The name sits under
/// it and is part of the same tap target.
class _PaletteSwatch extends StatelessWidget {
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const _PaletteSwatch({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: selected
                    ? Border.all(color: lx.accent, width: 2)
                    : null,
              ),
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: lx.borderStrong),
                ),
                child: selected
                    ? const Icon(
                        FIcons.check,
                        size: 18,
                        color: Color(0xFFFFFFFF),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: _ts(
                  context,
                  size: 12,
                  weight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? lx.text : lx.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 全局朗读 (text-to-speech) card on the 本地数据 tab. Lets the user pick the
/// global engine (system voice or an installed offline model), accent/voice,
/// speed, and preview.
class _TtsSettingsCard extends StatefulWidget {
  final AppSettings settings;
  final Future<void> Function(AppSettings next) onSave;

  const _TtsSettingsCard({
    super.key,
    required this.settings,
    required this.onSave,
  });

  @override
  State<_TtsSettingsCard> createState() => _TtsSettingsCardState();
}

class _TtsSettingsCardState extends State<_TtsSettingsCard> {
  static const _previewText = 'Hello! This is how I will read English for you.';

  List<String> _engines = const [];
  List<TtsVoice> _voices = const [];
  TtsAvailability _availability = TtsAvailability.ok;
  double? _speedDraft;
  Future<LocalTtsModelManager>? _managerFuture;

  @override
  void initState() {
    super.initState();
    if (localTtsPlatformKey() != null) {
      _managerFuture = DefaultLocalTtsBackend.instance.manager
        ..then((m) => m.refresh());
    }
    _load();
  }

  Future<void> _load() async {
    final tts = TtsService.instance;
    final engines = await tts.systemEngines();
    final voices = await tts.voices(languagePrefix: 'en');
    final availability = await tts.availability();
    if (!mounted) return;
    setState(() {
      _engines = engines;
      _voices = voices;
      _availability = availability;
    });
  }

  Future<void> _save(AppSettings next) async {
    await widget.onSave(next);
    if (!mounted) return;
    final availability = await TtsService.instance.availability();
    if (!mounted) return;
    setState(() {
      _availability = availability;
      _speedDraft = null;
    });
  }

  Future<void> _preview() async {
    final settings = widget.settings;
    final tts = TtsService.instance;
    if (settings.ttsEngine != 'system') {
      // Only the first sentence: speak() reads sentence by sentence and finds
      // this one in the cache. Sampling the whole text would synthesize it a
      // second time before anything plays.
      final fellBack =
          await DefaultLocalTtsBackend.instance.sample(
            splitForLocalTts(_previewText).first,
            settings,
          ) ==
          null;
      if (!mounted) return;
      if (fellBack) {
        showFToast(context: context, title: const Text('无法使用离线语音，已改用系统语音'));
      }
    }
    final result = await tts.speak(_previewText, id: 'tts-preview');
    if (result != TtsResult.unavailable || !mounted) return;
    final hint = ttsAvailabilityHint(await tts.availability());
    if (!mounted) return;
    showFToast(
      context: context,
      title: const Text('无法朗读'),
      description: hint == null ? null : Text(hint),
    );
  }

  /// Slider fraction (0-1 of the 0.5-1.5 range) to a speed, snapped to 0.1.
  static double _speedFrom(double fraction) =>
      ((0.5 + fraction) * 10).round() / 10;

  static const _knownEngineNames = <String, String>{
    'com.google.android.tts': 'Google 语音服务',
    'com.samsung.SMT': '三星语音引擎',
    'com.iflytek.speechcloud': '讯飞语音',
    'com.iflytek.tts': '讯飞语音',
    'org.nobody.multitts': 'MultiTTS',
    'com.xiaomi.mibrain.speech': '小米语音',
    'com.huawei.hiai': '华为语音',
    'com.huawei.tts': '华为语音',
  };

  String _engineLabel(String pkg) {
    if (pkg.isEmpty) return '系统默认';
    final friendly = _knownEngineNames[pkg];
    final base = friendly == null ? pkg : '$friendly ($pkg)';
    if (_engines.isNotEmpty && !_engines.contains(pkg)) {
      return '$base（未安装）';
    }
    return base;
  }

  String _voiceLabel(String name) {
    if (name.isEmpty) return '系统默认';
    for (final v in _voices) {
      if (v.name == name) return '${v.name}  ${v.locale}';
    }
    return '$name（未安装）';
  }

  @override
  Widget build(BuildContext context) {
    final managerFuture = _managerFuture;
    if (managerFuture == null) return _buildCard(context, null);
    return FutureBuilder<LocalTtsModelManager>(
      future: managerFuture,
      builder: (context, snapshot) {
        final manager = snapshot.data;
        if (manager == null) return _buildCard(context, null);
        return ListenableBuilder(
          listenable: manager,
          builder: (context, _) => _buildCard(context, manager),
        );
      },
    );
  }

  Widget _buildCard(BuildContext context, LocalTtsModelManager? manager) {
    final lx = LxColors.of(context);
    final settings = widget.settings;
    final speed = _speedDraft ?? settings.ttsSpeed;
    final speedLabel = '${speed.toStringAsFixed(1)}×';
    final hint = ttsAvailabilityHint(_availability);
    final models = manager?.models ?? const <LocalTtsModel>[];
    final selectedOffline = manager == null
        ? null
        : models
              .where(
                (m) =>
                    m.kind == settings.ttsEngine && manager.isInstalled(m.id),
              )
              .firstOrNull;
    final isOffline = selectedOffline != null;

    Widget offlineChip(LocalTtsModel model) {
      final installed = manager!.isInstalled(model.id);
      final chip = LxChip(
        label: installed ? model.name : '${model.name} · 未下载',
        selected: settings.ttsEngine == model.kind,
        onTap: installed
            ? () => _save(settings.copyWith(ttsEngine: model.kind))
            : null,
      );
      return installed ? chip : Opacity(opacity: 0.5, child: chip);
    }

    return _FormCard(
      title: '全局朗读',
      description: '控制整个软件（AI 对话、卡片、复习、查词、练习）的朗读语音与语速',
      children: [
        if (models.isNotEmpty) ...[
          Text('朗读引擎', style: _ts(context, size: 14, weight: FontWeight.w600)),
          LxChipBar(
            children: [
              LxChip(
                label: '系统语音',
                selected: settings.ttsEngine == 'system' || !isOffline,
                onTap: () => _save(settings.copyWith(ttsEngine: 'system')),
              ),
              for (final model in models) offlineChip(model),
            ],
          ),
        ],
        Row(
          children: [
            Text('语速', style: _ts(context, size: 14, weight: FontWeight.w600)),
            const Spacer(),
            Text(
              speedLabel,
              style: _ts(context, size: 13, color: lx.textMuted),
            ),
          ],
        ),
        FSlider(
          control: FSliderControl.liftedContinuous(
            value: FSliderValue(max: (speed - 0.5).clamp(0.0, 1.0)),
            stepPercentage: 0.1,
            onChange: (v) => setState(() => _speedDraft = _speedFrom(v.max)),
          ),
          tooltipBuilder: (_, v) =>
              Text('${_speedFrom(v).toStringAsFixed(1)}×'),
          onEnd: (v) => _save(settings.copyWith(ttsSpeed: _speedFrom(v.max))),
        ),
        if (isOffline) ...[
          Builder(
            builder: (context) {
              final voiceId = selectedOffline.kind == 'kitten'
                  ? settings.ttsKittenVoice
                  : settings.ttsKokoroVoice;
              final voice = selectedOffline.voiceOrDefault(voiceId);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '声音',
                    style: _ts(context, size: 14, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  _TtsSelectRow(
                    value: voice.labelZh,
                    onTap: () => showLxSheet<void>(
                      context,
                      title: '选择声音',
                      builder: (sheetContext) => _OfflineVoiceSheet(
                        voices: selectedOffline.voices,
                        current: voice.id,
                        onSelect: (id) async {
                          final next = selectedOffline.kind == 'kitten'
                              ? settings.copyWith(ttsKittenVoice: id)
                              : settings.copyWith(ttsKokoroVoice: id);
                          await _save(next);
                          if (sheetContext.mounted) {
                            Navigator.of(sheetContext).pop();
                          }
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          Text(
            '离线语音用于英文朗读；若合成失败会自动回退到系统语音。',
            style: _ts(context, size: 12.5, color: lx.textMuted),
          ),
        ] else ...[
          Text('口音', style: _ts(context, size: 14, weight: FontWeight.w600)),
          LxChipBar(
            children: [
              LxChip(
                label: '美式',
                selected: settings.ttsAccent != 'en-GB',
                onTap: () => _save(settings.copyWith(ttsAccent: 'en-US')),
              ),
              LxChip(
                label: '英式',
                selected: settings.ttsAccent == 'en-GB',
                onTap: () => _save(settings.copyWith(ttsAccent: 'en-GB')),
              ),
            ],
          ),
          if (_engines.isNotEmpty || settings.ttsSystemEngine.isNotEmpty) ...[
            Text(
              '系统引擎',
              style: _ts(context, size: 14, weight: FontWeight.w600),
            ),
            _TtsSelectRow(
              value: _engineLabel(settings.ttsSystemEngine),
              onTap: () => showLxSheet<void>(
                context,
                title: '选择系统引擎',
                builder: (sheetContext) => _TtsEngineSheet(
                  engines: _engines,
                  current: settings.ttsSystemEngine,
                  labelOf: _engineLabel,
                  onSelect: (engine) async {
                    if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                    await _save(
                      settings.copyWith(ttsSystemEngine: engine, ttsVoice: ''),
                    );
                    await _load();
                  },
                ),
              ),
            ),
          ],
          Text('语音', style: _ts(context, size: 14, weight: FontWeight.w600)),
          _TtsSelectRow(
            value: _voiceLabel(settings.ttsVoice),
            onTap: () => showLxSheet<void>(
              context,
              title: '选择语音',
              builder: (sheetContext) => _TtsVoiceSheet(
                voices: _voices,
                current: settings.ttsVoice,
                onSelect: (name) async {
                  await _save(settings.copyWith(ttsVoice: name));
                  if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                },
              ),
            ),
          ),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            size: FButtonSizeVariant.sm,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            prefix: const Icon(FIcons.volume2, size: 15),
            onPress: _preview,
            child: const Text('试听'),
          ),
        ),
        if (!isOffline && hint != null)
          Text(hint, style: _ts(context, size: 13, color: lx.textMuted)),
      ],
    );
  }
}

class _TtsSelectRow extends StatelessWidget {
  final String value;
  final VoidCallback onTap;

  const _TtsSelectRow({required this.value, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 48 : 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: lx.surfaceMuted,
              borderRadius: BorderRadius.circular(LxRadius.md),
              border: Border.all(color: lx.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    value,
                    overflow: TextOverflow.ellipsis,
                    style: _ts(context, size: 14),
                  ),
                ),
                Icon(FIcons.chevronDown, size: 16, color: lx.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TtsEngineSheet extends StatelessWidget {
  final List<String> engines;
  final String current;
  final String Function(String pkg) labelOf;
  final ValueChanged<String> onSelect;

  const _TtsEngineSheet({
    required this.engines,
    required this.current,
    required this.labelOf,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TtsOptionTile(
          label: '系统默认',
          selected: current.isEmpty,
          onTap: () => onSelect(''),
        ),
        for (final pkg in engines) ...[
          const SizedBox(height: 8),
          _TtsOptionTile(
            label: labelOf(pkg),
            selected: current == pkg,
            onTap: () => onSelect(pkg),
          ),
        ],
        if (engines.isEmpty) ...[
          const SizedBox(height: 12),
          Text(
            '未检测到可用的第三方语音引擎',
            style: _ts(context, size: 13, color: lx.textMuted),
          ),
        ],
      ],
    );
  }
}

class _TtsVoiceSheet extends StatelessWidget {
  final List<TtsVoice> voices;
  final String current;
  final ValueChanged<String> onSelect;

  const _TtsVoiceSheet({
    required this.voices,
    required this.current,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TtsOptionTile(
          label: '系统默认',
          selected: current.isEmpty,
          onTap: () => onSelect(''),
        ),
        for (final v in voices) ...[
          const SizedBox(height: 8),
          _TtsOptionTile(
            label: '${v.name}  ${v.locale}',
            selected: current == v.name,
            onTap: () => onSelect(v.name),
          ),
        ],
        if (voices.isEmpty) ...[
          const SizedBox(height: 12),
          Text(
            '未检测到英文语音，请在系统设置中安装',
            style: _ts(context, size: 13, color: lx.textMuted),
          ),
        ],
      ],
    );
  }
}

class _TtsOptionTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TtsOptionTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 48 : 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? lx.accentSoft : lx.surface,
              borderRadius: BorderRadius.circular(LxRadius.md),
              border: Border.all(
                color: selected ? lx.accent : lx.border,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: _ts(context, size: 14),
                  ),
                ),
                if (selected) Icon(FIcons.check, size: 16, color: lx.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Automatic update switch and 检查更新 button (Android/Windows only; the
/// caller omits it elsewhere). The version line lives in the about header.
class _AboutCard extends StatelessWidget {
  final AppController controller;

  const _AboutCard({required this.controller});

  Future<void> _check(BuildContext context) async {
    final service = controller.update;
    final result = await service.check(manual: true);
    if (!context.mounted) return;
    switch (result) {
      case UpdateUpToDate():
        showFToast(context: context, title: const Text('已是最新版本'));
      case UpdateAvailable(:final manifest):
        await showUpdateSheet(context, service, manifest);
      case UpdateCheckError(:final message):
        showFToast(
          context: context,
          title: const Text('检查更新失败'),
          description: Text(message),
        );
      case UpdateUnsupported():
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = controller.update;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, service]),
      builder: (context, _) {
        final settings = controller.settings;
        return LxCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FSwitch(
                label: const Text('自动检查更新'),
                value: settings.autoCheckUpdates,
                onChange: (value) => controller.updateSettings(
                  settings.copyWith(autoCheckUpdates: value),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FButton(
                  variant: FButtonVariant.outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: service.checking ? null : () => _check(context),
                  child: service.checking
                      ? const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: FCircularProgress(),
                            ),
                            SizedBox(width: 8),
                            Text('检查中…'),
                          ],
                        )
                      : const Text('检查更新'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Reorder drag recognizer for the 卡片设置 list: a mouse drags as soon as
/// it moves past the slop, while touch/stylus wait a short long-press so
/// scrolling the settings page by finger still works. (The package
/// default is a long-press delay for every pointer kind.)
class _KindAwareReorderDragRecognizer extends MultiDragGestureRecognizer {
  _KindAwareReorderDragRecognizer({super.debugOwner});

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse) {
      return _ImmediateReorderPointerState(
        event.position,
        event.kind,
        gestureSettings,
      );
    }
    return _DelayedReorderPointerState(
      event.position,
      event.kind,
      gestureSettings,
    );
  }

  @override
  String get debugDescription => 'kind-aware reorder multidrag';
}

/// Mouse: accept as soon as the pointer moves past the touch slop.
class _ImmediateReorderPointerState extends MultiDragPointerState {
  _ImmediateReorderPointerState(
    super.initialPosition,
    super.kind,
    super.gestureSettings,
  );

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    starter(initialPosition);
  }
}

/// Touch/stylus: accept after a short long-press; moving too far first
/// rejects so the page scroll wins.
class _DelayedReorderPointerState extends MultiDragPointerState {
  _DelayedReorderPointerState(
    super.initialPosition,
    super.kind,
    super.gestureSettings,
  ) {
    _timer = Timer(_delay, _delayPassed);
  }

  static const _delay = Duration(milliseconds: 250);

  Timer? _timer;
  GestureMultiDragStartCallback? _starter;

  void _delayPassed() {
    _timer = null;
    final starter = _starter;
    _starter = null;
    if (starter != null) {
      starter(initialPosition);
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    if (_timer == null) {
      starter(initialPosition);
    } else {
      _starter = starter;
    }
  }

  @override
  void checkForResolutionAfterMove() {
    if (_timer == null) return;
    if (pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
      resolve(GestureDisposition.rejected);
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
