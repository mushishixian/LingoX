import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// User-facing hint for a [TtsAvailability] problem, or null when speech works.
String? ttsAvailabilityHint(TtsAvailability availability) {
  switch (availability) {
    case TtsAvailability.ok:
      return null;
    case TtsAvailability.missingLanguageData:
      return '请在系统设置 → 文字转语音 中安装英语语音数据';
    case TtsAvailability.noEngine:
      return '设备上没有可用的语音引擎';
    case TtsAvailability.unsupported:
      return '当前平台不支持朗读';
  }
}

/// Compact speaker button. Tapping it reads [text] aloud through
/// [TtsService.instance]; tapping again while it speaks stops it. While this
/// id is speaking, the icon pulses. Renders nothing for empty text.
class LxSpeakButton extends StatelessWidget {
  final String text;
  final String? id;
  final String? language;
  final double size;
  final String tooltip;
  final bool matchToolbar;

  /// Light icon/background for dark (accent-filled) surfaces, where the
  /// usual muted-on-soft colours would disappear.
  final bool lightIcon;

  const LxSpeakButton({
    super.key,
    required this.text,
    this.id,
    this.language,
    this.size = 16,
    this.tooltip = '朗读',
    this.matchToolbar = false,
    this.lightIcon = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!TtsService.isPureEnglish(text)) return const SizedBox.shrink();
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final key = id ?? text;
    final boxSize = compact ? 40.0 : (matchToolbar ? 34.0 : 28.0);
    final iconSize = matchToolbar ? (compact ? 20.0 : 18.0) : size;

    return ValueListenableBuilder<String?>(
      valueListenable: TtsService.instance.speaking,
      builder: (context, speakingId, _) {
        final active = speakingId == key;
        final fg = lightIcon
            ? lx.onAccent.withAlpha(active ? 255 : 190)
            : (active ? lx.accent : lx.textMuted);
        final bg = active
            ? (lightIcon ? lx.onAccent.withAlpha(64) : lx.accentSoft)
            : lx.accentSoft.withAlpha(0);

        Widget button = Semantics(
          button: true,
          label: tooltip,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _onTap(context),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: boxSize,
                height: boxSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(LxRadius.md),
                ),
                child: _SpeakingPulse(
                  icon: FIcons.volume2,
                  size: iconSize,
                  color: fg,
                  animate: active,
                ),
              ),
            ),
          ),
        );
        if (!compact) {
          button = FTooltip(
            tipBuilder: (context, controller) => Text(tooltip),
            child: button,
          );
        }
        return button;
      },
    );
  }

  Future<void> _onTap(BuildContext context) async {
    final tts = TtsService.instance;
    final result = await tts.speak(text, id: id, language: language);
    if (result != TtsResult.unavailable) return;
    if (!context.mounted) return;
    if (context.findAncestorStateOfType<FToasterState>() == null) return;
    final hint = ttsAvailabilityHint(await tts.availability());
    if (!context.mounted) return;
    showFToast(
      context: context,
      title: const Text('无法朗读'),
      description: hint == null ? null : Text(hint),
    );
  }
}

/// A [LxSpeakButton] for a slot one text line high (see [lineHeight]): the
/// button is centred on that line and overflows it, so the surrounding text
/// layout does not grow. Use it in a Row/Wrap with `crossAxisAlignment:
/// center` next to the text it reads.
class LxSpeakInline extends StatelessWidget {
  final String text;
  final String? id;
  final String? language;
  final double size;
  final double lineHeight;
  final String tooltip;

  const LxSpeakInline({
    super.key,
    required this.text,
    this.id,
    this.language,
    this.size = 14,
    required this.lineHeight,
    this.tooltip = '朗读',
  });

  @override
  Widget build(BuildContext context) {
    if (!TtsService.isPureEnglish(text)) return const SizedBox.shrink();
    final box = LxScope.of(context).compact ? 40.0 : 28.0;
    return SizedBox(
      width: box,
      height: lineHeight,
      child: OverflowBox(
        minWidth: box,
        maxWidth: box,
        minHeight: box,
        maxHeight: box,
        child: LxSpeakButton(
          text: text,
          id: id,
          language: language,
          size: size,
          tooltip: tooltip,
        ),
      ),
    );
  }
}

/// Volume icon that pulses (opacity and scale) while [animate] is true.
class _SpeakingPulse extends StatefulWidget {
  final IconData icon;
  final double size;
  final Color color;
  final bool animate;

  const _SpeakingPulse({
    required this.icon,
    required this.size,
    required this.color,
    required this.animate,
  });

  @override
  State<_SpeakingPulse> createState() => _SpeakingPulseState();
}

class _SpeakingPulseState extends State<_SpeakingPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _SpeakingPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.animate) {
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(widget.icon, size: widget.size, color: widget.color);
    if (!widget.animate) return icon;
    return AnimatedBuilder(
      animation: _controller,
      child: icon,
      builder: (context, child) {
        final t = _controller.value;
        return Opacity(
          opacity: 0.45 + 0.55 * t,
          child: Transform.scale(scale: 0.9 + 0.15 * t, child: child),
        );
      },
    );
  }
}
