part of 'settings_page.dart';

/// Settings → 墨墨 API: the user's stored 墨墨 sticking (顽固词) words, kept
/// locally by the repository, with a button to fetch all of them from
/// 墨墨 via [MaiMemoClient.fetchAllStickingWords].
class _MaiMemoStickingSection extends StatefulWidget {
  final AppController controller;

  const _MaiMemoStickingSection({required this.controller});

  @override
  State<_MaiMemoStickingSection> createState() =>
      _MaiMemoStickingSectionState();
}

class _MaiMemoStickingSectionState extends State<_MaiMemoStickingSection> {
  static const _pageSize = 20;

  List<MaiMemoStudyRecord> _words = const [];
  bool _loaded = false;
  bool _syncing = false;
  (int, int)? _progress;
  String? _error;
  int _page = 0;
  int _lastDataVersion = 0;

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    widget.controller.addListener(_onControllerChanged);
    _load();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final v = widget.controller.dataVersion;
    if (v == _lastDataVersion) return;
    _lastDataVersion = v;
    if (!_syncing) _load();
  }

  Future<void> _load() async {
    final words = await widget.controller.repository.listMaiMemoStickingWords();
    if (!mounted) return;
    setState(() {
      _words = words;
      _loaded = true;
    });
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _error = null;
      _progress = null;
    });
    try {
      final result = await widget.controller.maimemoClient
          .fetchAllStickingWords(
            widget.controller.settings,
            onProgress: (fetched, total) {
              if (mounted) setState(() => _progress = (fetched, total));
            },
          );
      await widget.controller.repository.replaceMaiMemoStickingWords(
        result.words,
        fetchedAt: DateTime.now(),
      );
      final words = await widget.controller.repository
          .listMaiMemoStickingWords();
      if (!mounted) return;
      setState(() {
        _words = words;
        _page = 0;
      });
      showFToast(
        context: context,
        title: Text(
          result.words.length < result.total
              ? '已同步 ${result.words.length} 个墨墨顽固词（墨墨显示共 ${result.total} 个）'
              : '已同步 ${result.words.length} 个墨墨顽固词',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  String _pad2(int value) => value.toString().padLeft(2, '0');

  String _formatSyncTime(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${_pad2(date.month)}-${_pad2(date.day)} '
      '${_pad2(date.hour)}:${_pad2(date.minute)}';

  String _statusText() {
    if (_syncing) {
      final progress = _progress;
      return progress == null
          ? '正在同步…'
          : '正在同步… ${progress.$1} / ${progress.$2}';
    }
    if (_words.isNotEmpty) {
      DateTime? latest;
      for (final w in _words) {
        final raw = w.fetchedAt;
        if (raw == null) continue;
        final parsed = DateTime.tryParse(raw);
        if (parsed != null && (latest == null || parsed.isAfter(latest))) {
          latest = parsed;
        }
      }
      if (latest != null) {
        return '上次同步：${_formatSyncTime(latest.toLocal())}';
      }
    }
    return '尚未同步';
  }

  String? _responseLabel(String? lastResponse) => switch (lastResponse) {
    'FAMILIAR' => '认识',
    'VAGUE' => '模糊',
    'FORGET' => '忘记',
    'WELL_FAMILIAR' => '熟知',
    'CANCEL_WELL_FAMILIAR' => '取消熟知',
    _ => null,
  };

  Widget _tile(BuildContext context, MaiMemoStudyRecord w) {
    final lx = LxColors.of(context);
    final label = _responseLabel(w.lastResponse);
    final labelColor = switch (w.lastResponse) {
      'FORGET' => lx.danger,
      'VAGUE' => lx.warning,
      'FAMILIAR' || 'WELL_FAMILIAR' => lx.success,
      _ => lx.textMuted,
    };
    final mutedStyle = _ts(context, size: 12, color: lx.textMuted);
    final rawNext = w.nextStudyDate;
    final next = rawNext == null ? null : DateTime.tryParse(rawNext)?.toLocal();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        border: Border.all(color: lx.border),
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            w.spelling,
            style: _ts(context, size: 14, weight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(
              style: mutedStyle,
              children: [
                if (label != null) ...[
                  TextSpan(
                    text: label,
                    style: _ts(context, size: 12, color: labelColor),
                  ),
                  const TextSpan(text: ' · '),
                ],
                TextSpan(text: '${w.studyCount}次'),
                if (next != null)
                  TextSpan(text: ' · ${_pad2(next.month)}-${_pad2(next.day)}'),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final pages = (_words.length / _pageSize).ceil();
    final page = pages == 0 ? 0 : _page.clamp(0, pages - 1).toInt();
    final pageWords = _words.skip(page * _pageSize).take(_pageSize).toList();

    return _FormCard(
      title: '墨墨顽固词 (${_words.length})',
      description: '墨墨中标记为「顽固词」的单词，会随云同步到其他设备。',
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _statusText(),
                style: _ts(context, size: 12, color: lx.textMuted),
              ),
            ),
            const SizedBox(width: 8),
            FButton(
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              onPress: _syncing ? null : _sync,
              prefix: _syncing
                  ? const FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    )
                  : const Icon(FIcons.refreshCw, size: 15),
              child: Text(_syncing ? '同步中...' : '从墨墨同步'),
            ),
          ],
        ),
        if (_error != null)
          _ResultBanner(tone: _Tone.danger, label: '同步失败', message: _error!),
        if (!_loaded)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: FCircularProgress(size: FCircularProgressSizeVariant.sm),
            ),
          )
        else if (_words.isEmpty)
          Text(
            '还没有顽固词。点击「从墨墨同步」获取全部顽固词。',
            style: _ts(context, size: 13, color: lx.textMuted),
          )
        else ...[
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 8.0;
                  final cols = (constraints.maxWidth / 150).floor().clamp(2, 6);
                  final tileWidth =
                      ((constraints.maxWidth - gap * (cols - 1)) / cols)
                          .floorToDouble();
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final w in pageWords)
                        SizedBox(width: tileWidth, child: _tile(context, w)),
                    ],
                  );
                },
              ),
              if (pages > 1) ...[
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    LxIconAction(
                      icon: FIcons.chevronLeft,
                      tooltip: '上一页',
                      onPress: page > 0
                          ? () => setState(() => _page = page - 1)
                          : null,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        '${page + 1} / $pages',
                        style: _ts(context, size: 13, color: lx.textMuted),
                      ),
                    ),
                    LxIconAction(
                      icon: FIcons.chevronRight,
                      tooltip: '下一页',
                      onPress: page < pages - 1
                          ? () => setState(() => _page = page + 1)
                          : null,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}
