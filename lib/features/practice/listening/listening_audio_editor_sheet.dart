import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/audio/wav_editor.dart';
import 'package:lingox/core/storage/listening_audio.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Opens a sheet to trim the start/end of a WAV listening clip and apply
/// smooth cosine edge fades. Returns true when changes were saved to disk.
Future<bool> showListeningAudioEditorSheet(
  BuildContext context, {
  required String audioPath,
  String? subtitle,
}) async {
  final saved = await showLxSheet<bool>(
    context,
    title: '剪辑音频',
    builder: (sheetContext) => _ListeningAudioEditorBody(
      audioPath: audioPath,
      subtitle: subtitle,
      onClose: (result) => Navigator.of(sheetContext).pop(result),
    ),
  );
  return saved == true;
}

class _ListeningAudioEditorBody extends StatefulWidget {
  const _ListeningAudioEditorBody({
    required this.audioPath,
    required this.subtitle,
    required this.onClose,
  });

  final String audioPath;
  final String? subtitle;
  final ValueChanged<bool> onClose;

  @override
  State<_ListeningAudioEditorBody> createState() =>
      _ListeningAudioEditorBodyState();
}

class _ListeningAudioEditorBodyState extends State<_ListeningAudioEditorBody> {
  static const _fadeOptions = <(String label, double sec)>[
    ('无模糊', 0.0),
    ('轻柔 0.15s', 0.15),
    ('柔和 0.3s', 0.30),
    ('较强 0.5s', 0.50),
  ];

  final _player = AudioPlayer();
  StreamSubscription<PlayerState>? _playerSub;

  WavClip? _clip;
  List<double> _bars = const [];
  bool _loading = true;
  bool _playing = false;
  bool _saving = false;
  double _startSec = 0;
  double _endSec = 0;
  double _fadeSec = 0.15;

  @override
  void initState() {
    super.initState();
    _playerSub = _player.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      final next = state == PlayerState.playing;
      if (next != _playing) setState(() => _playing = next);
    });
    unawaited(_loadClip());
  }

  @override
  void dispose() {
    unawaited(_playerSub?.cancel() ?? Future.value());
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _loadClip() async {
    final bytes = await readListeningAudioBytes(widget.audioPath);
    if (!mounted) return;
    final clip = bytes == null ? null : parseWavPcm16(bytes);
    setState(() {
      _clip = clip;
      _bars = clip == null ? const [] : wavWaveformBars(clip, bars: 72);
      _startSec = 0;
      _endSec = clip?.durationSec ?? 0;
      _loading = false;
    });
  }

  double get _minSpan {
    final dur = _clip?.durationSec ?? 0;
    return math.min(0.2, dur);
  }

  void _updateStart(double nextStart) {
    final dur = _clip?.durationSec ?? 0;
    if (dur <= 0) return;
    final clamped = nextStart
        .clamp(0.0, math.max(0.0, _endSec - _minSpan))
        .toDouble();
    setState(() => _startSec = clamped);
  }

  void _updateEnd(double nextEnd) {
    final dur = _clip?.durationSec ?? 0;
    if (dur <= 0) return;
    final clamped = nextEnd
        .clamp(math.min(dur, _startSec + _minSpan), dur)
        .toDouble();
    setState(() => _endSec = clamped);
  }

  void _onWaveTouch(double localX, double width) {
    final dur = _clip?.durationSec ?? 0;
    if (dur <= 0 || width <= 0) return;
    final t = (localX / width).clamp(0.0, 1.0) * dur;
    if ((t - _startSec).abs() <= (t - _endSec).abs()) {
      _updateStart(t);
    } else {
      _updateEnd(t);
    }
  }

  Future<void> _togglePreview() async {
    final clip = _clip;
    if (clip == null) return;
    if (_playing) {
      await _player.stop();
      return;
    }
    final wav = trimAndFadeWav(
      clip,
      startSec: _startSec,
      endSec: _endSec,
      fadeSec: _fadeSec,
    );
    final previewPath = await writeTempPreviewAudio(wav);
    if (!mounted || previewPath == null) return;
    await _player.stop();
    await _player.play(DeviceFileSource(previewPath));
  }

  Future<void> _save() async {
    final clip = _clip;
    if (clip == null || _saving) return;
    setState(() => _saving = true);
    try {
      await _player.stop();
      final wav = trimAndFadeWav(
        clip,
        startSec: _startSec,
        endSec: _endSec,
        fadeSec: _fadeSec,
      );
      await writeListeningAudioBytes(widget.audioPath, wav);
      if (!mounted) return;
      widget.onClose(true);
    } catch (_) {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(child: FCircularProgress()),
      );
    }
    final clip = _clip;
    if (clip == null || clip.durationSec <= 0) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '无法解析该音频文件（仅支持 PCM16 WAV）。',
            style: typography.sm.copyWith(color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.md),
          FButton(
            variant: FButtonVariant.outline,
            onPress: () => widget.onClose(false),
            child: const Text('关闭'),
          ),
        ],
      );
    }

    final dur = clip.durationSec;
    final selectedDur = math.max(0.0, _endSec - _startSec);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.subtitle != null && widget.subtitle!.trim().isNotEmpty) ...[
          Text(
            widget.subtitle!.trim(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: typography.sm.copyWith(color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.md),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _onWaveTouch(d.localPosition.dx, width),
              onHorizontalDragUpdate: (d) =>
                  _onWaveTouch(d.localPosition.dx, width),
              child: Container(
                height: 76,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  color: lx.surfaceMuted,
                  borderRadius: BorderRadius.circular(LxRadius.md),
                  border: Border.all(color: lx.border),
                ),
                child: CustomPaint(
                  size: Size(width, 64),
                  painter: _WaveformPainter(
                    bars: _bars,
                    startFrac: (_startSec / dur).clamp(0.0, 1.0),
                    endFrac: (_endSec / dur).clamp(0.0, 1.0),
                    fadeFrac: selectedDur <= 0
                        ? 0
                        : math.min(0.25, _fadeSec / dur),
                    activeColor: lx.accent,
                    mutedColor: lx.border,
                    fadeOverlayColor: lx.canvas.withAlpha(110),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: LxSpace.sm),
        Text(
          '起点 ${_startSec.toStringAsFixed(2)}s · '
          '终点 ${_endSec.toStringAsFixed(2)}s · '
          '保留 ${selectedDur.toStringAsFixed(2)}s',
          textAlign: TextAlign.center,
          style: typography.xs.copyWith(color: lx.textMuted),
        ),
        const SizedBox(height: LxSpace.md),
        Row(
          children: [
            SizedBox(
              width: 36,
              child: Text(
                '起点',
                style: typography.xs.copyWith(color: lx.textMuted),
              ),
            ),
            Expanded(
              child: FSlider(
                control: FSliderControl.liftedContinuous(
                  value: FSliderValue(max: (_startSec / dur).clamp(0.0, 1.0)),
                  onChange: (v) => _updateStart(v.max * dur),
                ),
                tooltipBuilder: (_, v) =>
                    Text('${(v * dur).toStringAsFixed(2)}s'),
              ),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(
              width: 36,
              child: Text(
                '终点',
                style: typography.xs.copyWith(color: lx.textMuted),
              ),
            ),
            Expanded(
              child: FSlider(
                control: FSliderControl.liftedContinuous(
                  value: FSliderValue(max: (_endSec / dur).clamp(0.0, 1.0)),
                  onChange: (v) => _updateEnd(v.max * dur),
                ),
                tooltipBuilder: (_, v) =>
                    Text('${(v * dur).toStringAsFixed(2)}s'),
              ),
            ),
          ],
        ),
        const SizedBox(height: LxSpace.sm),
        Text(
          '首尾模糊过渡（淡入淡出）',
          style: typography.xs.copyWith(
            fontWeight: FontWeight.w600,
            color: lx.textMuted,
          ),
        ),
        const SizedBox(height: 6),
        LxChipBar(
          padding: EdgeInsets.zero,
          children: [
            for (final opt in _fadeOptions)
              LxChip(
                label: opt.$1,
                selected: (_fadeSec - opt.$2).abs() < 0.01,
                onTap: () => setState(() => _fadeSec = opt.$2),
              ),
          ],
        ),
        const SizedBox(height: LxSpace.lg),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: FButton(
                  variant: FButtonVariant.outline,
                  prefix: Icon(
                    _playing ? FIcons.square : FIcons.play,
                    size: 16,
                  ),
                  onPress: _saving ? null : () => unawaited(_togglePreview()),
                  child: Text(_playing ? '停止' : '试听'),
                ),
              ),
            ),
            const SizedBox(width: LxSpace.sm),
            Expanded(
              child: SizedBox(
                height: 44,
                child: FButton(
                  onPress: _saving ? null : () => unawaited(_save()),
                  child: Text(_saving ? '保存中…' : '保存'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.bars,
    required this.startFrac,
    required this.endFrac,
    required this.fadeFrac,
    required this.activeColor,
    required this.mutedColor,
    required this.fadeOverlayColor,
  });

  final List<double> bars;
  final double startFrac;
  final double endFrac;
  final double fadeFrac;
  final Color activeColor;
  final Color mutedColor;
  final Color fadeOverlayColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final barStep = size.width / bars.length;
    final barWidth = math.max(1.5, barStep * 0.58);
    final midY = size.height / 2;

    for (var i = 0; i < bars.length; i++) {
      final frac = (i + 0.5) / bars.length;
      final inside = frac >= startFrac && frac <= endFrac;
      final h = math.max(4.0, bars[i] * (size.height - 6));
      final x = i * barStep + (barStep - barWidth) / 2;
      final paint = Paint()..color = inside ? activeColor : mutedColor;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, midY - h / 2, barWidth, h),
          const Radius.circular(1.5),
        ),
        paint,
      );
    }

    final startX = startFrac * size.width;
    final endX = endFrac * size.width;
    if (fadeFrac > 0) {
      final fadePx = math.min(
        fadeFrac * size.width,
        math.max(0.0, (endX - startX) * 0.25),
      );
      if (fadePx > 1) {
        final fadePaint = Paint()..color = fadeOverlayColor;
        canvas.drawRect(Rect.fromLTWH(startX, 0, fadePx, size.height), fadePaint);
        canvas.drawRect(
          Rect.fromLTWH(endX - fadePx, 0, fadePx, size.height),
          fadePaint,
        );
      }
    }

    final handlePaint = Paint()
      ..color = activeColor
      ..strokeWidth = 2;
    canvas.drawLine(Offset(startX, 0), Offset(startX, size.height), handlePaint);
    canvas.drawLine(Offset(endX, 0), Offset(endX, size.height), handlePaint);
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) =>
      old.startFrac != startFrac ||
      old.endFrac != endFrac ||
      old.fadeFrac != fadeFrac ||
      old.bars != bars;
}
