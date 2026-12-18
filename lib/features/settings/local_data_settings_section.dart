part of 'settings_page.dart';

/// Test seams for [_LocalDataSection]. Null means the platform default.
@visibleForTesting
abstract final class LocalDataTestHooks {
  static Future<String?> Function()? downloadsDir;
  static Future<void> Function(String executable, List<String> arguments)?
  startProcess;
  static Future<String?> Function()? pickJson;
  static DateTime Function()? clock;

  static void reset() {
    downloadsDir = null;
    startProcess = null;
    pickJson = null;
    clock = null;
  }
}

/// 本地存储 card: the local data file (path, size, last change) and the
/// actions that open, export or import it. The file operations are platform
/// code in core/storage/local_data.dart.
class _LocalDataSection extends StatefulWidget {
  final AppController controller;

  const _LocalDataSection({required this.controller});

  @override
  State<_LocalDataSection> createState() => _LocalDataSectionState();
}

class _LocalDataSectionState extends State<_LocalDataSection> {
  LocalDataInfo? _info;
  bool _loaded = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  DateTime _now() => LocalDataTestHooks.clock?.call() ?? DateTime.now();

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _reload() async {
    final info = await localDataInfo();
    if (mounted) {
      setState(() {
        _info = info;
        _loaded = true;
      });
    }
  }

  void _toast(String title, [String? description]) {
    if (!mounted) return;
    showFToast(
      context: context,
      title: Text(title),
      description: description == null ? null : Text(description),
    );
  }

  Future<void> _openFolder(LocalDataInfo info) async {
    final cmd = folderOpenCommand(defaultTargetPlatform, info.path);
    if (cmd == null) return;
    final start = LocalDataTestHooks.startProcess ?? startLocalDataProcess;
    try {
      await start(cmd.executable, cmd.arguments);
    } catch (e) {
      _toast('无法打开数据文件夹', '$e');
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final now = _now();
      if (_isMobile) {
        final tmp = await localTempDirectory();
        final path = await exportLocalDataCopy(tmp!, now);
        await shareLocalDataFile(path);
        return;
      }
      final dir =
          await (LocalDataTestHooks.downloadsDir ?? localDownloadsDirectory)();
      final path = await exportLocalDataCopy(dir!, now);
      if (!mounted) return;
      _toast('已导出到 $path');
      if (defaultTargetPlatform == TargetPlatform.windows) {
        final cmd = folderOpenCommand(TargetPlatform.windows, path);
        if (cmd != null) {
          final start =
              LocalDataTestHooks.startProcess ?? startLocalDataProcess;
          await start(cmd.executable, cmd.arguments);
        }
      }
    } catch (e) {
      _toast('导出失败', '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    final info = _info;
    if (info == null) return;
    final picked = await (LocalDataTestHooks.pickJson ?? pickBackupJson)();
    if (picked == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final raw = await readLocalFile(picked);
      final problem = validateLocalStateJson(raw);
      if (problem != null) {
        _toast('导入失败', problem);
        return;
      }
      final now = _now();
      final backupPath = pathJoin(
        info.dir,
        info.isDatabase
            ? databaseBackupFileName(now)
            : importBackupFileName(now),
      );
      if (!mounted) return;
      final confirmed = await showFDialog<bool>(
        context: context,
        builder: (context, style, animation) => FDialog(
          style: style,
          animation: animation,
          title: const Text('导入数据'),
          body: Text(
            '导入会替换本机的全部数据（卡片、记录、设置）。'
            '当前数据会先自动备份到 $backupPath。继续？',
          ),
          actions: [
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FButton(
              onPress: () => Navigator.of(context).pop(true),
              child: const Text('导入'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;

      await replaceLocalData(raw, now);
      await widget.controller.reloadFromStorage();
      await _reload();
      _toast('已导入，数据已重新载入');
    } catch (e) {
      _toast('导入失败', '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final info = _info;

    final body = <Widget>[];
    if (!_loaded) {
      body.add(const FCircularProgress());
    } else if (info == null) {
      body.add(
        Text(
          '网页版的数据保存在浏览器中，没有可单独查看的文件。',
          style: _ts(context, size: 12.5, color: lx.textMuted),
        ),
      );
    } else {
      body.addAll([
        Text(
          _describeFile(info, _now()),
          style: _ts(context, size: 13, weight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        LxSelectable(
          child: Text(
            info.path,
            style: _ts(
              context,
              size: 12,
              color: lx.textMuted,
            ).copyWith(fontFamily: 'monospace'),
          ),
        ),
        if (_isMobile) ...[
          const SizedBox(height: 6),
          Text(
            '安卓应用的数据目录无法直接打开，可用「导出数据」备份',
            style: _ts(context, size: 12, color: lx.textMuted),
          ),
        ],
      ]);
    }

    final canOpenFolder =
        info != null &&
        folderOpenCommand(defaultTargetPlatform, info.path) != null;
    if (info != null) {
      body.addAll([
        const SizedBox(height: 12),
        _ActionRow(
          secondary: [
            if (canOpenFolder)
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                onPress: () => _openFolder(info),
                prefix: const Icon(FIcons.folderOpen, size: 15),
                child: const Text('打开数据文件夹'),
              ),
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: _busy ? null : _import,
              prefix: const Icon(FIcons.upload, size: 15),
              child: const Text('导入数据'),
            ),
          ],
          primary: FButton(
            size: FButtonSizeVariant.sm,
            mainAxisSize: MainAxisSize.min,
            onPress: _busy ? null : _export,
            prefix: const Icon(FIcons.download, size: 15),
            child: const Text('导出数据'),
          ),
        ),
      ]);
    }

    return _FormCard(
      title: '本地存储与音频',
      description: '数据保存在本机的 SQLite 数据库中；开启「云同步」后会与其他设备同步。',
      children: body,
    );
  }

  /// "152 KB · 今天 14:03", or a hint when the file is not written yet.
  String _describeFile(LocalDataInfo info, DateTime now) {
    final size = info.size;
    final modified = info.modified;
    if (size == null || modified == null) return '尚未写入';
    return '${_formatSize(size)} · ${_formatWhen(modified, now)}';
  }
}

String _formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _formatWhen(DateTime t, DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  final hm = '${two(t.hour)}:${two(t.minute)}';
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return '今天 $hm';
  if (diff == 1) return '昨天 $hm';
  return '${t.year}-${two(t.month)}-${two(t.day)} $hm';
}

/// Offline English ASR alignment model management under 本地数据. Downloading
/// automatically enables word-level alignment trimming when recording from
/// YouTube (no toggle switch needed).
class _ListeningAlignerSection extends StatefulWidget {
  final AppController controller;

  const _ListeningAlignerSection({required this.controller});

  @override
  State<_ListeningAlignerSection> createState() =>
      _ListeningAlignerSectionState();
}

class _ListeningAlignerSectionState extends State<_ListeningAlignerSection> {
  bool _realigning = false;

  Future<void> _realignAll() async {
    final aligner = ListeningAligner.instance;
    if (!aligner.isInstalled || _realigning) return;
    setState(() => _realigning = true);
    try {
      final cards = await widget.controller.repository.listStudyCards();
      var updated = 0;
      for (final card in cards) {
        if (!isListeningCard(card)) continue;
        final path = resolveListeningAudioPath(listeningAudioFileName(card));
        if (path == null) continue;
        final bytes = await readListeningAudioBytes(path);
        if (bytes == null) continue;
        final aligned = await aligner.alignAndTrimWav(
          bytes,
          card.front,
          fadeSec: 0.15,
        );
        if (aligned != null) {
          await writeListeningAudioBytes(path, aligned);
          updated++;
        }
      }
      if (!mounted) return;
      showFToast(
        context: context,
        title: Text('已智能对齐 $updated 条听力音频'),
      );
    } finally {
      if (mounted) setState(() => _realigning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ListeningAligner.instance.changes,
      builder: (context, _, _) {
        final aligner = ListeningAligner.instance;
        final lx = LxColors.of(context);
        final pct = (aligner.progress * 100).round();

        final children = <Widget>[];
        if (aligner.downloading) {
          children.addAll([
            Text(
              pct >= 96 ? '正在解压模型…' : '正在下载模型… $pct%',
              style: _ts(context, size: 13, color: lx.accent),
            ),
            const SizedBox(height: 10),
            const FCircularProgress(),
          ]);
        } else if (aligner.isInstalled) {
          children.addAll([
            Text(
              '已安装（NeMo Conformer Small · 英文）· 录卡时自动对齐裁剪',
              style: _ts(
                context,
                size: 13,
                weight: FontWeight.w600,
                color: lx.success,
              ),
            ),
            const SizedBox(height: 12),
            _ActionRow(
              secondary: [
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: FButtonVariant.outline,
                  onPress: _realigning ? null : () => aligner.deleteModel(),
                  prefix: const Icon(FIcons.trash2, size: 15),
                  child: const Text('删除模型'),
                ),
              ],
              primary: FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: _realigning ? null : _realignAll,
                prefix: const Icon(FIcons.sparkles, size: 15),
                child: Text(_realigning ? '正在对齐…' : '重新对齐现有听力卡'),
              ),
            ),
          ]);
        } else {
          if (aligner.error != null) {
            children.addAll([
              Text(
                '下载失败：${aligner.error}',
                style: _ts(context, size: 12.5, color: lx.danger),
              ),
              const SizedBox(height: 8),
            ]);
          }
          children.add(
            _ActionRow(
              secondary: const [],
              primary: FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                onPress: () => aligner.downloadModel(),
                prefix: const Icon(FIcons.download, size: 15),
                child: const Text('下载模型（~73 MB）'),
              ),
            ),
          );
        }

        return _FormCard(
          title: '听力音频智能对齐',
          description:
              '下载离线英文识别模型（NeMo Conformer Small，约 73 MB）后，YouTube 录卡会自动前后多录 1.2 秒，并按字幕逐词对齐裁剪掉多余前后音。',
          children: children,
        );
      },
    );
  }
}
