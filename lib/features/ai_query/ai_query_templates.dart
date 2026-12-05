part of 'ai_query_page.dart';

/// Shipped default prompt of a built-in mode.
String _defaultPromptFor(String id) {
  for (final m in kBuiltInAiQueryModes) {
    if (m.id == id) return m.prompt;
  }
  return '';
}

/// Sheet listing every mode's prompt template; tapping a row opens the editor.
class _TemplateManager extends StatefulWidget {
  final AppController controller;

  const _TemplateManager({required this.controller});

  @override
  State<_TemplateManager> createState() => _TemplateManagerState();
}

class _TemplateManagerState extends State<_TemplateManager> {
  /// Id of the mode being edited, or null for the list.
  String? _editingId;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _closeEditor() {
    setState(() {
      _editingId = null;
      _creating = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // System back inside the editor returns to the template list, not out of the sheet.
    return PopScope(
      canPop: !_creating && _editingId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeEditor();
      },
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final settings = widget.controller.settings;

    if (_creating) {
      return _TemplateEditor(
        key: const ValueKey('template-new'),
        controller: widget.controller,
        mode: null,
        onDone: _closeEditor,
      );
    }

    final editingId = _editingId;
    if (editingId != null) {
      AiQueryMode? mode;
      for (final m in settings.aiQueryModes) {
        if (m.id == editingId) mode = m;
      }
      if (mode != null) {
        return _TemplateEditor(
          key: ValueKey('template-$editingId'),
          controller: widget.controller,
          mode: mode,
          onDone: _closeEditor,
        );
      }
    }

    final lx = LxColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'AI 会根据你的问题自动选择类型，并按对应提示词回答。新建模板就是新增一种类型。',
          style: _aqText(context, size: 13, color: lx.textMuted, height: 1.5),
        ),
        const SizedBox(height: 12),
        for (final mode in settings.aiQueryModes) ...[
          _TemplateRow(
            mode: mode,
            overridden: mode.builtIn &&
                settings.aiQueryPromptOverrides.containsKey(mode.id),
            onTap: () => setState(() => _editingId = mode.id),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 4),
        FButton(
          size: FButtonSizeVariant.md,
          variant: FButtonVariant.outline,
          prefix: const Icon(FIcons.plus, size: 15),
          onPress: () => setState(() => _creating = true),
          child: const Text('新建模板'),
        ),
      ],
    );
  }
}

class _TemplateRow extends StatelessWidget {
  final AiQueryMode mode;
  final bool overridden;
  final VoidCallback onTap;

  const _TemplateRow({
    required this.mode,
    required this.overridden,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final hint = mode.hint.trim();
    return LxCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        mode.name,
                        overflow: TextOverflow.ellipsis,
                        style: _aqText(
                          context,
                          size: 15,
                          color: lx.text,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (overridden) ...[
                      const SizedBox(width: 8),
                      _Pill(
                        label: '已自定义',
                        fg: lx.accent,
                        bg: lx.accentSoft,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  hint.isEmpty ? '未填写适用场景' : hint,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _aqText(
                    context,
                    size: 13,
                    color: lx.textMuted,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          Icon(FIcons.chevronRight, size: 18, color: lx.textSubtle),
        ],
      ),
    );
  }
}

/// Edit view for one mode. [mode] is null when creating a custom mode.
class _TemplateEditor extends StatefulWidget {
  final AppController controller;
  final AiQueryMode? mode;
  final VoidCallback onDone;

  const _TemplateEditor({
    super.key,
    required this.controller,
    required this.mode,
    required this.onDone,
  });

  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.mode?.name ?? '',
  );
  late final TextEditingController _hint = TextEditingController(
    text: widget.mode?.hint ?? '',
  );
  late final TextEditingController _prompt = TextEditingController(
    text: widget.mode?.prompt ?? '',
  );

  @override
  void dispose() {
    _name.dispose();
    _hint.dispose();
    _prompt.dispose();
    super.dispose();
  }

  bool get _isBuiltIn => widget.mode?.builtIn ?? false;
  bool get _isCustom => !_isBuiltIn;

  bool get _hasOverride =>
      _isBuiltIn &&
      widget.controller.settings.aiQueryPromptOverrides.containsKey(
        widget.mode!.id,
      );

  void _toast(String title) {
    showFToast(context: context, title: Text(title));
  }

  Future<void> _save() async {
    final controller = widget.controller;
    final settings = controller.settings;
    final prompt = _prompt.text.trim();
    final mode = widget.mode;

    if (mode != null && mode.builtIn) {
      // Empty or default text removes the override.
      final overrides = Map<String, String>.of(
        settings.aiQueryPromptOverrides,
      );
      if (prompt.isEmpty || prompt == _defaultPromptFor(mode.id)) {
        overrides.remove(mode.id);
      } else {
        overrides[mode.id] = prompt;
      }
      await controller.updateSettings(
        settings.copyWith(aiQueryPromptOverrides: overrides),
      );
    } else {
      // New custom type or edit of a custom one: all three fields are required.
      final name = _name.text.trim();
      final hint = _hint.text.trim();
      if (name.isEmpty) return _toast('请填写模板名称');
      if (hint.isEmpty) return _toast('请填写适用场景');
      if (prompt.isEmpty) return _toast('请填写提示词');
      if (mode == null) {
        final created = AiQueryMode(
          id: 'custom_${DateTime.now().microsecondsSinceEpoch}',
          name: name,
          hint: hint,
          prompt: prompt,
        );
        await controller.updateSettings(
          settings.copyWith(
            aiQueryCustomModes: [...settings.aiQueryCustomModes, created],
          ),
        );
      } else {
        await controller.updateSettings(
          settings.copyWith(
            aiQueryCustomModes: [
              for (final c in settings.aiQueryCustomModes)
                c.id == mode.id
                    ? c.copyWith(name: name, hint: hint, prompt: prompt)
                    : c,
            ],
          ),
        );
      }
    }

    if (!mounted) return;
    _toast('模板已保存');
    widget.onDone();
  }

  Future<void> _restoreDefault() async {
    final mode = widget.mode;
    if (mode == null || !_hasOverride) return;
    final settings = widget.controller.settings;
    final overrides = Map<String, String>.of(settings.aiQueryPromptOverrides)
      ..remove(mode.id);
    await widget.controller.updateSettings(
      settings.copyWith(aiQueryPromptOverrides: overrides),
    );
    if (!mounted) return;
    _toast('已恢复默认提示词');
    widget.onDone();
  }

  Future<void> _delete() async {
    final mode = widget.mode;
    if (mode == null || !_isCustom) return;
    final settings = widget.controller.settings;
    await widget.controller.updateSettings(
      settings.copyWith(
        aiQueryCustomModes: [
          for (final c in settings.aiQueryCustomModes)
            if (c.id != mode.id) c,
        ],
      ),
    );
    if (!mounted) return;
    _toast('模板已删除');
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final size = compact ? FButtonSizeVariant.md : FButtonSizeVariant.sm;
    final isNew = widget.mode == null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            LxIconAction(
              icon: FIcons.chevronLeft,
              tooltip: '返回',
              onPress: widget.onDone,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                isNew ? '新建模板' : (widget.mode!.name),
                style: _aqText(
                  context,
                  size: 16,
                  color: lx.text,
                  weight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_isCustom) ...[
          const LxSectionTitle('名称'),
          FTextField(
            control: FTextFieldControl.managed(controller: _name),
            hint: '例如 同义词辨析',
          ),
          const SizedBox(height: 12),
          const LxSectionTitle('适用场景（AI 据此判断何时使用）'),
          FTextField(
            control: FTextFieldControl.managed(controller: _hint),
            hint: '例如 询问英文词的近义词区别',
          ),
          const SizedBox(height: 12),
        ] else ...[
          const LxSectionTitle('适用场景'),
          Text(
            widget.mode?.hint ?? '',
            style: _aqText(context, size: 14, color: lx.textMuted, height: 1.5),
          ),
          const SizedBox(height: 12),
        ],
        const LxSectionTitle('提示词'),
        FTextField.multiline(
          key: const ValueKey('ai-query-template-prompt'),
          control: FTextFieldControl.managed(controller: _prompt),
          minLines: 6,
          maxLines: 12,
          hint: '描述 AI 应该如何回答',
        ),
        const SizedBox(height: 6),
        Text(
          '输出格式（回答 + 推荐卡片）由系统固定追加，无需在此填写。',
          style: _aqText(context, size: 12, color: lx.textSubtle, height: 1.5),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FButton(
              size: size,
              mainAxisSize: MainAxisSize.min,
              prefix: const Icon(FIcons.check, size: 14),
              onPress: _save,
              child: const Text('保存'),
            ),
            if (_isBuiltIn)
              FButton(
                size: size,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                prefix: const Icon(FIcons.rotateCcw, size: 14),
                onPress: _hasOverride ? _restoreDefault : null,
                child: const Text('恢复默认'),
              ),
            if (_isCustom && !isNew)
              FButton(
                size: size,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.destructive,
                prefix: const Icon(FIcons.trash2, size: 14),
                onPress: _delete,
                child: const Text('删除'),
              ),
          ],
        ),
      ],
    );
  }
}
