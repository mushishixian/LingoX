import 'package:flutter/material.dart' show Colors;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/platform/window_controls.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/features/ai_chat/ai_chat_page.dart';
import 'package:lingox/features/cards/cards_page.dart';
import 'package:lingox/features/settings/settings_page.dart';
import 'package:lingox/features/translation/translation_page.dart';
import 'package:lingox/features/vocab/vocab_page.dart';

class _NavItem {
  final String label;
  final IconData icon;

  const _NavItem({required this.label, required this.icon});
}

const _navItems = [
  _NavItem(label: 'AI对话', icon: FIcons.botMessageSquare),
  _NavItem(label: '翻译练习', icon: FIcons.languages),
  _NavItem(label: '卡片整理', icon: FIcons.bookOpen),
  _NavItem(label: '墨墨背词', icon: FIcons.graduationCap),
  _NavItem(label: '设置', icon: FIcons.settings),
];

class ResponsiveShell extends StatefulWidget {
  final AppController controller;

  const ResponsiveShell({super.key, required this.controller});

  static const double _mobileBreakpoint = 768.0;

  @override
  State<ResponsiveShell> createState() => _ResponsiveShellState();
}

class _ResponsiveShellState extends State<ResponsiveShell> {
  late final List<Widget> _pages;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _pages = [
      AiChatPage(controller: controller),
      TranslationPage(controller: controller),
      CardsPage(controller: controller),
      VocabPage(controller: controller),
      SettingsPage(controller: controller),
    ];
  }

  void _cycleThemeMode() {
    final cur = controller.settings.themeMode;
    final next = switch (cur) {
      'glass' => 'light',
      'light' => 'dark',
      _ => 'glass',
    };
    controller.updateSettings(controller.settings.copyWith(themeMode: next));
  }

  @override
  Widget build(BuildContext context) {
    if (!controller.initialized) {
      return FScaffold(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const FCircularProgress(),
              const SizedBox(height: 12),
              Text('正在初始化本地数据...', style: context.theme.typography.sm),
            ],
          ),
        ),
      );
    }

    final glass = isGlassMode(controller.settings);
    final isLight = !glass &&
        controller.settings.themeMode != 'dark' &&
        (controller.settings.themeMode == 'light' ||
            MediaQuery.platformBrightnessOf(context) == Brightness.light);
    final current = controller.currentTab;
    final body = _AnimatedTabStack(index: current, children: _pages);

    return LayoutBuilder(
      builder: (context, constraints) {
        final phonePreview = controller.phonePreview;
        final isMobile =
            phonePreview || constraints.maxWidth < ResponsiveShell._mobileBreakpoint;

        Widget wrapTitleBar(Widget child) {
          if (!WindowControls.isWindowsDesktop) return child;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WindowsTitleBar(
                glass: glass,
                phonePreview: phonePreview,
                onTogglePhonePreview: () =>
                    controller.setPhonePreview(!phonePreview),
              ),
              Expanded(child: child),
            ],
          );
        }

        final bgColor = glass
            ? const Color(0xFF090B12)
            : (isLight ? kLightCanvas : context.theme.colors.background);

        Widget content = isMobile
            ? _buildMobile(context, current, body, glass: glass)
            : _buildDesktop(context, current, body, glass: glass);

        if (phonePreview) {
          final mq = MediaQuery.of(context);
          content = Center(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: FittedBox(
                fit: BoxFit.contain,
                child: Container(
                  width: 360,
                  height: 800,
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isLight
                          ? const Color(0xFFD1D5DB)
                          : Colors.white.withValues(alpha: 0.16),
                      width: 2,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x22000000),
                        blurRadius: 24,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: MediaQuery(
                    data: mq.copyWith(
                      size: const Size(360, 800),
                      devicePixelRatio: 3.0,
                    ),
                    child: content,
                  ),
                ),
              ),
            ),
          );
        }

        return FScaffold(
          childPad: false,
          scaffoldStyle: FScaffoldStyleDelta.delta(backgroundColor: bgColor),
          child: GlassBackdrop(
            enabled: glass,
            child: wrapTitleBar(content),
          ),
        );
      },
    );
  }

  Widget _buildMobile(
    BuildContext context,
    int current,
    Widget body, {
    required bool glass,
  }) {
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: GlassSurface(
              glass: glass,
              radius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  _buildLogoBadge(),
                  const SizedBox(width: 10),
                  Text(
                    _navItems[current].label,
                    style: context.theme.typography.md.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  _buildMaiMemoStatusDot(context, glass: glass, compact: true),
                  const SizedBox(width: 8),
                  FButton.icon(
                    size: FButtonSizeVariant.xs,
                    variant: FButtonVariant.ghost,
                    onPress: _cycleThemeMode,
                    child: Icon(
                      glass ? FIcons.sparkles : FIcons.sun,
                      size: 14,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: body),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: GlassSurface(
              glass: glass,
              radius: 18,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Builder(
                builder: (context) {
                  final colors = context.theme.colors;
                  final isDark = glass || colors.brightness == Brightness.dark;
                  final activeColor = isDark
                      ? const Color(0xFF60A5FA)
                      : const Color(0xFF2563EB);
                  final inactiveColor = isDark
                      ? Colors.white.withValues(alpha: 0.6)
                      : const Color(0xFF6B7280);
                  final activeBg = isDark
                      ? const Color(0xFF3B82F6).withValues(alpha: 0.22)
                      : const Color(0xFFEEF4FF);

                  return Row(
                    children: [
                      for (var i = 0; i < _navItems.length; i++)
                        Expanded(
                          child: GestureDetector(
                            onTap: () => controller.setTab(i),
                            behavior: HitTestBehavior.opaque,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: current == i
                                      ? activeBg
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  _navItems[i].icon,
                                  size: 21,
                                  color: current == i
                                      ? activeColor
                                      : inactiveColor,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktop(
    BuildContext context,
    int current,
    Widget body, {
    required bool glass,
  }) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final isDark = glass || colors.brightness == Brightness.dark;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : kLightBorder;
    final mutedText = isDark
        ? Colors.white.withValues(alpha: 0.48)
        : const Color(0xFF6B7280);

    final sidebarContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              _buildLogoBadge(),
              const SizedBox(width: 10),
              Text(
                'LingoX',
                style: typography.xl.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _buildMaiMemoStatusDot(context, glass: glass),
        ),
        const SizedBox(height: 14),
        Container(height: 1, color: dividerColor),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Text(
            '学习空间',
            style: typography.xs.copyWith(
              fontWeight: FontWeight.w600,
              color: mutedText,
              letterSpacing: 0.6,
            ),
          ),
        ),
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _NavTile(
              icon: _navItems[i].icon,
              label: _navItems[i].label,
              selected: current == i,
              isDark: isDark,
              onTap: () => controller.setTab(i),
            ),
          ),
        const Spacer(),
        Container(height: 1, color: dividerColor),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _NavTile(
                icon: _navItems[4].icon,
                label: _navItems[4].label,
                selected: current == 4,
                isDark: isDark,
                onTap: () => controller.setTab(4),
              ),
            ),
            const SizedBox(width: 6),
            FButton.icon(
              size: FButtonSizeVariant.sm,
              variant: FButtonVariant.ghost,
              onPress: _cycleThemeMode,
              child: Icon(
                glass
                    ? FIcons.sparkles
                    : (isDark ? FIcons.moon : FIcons.sun),
                size: 16,
                color: mutedText,
              ),
            ),
          ],
        ),
      ],
    );

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: glass ? const EdgeInsets.all(12) : EdgeInsets.zero,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 236,
            child: GlassSurface(
              glass: glass,
              elevated: false,
              blur: 22,
              radius: glass ? 16 : 0,
              tint: glass
                  ? null
                  : (isDark ? colors.background : kLightSidebar),
              border: glass
                  ? null
                  : Border(
                      right: BorderSide(
                        color: isDark ? colors.border : kLightBorder,
                      ),
                    ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
              child: sidebarContent,
            ),
          ),
          SizedBox(width: glass ? 12 : 0),
          Expanded(
            child: GlassSurface(
              glass: glass,
              elevated: false,
              blur: 20,
              radius: glass ? 16 : 0,
              tint: glass ? const Color(0x8810131E) : Colors.transparent,
              border: glass
                  ? null
                  : const Border.fromBorderSide(BorderSide.none),
              child: body,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogoBadge() {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF7C3AED), Color(0xFF3B82F6)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C3AED).withValues(alpha: 0.45),
            blurRadius: 10,
          ),
        ],
      ),
      child: const Icon(FIcons.sparkles, size: 15, color: Colors.white),
    );
  }

  Widget _buildMaiMemoStatusDot(
    BuildContext context, {
    required bool glass,
    bool compact = false,
  }) {
    final isDark = glass || controller.settings.themeMode == 'dark';
    final connected = controller.settings.maimemoToken.trim().isNotEmpty;
    final dotColor =
        connected ? const Color(0xFF22C55E) : const Color(0xFFF59E0B);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: dotColor,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: dotColor.withValues(alpha: 0.7),
                blurRadius: 6,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            compact
                ? (connected ? 'MaiMemo' : '未连墨墨')
                : (connected ? 'MaiMemo Connected' : 'MaiMemo 未配置'),
            overflow: TextOverflow.ellipsis,
            style: context.theme.typography.xs.copyWith(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.72)
                  : context.theme.colors.mutedForeground,
            ),
          ),
        ),
      ],
    );
  }
}

class _NavTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _NavTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
    final activeText = isDark ? Colors.white : const Color(0xFF1D4ED8);
    final inactiveText = isDark
        ? Colors.white.withValues(alpha: 0.76)
        : const Color(0xFF4B5563);
    final inactiveIcon = isDark
        ? Colors.white.withValues(alpha: 0.65)
        : const Color(0xFF6B7280);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? (isDark
                    ? const Color(0xFF3B82F6).withValues(alpha: 0.20)
                    : const Color(0xFFEEF4FF))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: isDark && selected
                ? Border.all(color: accent.withValues(alpha: 0.32))
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 18,
                decoration: BoxDecoration(
                  color: selected ? accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: isDark && selected
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.6),
                            blurRadius: 8,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                icon,
                size: 18,
                color: selected ? activeText : inactiveIcon,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? activeText : inactiveText,
                    letterSpacing: 0.15,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimatedTabStack extends StatefulWidget {
  final int index;
  final List<Widget> children;

  const _AnimatedTabStack({
    required this.index,
    required this.children,
  });

  @override
  State<_AnimatedTabStack> createState() => _AnimatedTabStackState();
}

class _AnimatedTabStackState extends State<_AnimatedTabStack>
    with SingleTickerProviderStateMixin {
  static const _zeroOffset = AlwaysStoppedAnimation<Offset>(Offset.zero);
  static const _fullOpacity = AlwaysStoppedAnimation<double>(1.0);

  late final AnimationController _controller;
  late final CurvedAnimation _curved;
  late final Animation<double> _fadeOut;
  late final Animation<Offset> _slideIn;
  late final Animation<Offset> _slideOut;
  late int _currentIndex;
  int? _previousIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.index;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
      value: 1.0,
    );
    _curved = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    _fadeOut = Tween<double>(begin: 1.0, end: 0.0).animate(_curved);
    _slideIn = Tween<Offset>(
      begin: const Offset(0, 0.016),
      end: Offset.zero,
    ).animate(_curved);
    _slideOut = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(0, -0.010),
    ).animate(_curved);
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _previousIndex = null);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _AnimatedTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != _currentIndex) {
      _previousIndex = _currentIndex;
      _currentIndex = widget.index;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          Builder(
            builder: (_) {
              final isCurrent = i == _currentIndex;
              final isPrevious = i == _previousIndex;
              final isVisible = isCurrent || isPrevious;
              return Offstage(
                offstage: !isVisible,
                child: TickerMode(
                  enabled: isVisible,
                  child: IgnorePointer(
                    ignoring: !isCurrent,
                    child: FadeTransition(
                      opacity: isCurrent
                          ? (_previousIndex == null ? _fullOpacity : _curved)
                          : (isPrevious ? _fadeOut : _fullOpacity),
                      child: SlideTransition(
                        position: isCurrent
                            ? (_previousIndex == null ? _zeroOffset : _slideIn)
                            : (isPrevious ? _slideOut : _zeroOffset),
                        child: RepaintBoundary(child: widget.children[i]),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
