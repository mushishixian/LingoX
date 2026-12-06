part of 'settings_page.dart';

const _kAnkiDefaultUrl = 'http://127.0.0.1:8765';

/// Settings → Anki 同步 (desktop only). Connection, deck and note-type
/// selection, field mapping and sync options. Edits stay local until saved.
class _AnkiSettingsSection extends StatefulWidget {
  final AppController controller;

  const _AnkiSettingsSection({required this.controller});

  @override
  State<_AnkiSettingsSection> createState() => _AnkiSettingsSectionState();
}

class _AnkiSettingsSectionState extends State<_AnkiSettingsSection> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _deckCtrl;
  late final TextEditingController _tagsCtrl;

  late String _modelName;
  late List<String> _modelFields;
  late Map<String, String> _fieldMap;
  late bool _allowDuplicate;

  bool _obscureKey = true;
  bool _testing = false;
  ({bool ok, String message})? _testResult;
  bool _loading = false;
  bool _creatingModel = false;
  String? _loadError;
  List<String> _decks = const [];
  List<AnkiModelInfo> _models = const [];
  StudyCard? _previewCard;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings;
    _urlCtrl = TextEditingController(text: s.ankiConnectUrl);
    _keyCtrl = TextEditingController(text: s.ankiConnectKey);
    _deckCtrl = TextEditingController(text: s.ankiDeck)
      ..addListener(_onDeckChanged);
    _tagsCtrl = TextEditingController(text: s.ankiExtraTags);
    _modelName = s.ankiModel;
    _modelFields = List.of(s.ankiModelFields);
    _fieldMap = Map.of(s.ankiFieldMap);
    _allowDuplicate = s.ankiAllowDuplicate;
    _loadPreviewCard();
  }

  @override
  void dispose() {
    _deckCtrl.removeListener(_onDeckChanged);
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _deckCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  void _onDeckChanged() => setState(() {});

  Future<void> _loadPreviewCard() async {
    final cards = await widget.controller.repository.listStudyCards();
    if (!mounted || cards.isEmpty) return;
    DateTime created(StudyCard c) =>
        DateTime.tryParse(c.createdAt) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final newest = cards.reduce(
      (a, b) => created(b).isAfter(created(a)) ? b : a,
    );
    setState(() => _previewCard = newest);
  }

  /// The saved settings with every locally edited field applied.
  AppSettings _draft() {
    final url = _urlCtrl.text.trim();
    return widget.controller.settings.copyWith(
      ankiConnectUrl: url.isEmpty ? _kAnkiDefaultUrl : url,
      ankiConnectKey: _keyCtrl.text.trim(),
      ankiDeck: _deckCtrl.text.trim(),
      ankiModel: _modelName,
      ankiModelFields: _modelFields,
      ankiFieldMap: Map.fromEntries(
        _fieldMap.entries.where((e) => _modelFields.contains(e.key)),
      ),
      ankiExtraTags: _tagsCtrl.text.trim(),
      ankiAllowDuplicate: _allowDuplicate,
    );
  }

  Future<void> _testConnection() async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final version = await widget.controller.ankiClient.version(_draft());
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = (ok: true, message: 'AnkiConnect v$version 已连接');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = (ok: false, message: '$e');
      });
    }
  }

  Future<void> _loadFromAnki() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final client = widget.controller.ankiClient;
      final settings = _draft();
      final decks = [...await client.deckNames(settings)]..sort();
      final models = await client.loadModels(settings);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _decks = decks;
        _models = models;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = '$e';
      });
    }
  }

  void _selectModel(AnkiModelInfo model) {
    setState(() {
      _modelName = model.name;
      _modelFields = List.of(model.fields);
      _fieldMap = suggestFieldMap(model.fields);
    });
  }

  Future<void> _pickColumn(String field) async {
    final options = <(String, String)>[
      ('', '（留空）'),
      for (final c in kAnkiColumns) (c.key, c.label),
    ];
    final current = _fieldMap[field] ?? '';
    final picked = await showLxSheet<String>(
      context,
      title: '映射到 $field',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (key, label) in options)
            _ColumnOption(
              label: label,
              keyName: key,
              selected: key == current,
              onTap: () => Navigator.of(sheetContext).pop(key),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _fieldMap[field] = picked);
  }

  /// Creates or updates the dedicated LingoX note type in Anki and selects it
  /// with its field mapping. Asks first when switching away from a note type
  /// that already holds synced cards.
  Future<void> _createLingoxModel() async {
    if (_creatingModel) return;
    final controller = widget.controller;
    final savedModel = controller.settings.ankiModel;
    if (savedModel.isNotEmpty && savedModel != kLingoxModelName) {
      final cards = await controller.repository.listStudyCards();
      final synced = cards.where((c) => c.ankiNoteId != null).length;
      if (synced > 0) {
        if (!mounted) return;
        final confirmed = await showLxSheet<bool>(
          context,
          title: '切换笔记模板',
          builder: (sheetContext) {
            final lx = LxColors.of(sheetContext);
            final typography = sheetContext.theme.typography;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '已同步到 Anki 的 $synced 张卡片仍使用原来的笔记模板「$savedModel」。切换后，这些卡片的后续修改可能无法更新到 Anki。确定切换？',
                  style: typography.sm.copyWith(
                    fontSize: 14,
                    height: 1.5,
                    color: lx.text,
                  ),
                ),
                const SizedBox(height: 16),
                FButton(
                  onPress: () => Navigator.of(sheetContext).pop(true),
                  child: const Text('切换'),
                ),
                const SizedBox(height: 8),
                FButton(
                  variant: FButtonVariant.ghost,
                  onPress: () => Navigator.of(sheetContext).pop(false),
                  child: const Text('取消'),
                ),
              ],
            );
          },
        );
        if (confirmed != true || !mounted) return;
      }
    }

    setState(() => _creatingModel = true);
    try {
      final created = await controller.ankiClient.ensureLingoxModel(_draft());
      if (!mounted) return;
      setState(() {
        _creatingModel = false;
        _modelName = kLingoxModelName;
        _modelFields = List.of(kLingoxModelFields);
        _fieldMap = Map.of(kLingoxFieldMap);
      });
      await controller.updateSettings(_draft());
      await _loadFromAnki();
      if (!mounted) return;
      showFToast(
        context: context,
        title: Text(created ? '已创建 LingoX 卡片类型并选用' : '已更新 LingoX 卡片类型并选用'),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _creatingModel = false);
      showFToast(
        context: context,
        title: const Text('创建失败'),
        description: Text('$e'),
      );
    }
  }

  Future<void> _markAllDirty() async {
    final count = await widget.controller.repository.markAllSyncedCardsDirty();
    if (!mounted) return;
    showFToast(context: context, title: Text('已标记 $count 张卡片待更新，下次同步时会重新推送'));
  }

  Future<void> _save() async {
    await widget.controller.updateSettings(_draft());
    if (!mounted) return;
    showFToast(context: context, title: const Text('已保存'));
  }

  String _columnLabel(String key) {
    for (final c in kAnkiColumns) {
      if (c.key == key) return c.label;
    }
    return '（留空）';
  }

  String _previewText(String field) {
    final card = _previewCard;
    if (card == null) return '（暂无卡片预览）';
    final raw = ankiFieldValue(card, _fieldMap[field] ?? '');
    final plain = raw
        .replaceAll('<br>', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .trim();
    return plain.isEmpty ? '（空）' : plain;
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final gap = compact ? 12.0 : 16.0;
    final enabled = widget.controller.settings.ankiEnabled;
    final cards = [
      _enableCard(context),
      if (enabled) _connectionCard(context),
      if (enabled) _templateCard(context),
      if (enabled && _modelFields.isNotEmpty) _mappingCard(context),
      if (enabled) _optionsCard(context),
    ];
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

  Widget _enableCard(BuildContext context) {
    return LxCard(
      child: FSwitch(
        label: const Text('启用 Anki 功能'),
        description: _help(
          context,
          '关闭后，应用中不再显示任何 Anki 相关的按钮和标签；卡片和复习不受影响。',
        ),
        value: widget.controller.settings.ankiEnabled,
        onChange: (v) => widget.controller.updateSettings(
          widget.controller.settings.copyWith(ankiEnabled: v),
        ),
      ),
    );
  }

  Widget _connectionCard(BuildContext context) {
    final lx = LxColors.of(context);
    return _FormCard(
      title: 'AnkiConnect 连接',
      description:
          '需在 Anki 中安装 AnkiConnect 插件（代码 2055492159），同步期间请保持 Anki 处于打开状态',
      children: [
        FTextField(
          control: FTextFieldControl.managed(controller: _urlCtrl),
          label: _fieldLabel(context, 'AnkiConnect 地址'),
          hint: _kAnkiDefaultUrl,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: FTextField(
                control: FTextFieldControl.managed(controller: _keyCtrl),
                label: _fieldLabel(context, 'API Key（可选）'),
                hint: '未设置 apiKey 可留空',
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
        if (_testResult != null)
          _ResultBanner(
            tone: _testResult!.ok ? _Tone.success : _Tone.danger,
            label: _testResult!.ok ? '可用' : '失败',
            message: _testResult!.message,
          ),
        _AnkiButtons(
          height: 44,
          buttons: [
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: _testing ? null : _testConnection,
              prefix: _testing
                  ? const FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    )
                  : const Icon(FIcons.plug, size: 15),
              child: Text(_testing ? '测试中...' : '测试连接'),
            ),
          ],
        ),
        Text(
          '地址留空时使用默认值 $_kAnkiDefaultUrl',
          style: _ts(context, size: 12, color: lx.textSubtle),
        ),
      ],
    );
  }

  Widget _templateCard(BuildContext context) {
    final lx = LxColors.of(context);
    final decks = _decks;
    final models = _models;
    final loaded = decks.isNotEmpty || models.isNotEmpty;
    final deckText = _deckCtrl.text.trim();

    return _FormCard(
      title: '牌组与笔记模板',
      description: '从 Anki 读取牌组与笔记模板，选择后保存生效',
      children: [
        if (_loadError != null)
          _ResultBanner(
            tone: _Tone.danger,
            label: '加载失败',
            message: _loadError!,
          ),
        _AnkiButtons(
          height: 44,
          buttons: [
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: _loading ? null : _loadFromAnki,
              prefix: _loading
                  ? const FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    )
                  : const Icon(FIcons.refreshCw, size: 15),
              child: Text(_loading ? '加载中...' : '从 Anki 加载'),
            ),
          ],
        ),
        _stack([
          FTextField(
            control: FTextFieldControl.managed(controller: _deckCtrl),
            label: _fieldLabel(context, '牌组'),
            hint: '例如 LingoX',
          ),
          if (decks.isNotEmpty)
            LxChipBar(
              children: [
                for (final d in decks)
                  LxChip(
                    label: d,
                    selected: d == deckText,
                    onTap: () => _deckCtrl.text = d,
                  ),
              ],
            ),
          _help(
            context,
            loaded ? '不存在的牌组会在同步时自动创建' : '不存在的牌组会在同步时自动创建；点击上方按钮可从 Anki 选择',
          ),
        ]),
        _Labeled(
          label: '笔记模板',
          child: _stack([
            if (models.isEmpty)
              _PickerField(
                text: _modelName.isEmpty ? '未选择' : _modelName,
                muted: _modelName.isEmpty,
                icon: FIcons.layers,
              )
            else
              LxChipBar(
                children: [
                  for (final m in models)
                    LxChip(
                      label: '${m.name} · ${m.fields.length} 字段',
                      selected: m.name == _modelName,
                      onTap: () => _selectModel(m),
                    ),
                ],
              ),
            _help(
              context,
              models.isEmpty
                  ? '加载后可选择笔记模板，当前为已保存的模板'
                  : '选择模板会按字段名自动填充映射，并覆盖已有映射',
            ),
            _AnkiButtons(
              height: 44,
              buttons: [
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  onPress: _creatingModel ? null : _createLingoxModel,
                  prefix: _creatingModel
                      ? const FCircularProgress(
                          size: FCircularProgressSizeVariant.sm,
                        )
                      : const Icon(FIcons.wandSparkles, size: 15),
                  child: Text(
                    _modelName == kLingoxModelName
                        ? '更新 LingoX 卡片类型'
                        : '创建 LingoX 卡片类型',
                  ),
                ),
              ],
            ),
            _help(
              context,
              '包含正面、背面、拼写输入框（有拼写答案时）和纠错对照，字段映射会自动设置。',
            ),
          ]),
        ),
        if (!loaded && _modelName.isNotEmpty)
          Text(
            '已保存的笔记模板：$_modelName（${_modelFields.length} 个字段）',
            style: _ts(context, size: 12, color: lx.textSubtle),
          ),
      ],
    );
  }

  Widget _mappingCard(BuildContext context) {
    final first = _modelFields.first;
    final firstEmpty = (_fieldMap[first] ?? '').isEmpty;
    return _FormCard(
      title: '字段映射',
      description: '为每个 Anki 字段选择对应的 LingoX 内容，下方预览取最新一张卡片',
      children: [
        _stack([
          for (var i = 0; i < _modelFields.length; i++) _fieldRow(context, i),
        ], gap: 16),
        if (firstEmpty)
          _InlineNote(
            icon: FIcons.triangleAlert,
            text: '首个字段不能为空，否则 Anki 无法创建笔记',
            fg: LxColors.of(context).warning,
            bg: LxColors.of(context).warningSoft,
          ),
      ],
    );
  }

  Widget _fieldRow(BuildContext context, int index) {
    final lx = LxColors.of(context);
    final field = _modelFields[index];
    final key = _fieldMap[field] ?? '';
    return _stack([
      Row(
        children: [
          Flexible(
            child: Text(
              field,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _ts(context, size: 14, weight: FontWeight.w600),
            ),
          ),
          if (index == 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: lx.accentSoft,
                borderRadius: BorderRadius.circular(LxRadius.pill),
              ),
              child: Text(
                '首字段',
                style: _ts(
                  context,
                  size: 12,
                  weight: FontWeight.w600,
                  color: lx.accent,
                ),
              ),
            ),
          ],
        ],
      ),
      _PickerField(
        text: _columnLabel(key),
        muted: key.isEmpty,
        onTap: () => _pickColumn(field),
      ),
      Text(
        _previewText(field),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _ts(context, size: 12, color: lx.textMuted),
      ),
    ], gap: 8);
  }

  Widget _optionsCard(BuildContext context) {
    return _FormCard(
      title: '同步选项',
      description: '控制每次同步附带的标签、重复检查，以及是否重新推送已同步的卡片',
      children: [
        FTextField(
          control: FTextFieldControl.managed(controller: _tagsCtrl),
          label: _fieldLabel(context, '额外标签（空格分隔）'),
          hint: 'LingoX',
        ),
        _stack([
          FSwitch(
            label: const Text('允许重复笔记'),
            value: _allowDuplicate,
            onChange: (v) => setState(() => _allowDuplicate = v),
          ),
          _help(context, '关闭时，Anki 中已有相同首字段的笔记会被跳过并报告。'),
        ], gap: 4),
        _stack([
          _help(context, '修改笔记模板只影响之后新增的笔记，已有笔记保持原模板。'),
          _AnkiButtons(
            height: 44,
            buttons: [
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: _markAllDirty,
                prefix: const Icon(FIcons.refreshCw, size: 15),
                child: const Text('全部重新推送'),
              ),
            ],
          ),
        ]),
        _AnkiButtons(
          height: 48,
          buttons: [
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: _save,
              prefix: const Icon(FIcons.check, size: 15),
              child: const Text('保存 Anki 配置'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Vertical stack with a fixed gap between children.
Widget _stack(List<Widget> children, {double gap = 8}) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    for (var i = 0; i < children.length; i++) ...[
      if (i > 0) SizedBox(height: gap),
      children[i],
    ],
  ],
);

/// Buttons in a row: phone stacks them full width at [height]; desktop
/// right-aligns them in a wrap.
class _AnkiButtons extends StatelessWidget {
  final List<Widget> buttons;
  final double height;

  const _AnkiButtons({required this.buttons, required this.height});

  @override
  Widget build(BuildContext context) {
    if (!LxScope.of(context).compact) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: buttons,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < buttons.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          SizedBox(height: height, child: buttons[i]),
        ],
      ],
    );
  }
}

/// Read-only or tappable value box with the same look as a text field.
class _PickerField extends StatelessWidget {
  final String text;
  final bool muted;
  final IconData? icon;
  final VoidCallback? onTap;

  const _PickerField({
    required this.text,
    this.muted = false,
    this.icon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final body = Container(
      height: compact ? 44 : 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: lx.surface,
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: lx.border),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: lx.textSubtle),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _ts(
                context,
                size: 14,
                color: muted ? lx.textMuted : lx.text,
              ),
            ),
          ),
          if (onTap != null)
            Icon(FIcons.chevronDown, size: 16, color: lx.textSubtle),
        ],
      ),
    );
    if (onTap == null) return body;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: body,
      ),
    );
  }
}

/// Row in the column picker sheet. The selected one is highlighted.
class _ColumnOption extends StatelessWidget {
  final String label;
  final String keyName;
  final bool selected;
  final VoidCallback onTap;

  const _ColumnOption({
    required this.label,
    required this.keyName,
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
        child: Container(
          height: 46,
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? lx.accentSoft : const Color(0x00000000),
            borderRadius: BorderRadius.circular(LxRadius.md),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _ts(
                    context,
                    size: 14,
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? lx.accent : lx.text,
                  ),
                ),
              ),
              if (keyName.isNotEmpty)
                Text(
                  keyName,
                  style: _ts(context, size: 12, color: lx.textSubtle),
                ),
              const SizedBox(width: 8),
              SizedBox(
                width: 16,
                child: selected
                    ? Icon(FIcons.check, size: 16, color: lx.accent)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-width note with an icon, used for warnings.
class _InlineNote extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color fg;
  final Color bg;

  const _InlineNote({
    required this.icon,
    required this.text,
    required this.fg,
    required this.bg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: _ts(context, size: 13, weight: FontWeight.w500, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}
