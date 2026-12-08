part of 'settings_page.dart';

const _offlineVoicePreviewText = 'Hello! This is how I will read English for you.';

/// Files larger than this ask before a download on phones.
const _offlineVoiceWarnBytes = 100 * 1000 * 1000;

/// 离线语音 card: installs the offline voice models (Kokoro, KittenTTS), picks
/// the engine and the voice, and plays a preview. Shown only where offline
/// voices exist (see [localTtsPlatformKey]); the caller omits it elsewhere.
class _OfflineVoiceSection extends StatefulWidget {
  final AppController controller;

  const _OfflineVoiceSection({required this.controller});

  @override
  State<_OfflineVoiceSection> createState() => _OfflineVoiceSectionState();
}

class _OfflineVoiceSectionState extends State<_OfflineVoiceSection> {
  late final Future<LocalTtsModelManager> _manager;

  @override
  void initState() {
    super.initState();
    _manager = DefaultLocalTtsBackend.instance.manager;
    _manager.then((m) => m.refresh());
  }

  bool get _isPhone => defaultTargetPlatform == TargetPlatform.android;

  void _toast(String title, [String? description]) {
    if (!mounted) return;
    showFToast(
      context: context,
      title: Text(title),
      description: description == null ? null : Text(description),
    );
  }

  /// "118 MB" or "12.3 MB": one decimal under 100 MB, else a whole number.
  static String _mb(int bytes) {
    final mb = bytes / 1000000;
    return mb < 100 ? '${mb.toStringAsFixed(1)} MB' : '${mb.round()} MB';
  }

  Future<void> _selectEngine(String engine) async {
    final settings = widget.controller.settings;
    await widget.controller.updateSettings(
      settings.copyWith(ttsEngine: engine),
    );
  }

  Future<void> _download(
    LocalTtsModelManager manager,
    LocalTtsModel model,
    LocalTtsPackage package,
  ) async {
    if (_isPhone && package.bytes > _offlineVoiceWarnBytes) {
      final confirmed = await showFDialog<bool>(
        context: context,
        builder: (context, style, animation) => FDialog(
          style: style,
          animation: animation,
          title: Text('下载 ${model.name}？'),
          body: Text('文件较大（${_mb(package.bytes)}），建议在 Wi-Fi 下下载。'),
          actions: [
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FButton(
              onPress: () => Navigator.of(context).pop(true),
              child: const Text('继续下载'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await manager.download(model.id);
  }

  Future<void> _delete(LocalTtsModelManager manager, LocalTtsModel model) async {
    final confirmed = await showFDialog<bool>(
      context: context,
      builder: (context, style, animation) => FDialog(
        style: style,
        animation: animation,
        title: Text('删除 ${model.name}？'),
        body: const Text('删除后需要重新下载才能使用。'),
        actions: [
          FButton(
            variant: FButtonVariant.outline,
            onPress: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FButton(
            onPress: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await manager.delete(model.id);
    if (!mounted || manager.isInstalled(model.id)) return;
    final settings = widget.controller.settings;
    if (settings.ttsEngine == model.kind) {
      await widget.controller.updateSettings(
        settings.copyWith(ttsEngine: 'system'),
      );
    }
  }

  Future<void> _setVoice(LocalTtsModel model, String voiceId) async {
    final settings = widget.controller.settings;
    final next = model.kind == 'kitten'
        ? settings.copyWith(ttsKittenVoice: voiceId)
        : settings.copyWith(ttsKokoroVoice: voiceId);
    await widget.controller.updateSettings(next);
  }

  Future<void> _preview() async {
    final settings = widget.controller.settings;
    final backend = DefaultLocalTtsBackend.instance;
    final fellBack =
        settings.ttsEngine != 'system' &&
        await backend.sample(_offlineVoicePreviewText, settings) == null;
    if (!mounted) return;
    if (fellBack) {
      _toast('无法使用离线语音，已改用系统语音');
    }
    await TtsService.instance.speak(
      _offlineVoicePreviewText,
      id: 'offline-tts-preview',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (localTtsPlatformKey() == null) return const SizedBox.shrink();
    return FutureBuilder<LocalTtsModelManager>(
      future: _manager,
      builder: (context, snapshot) {
        final manager = snapshot.data;
        if (manager == null) {
          if (snapshot.hasError) return const SizedBox.shrink();
          return _FormCard(
            title: '离线语音',
            description: _description,
            children: [
              Text(
                '正在读取语音模型…',
                style: _ts(context, size: 13, color: LxColors.of(context).textMuted),
              ),
            ],
          );
        }
        return ListenableBuilder(
          listenable: Listenable.merge([widget.controller, manager]),
          builder: (context, _) => _buildCard(context, manager),
        );
      },
    );
  }

  static const _description =
      '下载后不联网也能朗读英文，声音更自然。只用于英文；遇到词库里没有的词时自动改用系统语音。';

  Widget _buildCard(BuildContext context, LocalTtsModelManager manager) {
    final settings = widget.controller.settings;
    final engine = settings.ttsEngine;
    final models = manager.models;
    final selected = models.where((m) => m.kind == engine).firstOrNull;

    return _FormCard(
      title: '离线语音',
      description: _description,
      children: [
        Text('朗读引擎', style: _ts(context, size: 14, weight: FontWeight.w600)),
        LxChipBar(
          children: [
            LxChip(
              label: '系统语音',
              selected: engine == 'system',
              onTap: () => _selectEngine('system'),
            ),
            for (final model in models)
              _engineChip(manager, model, selected: engine == model.kind),
          ],
        ),
        for (final model in models) _modelRow(context, manager, model),
        if (selected != null) _voiceGroup(context, manager, selected, settings),
      ],
    );
  }

  Widget _engineChip(
    LocalTtsModelManager manager,
    LocalTtsModel model, {
    required bool selected,
  }) {
    final installed = manager.isInstalled(model.id);
    final chip = LxChip(
      label: installed ? model.name : '${model.name} · 未下载',
      selected: selected,
      onTap: installed ? () => _selectEngine(model.kind) : null,
    );
    return installed ? chip : Opacity(opacity: 0.5, child: chip);
  }

  Widget _voiceGroup(
    BuildContext context,
    LocalTtsModelManager manager,
    LocalTtsModel model,
    AppSettings settings,
  ) {
    final voiceId = model.kind == 'kitten'
        ? settings.ttsKittenVoice
        : settings.ttsKokoroVoice;
    final voice = model.voiceOrDefault(voiceId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('声音', style: _ts(context, size: 14, weight: FontWeight.w600)),
        const SizedBox(height: 8),
        _TtsSelectRow(
          value: voice.labelZh,
          onTap: () => showLxSheet<void>(
            context,
            title: '选择声音',
            builder: (sheetContext) => _OfflineVoiceSheet(
              voices: model.voices,
              current: voice.id,
              onSelect: (id) async {
                await _setVoice(model, id);
                if (sheetContext.mounted) Navigator.of(sheetContext).pop();
              },
            ),
          ),
        ),
        const SizedBox(height: 8),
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
      ],
    );
  }

  Widget _modelRow(
    BuildContext context,
    LocalTtsModelManager manager,
    LocalTtsModel model,
  ) {
    final lx = LxColors.of(context);
    final key = localTtsPlatformKey();
    final package = key == null ? null : model.packageFor(key);
    if (package == null) return const SizedBox.shrink();

    final status = manager.statusOf(model.id);
    final state = status.state;
    final installed = state == LocalTtsInstallState.installed;
    final muted = _ts(context, size: 13, color: lx.textMuted);

    final info = <Widget>[
      Row(
        children: [
          Flexible(
            child: Text(
              model.name,
              overflow: TextOverflow.ellipsis,
              style: _ts(context, size: 15, weight: FontWeight.w600),
            ),
          ),
          if (installed) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: lx.accentSoft,
                borderRadius: BorderRadius.circular(LxRadius.pill),
              ),
              child: Text(
                '已安装',
                style: _ts(context, size: 12, weight: FontWeight.w600),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 2),
      Text(model.descriptionZh, style: muted),
      Text(
        '下载 ${_mb(package.bytes)} · 占用 ${_mb(package.installedBytes)} · ${model.license}',
        style: _ts(context, size: 12, color: lx.textMuted),
      ),
    ];

    switch (state) {
      case LocalTtsInstallState.downloading:
        final percent = ((status.progress ?? 0) * 100).round();
        info.addAll([
          const SizedBox(height: 8),
          FDeterminateProgress(value: status.progress ?? 0),
          const SizedBox(height: 4),
          Text(
            '$percent% · ${_mb(status.receivedBytes)} / ${_mb(status.totalBytes)}',
            style: muted,
          ),
        ]);
      case LocalTtsInstallState.failed:
        info.addAll([
          const SizedBox(height: 4),
          Text(
            status.error ?? '下载失败',
            style: _ts(context, size: 13, color: lx.danger),
          ),
        ]);
      case LocalTtsInstallState.notInstalled:
      case LocalTtsInstallState.verifying:
      case LocalTtsInstallState.extracting:
      case LocalTtsInstallState.installed:
        break;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: info,
          ),
        ),
        const SizedBox(width: 12),
        _modelAction(context, manager, model, package, status),
      ],
    );
  }

  Widget _modelAction(
    BuildContext context,
    LocalTtsModelManager manager,
    LocalTtsModel model,
    LocalTtsPackage package,
    LocalTtsModelStatus status,
  ) {
    final lx = LxColors.of(context);
    FButton button(String label, VoidCallback? onPress,
        {FButtonVariant variant = FButtonVariant.outline}) {
      return FButton(
        size: FButtonSizeVariant.sm,
        mainAxisSize: MainAxisSize.min,
        variant: variant,
        onPress: onPress,
        child: Text(label),
      );
    }

    switch (status.state) {
      case LocalTtsInstallState.notInstalled:
        final partial = status.receivedBytes > 0 && status.totalBytes > 0;
        final percent = ((status.progress ?? 0) * 100).round();
        return FButton(
          size: FButtonSizeVariant.sm,
          mainAxisSize: MainAxisSize.min,
          onPress: () => _download(manager, model, package),
          child: Text(partial ? '继续下载（$percent%）' : '下载'),
        );
      case LocalTtsInstallState.downloading:
        return button('取消', () => manager.cancel(model.id));
      case LocalTtsInstallState.verifying:
        return Text(
          '正在校验…',
          style: _ts(context, size: 13, color: lx.textMuted),
        );
      case LocalTtsInstallState.extracting:
        return Text(
          '正在安装…',
          style: _ts(context, size: 13, color: lx.textMuted),
        );
      case LocalTtsInstallState.installed:
        return button('删除', () => _delete(manager, model));
      case LocalTtsInstallState.failed:
        return button('重试', () => _download(manager, model, package));
    }
  }
}

class _OfflineVoiceSheet extends StatelessWidget {
  final List<LocalTtsVoice> voices;
  final String current;
  final ValueChanged<String> onSelect;

  const _OfflineVoiceSheet({
    required this.voices,
    required this.current,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < voices.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _TtsOptionTile(
            label: voices[i].labelZh,
            selected: current == voices[i].id,
            onTap: () => onSelect(voices[i].id),
          ),
        ],
      ],
    );
  }
}
