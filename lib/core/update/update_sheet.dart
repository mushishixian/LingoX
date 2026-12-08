import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

import 'changelog.dart';
import 'release_notes_view.dart';
import 'update_manifest.dart';
import 'update_service.dart';

/// Shows the update sheet (phone) or dialog (desktop) for [manifest].
Future<void> showUpdateSheet(
  BuildContext context,
  UpdateService service,
  UpdateManifest manifest,
) {
  return showLxSheet<void>(
    context,
    title: '软件更新',
    builder: (_) => UpdateSheetBody(service: service, manifest: manifest),
  );
}

/// Total time of the entrance; each section starts [_stagger] after the last.
const _enterDuration = Duration(milliseconds: 480);
const _stagger = Duration(milliseconds: 40);
const _enterSpan = Duration(milliseconds: 320);

/// Body of the update sheet: the new version, what changed (every version
/// since the installed one), and the 稍后 / 立即更新 actions, with download
/// progress while it runs.
class UpdateSheetBody extends StatefulWidget {
  final UpdateService service;
  final UpdateManifest manifest;

  const UpdateSheetBody({
    super.key,
    required this.service,
    required this.manifest,
  });

  @override
  State<UpdateSheetBody> createState() => _UpdateSheetBodyState();
}

class _UpdateSheetBodyState extends State<UpdateSheetBody>
    with SingleTickerProviderStateMixin {
  String? _message;
  bool _installing = false;

  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: _enterDuration,
  );
  late final List<CurvedAnimation> _sections = [
    for (var i = 0; i < 5; i++)
      CurvedAnimation(
        parent: _enter,
        curve: Interval(
          (i * _stagger.inMilliseconds / _enterDuration.inMilliseconds)
              .clamp(0.0, 1.0),
          ((i * _stagger.inMilliseconds + _enterSpan.inMilliseconds) /
                  _enterDuration.inMilliseconds)
              .clamp(0.0, 1.0),
          curve: Curves.easeOutCubic,
        ),
      ),
  ];
  bool _entered = false;

  late final Future<({String version, int build})> _current =
      widget.service.currentVersion();
  late final Future<List<ChangelogEntry>> _history =
      widget.service.loadChangelog();

  UpdateService get service => widget.service;
  UpdateManifest get manifest => widget.manifest;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entered) return;
    _entered = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _enter.value = 1;
    } else {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    for (final s in _sections) {
      s.dispose();
    }
    _enter.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _message = null;
      _installing = true;
    });
    try {
      final outcome = await service.downloadAndInstall(manifest);
      if (!mounted) return;
      switch (outcome) {
        case UpdateInstallOutcome.started:
          setState(() {
            _installing = false;
            _message = '请在系统安装界面完成更新';
          });
        case UpdateInstallOutcome.needsPermission:
          setState(() {
            _installing = false;
            _message = '请允许 LingoX 安装应用，然后返回再点一次「立即更新」';
          });
        case UpdateInstallOutcome.windowsStarted:
          setState(() {
            _installing = false;
            _message = '正在安装，LingoX 将自动重启';
          });
          // Let the message show briefly, then exit so the installer can
          // replace the files. The installer restarts the app afterwards.
          Future<void>.delayed(
            const Duration(milliseconds: 1500),
            service.exitForInstall,
          );
      }
    } on UpdateCancelled {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _message = null;
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _message = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final artifact = manifest.artifactFor(service.platform);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        return FutureBuilder<({String version, int build})>(
          future: _current,
          builder: (context, snapshot) {
            final current = snapshot.data;
            final mandatory =
                current != null && manifest.isMandatory(current.build);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _Enter(animation: _sections[0], child: _header(context)),
                const SizedBox(height: 16),
                _Enter(
                  animation: _sections[1],
                  child: _versionRow(context, current?.version),
                ),
                const SizedBox(height: 12),
                _Enter(
                  animation: _sections[2],
                  child: _metaRow(context, mandatory),
                ),
                const SizedBox(height: 16),
                _Enter(
                  animation: _sections[3],
                  child: _notes(context, current?.build),
                ),
                const SizedBox(height: 18),
                _Enter(
                  animation: _sections[4],
                  child: _actions(context, mandatory, artifact, compact),
                ),
                if (_message != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _message!,
                    style: releaseNoteText(
                      context,
                      size: 13,
                      color: LxColors.of(context).textMuted,
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  Widget _header(BuildContext context) {
    final lx = LxColors.of(context);
    return Row(
      children: [
        Container(
          width: 56,
          height: 56,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: lx.accentSoft,
            borderRadius: BorderRadius.circular(LxRadius.lg),
          ),
          child: Image.asset(
            'assets/brand/lingox_logo.png',
            fit: BoxFit.contain,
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
                '发现新版本',
                style: releaseNoteText(
                  context,
                  size: 13,
                  color: lx.accent,
                  weight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'v${manifest.version}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: releaseNoteText(
                        context,
                        size: 28,
                        color: lx.text,
                        weight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: lx.surfaceMuted,
                      borderRadius: BorderRadius.circular(LxRadius.pill),
                      border: Border.all(color: lx.border),
                    ),
                    child: Text(
                      'build ${manifest.build}',
                      style: releaseNoteText(
                        context,
                        size: 11.5,
                        color: lx.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _versionRow(BuildContext context, String? currentVersion) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (currentVersion != null) ...[
          LxChip(label: 'v$currentVersion'),
          Icon(FIcons.arrowRight, size: 16, color: LxColors.of(context).textSubtle),
        ],
        LxChip(label: 'v${manifest.version}', selected: true),
      ],
    );
  }

  Widget _metaRow(BuildContext context, bool mandatory) {
    final lx = LxColors.of(context);
    final artifact = manifest.artifactFor(service.platform);
    final date = _dateOf(manifest.published);
    final showInstallDir = service.platform == TargetPlatform.windows &&
        !service.runningFromInstallDir &&
        service.windowsInstallDir != null;
    return Wrap(
      spacing: 14,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (date.isNotEmpty)
          _MetaItem(icon: FIcons.calendar, text: '发布于 $date'),
        if (artifact != null)
          _MetaItem(icon: FIcons.download, text: '安装包 ${_mb(artifact.size)}'),
        if (showInstallDir)
          _MetaItem(
            icon: FIcons.folderOpen,
            text: '将安装到 ${service.windowsInstallDir}',
          ),
        if (mandatory)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: lx.dangerSoft,
              borderRadius: BorderRadius.circular(LxRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(FIcons.circleAlert, size: 13, color: lx.danger),
                const SizedBox(width: 5),
                Text(
                  '必须更新',
                  style: releaseNoteText(
                    context,
                    size: 12,
                    color: lx.danger,
                    weight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// What changed: the new release (from the signed manifest), and when the
  /// installed build is known, every release between it and the new one.
  Widget _notes(BuildContext context, int? currentBuild) {
    final lx = LxColors.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.5;
    return FutureBuilder<List<ChangelogEntry>>(
      future: _history,
      builder: (context, snapshot) {
        final history = snapshot.data ?? const <ChangelogEntry>[];
        final earlier = currentBuild == null
            ? const <ChangelogEntry>[]
            : changelogBetween(
                history,
                currentBuild: currentBuild,
                newBuild: manifest.build,
              ).where((e) => e.build != manifest.build).toList();
        final body = earlier.isEmpty
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '更新内容',
                    style: releaseNoteText(
                      context,
                      size: 13,
                      color: lx.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ReleaseNoteGroups(notes: manifest.notes),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ReleaseVersionTile(
                    version: manifest.version,
                    date: _dateOf(manifest.published),
                    notes: manifest.notes,
                    initiallyExpanded: true,
                  ),
                  const SizedBox(height: 4),
                  ReleaseHistoryFold(
                    entries: earlier,
                    currentBuild: currentBuild,
                  ),
                ],
              );
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(child: body),
        );
      },
    );
  }

  Widget _actions(
    BuildContext context,
    bool mandatory,
    UpdateArtifact? artifact,
    bool compact,
  ) {
    final lx = LxColors.of(context);
    final downloading = service.downloading;
    final progress = service.downloadProgress;
    if (downloading && progress != null) {
      return _DownloadProgress(
        progress: progress,
        totalBytes: artifact?.size ?? 0,
        onCancel: service.cancelDownload,
      );
    }

    final primary = FButton(
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      onPress: _installing || artifact == null ? null : _start,
      child: const Text('立即更新'),
    );
    final later = FButton(
      variant: FButtonVariant.ghost,
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      onPress: _installing ? null : () => Navigator.of(context).maybePop(),
      child: const Text('稍后'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mandatory) ...[
          Text(
            '此版本必须更新后才能继续使用',
            style: releaseNoteText(
              context,
              size: 13,
              color: lx.danger,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (compact) ...[
          SizedBox(width: double.infinity, child: primary),
          if (!mandatory) ...[
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: later),
          ],
        ] else
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (!mandatory) ...[later, const SizedBox(width: 8)],
              primary,
            ],
          ),
      ],
    );
  }

}

/// `YYYY-MM-DD` from the manifest's `published` (the date as the release was
/// written, so no timezone shift). Empty when unparseable.
String _dateOf(String published) {
  final m = RegExp(r'^\d{4}-\d{2}-\d{2}').firstMatch(published);
  return m?.group(0) ?? '';
}

String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Fades and slides one section in; [animation] is its staggered slice.
class _Enter extends StatelessWidget {
  final Animation<double> animation;
  final Widget child;

  const _Enter({required this.animation, required this.child});

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.04),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );
  }
}

class _MetaItem extends StatelessWidget {
  final IconData icon;
  final String text;

  const _MetaItem({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: lx.textSubtle),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: releaseNoteText(context, size: 12.5, color: lx.textMuted),
          ),
        ),
      ],
    );
  }
}

/// Download progress: a bar, the percentage, MB of MB, and 取消.
class _DownloadProgress extends StatelessWidget {
  final double progress;
  final int totalBytes;
  final VoidCallback onCancel;

  const _DownloadProgress({
    required this.progress,
    required this.totalBytes,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final value = progress.clamp(0.0, 1.0).toDouble();
    final received = (value * totalBytes).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(FIcons.download, size: 16, color: lx.accent),
            const SizedBox(width: 8),
            Text(
              '正在下载更新',
              style: releaseNoteText(context, size: 14, color: lx.text, weight: FontWeight.w600),
            ),
            const Spacer(),
            Text(
              '${(value * 100).round()}%',
              style: releaseNoteText(context, size: 14, color: lx.accent, weight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(LxRadius.pill),
          child: Container(
            height: 8,
            color: lx.surfaceMuted,
            child: AnimatedFractionallySizedBox(
              duration: const Duration(milliseconds: 200),
              alignment: Alignment.centerLeft,
              widthFactor: value,
              heightFactor: 1,
              child: Container(color: lx.accentFill),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                '${_mb(received)} / '
                '${_mb(totalBytes)}',
                style: releaseNoteText(context, size: 12.5, color: lx.textMuted),
              ),
            ),
            FButton(
              variant: FButtonVariant.ghost,
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: onCancel,
              child: const Text('取消'),
            ),
          ],
        ),
      ],
    );
  }
}
