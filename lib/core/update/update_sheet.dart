import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/ui/tokens.dart';

import 'update_manifest.dart';
import 'update_service.dart';

/// Shows the "发现新版本" sheet (phone) or dialog (desktop) for [manifest].
Future<void> showUpdateSheet(
  BuildContext context,
  UpdateService service,
  UpdateManifest manifest,
) {
  return showLxSheet<void>(
    context,
    title: '发现新版本 v${manifest.version}',
    builder: (_) => UpdateSheetBody(service: service, manifest: manifest),
  );
}

/// Body of the update sheet: version info, release notes, and the
/// 稍后 / 立即更新 actions, with download progress while it runs.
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

class _UpdateSheetBodyState extends State<UpdateSheetBody> {
  String? _message;
  bool _installing = false;

  UpdateService get service => widget.service;
  UpdateManifest get manifest => widget.manifest;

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
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final artifact = manifest.artifactFor(service.platform);
    final published = DateTime.tryParse(manifest.published);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final progress = service.downloadProgress;
        final downloading = service.downloading;
        return FutureBuilder<({String version, int build})>(
          future: service.currentVersion(),
          builder: (context, snapshot) {
            final current = snapshot.data;
            final mandatory =
                current != null && manifest.isMandatory(current.build);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  current == null
                      ? '新版本 v${manifest.version}'
                      : '当前版本 v${current.version} (${current.build}) → '
                            'v${manifest.version} (${manifest.build})',
                  style: typo.sm.copyWith(color: lx.textMuted),
                ),
                if (published != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '发布于 ${_date(published)}'
                    '${artifact == null ? '' : ' · 安装包 ${_mb(artifact.size)}'}',
                    style: typo.sm.copyWith(color: lx.textMuted),
                  ),
                ],
                if (mandatory) ...[
                  const SizedBox(height: 8),
                  Text(
                    '此版本必须更新后才能继续使用',
                    style: typo.sm.copyWith(
                      color: lx.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (service.platform == TargetPlatform.windows &&
                    !service.runningFromInstallDir &&
                    service.windowsInstallDir != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '将安装到 ${service.windowsInstallDir}',
                    style: typo.sm.copyWith(color: lx.textMuted),
                  ),
                ],
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: SingleChildScrollView(
                    child: manifest.notes.trim().isEmpty
                        ? Text('暂无更新说明', style: typo.sm.copyWith(color: lx.textMuted))
                        : LxMarkdown(manifest.notes),
                  ),
                ),
                const SizedBox(height: 16),
                if (downloading && progress != null) ...[
                  FDeterminateProgress(value: progress),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '正在下载 ${(progress * 100).round()}%',
                          style: typo.sm.copyWith(color: lx.textMuted),
                        ),
                      ),
                      FButton(
                        variant: FButtonVariant.ghost,
                        size: FButtonSizeVariant.sm,
                        mainAxisSize: MainAxisSize.min,
                        onPress: service.cancelDownload,
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ] else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (!mandatory) ...[
                        FButton(
                          variant: FButtonVariant.outline,
                          onPress: _installing
                              ? null
                              : () => Navigator.of(context).maybePop(),
                          child: const Text('稍后'),
                        ),
                        const SizedBox(width: 8),
                      ],
                      FButton(
                        onPress: _installing || artifact == null ? null : _start,
                        child: const Text('立即更新'),
                      ),
                    ],
                  ),
                if (_message != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _message!,
                    style: typo.sm.copyWith(color: lx.textMuted),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  static String _date(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  static String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
