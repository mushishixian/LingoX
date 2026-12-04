import 'package:flutter/material.dart' show Colors;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/maimemo_client.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/glass.dart';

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

  bool _obscureKey = true;
  bool _obscureMaiMemoToken = true;
  int _selectedTab = 0;
  int? _mobileSection;
  bool _testingConnection = false;
  bool _fetchingModels = false;
  bool _testingMaiMemo = false;
  bool _loadingNotepads = false;
  AiConnectionTestResult? _testResult;
  List<String> _fetchedModels = [];
  MaiMemoTestResult? _maimemoTestResult;
  List<MaiMemoNotepad> _notepads = [];

  @override
  void initState() {
    super.initState();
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
  }

  @override
  void dispose() {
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
    final remaining =
        s.aiProfiles.where((p) => p.id != s.activeProfileId).toList();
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

  AppSettings _buildMaiMemoSettings() => widget.controller.settings.copyWith(
    maimemoToken: _maimemoTokenCtrl.text.trim(),
    maimemoBaseUrl: _maimemoBaseUrlCtrl.text.trim(),
  );

  Future<void> _saveMaiMemoConfig() async {
    await _saveSettings(_buildMaiMemoSettings());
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
    ('墨墨 API', FIcons.bookOpen),
    ('通用外观', FIcons.sun),
    ('学习目标', FIcons.flame),
    ('本地数据', FIcons.database),
  ];

  String _tabSubtitle(int index) {
    final s = widget.controller.settings;
    return switch (index) {
      0 => '${s.activeProfile.name} · ${s.aiModel}',
      1 => s.maimemoToken.trim().isNotEmpty ? '已配置 Token' : '未配置',
      2 => '${switch (s.themeMode) {
        'glass' => '暗夜毛玻璃',
        'dark' => '深色模式',
        _ => '干净浅色',
      }} · ${(s.uiScale * 100).round()}%',
      3 => '每日 ${s.dailyNewWords} 新词 / ${s.dailyReviewLimit} 复习',
      _ => '本地 SQLite 模式',
    };
  }

  Widget _buildTabContent(BuildContext context, int index, {required bool compact}) {
    return switch (index) {
      0 => _buildAiTab(context),
      1 => _buildMaiMemoTab(context),
      2 => _buildAppearanceTab(context, compact: compact),
      3 => _buildGoalsTab(context, compact: compact),
      _ => _buildStorageTab(context),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final glass = isGlassMode(widget.controller.settings);
        final isLight = isLightSurface(context, glass);

        return LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            if (w < 768) {
              return _buildMobileSettings(
                context,
                glass: glass,
                isLight: isLight,
              );
            }
            if (w >= 960) {
              return _buildWideDesktopSettings(
                context,
                glass: glass,
                isLight: isLight,
              );
            }
            return _buildMediumSettings(
              context,
              glass: glass,
              isLight: isLight,
              compact: false,
            );
          },
        );
      },
    );
  }

  Widget _buildMobileSettings(
    BuildContext context, {
    required bool glass,
    required bool isLight,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final dividerColor = isLight ? kLightBorder : colors.border;
    final activeIdx = _mobileSection;

    return AnimatedSwitcher(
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
            begin: const Offset(0.03, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: activeIdx == null
          ? SingleChildScrollView(
              key: const ValueKey('mobile-menu'),
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '设置',
                    style: typography.xl.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '选择需要调整的模块',
                    style: typography.xs.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 14),
                  GlassSurface(
                    glass: glass,
                    radius: 16,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (var i = 0; i < _tabs.length; i++) ...[
                          _MobileSettingsTile(
                            icon: _tabs[i].$2,
                            title: _tabs[i].$1,
                            subtitle: _tabSubtitle(i),
                            isLight: isLight,
                            onTap: () => setState(() {
                              _selectedTab = i;
                              _mobileSection = i;
                            }),
                          ),
                          if (i < _tabs.length - 1)
                            Padding(
                              padding: const EdgeInsets.only(left: 56),
                              child: Container(height: 1, color: dividerColor),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            )
          : Column(
              key: ValueKey('mobile-detail-$activeIdx'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: dividerColor)),
                  ),
                  child: Row(
                    children: [
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: FButtonVariant.ghost,
                        prefix: const Icon(FIcons.chevronLeft, size: 16),
                        onPress: () => setState(() => _mobileSection = null),
                        child: const Text('设置'),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          _tabs[activeIdx].$1,
                          style: typography.md.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                    child: _buildTabContent(context, activeIdx, compact: true),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildMediumSettings(
    BuildContext context, {
    required bool glass,
    required bool isLight,
    required bool compact,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '设置',
                style: typography.xl2.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                '管理 AI 接口、墨墨词库、外观主题与本地存储',
                style: typography.sm.copyWith(color: colors.mutedForeground),
              ),
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: isLight ? kLightBorder : colors.border,
                    ),
                  ),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _tabs.length; i++)
                        _SettingsTabButton(
                          label: _tabs[i].$1,
                          icon: _tabs[i].$2,
                          selected: _selectedTab == i,
                          isLight: isLight,
                          onTap: () => setState(() => _selectedTab = i),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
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
                      begin: const Offset(0, 0.025),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey(_selectedTab),
                  child: _buildTabContent(
                    context,
                    _selectedTab,
                    compact: compact,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWideDesktopSettings(
    BuildContext context, {
    required bool glass,
    required bool isLight,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final dividerColor = isLight ? kLightBorder : colors.border;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 212,
          padding: const EdgeInsets.fromLTRB(16, 22, 12, 18),
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: dividerColor)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '设置',
                  style: typography.xl.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '偏好与接口管理',
                  style: typography.xs.copyWith(color: colors.mutedForeground),
                ),
              ),
              const SizedBox(height: 16),
              for (var i = 0; i < _tabs.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: _DesktopCategoryTile(
                    icon: _tabs[i].$2,
                    label: _tabs[i].$1,
                    selected: _selectedTab == i,
                    isLight: isLight,
                    onTap: () => setState(() => _selectedTab = i),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 740),
                child: AnimatedSwitcher(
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
                        begin: const Offset(0, 0.025),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(_selectedTab),
                    child: _buildTabContent(
                      context,
                      _selectedTab,
                      compact: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAiTab(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final settings = widget.controller.settings;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FCard(
          title: const Text('多配置档案（Profiles）'),
          subtitle: const Text('可保存多套第三方 API 或中转站配置并随时切换'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in settings.aiProfiles)
                    FButton(
                      size: FButtonSizeVariant.sm,
                      mainAxisSize: MainAxisSize.min,
                      variant: p.id == settings.activeProfileId
                          ? FButtonVariant.primary
                          : FButtonVariant.outline,
                      onPress: () => _switchProfile(p),
                      child: Text(p.name),
                    ),
                  FButton(
                    size: FButtonSizeVariant.sm,
                    mainAxisSize: MainAxisSize.min,
                    variant: FButtonVariant.secondary,
                    prefix: const Icon(FIcons.plus, size: 14),
                    onPress: _saveAsNewProfile,
                    child: const Text('另存为新配置'),
                  ),
                  if (settings.aiProfiles.length > 1)
                    FButton.icon(
                      size: FButtonSizeVariant.sm,
                      onPress: _deleteActiveProfile,
                      child: const Icon(FIcons.trash2, size: 15),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        FCard(
          title: const Text('第三方 OpenAI 兼容接口'),
          subtitle: const Text('支持 DeepSeek、OpenRouter、Gemini 兼容接口、各类中转站或本地 Ollama'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('一键服务商预设', style: typography.sm),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in _aiPresets)
                    FButton(
                      size: FButtonSizeVariant.xs,
                      mainAxisSize: MainAxisSize.min,
                      variant: _baseUrlCtrl.text.trim() == preset.baseUrl
                          ? FButtonVariant.secondary
                          : FButtonVariant.outline,
                      onPress: () {
                        setState(() {
                          _profileNameCtrl.text = preset.label;
                          _baseUrlCtrl.text = preset.baseUrl;
                          _modelCtrl.text = preset.model;
                          _testResult = null;
                        });
                      },
                      child: Text(preset.label),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              FTextField(
                control: FTextFieldControl.managed(controller: _profileNameCtrl),
                label: const Text('配置名称'),
                hint: '例如：DeepSeek 对话 / 中转站主力',
              ),
              const SizedBox(height: 10),
              FTextField(
                control: FTextFieldControl.managed(controller: _baseUrlCtrl),
                label: const Text('API Base URL'),
                hint: 'https://api.openai.com/v1',
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: FTextField(
                      control: FTextFieldControl.managed(controller: _apiKeyCtrl),
                      label: const Text('API Key'),
                      hint: 'sk-...（本地 Ollama 可留空）',
                      obscureText: _obscureKey,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FButton.icon(
                    onPress: () => setState(() => _obscureKey = !_obscureKey),
                    child: Icon(
                      _obscureKey ? FIcons.eye : FIcons.eyeOff,
                      size: 16,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FTextField(
                control: FTextFieldControl.managed(controller: _modelCtrl),
                label: const Text('模型名称（Model）'),
                hint: 'gpt-4o-mini / deepseek-chat / gemini-2.5-flash',
              ),
              if (_fetchedModels.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  '可用模型（点击选择）：',
                  style: typography.xs.copyWith(color: colors.mutedForeground),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in _fetchedModels)
                      FButton(
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        variant: _modelCtrl.text.trim() == m
                            ? FButtonVariant.primary
                            : FButtonVariant.outline,
                        onPress: () => setState(() => _modelCtrl.text = m),
                        child: Text(m),
                      ),
                  ],
                ),
              ],
              if (_testResult != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.secondary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      FBadge(
                        variant: _testResult!.ok
                            ? FBadgeVariant.primary
                            : FBadgeVariant.destructive,
                        child: Text(_testResult!.ok ? '可用' : '失败'),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _testResult!.message,
                          style: typography.xs,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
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
                  FButton(
                    size: FButtonSizeVariant.sm,
                    mainAxisSize: MainAxisSize.min,
                    onPress: _saveAiConfig,
                    prefix: const Icon(FIcons.check, size: 15),
                    child: const Text('保存 AI 配置'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        FCard(
          title: const Text('AI 教学偏好'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('目标英语难度', style: typography.sm),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final lv in [
                    ('A2', 'A2 基础'),
                    ('B1', 'B1 进阶'),
                    ('B2', 'B2 流利'),
                    ('C1', 'C1 高阶'),
                  ])
                    FButton(
                      size: FButtonSizeVariant.sm,
                      mainAxisSize: MainAxisSize.min,
                      variant: settings.englishLevel == lv.$1
                          ? FButtonVariant.primary
                          : FButtonVariant.outline,
                      onPress: () => _saveSettings(
                        settings.copyWith(englishLevel: lv.$1),
                        showToast: false,
                      ),
                      child: Text(lv.$2),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text('纠错与评估风格', style: typography.sm),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final st in [
                    ('gentle', '温和鼓励'),
                    ('strict', '严格挑刺'),
                  ])
                    FButton(
                      size: FButtonSizeVariant.sm,
                      mainAxisSize: MainAxisSize.min,
                      variant: settings.correctionStyle == st.$1
                          ? FButtonVariant.primary
                          : FButtonVariant.outline,
                      onPress: () => _saveSettings(
                        settings.copyWith(correctionStyle: st.$1),
                        showToast: false,
                      ),
                      child: Text(st.$2),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              FTextField.multiline(
                control: FTextFieldControl.managed(
                  controller: _correctionPromptCtrl,
                ),
                label: const Text('自定义纠错与改进 Prompt（全局生效）'),
                minLines: 3,
                maxLines: 5,
                hint: '例如：优先指出中式英语并给出美式口语替代表达；严格区分硬性错误与地道润色建议。',
              ),
              const SizedBox(height: 14),
              FTextField.multiline(
                control: FTextFieldControl.managed(
                  controller: _qaPromptCtrl,
                ),
                label: const Text('自定义问答卡片（Anki）Prompt（全局生效）'),
                minLines: 3,
                maxLines: 5,
                hint: '留空将使用内置深度结构化模板（场景提问 + 推荐表达 + 中式英语避坑 + 1-2 个双语例句）。',
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final preset in [
                    (
                      '深度解析 + 双语例句',
                      '问答正面给出清晰的中文语境提问；背面分点列出：① 推荐表达 ② 核心语法/中式英语避坑 ③ 2 个高复用中英双语例句。',
                    ),
                    (
                      '中式英语对比避坑',
                      '正面直接问“某中文意思用地道英文怎么说，不能直译成什么”；背面对比常见中式误译 vs 地道表达，并附 1 个口语对话例句。',
                    ),
                    (
                      '极简 Anki 速记卡',
                      '正面一句话精准提问（<=25字），背面只保留核心答案、1 句核心规则和 1 个简短英文例句，适合快速刷卡。',
                    ),
                  ])
                    FButton(
                      size: FButtonSizeVariant.xs,
                      mainAxisSize: MainAxisSize.min,
                      variant: FButtonVariant.outline,
                      onPress: () => setState(
                        () => _qaPromptCtrl.text = preset.$2,
                      ),
                      child: Text(preset.$1),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FButton(
                    size: FButtonSizeVariant.xs,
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
                  const SizedBox(width: 8),
                  FButton(
                    size: FButtonSizeVariant.xs,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => _saveSettings(
                      settings.copyWith(
                        customCorrectionPrompt:
                            _correctionPromptCtrl.text.trim(),
                        customQaPrompt: _qaPromptCtrl.text.trim(),
                      ),
                    ),
                    child: const Text('保存 Prompt'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMaiMemoTab(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final resolvedUrl = widget.controller.maimemoClient.resolveBaseUrl(
      _buildMaiMemoSettings(),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FCard(
          title: const Text('墨墨背单词开放 API'),
          subtitle: const Text('接入后可在 AI 对话带入今日待学词汇，并把生词与例句一键同步到墨墨'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: FTextField(
                      control: FTextFieldControl.managed(
                        controller: _maimemoTokenCtrl,
                      ),
                      label: const Text('Open API Token'),
                      hint: '在墨墨 App：我的 -> 更多设置 -> 实验功能 -> 开放 API 获取',
                      obscureText: _obscureMaiMemoToken,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FButton.icon(
                    onPress: () => setState(
                      () => _obscureMaiMemoToken = !_obscureMaiMemoToken,
                    ),
                    child: Icon(
                      _obscureMaiMemoToken ? FIcons.eye : FIcons.eyeOff,
                      size: 16,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FTextField(
                control: FTextFieldControl.managed(
                  controller: _maimemoBaseUrlCtrl,
                ),
                label: const Text('API 代理 / Base URL（可选）'),
                hint: '留空自动使用：$resolvedUrl',
              ),
              if (_maimemoTestResult != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.secondary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      FBadge(
                        variant: _maimemoTestResult!.ok
                            ? FBadgeVariant.primary
                            : FBadgeVariant.destructive,
                        child: Text(_maimemoTestResult!.ok ? '已连通' : '失败'),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _maimemoTestResult!.message,
                          style: typography.xs,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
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
                  FButton(
                    size: FButtonSizeVariant.sm,
                    mainAxisSize: MainAxisSize.min,
                    onPress: _saveMaiMemoConfig,
                    prefix: const Icon(FIcons.check, size: 15),
                    child: const Text('保存墨墨配置'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_notepads.isNotEmpty) ...[
          const SizedBox(height: 14),
          FCard(
            title: Text('我的墨墨云词本 (${_notepads.length})'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final np in _notepads)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                np.title,
                                style: typography.sm.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (np.brief.isNotEmpty)
                                Text(
                                  np.brief,
                                  style: typography.xs.copyWith(
                                    color: colors.mutedForeground,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (np.tags.isNotEmpty)
                          FBadge(
                            variant: FBadgeVariant.secondary,
                            child: Text(np.tags.first),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAppearanceTab(BuildContext context, {required bool compact}) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final settings = widget.controller.settings;
    final glass = isGlassMode(settings);
    final isLight = isLightSurface(context, glass);
    final dividerColor = isLight ? kLightBorder : colors.border;

    final scaleButtons = [
      for (final preset in [
        (0.75, '75%'),
        (0.85, '85%'),
        (1.0, '100%'),
        (1.15, '115%'),
      ])
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => _saveSettings(
              settings.copyWith(uiScale: preset.$1),
              showToast: false,
            ),
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 8 : 11,
                vertical: compact ? 9 : 6,
              ),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (settings.uiScale - preset.$1).abs() < 0.03
                    ? (isLight ? kLightCard : colors.background)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                boxShadow: isLight &&
                        (settings.uiScale - preset.$1).abs() < 0.03
                    ? const [
                        BoxShadow(
                          color: Color(0x0F0F172A),
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                preset.$2,
                style: typography.xs.copyWith(
                  fontWeight: (settings.uiScale - preset.$1).abs() < 0.03
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
    ];

    final scaleControl = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isLight ? kLightSubtleFill : colors.secondary,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (final btn in scaleButtons)
            compact ? Expanded(child: btn) : btn,
        ],
      ),
    );

    final paletteControl = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in [
          ('zinc', 'Zinc 极简黑', const Color(0xFF18181B)),
          ('slate', 'Slate 岩灰', const Color(0xFF475569)),
          ('blue', 'Blue 学院蓝', const Color(0xFF2563EB)),
        ])
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _saveSettings(
                settings.copyWith(themeColor: item.$1),
                showToast: false,
              ),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: compact ? 9 : 7,
                ),
                decoration: BoxDecoration(
                  color: settings.themeColor == item.$1
                      ? (isLight ? const Color(0xFFEEF4FF) : colors.secondary)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: settings.themeColor == item.$1
                        ? const Color(0xFF2563EB)
                        : dividerColor,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: item.$3,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      item.$2,
                      style: typography.xs.copyWith(
                        fontWeight: settings.themeColor == item.$1
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );

    return GlassSurface(
      glass: glass,
      radius: 16,
      padding: EdgeInsets.all(compact ? 16 : 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '界面模式',
            style: typography.md.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '选择你喜欢的视觉风格，支持干净浅色、深色护眼与暗夜毛玻璃',
            style: typography.xs.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              final cards = [
                _ThemePreviewCard(
                  title: '干净浅色',
                  subtitle: 'Notion 风格柔和灰白',
                  selected: settings.themeMode == 'light',
                  previewCanvas: const Color(0xFFF5F6F8),
                  previewSidebar: const Color(0xFFFFFFFF),
                  previewCard: const Color(0xFFFFFFFF),
                  previewAccent: const Color(0xFF2563EB),
                  onTap: () => _saveSettings(
                    settings.copyWith(themeMode: 'light'),
                    showToast: false,
                  ),
                ),
                _ThemePreviewCard(
                  title: '深色模式',
                  subtitle: '沉稳低对比暗色',
                  selected: settings.themeMode == 'dark',
                  previewCanvas: const Color(0xFF0E1117),
                  previewSidebar: const Color(0xFF161B22),
                  previewCard: const Color(0xFF1C2128),
                  previewAccent: const Color(0xFF3B82F6),
                  onTap: () => _saveSettings(
                    settings.copyWith(themeMode: 'dark'),
                    showToast: false,
                  ),
                ),
                _ThemePreviewCard(
                  title: '暗夜毛玻璃',
                  subtitle: '流光渐变高斯模糊',
                  selected: settings.themeMode == 'glass',
                  previewCanvas: const Color(0xFF090B12),
                  previewSidebar: const Color(0xFF191D32),
                  previewCard: const Color(0xFF212642),
                  previewAccent: const Color(0xFF7C3AED),
                  hasGlow: true,
                  onTap: () => _saveSettings(
                    settings.copyWith(themeMode: 'glass'),
                    showToast: false,
                  ),
                ),
              ];

              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < cards.length; i++) ...[
                      cards[i],
                      if (i < cards.length - 1) const SizedBox(height: 10),
                    ],
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[1]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[2]),
                ],
              );
            },
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: compact ? 16 : 20),
            child: Container(height: 1, color: dividerColor),
          ),
          _ResponsiveSettingRow(
            compact: compact,
            title: '字体缩放',
            subtitle: '适配高分屏或手机预览尺寸',
            control: scaleControl,
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: compact ? 16 : 20),
            child: Container(height: 1, color: dividerColor),
          ),
          _ResponsiveSettingRow(
            compact: compact,
            title: '主题色板',
            subtitle: '非毛玻璃模式下生效的主色调',
            control: paletteControl,
          ),
        ],
      ),
    );
  }

  Widget _buildGoalsTab(BuildContext context, {required bool compact}) {
    final typography = context.theme.typography;
    final settings = widget.controller.settings;
    final glass = isGlassMode(settings);

    return GlassSurface(
      glass: glass,
      radius: 16,
      padding: EdgeInsets.all(compact ? 16 : 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '学习目标设置',
            style: typography.md.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          if (compact) ...[
            FTextField(
              control: FTextFieldControl.managed(controller: _newWordsCtrl),
              label: const Text('每日新词上限'),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            FTextField(
              control: FTextFieldControl.managed(controller: _reviewLimitCtrl),
              label: const Text('每日复习上限'),
              keyboardType: TextInputType.number,
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: FTextField(
                    control: FTextFieldControl.managed(controller: _newWordsCtrl),
                    label: const Text('每日新词上限'),
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FTextField(
                    control: FTextFieldControl.managed(
                      controller: _reviewLimitCtrl,
                    ),
                    label: const Text('每日复习上限'),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
          const SizedBox(height: 14),
          FSwitch(
            label: const Text('自动播放发音（预留）'),
            value: settings.autoPlayAudio,
            onChange: (v) => _saveSettings(
              settings.copyWith(autoPlayAudio: v),
              showToast: false,
            ),
          ),
          const SizedBox(height: 16),
          if (compact)
            FButton(
              size: FButtonSizeVariant.md,
              onPress: _saveLearningGoals,
              child: const Text('保存学习目标'),
            )
          else
            Align(
              alignment: Alignment.centerRight,
              child: FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: _saveLearningGoals,
                child: const Text('保存学习目标'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStorageTab(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final glass = isGlassMode(widget.controller.settings);

    return GlassSurface(
      glass: glass,
      radius: 16,
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '本地 SQLite 存储状态',
            style: typography.md.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(FIcons.database, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '当前仅使用本地存储模式（Rust Core + SQLite 架构已就绪），暂不启用云端数据同步。',
                  style: typography.sm.copyWith(color: colors.mutedForeground),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsTabButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool isLight;
  final VoidCallback onTap;

  const _SettingsTabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.isLight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final activeColor = isLight ? const Color(0xFF1D4ED8) : colors.foreground;
    final inactiveColor = colors.mutedForeground;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: selected ? const Color(0xFF2563EB) : Colors.transparent,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? activeColor : inactiveColor,
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: typography.sm.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? activeColor : inactiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemePreviewCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final Color previewCanvas;
  final Color previewSidebar;
  final Color previewCard;
  final Color previewAccent;
  final bool hasGlow;
  final VoidCallback onTap;

  const _ThemePreviewCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.previewCanvas,
    required this.previewSidebar,
    required this.previewCard,
    required this.previewAccent,
    required this.onTap,
    this.hasGlow = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final isLight = colors.brightness == Brightness.light;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: selected
                ? (isLight
                    ? const Color(0xFFEEF4FF).withValues(alpha: 0.45)
                    : colors.secondary.withValues(alpha: 0.65))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              width: selected ? 2 : 1,
              color: selected
                  ? const Color(0xFF2563EB)
                  : (isLight ? kLightBorder : colors.border),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 68,
                decoration: BoxDecoration(
                  color: previewCanvas,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    if (hasGlow)
                      Positioned(
                        right: -12,
                        top: -12,
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: previewAccent.withValues(alpha: 0.45),
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        Container(
                          width: 34,
                          color: previewSidebar,
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                height: 5,
                                width: 16,
                                decoration: BoxDecoration(
                                  color: previewAccent,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Container(
                                height: 4,
                                width: 20,
                                decoration: BoxDecoration(
                                  color: Colors.grey.withValues(alpha: 0.35),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                height: 4,
                                width: 14,
                                decoration: BoxDecoration(
                                  color: Colors.grey.withValues(alpha: 0.25),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: previewCard,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Container(
                                    height: 12,
                                    width: 36,
                                    decoration: BoxDecoration(
                                      color: previewAccent,
                                      borderRadius: BorderRadius.circular(4),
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
                        right: 6,
                        top: 6,
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: const BoxDecoration(
                            color: Color(0xFF2563EB),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            FIcons.check,
                            size: 10,
                            color: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                style: typography.sm.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: typography.xs.copyWith(color: colors.mutedForeground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileSettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool isLight;
  final VoidCallback onTap;

  const _MobileSettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isLight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: isLight
                      ? const Color(0xFFEEF4FF)
                      : colors.secondary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 17,
                  color: isLight ? const Color(0xFF2563EB) : colors.foreground,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: typography.sm.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typography.xs.copyWith(
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                FIcons.chevronRight,
                size: 16,
                color: colors.mutedForeground,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopCategoryTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool isLight;
  final VoidCallback onTap;

  const _DesktopCategoryTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.isLight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final activeText = isLight ? const Color(0xFF1D4ED8) : colors.foreground;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? (isLight ? const Color(0xFFEEF4FF) : colors.secondary)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? activeText : colors.mutedForeground,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: typography.sm.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? activeText : colors.foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResponsiveSettingRow extends StatelessWidget {
  final bool compact;
  final String title;
  final String subtitle;
  final Widget control;

  const _ResponsiveSettingRow({
    required this.compact,
    required this.title,
    required this.subtitle,
    required this.control,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;

    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: typography.sm.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: typography.xs.copyWith(color: colors.mutedForeground),
        ),
      ],
    );

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label,
          const SizedBox(height: 10),
          control,
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: label),
        const SizedBox(width: 12),
        control,
      ],
    );
  }
}
