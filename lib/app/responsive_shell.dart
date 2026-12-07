import 'dart:math' as math;

import 'package:flutter/material.dart' show Colors;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/platform/window_controls.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/update/update_sheet.dart';
import 'package:lingox/features/ai_chat/ai_chat_page.dart';
import 'package:lingox/features/ai_query/ai_query_page.dart';
import 'package:lingox/features/cards/cards_page.dart';
import 'package:lingox/features/practice/english_practice_page.dart';
import 'package:lingox/features/settings/settings_page.dart';
import 'package:lingox/features/review/review_page.dart';

enum _NavIconMotion { bot, cap, search, book, clock, gear }

class _NavItem {
  final String label;
  final String shortLabel;
  final IconData icon;
  final _NavIconMotion motion;

  const _NavItem({
    required this.label,
    required this.shortLabel,
    required this.icon,
    required this.motion,
  });
}

const _navItems = [
  _NavItem(
    label: 'AI对话',
    shortLabel: '对话',
    icon: FIcons.botMessageSquare,
    motion: _NavIconMotion.bot,
  ),
  _NavItem(
    label: '英语练习',
    shortLabel: '练习',
    icon: FIcons.graduationCap,
    motion: _NavIconMotion.cap,
  ),
  _NavItem(
    label: 'AI查询',
    shortLabel: '查询',
    icon: FIcons.textSearch,
    motion: _NavIconMotion.search,
  ),
  _NavItem(
    label: '卡片整理',
    shortLabel: '卡片',
    icon: FIcons.bookOpen,
    motion: _NavIconMotion.book,
  ),
  _NavItem(
    label: '卡片复习',
    shortLabel: '复习',
    icon: FIcons.calendarClock,
    motion: _NavIconMotion.clock,
  ),
  _NavItem(
    label: '设置',
    shortLabel: '设置',
    icon: FIcons.settings,
    motion: _NavIconMotion.gear,
  ),
];

class ResponsiveShell extends StatefulWidget {
  final AppController controller;

  const ResponsiveShell({super.key, required this.controller});

  static const double mobileBreakpoint = 768.0;

  @override
  State<ResponsiveShell> createState() => _ResponsiveShellState();
}

class _ResponsiveShellState extends State<ResponsiveShell>
    with SingleTickerProviderStateMixin {
  late final List<Widget> _pages;

  /// Only one sidebar tile may be hovered at a time. A notifier lets each tile
  /// rebuild itself on hover, instead of rebuilding the whole shell (theme +
  /// every page) via setState on every pointer enter/exit.
  final ValueNotifier<int?> _hoveredNavIndex = ValueNotifier<int?>(null);

  /// Measured by the desktop sidebar to place its shared selection highlight.
  final List<GlobalKey> _navTileKeys =
      List.generate(_navItems.length, (_) => GlobalKey());

  /// Drives the minimalist full-screen theme switch overlay: fades in a solid
  /// cover with a centered icon, switches the theme while fully covered so the
  /// underlying rebuild is hidden, then smoothly fades out.
  late final AnimationController _themeWash =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 560),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() {
            _themeWashColor = null;
            _themeWashIcon = null;
          });
        }
      });
  Color? _themeWashColor;
  Color _themeWashFg = const Color(0xFF111827);
  IconData? _themeWashIcon;
  String? _pendingThemeMode;

  AppController get controller => widget.controller;

  /// Context below the shell's LxScope (the sheet needs it for layout
  /// and theme). Set on each build.
  BuildContext? _lxContext;

  @override
  void initState() {
    super.initState();
    _themeWash.addListener(_onThemeWashTick);
    controller.update.addListener(_onUpdateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showStorageWarning());
    _pages = [
      AiChatPage(controller: controller),
      EnglishPracticePage(controller: controller),
      AiQueryPage(controller: controller),
      CardsPage(controller: controller),
      ReviewPage(controller: controller),
      SettingsPage(controller: controller),
    ];
  }

  void _cycleThemeMode() {
    final cur = _pendingThemeMode ?? controller.settings.themeMode;
    final next = (cur == 'dark' || cur == 'glass') ? 'light' : 'dark';

    if (MediaQuery.disableAnimationsOf(context)) {
      controller.updateSettings(controller.settings.copyWith(themeMode: next));
      return;
    }

    final (bg, fg, icon) = next == 'light'
        ? (const Color(0xFFF6F7FB), const Color(0xFF111827), FIcons.sun)
        : (const Color(0xFF0D0F16), const Color(0xFFF3F4F8), FIcons.moon);

    _pendingThemeMode = next;
    setState(() {
      _themeWashColor = bg;
      _themeWashFg = fg;
      _themeWashIcon = icon;
    });
    _themeWash.forward(from: 0.0);
  }

  void _onThemeWashTick() {
    final pending = _pendingThemeMode;
    // Switch the theme only after the cover is 100% opaque, leaving ~260 ms
    // of solid cover while FTheme and the pages finish rebuilding underneath.
    if (pending != null && _themeWash.value >= 0.24) {
      _pendingThemeMode = null;
      controller.updateSettings(
        controller.settings.copyWith(themeMode: pending),
      );
    }
  }

  /// Shows the one-time warning when the local data could not move to SQLite.
  void _showStorageWarning() {
    final lxContext = _lxContext;
    if (lxContext == null || !mounted) return;
    final warning = controller.takeStorageWarning();
    if (warning == null) return;
    showFToast(
      context: lxContext,
      title: Text(warning),
      duration: const Duration(seconds: 10),
    );
  }

  /// Shows the startup update prompt (a toast with a 查看 action) once per
  /// newer manifest found by the automatic check.
  void _onUpdateChanged() {
    final prompt = controller.update.pendingPrompt;
    final lxContext = _lxContext;
    if (prompt == null || lxContext == null || !mounted) return;
    controller.update.consumePrompt();
    showFToast(
      context: lxContext,
      title: Text('发现新版本 v${prompt.version}'),
      description: const Text('LingoX 有可用更新'),
      duration: const Duration(seconds: 10),
      suffixBuilder: (toastContext, entry) => FButton(
        size: FButtonSizeVariant.sm,
        mainAxisSize: MainAxisSize.min,
        variant: FButtonVariant.ghost,
        onPress: () {
          entry.dismiss();
          final ctx = _lxContext;
          if (ctx != null && mounted) {
            showUpdateSheet(ctx, controller.update, prompt);
          }
        },
        child: const Text('查看'),
      ),
    );
  }

  @override
  void dispose() {
    _themeWash.removeListener(_onThemeWashTick);
    _themeWash.dispose();
    controller.update.removeListener(_onUpdateChanged);
    _hoveredNavIndex.dispose();
    super.dispose();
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
            phonePreview || constraints.maxWidth < ResponsiveShell.mobileBreakpoint;

        // Theme and scope are provided here (not in app.dart) because the
        // touch/desktop choice depends on the layout width.
        final shell = FTheme(
          data: buildLingoTheme(settings, platformBrightness, touch: isMobile),
          child: LxScope(
            glass: glass,
            compact: isMobile,
            accent: settings.themeColor,
            child: Builder(
              builder: (context) {
                _lxContext = context;
                return _buildFrame(
                  context,
                  isMobile: isMobile,
                  phonePreview: phonePreview,
                );
              },
            ),
          ),
        );

        final washColor = _themeWashColor;
        final washIcon = _themeWashIcon;
        if (washColor == null || washIcon == null) return shell;

        return Stack(
          fit: StackFit.expand,
          children: [
            shell,
            Positioned.fill(
              child: IgnorePointer(
                child: _ThemeSwitchOverlay(
                  animation: _themeWash,
                  background: washColor,
                  foreground: _themeWashFg,
                  icon: washIcon,
                ),
              ),
            ),
          ],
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

    // Android back gesture/button: step back inside the page or to the last
    // tab first; leave the app only when there is nowhere to go back to.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (!controller.handleBack()) SystemNavigator.pop();
      },
      child: FScaffold(
        childPad: false,
        scaffoldStyle: FScaffoldStyleDelta.delta(backgroundColor: bgColor),
        child: GlassBackdrop(
          enabled: glass,
          child: wrapTitleBar(content),
        ),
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
    final themeIcon = lx.isDark ? FIcons.moon : FIcons.sun;

    final sidebarContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
          child: Row(
            children: [
              _buildLogoBadge(lx),
              const SizedBox(width: 10),
              Text(
                'LingoX',
                style: context.theme.typography.lg.copyWith(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.35,
                  color: lx.text,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _sidebarSectionLabel(context, lx, '学习'),
        const SizedBox(height: 6),
        for (var i = 0; i < LxTabs.cards; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: _DesktopNavTile(
              key: _navTileKeys[i],
              icon: _navItems[i].icon,
              motion: _navItems[i].motion,
              label: _navItems[i].label,
              selected: current == i,
              navIndex: i,
              hoveredNav: _hoveredNavIndex,
              onTap: () => controller.setTab(i),
            ),
          ),
        const SizedBox(height: 14),
        _sidebarSectionLabel(context, lx, '记忆'),
        const SizedBox(height: 6),
        for (var i = LxTabs.cards; i < LxTabs.settings; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: _DesktopNavTile(
              key: _navTileKeys[i],
              icon: _navItems[i].icon,
              motion: _navItems[i].motion,
              label: _navItems[i].label,
              selected: current == i,
              navIndex: i,
              hoveredNav: _hoveredNavIndex,
              onTap: () => controller.setTab(i),
            ),
          ),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            children: [
              Expanded(child: _buildMaiMemoStatusIcon(context, lx)),
              const SizedBox(width: 6),
              Expanded(child: _buildSyncStatusIcon(context, lx)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(height: 1, color: lx.border.withValues(alpha: 0.65)),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _DesktopNavTile(
                key: _navTileKeys[LxTabs.settings],
                icon: _navItems[LxTabs.settings].icon,
                motion: _navItems[LxTabs.settings].motion,
                label: _navItems[LxTabs.settings].label,
                selected: current == LxTabs.settings,
                navIndex: LxTabs.settings,
                hoveredNav: _hoveredNavIndex,
                onTap: () => controller.setTab(LxTabs.settings),
              ),
            ),
            const SizedBox(width: 6),
            _SidebarThemeButton(
              icon: themeIcon,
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
            width: 216,
            child: GlassSurface(
              glass: glass,
              elevated: false,
              blur: 22,
              radius: glass ? LxRadius.lg : 0,
              tint: glass ? null : lx.surface,
              border: glass
                  ? null
                  : Border(
                      right: BorderSide(
                        color: lx.border.withValues(alpha: 0.75),
                      ),
                    ),
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
              child: _DesktopNavHighlight(
                selected: current,
                tileKeys: _navTileKeys,
                hoveredNav: _hoveredNavIndex,
                child: sidebarContent,
              ),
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

  Widget _sidebarSectionLabel(
    BuildContext context,
    LxColors lx,
    String title,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Text(
        title,
        style: context.theme.typography.xs.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
          color: lx.textSubtle,
        ),
      ),
    );
  }

  Widget _buildLogoBadge(LxColors lx) {
    return Container(
      width: 30,
      height: 30,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: lx.border.withValues(alpha: 0.7)),
      ),
      child: Image.asset(
        'assets/brand/lingox_logo.png',
        filterQuality: FilterQuality.medium,
      ),
    );
  }

  /// Compact status pill with a subtle glowing dot and short label.
  /// The full status text lives in the tooltip.
  Widget _statusIconTile(
    BuildContext context,
    LxColors lx, {
    required String label,
    required Color statusColor,
    required String tooltip,
    VoidCallback? onTap,
  }) {
    final tile = Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: lx.surfaceMuted.withValues(alpha: lx.isDark ? 0.8 : 0.75),
        borderRadius: BorderRadius.circular(LxRadius.sm),
        border: Border.all(color: lx.border.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: statusColor,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: statusColor.withValues(alpha: 0.35),
                  blurRadius: 4,
                  spreadRadius: 0.5,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.theme.typography.xs.copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: lx.textMuted,
              ),
            ),
          ),
        ],
      ),
    );

    Widget child = Semantics(label: tooltip, child: tile);
    if (onTap != null) {
      child = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: child,
        ),
      );
    }
    return FTooltip(
      tipBuilder: (context, controller) => Text(tooltip),
      child: child,
    );
  }

  Widget _buildMaiMemoStatusIcon(BuildContext context, LxColors lx) {
    final connected = controller.settings.maimemoToken.trim().isNotEmpty;
    return _statusIconTile(
      context,
      lx,
      label: '墨墨',
      statusColor: connected ? lx.success : lx.warning,
      tooltip: connected ? '墨墨 API 已配置' : '墨墨 API 未配置',
      onTap: () => controller.setTab(LxTabs.settings),
    );
  }

  Widget _buildSyncStatusIcon(BuildContext context, LxColors lx) {
    final loggedIn = controller.isPbLoggedIn;
    final syncing = controller.isSyncing;
    final hasError = controller.lastSyncError != null &&
        controller.lastSyncError!.isNotEmpty;
    final Color statusColor;
    final String tooltip;
    if (syncing) {
      statusColor = lx.accent;
      tooltip = '云同步中...';
    } else if (hasError) {
      statusColor = lx.danger;
      tooltip = '云同步异常';
    } else if (loggedIn) {
      statusColor = lx.success;
      tooltip = '云同步已就绪（点击立即同步）';
    } else {
      statusColor = lx.warning;
      tooltip = '云同步未登录';
    }

    return _statusIconTile(
      context,
      lx,
      label: syncing ? '同步中' : '云同步',
      statusColor: statusColor,
      tooltip: tooltip,
      onTap: () {
        if (loggedIn) {
          if (!syncing) controller.syncNow();
        } else {
          controller.setTab(LxTabs.settings);
        }
      },
    );
  }
}

/// Nav animation timing. Reduced motion collapses every duration to zero so
/// the state change simply lands.
Duration _navDuration(BuildContext context, int ms) =>
    MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Duration(milliseconds: ms);

TextStyle _mobileLabelStyle(
  BuildContext context, {
  bool selected = false,
  Color? color,
}) {
  return context.theme.typography.xs.copyWith(
    fontSize: 11.5,
    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
    color: color,
  );
}

/// One selection highlight that travels between nav items and "fits" the new
/// one: its leading edge (in the direction of travel) gets there first, its
/// trailing edge follows, so the highlight stretches and then contracts onto
/// the target. Must be a direct child of a Stack.
///
/// [vertical] stretches top/bottom (desktop list); otherwise left/right
/// (phone bar). The other axis interpolates with a plain curve.
class _NavHighlight extends StatefulWidget {
  /// Index the [rect] belongs to. A change of this value animates; a change
  /// of [rect] alone (resize, collapse, first measurement) snaps.
  final int? selected;
  final Rect? rect;
  final bool vertical;
  final Duration duration;
  final Widget child;

  const _NavHighlight({
    required this.selected,
    required this.rect,
    required this.vertical,
    required this.duration,
    required this.child,
  });

  @override
  State<_NavHighlight> createState() => _NavHighlightState();
}

class _NavHighlightState extends State<_NavHighlight>
    with SingleTickerProviderStateMixin {
  static const _leadingCurve = Interval(0.0, 0.7, curve: Curves.easeOutCubic);
  static const _trailingCurve =
      Interval(0.25, 1.0, curve: Curves.easeOutCubic);

  late final AnimationController _controller =
      AnimationController(vsync: this, value: 1.0);
  Rect? _from;
  Rect? _to;

  @override
  void initState() {
    super.initState();
    _from = _to = widget.rect;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _NavHighlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = widget.rect;
    if (target == _to) return;

    // Start from wherever the highlight is right now, so a tap that lands
    // mid-flight does not jump.
    final current = _rectAt(_controller.value);
    final animate = target != null &&
        current != null &&
        widget.selected != oldWidget.selected &&
        !MediaQuery.disableAnimationsOf(context);

    if (animate) {
      _from = current;
      _to = target;
      _controller.duration = widget.duration;
      _controller.forward(from: 0);
    } else {
      _controller.stop();
      if (_controller.value != 1.0) _controller.value = 1.0;
      _from = _to = target;
    }
  }

  Rect? _rectAt(double t) {
    final from = _from;
    final to = _to;
    if (from == null || to == null) return to;
    if (t >= 1.0) return to;

    final plain = Curves.easeOutCubic.transform(t);
    final leading = _leadingCurve.transform(t);
    final trailing = _trailingCurve.transform(t);

    if (widget.vertical) {
      final down = to.center.dy >= from.center.dy;
      final top = _lerp(from.top, to.top, down ? trailing : leading);
      final bottom = _lerp(from.bottom, to.bottom, down ? leading : trailing);
      return Rect.fromLTRB(
        _lerp(from.left, to.left, plain),
        top,
        _lerp(from.right, to.right, plain),
        bottom,
      );
    }

    final right = to.center.dx >= from.center.dx;
    final left = _lerp(from.left, to.left, right ? trailing : leading);
    final rightEdge = _lerp(from.right, to.right, right ? leading : trailing);
    return Rect.fromLTRB(
      left,
      _lerp(from.top, to.top, plain),
      rightEdge,
      _lerp(from.bottom, to.bottom, plain),
    );
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  Widget build(BuildContext context) {
    if (_to == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final rect = _rectAt(_controller.value)!;
        return Positioned.fromRect(
          rect: rect,
          child: IgnorePointer(child: widget.child),
        );
      },
    );
  }
}

/// Desktop sidebar: paints the nav backgrounds behind the tiles. The selected
/// tile gets the accent highlight; hover gets ONE shared rect ([_DesktopNavHover])
/// that slides between tiles. Tile rects come from GlobalKeys measured after
/// layout, so nothing is drawn until the first measurement (no jump from 0,0).
class _DesktopNavHighlight extends StatefulWidget {
  final int selected;
  final List<GlobalKey> tileKeys;
  final ValueNotifier<int?> hoveredNav;
  final Widget child;

  const _DesktopNavHighlight({
    required this.selected,
    required this.tileKeys,
    required this.hoveredNav,
    required this.child,
  });

  @override
  State<_DesktopNavHighlight> createState() => _DesktopNavHighlightState();
}

class _DesktopNavHighlightState extends State<_DesktopNavHighlight> {
  /// Rect of the tile at [_rectIndex], relative to this widget's box.
  Rect? _rect;
  int? _rectIndex;

  /// Hovered tile index, mirrored from [_DesktopNavHighlight.hoveredNav].
  int? _hovered;

  /// Rect the hover layer shows: the hovered tile's rect, or null when nothing
  /// is hovered, the hovered tile is selected, or it is not measured yet.
  Rect? _hoverTarget;

  @override
  void initState() {
    super.initState();
    _hovered = widget.hoveredNav.value;
    widget.hoveredNav.addListener(_onHoverChanged);
  }

  @override
  void didUpdateWidget(covariant _DesktopNavHighlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hoveredNav != widget.hoveredNav) {
      oldWidget.hoveredNav.removeListener(_onHoverChanged);
      widget.hoveredNav.addListener(_onHoverChanged);
      _hovered = widget.hoveredNav.value;
    }
  }

  @override
  void dispose() {
    widget.hoveredNav.removeListener(_onHoverChanged);
    super.dispose();
  }

  void _onHoverChanged() {
    _hovered = widget.hoveredNav.value;
    _updateHoverTarget();
  }

  @override
  Widget build(BuildContext context) {
    // Re-measure after every build (selection, resize, collapse). setState
    // only runs in the measure helpers when a rect really changed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measure();
      _updateHoverTarget();
    });

    final lx = LxColors.of(context);
    return Stack(
      children: [
        _DesktopNavHover(rect: _hoverTarget),
        _NavHighlight(
          selected: _rectIndex,
          rect: _rect,
          vertical: true,
          duration: _navDuration(context, 340),
          child: DecoratedBox(
            key: const ValueKey('desktop-nav-highlight'),
            decoration: BoxDecoration(
              color: lx.accentSoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: lx.accent.withValues(alpha: lx.isDark ? 0.22 : 0.14),
              ),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Container(
                  key: const ValueKey('desktop-nav-indicator'),
                  width: 3,
                  height: 16,
                  decoration: BoxDecoration(
                    color: lx.accent,
                    borderRadius: BorderRadius.circular(LxRadius.pill),
                  ),
                ),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }

  void _measure() {
    if (!mounted) return;
    final rect = _tileRectInHost(widget.selected);
    if (rect == null) return;
    if (rect == _rect && widget.selected == _rectIndex) return;
    setState(() {
      _rect = rect;
      _rectIndex = widget.selected;
    });
  }

  void _updateHoverTarget() {
    if (!mounted) return;
    final index = _hovered;
    final rect = index == null || index == widget.selected
        ? null
        : _tileRectInHost(index);
    if (rect == _hoverTarget) return;
    setState(() => _hoverTarget = rect);
  }

  /// Rect of the tile at [index] relative to this widget's box, or null before
  /// its first layout.
  Rect? _tileRectInHost(int index) {
    final tileBox = widget.tileKeys[index].currentContext?.findRenderObject()
        as RenderBox?;
    final hostBox = context.findRenderObject() as RenderBox?;
    if (tileBox == null ||
        hostBox == null ||
        !tileBox.hasSize ||
        !hostBox.hasSize) {
      return null;
    }
    return tileBox.localToGlobal(Offset.zero, ancestor: hostBox) &
        tileBox.size;
  }
}

/// The single hover background of the desktop sidebar. [rect] null hides it.
///
/// - none -> tile: fades in (100 ms) at the tile's rect.
/// - tile A -> tile B: slides from A to B (140 ms), staying opaque.
/// - tile -> none: fades out in place (120 ms).
/// Reduced motion snaps. Must be a direct child of a Stack.
class _DesktopNavHover extends StatefulWidget {
  final Rect? rect;

  const _DesktopNavHover({required this.rect});

  @override
  State<_DesktopNavHover> createState() => _DesktopNavHoverState();
}

class _DesktopNavHoverState extends State<_DesktopNavHover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, value: 1.0);

  // Start and end values of the current transition; [_controller] runs 0 -> 1.
  late Rect _fromRect;
  late Rect _toRect;
  late double _fromOpacity;
  late double _toOpacity;

  @override
  void initState() {
    super.initState();
    _fromRect = _toRect = widget.rect ?? Rect.zero;
    _fromOpacity = _toOpacity = widget.rect == null ? 0.0 : 1.0;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Rect get _rect => Rect.lerp(
        _fromRect,
        _toRect,
        Curves.easeOutCubic.transform(_controller.value),
      )!;

  double get _opacity => _fromOpacity +
      (_toOpacity - _fromOpacity) *
          Curves.easeOutCubic.transform(_controller.value);

  @override
  void didUpdateWidget(covariant _DesktopNavHover oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = widget.rect;
    final reduce = MediaQuery.disableAnimationsOf(context);
    // Freeze the in-flight state so a new transition starts from it.
    final currentRect = _rect;
    final currentOpacity = _opacity;

    if (target == null) {
      if (_toOpacity == 0) return; // already hidden or fading out
      _fromRect = currentRect;
      _fromOpacity = currentOpacity;
      _toOpacity = 0;
      _start(reduce, 120);
      return;
    }

    if (target == _toRect && _toOpacity == 1) return; // already there

    // Visible enough to slide from its current spot; otherwise appear at the
    // new tile and fade in.
    final visible = _toOpacity == 1 && currentOpacity > 0.5;
    _fromRect = visible ? currentRect : target;
    _toRect = target;
    _fromOpacity = currentOpacity;
    _toOpacity = 1;
    _start(reduce, visible ? 140 : 100);
  }

  void _start(bool reduce, int ms) {
    if (reduce) {
      _controller.value = 1.0;
      return;
    }
    _controller.duration = Duration(milliseconds: ms);
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Positioned.fromRect(
        rect: _rect,
        child: IgnorePointer(
          child: Opacity(
            key: const ValueKey('desktop-nav-hover'),
            opacity: _opacity.clamp(0.0, 1.0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: lx.surfaceMuted.withValues(alpha: lx.isDark ? 0.9 : 0.8),
                borderRadius: BorderRadius.circular(10),
              ),
            ),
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

  static const double _rowHeight = 60;
  static const double _pillWidth = 48;
  static const double _pillHeight = 30;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    // Each item is a centred column of [pill, 2 px gap, label], so the shared
    // pill's top is the top of that column.
    final columnHeight =
        _pillHeight + 2 + _measureLabelHeight(context);
    final pillTop = (_rowHeight - columnHeight) / 2;

    return GlassSurface(
      glass: lx.glass,
      radius: 22,
      blur: 22,
      padding: const EdgeInsets.all(6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final itemWidth = constraints.maxWidth / _navItems.length;
          return Stack(
            children: [
              // One selection pill shared by all items; it stretches over to
              // the new item and contracts onto it.
              _NavHighlight(
                selected: current,
                rect: Rect.fromLTWH(
                  itemWidth * (current + 0.5) - _pillWidth / 2,
                  pillTop,
                  _pillWidth,
                  _pillHeight,
                ),
                vertical: false,
                duration: _navDuration(context, 320),
                child: DecoratedBox(
                  key: const ValueKey('mobile-nav-pill'),
                  decoration: BoxDecoration(
                    color: lx.accentSoft,
                    borderRadius: BorderRadius.circular(LxRadius.pill),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < _navItems.length; i++)
                    Expanded(
                      child: _MobileNavItem(
                        icon: _navItems[i].icon,
                        motion: _navItems[i].motion,
                        label: _navItems[i].shortLabel,
                        selected: current == i,
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  double _measureLabelHeight(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: _navItems[0].shortLabel,
        style: _mobileLabelStyle(context),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }
}

class _MobileNavItem extends StatefulWidget {
  final IconData icon;
  final _NavIconMotion motion;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _MobileNavItem({
    required this.icon,
    required this.motion,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_MobileNavItem> createState() => _MobileNavItemState();
}

class _MobileNavItemState extends State<_MobileNavItem>
    with SingleTickerProviderStateMixin {
  /// Drives the one-shot "pop" (scale 1 -> 1.15 -> 1, nudge up 1.5 px and back)
  /// played when this item becomes selected.
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );
  late final Animation<double> _popScale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 1.15)
          .chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 1.15, end: 1.0)
          .chain(CurveTween(curve: Curves.easeInOutCubic)),
      weight: 60,
    ),
  ]).animate(_pop);
  late final Animation<double> _popLift = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: -1.5)
          .chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(begin: -1.5, end: 0.0)
          .chain(CurveTween(curve: Curves.easeInOutCubic)),
      weight: 60,
    ),
  ]).animate(_pop);

  bool _pressed = false;

  @override
  void didUpdateWidget(covariant _MobileNavItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected &&
        !oldWidget.selected &&
        !MediaQuery.disableAnimationsOf(context)) {
      _pop.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final selected = widget.selected;
    final color = selected ? lx.accent : lx.textSubtle;
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 60,
          // Shrinks the item only when a large UI scale would overflow the 60 px slot.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 48,
                  height: 30,
                  child: Center(
                    child: AnimatedScale(
                      scale: _pressed ? 0.9 : 1.0,
                      duration: _navDuration(context, 100),
                      curve: Curves.easeOutCubic,
                      child: TweenAnimationBuilder<Color?>(
                        tween: ColorTween(begin: color, end: color),
                        duration: _navDuration(context, 200),
                        curve: Curves.easeOutCubic,
                        builder: (context, iconColor, _) => AnimatedBuilder(
                          animation: _pop,
                          builder: (context, child) => _applyNavIconMotion(
                            motion: widget.motion,
                            t: _pop.value,
                            child: Transform.translate(
                              offset: Offset(0, _popLift.value),
                              child: Transform.scale(
                                scale: _popScale.value,
                                child: child,
                              ),
                            ),
                          ),
                          child: Icon(widget.icon, size: 22, color: iconColor),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                AnimatedDefaultTextStyle(
                  duration: _navDuration(context, 200),
                  curve: Curves.easeOutCubic,
                  style: _mobileLabelStyle(
                    context,
                    selected: selected,
                    color: color,
                  ),
                  child: Text(widget.label, maxLines: 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Applies a per-icon micro-motion over progress [t] in `0..1`.
Widget _applyNavIconMotion({
  required _NavIconMotion motion,
  required double t,
  required Widget child,
}) {
  if (t <= 0.0 || t >= 1.0) return child;
  final pulse = math.sin(t * math.pi);
  switch (motion) {
    case _NavIconMotion.bot:
      // Friendly bounce + playful head tilt.
      final tilt = math.sin(t * 2 * math.pi) * 0.14;
      return Transform.translate(
        offset: Offset(0, -2.2 * pulse),
        child: Transform.rotate(
          angle: tilt,
          child: Transform.scale(scale: 1.0 + 0.1 * pulse, child: child),
        ),
      );
    case _NavIconMotion.cap:
      // Cheerful cap toss upward with a light rock.
      final rock = -math.sin(t * 2 * math.pi) * 0.18;
      return Transform.translate(
        offset: Offset(0, -2.8 * pulse),
        child: Transform.rotate(
          angle: rock,
          child: Transform.scale(scale: 1.0 + 0.08 * pulse, child: child),
        ),
      );
    case _NavIconMotion.search:
      // Magnifier sweep: slight zoom + circular scan.
      final dx = math.sin(t * 2 * math.pi) * 1.6;
      final dy = -pulse * 1.4;
      final tilt = -math.sin(t * 2 * math.pi) * 0.12;
      return Transform.translate(
        offset: Offset(dx, dy),
        child: Transform.rotate(
          angle: tilt,
          child: Transform.scale(scale: 1.0 + 0.15 * pulse, child: child),
        ),
      );
    case _NavIconMotion.book:
      // Open-book page-flip stretch + gentle tilt.
      final tilt = math.sin(t * 2 * math.pi) * 0.09;
      return Transform.rotate(
        angle: tilt,
        child: Transform.scale(
          scaleX: 1.0 + 0.14 * pulse,
          scaleY: 1.0 - 0.03 * pulse,
          child: child,
        ),
      );
    case _NavIconMotion.clock:
      // Damped alarm-clock ring wiggle.
      final ring = math.sin(t * 4 * math.pi) * (1.0 - t) * 0.24;
      return Transform.translate(
        offset: Offset(0, -1.5 * pulse),
        child: Transform.rotate(angle: ring, child: child),
      );
    case _NavIconMotion.gear:
      // Smooth 90° clockwise gear turn with a subtle overshoot.
      final eased = Curves.easeOutBack.transform(t);
      return Transform.rotate(angle: eased * (math.pi / 2), child: child);
  }
}

/// Minimalist full-screen theme switch overlay: fades in a solid background
/// with a centered rotating icon, holds while the theme rebuilds underneath,
/// then smoothly fades out.
class _ThemeSwitchOverlay extends StatelessWidget {
  final Animation<double> animation;
  final Color background;
  final Color foreground;
  final IconData icon;

  const _ThemeSwitchOverlay({
    required this.animation,
    required this.background,
    required this.foreground,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, child) {
          final v = animation.value;
          final double opacity;
          final double iconScale;
          final double iconTurns;

          if (v < 0.22) {
            final t = Curves.easeOutCubic.transform(v / 0.22);
            opacity = t;
            iconScale = 0.76 + 0.24 * t;
            iconTurns = -0.15 * (1.0 - t);
          } else if (v < 0.68) {
            final t = (v - 0.22) / 0.46;
            opacity = 1.0;
            iconScale = 1.0 + 0.03 * math.sin(t * math.pi);
            iconTurns = 0.0;
          } else {
            final t = Curves.easeInOutCubic.transform((v - 0.68) / 0.32);
            opacity = (1.0 - t).clamp(0.0, 1.0);
            iconScale = 1.0 + 0.08 * t;
            iconTurns = 0.06 * t;
          }

          return Opacity(
            opacity: opacity,
            child: ColoredBox(
              color: background,
              child: Center(
                child: Transform.rotate(
                  angle: iconTurns * 2 * math.pi,
                  child: Transform.scale(scale: iconScale, child: child),
                ),
              ),
            ),
          );
        },
        child: Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: foreground.withValues(alpha: 0.08),
            shape: BoxShape.circle,
            border: Border.all(color: foreground.withValues(alpha: 0.14)),
          ),
          child: Center(child: Icon(icon, size: 24, color: foreground)),
        ),
      ),
    );
  }
}

/// Animated theme switcher button in the desktop sidebar footer.
class _SidebarThemeButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onPress;

  const _SidebarThemeButton({required this.icon, required this.onPress});

  @override
  State<_SidebarThemeButton> createState() => _SidebarThemeButtonState();
}

class _SidebarThemeButtonState extends State<_SidebarThemeButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return FTooltip(
      tipBuilder: (context, controller) => const Text('切换主题'),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPress,
          child: AnimatedContainer(
            duration: _navDuration(context, 150),
            curve: Curves.easeOutCubic,
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: _hovered ? lx.surfaceMuted : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: AnimatedRotation(
                turns: _hovered && !reduced ? 0.08 : 0.0,
                duration: _navDuration(context, 200),
                curve: Curves.easeOutBack,
                child: AnimatedSwitcher(
                  duration: _navDuration(context, 280),
                  switchInCurve: Curves.easeOutBack,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => RotationTransition(
                    turns: Tween<double>(begin: 0.78, end: 1.0)
                        .animate(animation),
                    child: ScaleTransition(
                      scale: animation,
                      child: FadeTransition(opacity: animation, child: child),
                    ),
                  ),
                  child: Icon(
                    widget.icon,
                    key: ValueKey(widget.icon),
                    size: 17,
                    color: _hovered ? lx.text : lx.textMuted,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sidebar navigation row (38 px, radius 10). Hover is owned by the shell so
/// only one tile can be highlighted at a time.
class _DesktopNavTile extends StatefulWidget {
  final IconData icon;
  final _NavIconMotion motion;
  final String label;
  final bool selected;
  final int navIndex;
  final ValueNotifier<int?> hoveredNav;
  final VoidCallback onTap;

  const _DesktopNavTile({
    super.key,
    required this.icon,
    required this.motion,
    required this.label,
    required this.selected,
    required this.navIndex,
    required this.hoveredNav,
    required this.onTap,
  });

  @override
  State<_DesktopNavTile> createState() => _DesktopNavTileState();
}

class _DesktopNavTileState extends State<_DesktopNavTile>
    with SingleTickerProviderStateMixin {
  /// Drives the per-icon micro-motion on hover enter and selection.
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );

  void _triggerMotion() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _motion.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant _DesktopNavTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected) {
      _triggerMotion();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final selected = widget.selected;
    final fg = selected ? lx.accent : lx.textMuted;

    return ValueListenableBuilder<int?>(
      valueListenable: widget.hoveredNav,
      builder: (context, hoveredIndex, _) {
        final hovered = hoveredIndex == widget.navIndex;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            if (widget.hoveredNav.value != widget.navIndex) {
              widget.hoveredNav.value = widget.navIndex;
            }
            _triggerMotion();
          },
          onExit: (_) {
            if (widget.hoveredNav.value == widget.navIndex) {
              widget.hoveredNav.value = null;
            }
          },
          child: GestureDetector(
            onTap: widget.onTap,
            behavior: HitTestBehavior.opaque,
            // Selected and hover backgrounds are painted by _DesktopNavHighlight
            // behind the tiles; a tile paints none of its own.
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  // Hover nudges the icon 2 px to the right, while _motion
                  // plays the icon's bespoke micro-interaction.
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(
                      begin: 0.0,
                      end: hovered ? 2.0 : 0.0,
                    ),
                    duration: _navDuration(context, 150),
                    curve: Curves.easeOutCubic,
                    builder: (context, dx, child) => Transform.translate(
                      offset: Offset(dx, 0),
                      child: child,
                    ),
                    child: AnimatedBuilder(
                      animation: _motion,
                      builder: (context, child) => _applyNavIconMotion(
                        motion: widget.motion,
                        t: _motion.value,
                        child: child!,
                      ),
                      child: TweenAnimationBuilder<Color?>(
                        tween: ColorTween(begin: fg, end: fg),
                        duration: _navDuration(context, 180),
                        curve: Curves.easeOutCubic,
                        builder: (context, iconColor, _) =>
                            Icon(widget.icon, size: 17, color: iconColor),
                      ),
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: AnimatedDefaultTextStyle(
                      duration: _navDuration(context, 180),
                      curve: Curves.easeOutCubic,
                      style: context.theme.typography.sm.copyWith(
                        fontSize: 13.5,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                      ),
                      child: Text(
                        widget.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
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
