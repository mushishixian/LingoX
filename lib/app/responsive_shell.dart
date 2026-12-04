import 'package:flutter/material.dart' show Colors;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/platform/window_controls.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/ai_chat/ai_chat_page.dart';
import 'package:lingox/features/cards/cards_page.dart';
import 'package:lingox/features/settings/settings_page.dart';
import 'package:lingox/features/translation/translation_page.dart';
import 'package:lingox/features/vocab/vocab_page.dart';

class _NavItem {
  final String label;
  final String shortLabel;
  final IconData icon;

  const _NavItem({
    required this.label,
    required this.shortLabel,
    required this.icon,
  });
}

const _navItems = [
  _NavItem(label: 'AI对话', shortLabel: '对话', icon: FIcons.botMessageSquare),
  _NavItem(label: '翻译练习', shortLabel: '翻译', icon: FIcons.languages),
  _NavItem(label: '卡片整理', shortLabel: '卡片', icon: FIcons.bookOpen),
  _NavItem(label: '墨墨背词', shortLabel: '背词', icon: FIcons.graduationCap),
  _NavItem(label: '设置', shortLabel: '设置', icon: FIcons.settings),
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

    final settings = controller.settings;
    final glass = isGlassMode(settings);
    final platformBrightness = MediaQuery.platformBrightnessOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final phonePreview = controller.phonePreview;
        final isMobile =
            phonePreview || constraints.maxWidth < ResponsiveShell._mobileBreakpoint;

        // Theme and scope are provided here (not in app.dart) because the
        // touch/desktop choice depends on the layout width.
        return FTheme(
          data: buildLingoTheme(settings, platformBrightness, touch: isMobile),
          child: LxScope(
            glass: glass,
            compact: isMobile,
            accent: settings.themeColor,
            child: Builder(
              builder: (context) => _buildFrame(
                context,
                isMobile: isMobile,
                phonePreview: phonePreview,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFrame(
    BuildContext context, {
    required bool isMobile,
    required bool phonePreview,
  }) {
    final glass = isGlassMode(controller.settings);
    final lx = LxColors.of(context);
    final current = controller.currentTab;
    final body = _AnimatedTabStack(index: current, children: _pages);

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

    final bgColor = lx.canvas;

    Widget content = isMobile
        ? _buildMobile(context, current, body)
        : _buildDesktop(context, current, body);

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
                  color: lx.isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : lx.borderStrong,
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
  }

  Widget _buildMobile(BuildContext context, int current, Widget body) {
    return SafeArea(
      child: Column(
        children: [
          Expanded(child: body),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: _MobileBottomNav(
              current: current,
              onSelect: controller.setTab,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktop(BuildContext context, int current, Widget body) {
    final glass = isGlassMode(controller.settings);
    final lx = LxColors.of(context);
    final themeIcon = glass
        ? FIcons.sparkles
        : (lx.isDark ? FIcons.moon : FIcons.sun);

    final sidebarContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              _buildLogoBadge(lx),
              const SizedBox(width: 10),
              Text(
                'LingoX',
                style: context.theme.typography.xl.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: lx.text,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _buildMaiMemoStatusPill(context, lx),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _buildSyncStatusPill(context, lx),
        ),
        const SizedBox(height: 20),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: LxSectionTitle('学习空间'),
        ),
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: _DesktopNavTile(
              icon: _navItems[i].icon,
              label: _navItems[i].label,
              selected: current == i,
              onTap: () => controller.setTab(i),
            ),
          ),
        const Spacer(),
        Container(height: 1, color: lx.border),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _DesktopNavTile(
                icon: _navItems[4].icon,
                label: _navItems[4].label,
                selected: current == 4,
                onTap: () => controller.setTab(4),
              ),
            ),
            const SizedBox(width: 6),
            LxIconAction(
              icon: themeIcon,
              tooltip: '切换主题',
              onPress: _cycleThemeMode,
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
            width: 240,
            child: GlassSurface(
              glass: glass,
              elevated: false,
              blur: 22,
              radius: glass ? LxRadius.lg : 0,
              tint: glass ? null : lx.surface,
              border: glass
                  ? null
                  : Border(right: BorderSide(color: lx.border)),
              padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
              child: sidebarContent,
            ),
          ),
          SizedBox(width: glass ? 12 : 0),
          Expanded(
            child: GlassSurface(
              glass: glass,
              elevated: false,
              blur: 20,
              radius: glass ? LxRadius.lg : 0,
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

  Widget _buildLogoBadge(LxColors lx) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: lx.accentFill,
        borderRadius: BorderRadius.circular(LxRadius.sm),
      ),
      child: Icon(FIcons.sparkles, size: 15, color: lx.onAccent),
    );
  }

  Widget _buildMaiMemoStatusPill(BuildContext context, LxColors lx) {
    final connected = controller.settings.maimemoToken.trim().isNotEmpty;
    final dotColor = connected ? lx.success : lx.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              connected ? 'MaiMemo Connected' : 'MaiMemo 未配置',
              overflow: TextOverflow.ellipsis,
              style: context.theme.typography.xs.copyWith(
                fontSize: 12,
                color: lx.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncStatusPill(BuildContext context, LxColors lx) {
    final loggedIn = controller.isPbLoggedIn;
    final syncing = controller.isSyncing;
    final hasError =
        controller.lastSyncError != null && controller.lastSyncError!.isNotEmpty;
    final dotColor = syncing
        ? lx.accent
        : (hasError
              ? lx.danger
              : (loggedIn ? lx.success : lx.warning));
    final label = syncing
        ? '云同步中...'
        : (hasError
              ? '云同步异常'
              : (loggedIn ? '云同步已就绪' : '云同步未登录'));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (loggedIn) {
            if (!syncing) controller.syncNow();
          } else {
            controller.setTab(4);
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: lx.surfaceMuted,
            borderRadius: BorderRadius.circular(LxRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.xs.copyWith(
                    fontSize: 12,
                    color: lx.textMuted,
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

/// Floating bottom navigation for the phone layout.
class _MobileBottomNav extends StatelessWidget {
  final int current;
  final ValueChanged<int> onSelect;

  const _MobileBottomNav({required this.current, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final glass = LxColors.of(context).glass;
    return GlassSurface(
      glass: glass,
      radius: 22,
      blur: 22,
      padding: const EdgeInsets.all(6),
      child: Row(
        children: [
          for (var i = 0; i < _navItems.length; i++)
            Expanded(
              child: _MobileNavItem(
                icon: _navItems[i].icon,
                label: _navItems[i].shortLabel,
                selected: current == i,
                onTap: () => onSelect(i),
              ),
            ),
        ],
      ),
    );
  }
}

class _MobileNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _MobileNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final color = selected ? lx.accent : lx.textSubtle;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 60,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: 52,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? lx.accentSoft : const Color(0x00000000),
                  borderRadius: BorderRadius.circular(LxRadius.pill),
                ),
                child: Icon(icon, size: 22, color: color),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                style: context.theme.typography.xs.copyWith(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sidebar navigation row (40 px, radius md).
class _DesktopNavTile extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DesktopNavTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_DesktopNavTile> createState() => _DesktopNavTileState();
}

class _DesktopNavTileState extends State<_DesktopNavTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final selected = widget.selected;
    final fg = selected ? lx.accent : lx.textMuted;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected
                ? lx.accentSoft
                : (_hovered ? lx.surfaceMuted : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(LxRadius.md),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 18, color: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.label,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.sm.copyWith(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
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
