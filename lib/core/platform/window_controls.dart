import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Colors;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/glass.dart';

class WindowControls {
  static const MethodChannel _channel = MethodChannel('lingox/window');

  static bool get isWindowsDesktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static Future<void> startDrag() async {
    if (!isWindowsDesktop) return;
    try {
      await _channel.invokeMethod<void>('startDrag');
    } catch (_) {}
  }

  static Future<void> minimize() async {
    if (!isWindowsDesktop) return;
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<bool> toggleMaximize() async {
    if (!isWindowsDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>('toggleMaximize');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> close() async {
    if (!isWindowsDesktop) return;
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }

  static Future<bool> isMaximized() async {
    if (!isWindowsDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isMaximized');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setSize(int width, int height) async {
    if (!isWindowsDesktop) return;
    try {
      await _channel.invokeMethod<void>('setSize', {
        'width': width,
        'height': height,
      });
    } catch (_) {}
  }
}

class WindowsTitleBar extends StatefulWidget {
  final bool glass;
  final bool phonePreview;
  final VoidCallback? onTogglePhonePreview;

  const WindowsTitleBar({
    super.key,
    required this.glass,
    this.phonePreview = false,
    this.onTogglePhonePreview,
  });

  @override
  State<WindowsTitleBar> createState() => _WindowsTitleBarState();
}

class _WindowsTitleBarState extends State<WindowsTitleBar> {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    _refreshMaximized();
  }

  Future<void> _refreshMaximized() async {
    final max = await WindowControls.isMaximized();
    if (mounted && max != _maximized) {
      setState(() => _maximized = max);
    }
  }

  Future<void> _handleToggleMaximize() async {
    final max = await WindowControls.toggleMaximize();
    if (mounted) {
      setState(() => _maximized = max);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final isDark = widget.glass || colors.brightness == Brightness.dark;

    final bgColor = widget.glass
        ? Colors.transparent
        : (isDark ? colors.background : kLightCard);
    final borderColor = widget.glass
        ? Colors.white.withValues(alpha: 0.08)
        : (isDark ? colors.border : kLightBorder);
    final iconColor = isDark
        ? Colors.white.withValues(alpha: 0.78)
        : const Color(0xFF4B5563);
    final hoverBg = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFF3F4F6);
    final inPhone = widget.phonePreview || MediaQuery.sizeOf(context).width < 768.0;

    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(bottom: BorderSide(color: borderColor)),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => WindowControls.startDrag(),
              onDoubleTap: _handleToggleMaximize,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.phonePreview ? 'LingoX · 1080×2400' : 'LingoX',
                    style: typography.xs.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.mutedForeground,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FButton(
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              variant: widget.phonePreview
                  ? FButtonVariant.secondary
                  : FButtonVariant.ghost,
              prefix: Icon(
                FIcons.arrowLeftRight,
                size: 12,
                color: colors.mutedForeground,
              ),
              onPress: () async {
                final nextPhone = !widget.phonePreview;
                widget.onTogglePhonePreview?.call();
                if (nextPhone) {
                  await WindowControls.setSize(400, 860);
                } else {
                  await WindowControls.setSize(1200, 800);
                }
                await _refreshMaximized();
              },
              child: Text(
                inPhone ? '桌面比例' : '手机 1080×2400',
                style: typography.xs.copyWith(color: colors.mutedForeground),
              ),
            ),
          ),
          _WinCaptionButton(
            hoverBg: hoverBg,
            onTap: WindowControls.minimize,
            child: Container(
              width: 10,
              height: 1.4,
              color: iconColor,
            ),
          ),
          _WinCaptionButton(
            hoverBg: hoverBg,
            onTap: _handleToggleMaximize,
            child: _maximized
                ? Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 2,
                        top: -2,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            border: Border.all(color: iconColor, width: 1.2),
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                      ),
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: widget.glass ? const Color(0xFF090B12) : bgColor,
                          border: Border.all(color: iconColor, width: 1.2),
                          borderRadius: BorderRadius.circular(1.5),
                        ),
                      ),
                    ],
                  )
                : Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      border: Border.all(color: iconColor, width: 1.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
          ),
          _WinCaptionButton(
            hoverBg: const Color(0xFFE81123),
            hoverIconColor: Colors.white,
            onTap: WindowControls.close,
            builder: (hovered) => Icon(
              FIcons.x,
              size: 14,
              color: hovered ? Colors.white : iconColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _WinCaptionButton extends StatefulWidget {
  final Color hoverBg;
  final Color? hoverIconColor;
  final VoidCallback onTap;
  final Widget? child;
  final Widget Function(bool hovered)? builder;

  const _WinCaptionButton({
    required this.hoverBg,
    required this.onTap,
    this.hoverIconColor,
    this.child,
    this.builder,
  });

  @override
  State<_WinCaptionButton> createState() => _WinCaptionButtonState();
}

class _WinCaptionButtonState extends State<_WinCaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          width: 44,
          height: 36,
          color: _hovered ? widget.hoverBg : Colors.transparent,
          alignment: Alignment.center,
          child: widget.builder != null
              ? widget.builder!(_hovered)
              : widget.child,
        ),
      ),
    );
  }
}
