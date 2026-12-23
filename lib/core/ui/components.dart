import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Layout-mode scope inserted by the shell. `compact` = phone layout.
class LxScope extends InheritedWidget {
  final bool glass;
  final bool compact;
  final String accent;

  const LxScope({
    super.key,
    required this.glass,
    required this.compact,
    required this.accent,
    required super.child,
  });

  static const _fallback = LxScope(
    glass: false,
    compact: false,
    accent: 'indigo',
    child: SizedBox.shrink(),
  );

  static LxScope of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<LxScope>() ?? _fallback;
  }

  @override
  bool updateShouldNotify(LxScope oldWidget) =>
      glass != oldWidget.glass ||
      compact != oldWidget.compact ||
      accent != oldWidget.accent;
}

TextStyle _text(
  BuildContext context, {
  required double size,
  required Color color,
  FontWeight weight = FontWeight.w400,
  double? height,
  double? letterSpacing,
}) {
  return FTheme.of(context).typography.sm.copyWith(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
  );
}

/// Page title row. Pages render this first; the shell no longer draws a header.
class LxPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? bottom;

  /// Small widget shown inline before [subtitle] (e.g. a status dot).
  final Widget? subtitleLeading;

  const LxPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.leading,
    this.bottom,
    this.subtitleLeading,
  });

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);

    final titleBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _text(
            context,
            size: compact ? 20 : 22,
            color: lx.text,
            weight: FontWeight.w700,
            letterSpacing: compact ? null : -0.2,
          ),
        ),
        if (subtitle != null) ...[
          SizedBox(height: compact ? 2 : 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (subtitleLeading != null) ...[
                subtitleLeading!,
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(
                    context,
                    size: compact ? 12 : 13,
                    color: lx.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    // minHeight (not a fixed height) so a large UI scale grows the header
    // instead of overflowing it.
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: compact ? 56 : 0),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 8)],
          Expanded(child: titleBlock),
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) SizedBox(width: compact ? 4 : 6),
            actions[i],
          ],
        ],
      ),
    );

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        if (bottom != null) ...[SizedBox(height: compact ? 8 : 12), bottom!],
      ],
    );

    return Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(16, 4, 16, 4)
          : const EdgeInsets.fromLTRB(28, 22, 28, 14),
      child: content,
    );
  }
}

/// Square icon button. Ghost by default; `active` tints, `filled` fills.
class LxIconAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPress;
  final bool active;
  final bool filled;
  final String? badge;

  const LxIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPress,
    this.active = false,
    this.filled = false,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final size = compact ? 40.0 : 34.0;

    final Color bg;
    final Color fg;
    if (filled) {
      bg = lx.accentFill;
      fg = lx.onAccent;
    } else if (active) {
      bg = lx.accentSoft;
      fg = lx.accent;
    } else {
      // Transparent accentSoft, so toggling never fades through grey.
      bg = lx.accentSoft.withAlpha(0);
      fg = lx.textMuted;
    }

    final iconBox = SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Icon(icon, size: compact ? 20 : 18, color: fg),
          if (badge != null)
            Positioned(
              top: compact ? 4 : 2,
              right: compact ? 4 : 2,
              child: Container(
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: lx.accentFill,
                  borderRadius: BorderRadius.circular(LxRadius.pill),
                  border: Border.all(color: lx.surface, width: 1.5),
                ),
                child: Text(
                  badge!,
                  style: _text(
                    context,
                    size: 11,
                    color: lx.onAccent,
                    weight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    Widget button = Semantics(
      button: true,
      enabled: onPress != null,
      label: tooltip,
      child: MouseRegion(
        cursor: onPress == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onPress,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(LxRadius.md),
            ),
            child: Opacity(opacity: onPress == null ? 0.4 : 1, child: iconBox),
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
  }
}

/// Rounded card on the surface color with a 1 px border and light shadow.
class LxCard extends StatefulWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final bool muted;

  const LxCard({
    super.key,
    required this.child,
    this.padding,
    this.onTap,
    this.muted = false,
  });

  @override
  State<LxCard> createState() => _LxCardState();
}

class _LxCardState extends State<LxCard> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final padding = widget.padding ?? EdgeInsets.all(compact ? 16 : 20);
    final highlighted = widget.onTap != null && (_hovered || _pressed);

    Widget body;
    if (lx.glass) {
      body = GlassSurface(
        glass: true,
        radius: LxRadius.lg,
        padding: padding,
        child: widget.child,
      );
    } else {
      body = AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: padding,
        decoration: BoxDecoration(
          color: widget.muted
              ? lx.surfaceMuted
              : (highlighted ? lx.surfaceMuted : lx.surface),
          borderRadius: BorderRadius.circular(LxRadius.lg),
          border: Border.all(color: lx.border),
          boxShadow: lx.isDark ? null : lxCardShadow,
        ),
        child: widget.child,
      );
    }

    if (widget.onTap == null) return body;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        behavior: HitTestBehavior.opaque,
        child: body,
      ),
    );
  }
}

/// Press and hover feedback for a tappable button: while the pointer is
/// down the child scales down slightly and [builder] receives
/// `pressed = true` so the button can deepen its colour; a hovering
/// pointer (mouse only) sets `hovered = true` for a milder tint. With
/// reduced motion there is no scale, but the colours still change. A
/// null [onTap] never presses or hovers.
class LxPressable extends StatefulWidget {
  const LxPressable({
    super.key,
    required this.onTap,
    required this.builder,
    this.scaleOnPress = true,
  });

  final VoidCallback? onTap;

  /// Whether a press scales the child down. Rating buttons opt out:
  /// their pressed feedback is colour only.
  final bool scaleOnPress;
  final Widget Function(BuildContext context, bool pressed, bool hovered)
  builder;

  @override
  State<LxPressable> createState() => _LxPressableState();
}

class _LxPressableState extends State<LxPressable> {
  bool _pressed = false;
  bool _hovered = false;

  void _setPressed(bool value) {
    if (mounted && _pressed != value) setState(() => _pressed = value);
  }

  void _setHovered(bool value) {
    if (mounted && _hovered != value) setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => _setHovered(true) : null,
      onExit: enabled
          ? (_) {
              _setHovered(false);
              _setPressed(false);
            }
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: enabled ? () => _setPressed(false) : null,
        child: AnimatedScale(
          scale: _pressed && widget.scaleOnPress && !reduceMotion ? 0.93 : 1,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 80),
          curve: Curves.easeOut,
          child: widget.builder(context, _pressed, _hovered),
        ),
      ),
    );
  }
}

/// Small uppercase-free section heading (13 px, muted).
class LxSectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;

  const LxSectionTitle(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: _text(
                context,
                size: 13,
                color: lx.textMuted,
                weight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// One section of an [LxCenteredSectionList]: the gap above it and its
/// content, as a positional record `(gap, child)`.
typedef LxSection = (double, Widget);

/// Vertically scrolling column of sections, each centered within
/// [maxWidth] and preceded by its gap. Uses `ListView.builder`, so only
/// the sections near the viewport are laid out — a page of many cards
/// does not build all of them on open. Each section is stretched to the
/// column width, matching a stretch-aligned `Column`.
class LxCenteredSectionList extends StatelessWidget {
  /// Horizontal page padding; the bottom padding is [pad] + `LxSpace.lg`.
  final double pad;
  final List<LxSection> sections;
  final double maxWidth;

  const LxCenteredSectionList({
    super.key,
    required this.pad,
    required this.sections,
    this.maxWidth = 720,
  });

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(pad, 4, pad, pad + LxSpace.lg),
      itemCount: sections.length,
      itemBuilder: (context, index) {
        final (gap, child) = sections[index];
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Padding(
              padding: EdgeInsets.only(top: gap),
              child: SizedBox(width: double.infinity, child: child),
            ),
          ),
        );
      },
    );
  }
}

/// Centered placeholder for empty lists.
class LxEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const LxEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: lx.accentSoft,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 28, color: lx.accent),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: _text(
                context,
                size: 16,
                color: lx.text,
                weight: FontWeight.w600,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: _text(
                    context,
                    size: 13,
                    color: lx.textMuted,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 160, maxWidth: 280),
                child: FButton(
                  onPress: onAction!,
                  mainAxisSize: MainAxisSize.min,
                  child: Text(actionLabel!),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Pill filter chip with optional icon and trailing count.
class LxChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final int? count;

  const LxChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
    this.count,
  });

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final height = compact ? 36.0 : 30.0;
    final fg = selected ? lx.onAccent : lx.text;
    final iconColor = selected ? lx.onAccent : lx.textMuted;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 15, color: iconColor),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          maxLines: 1,
          style: _text(
            context,
            size: 13,
            color: fg,
            weight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: 6),
          Text(
            '$count',
            style: _text(
              context,
              size: 12,
              color: selected
                  ? lx.onAccent.withValues(alpha: 0.8)
                  : lx.textSubtle,
              weight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );

    final chip = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      height: height,
      padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 12),
      decoration: BoxDecoration(
        color: selected ? lx.accentFill : lx.surface,
        borderRadius: BorderRadius.circular(LxRadius.pill),
        border: selected ? null : Border.all(color: lx.border),
      ),
      child: content,
    );

    if (onTap == null) return chip;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: chip,
      ),
    );
  }
}

/// Row of chips. Phone: single-line scroll with a right fade. Desktop: wraps.
class LxChipBar extends StatefulWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  const LxChipBar({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<LxChipBar> createState() => _LxChipBarState();
}

class _LxChipBarState extends State<LxChipBar> {
  final ScrollController _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _onScroll() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    if (!compact) {
      return Padding(
        padding: widget.padding,
        child: Wrap(spacing: 8, runSpacing: 8, children: widget.children),
      );
    }

    final row = SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < widget.children.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            widget.children[i],
          ],
        ],
      ),
    );

    // Show the fade only while more content lies to the right.
    final canScrollMore =
        _controller.hasClients &&
        _controller.position.maxScrollExtent > 0 &&
        _controller.offset < _controller.position.maxScrollExtent - 1;

    return Padding(
      padding: widget.padding,
      child: canScrollMore
          ? ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => LinearGradient(
                colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [((rect.width - 16) / rect.width).clamp(0.0, 1.0), 1],
              ).createShader(rect),
              child: row,
            )
          : row,
    );
  }
}

class LxSegment<T> {
  final T value;
  final String label;
  final IconData? icon;

  const LxSegment(this.value, this.label, {this.icon});
}

/// Pill segmented control (the app's tab switcher). The selected pill is ONE
/// shared highlight that slides between segments, so switching never fades
/// two backgrounds through grey. Segment rects are measured after layout;
/// until the first measurement the selected segment paints its own pill.
class LxSegmented<T> extends StatefulWidget {
  final List<LxSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final bool expand;

  const LxSegmented({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.expand = false,
  });

  @override
  State<LxSegmented<T>> createState() => _LxSegmentedState<T>();
}

class _LxSegmentedState<T> extends State<LxSegmented<T>> {
  final GlobalKey _rowKey = GlobalKey();
  List<GlobalKey> _keys = const [];
  Rect? _pill;

  @override
  void initState() {
    super.initState();
    _syncKeys();
  }

  @override
  void didUpdateWidget(covariant LxSegmented<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.segments.length != widget.segments.length) _syncKeys();
  }

  void _syncKeys() {
    _keys = [for (final _ in widget.segments) GlobalKey()];
  }

  int get _selectedIndex =>
      widget.segments.indexWhere((s) => s.value == widget.value);

  /// Measures the selected segment relative to the row after this frame.
  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final index = _selectedIndex;
      final row = _rowKey.currentContext?.findRenderObject() as RenderBox?;
      final box = index < 0 || index >= _keys.length
          ? null
          : _keys[index].currentContext?.findRenderObject() as RenderBox?;
      if (row == null || box == null || !row.hasSize || !box.hasSize) return;
      final topLeft = box.localToGlobal(Offset.zero, ancestor: row);
      final rect = topLeft & box.size;
      if (rect != _pill) setState(() => _pill = rect);
    });
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final selectedBg = lx.glass || lx.isDark
        ? const Color(0x1FFFFFFF)
        : lx.surface;
    final pillDecoration = BoxDecoration(
      color: selectedBg,
      borderRadius: BorderRadius.circular(LxRadius.pill),
      boxShadow: lx.isDark ? null : lxCardShadow,
    );
    final selected = _selectedIndex;
    final pill = _pill;

    final items = [
      for (var i = 0; i < widget.segments.length; i++)
        _LxSegmentItem(
          key: _keys[i],
          label: widget.segments[i].label,
          icon: widget.segments[i].icon,
          selected: i == selected,
          // Before the first measurement there is no sliding pill yet.
          ownPill: pill == null && i == selected ? pillDecoration : null,
          expand: widget.expand,
          onTap: () => widget.onChanged(widget.segments[i].value),
        ),
    ];

    final row = Row(
      key: _rowKey,
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in items)
          if (widget.expand) Expanded(child: item) else item,
      ],
    );

    final track = Container(
      height: compact ? 40 : 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      // Re-measure whenever the layout may have changed (selection, size).
      child: LayoutBuilder(
        builder: (context, constraints) {
          _scheduleMeasure();
          return Stack(
            children: [
              if (pill != null && selected >= 0)
                AnimatedPositioned(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: pill.left,
                  top: pill.top,
                  width: pill.width,
                  height: pill.height,
                  child: DecoratedBox(decoration: pillDecoration),
                ),
              row,
            ],
          );
        },
      ),
    );
    if (widget.expand) return track;
    // Shrink-wrap the track even when the parent passes a tight width.
    return Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      child: track,
    );
  }
}

class _LxSegmentItem extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final BoxDecoration? ownPill;
  final bool expand;
  final VoidCallback onTap;

  const _LxSegmentItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.ownPill,
    required this.expand,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final fg = selected ? lx.text : lx.textMuted;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: ownPill,
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(
                    context,
                    size: 13,
                    color: fg,
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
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

/// One metric in an [LxStatRow].
class LxStatTile extends StatelessWidget {
  /// Soft background of a selected tile: a tint of its own [tone]. Neutral
  /// tiles (no tone) use the muted surface; other tones use the accent tint.
  static Color _selectedTint(LxColors lx, Color? tone) {
    if (tone == null) return lx.surfaceMuted;
    if (tone == lx.success) return lx.successSoft;
    if (tone == lx.warning) return lx.warningSoft;
    if (tone == lx.danger) return lx.dangerSoft;
    return lx.accentSoft;
  }

  final String label;
  final String value;
  final IconData? icon;
  final Color? tone;

  /// Makes the tile tappable (e.g. to filter a list by it).
  final VoidCallback? onTap;

  /// Draws the tile as the active filter.
  final bool selected;

  /// Smaller padding and value text, for a secondary row of tiles.
  final bool dense;

  const LxStatTile({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.tone,
    this.onTap,
    this.selected = false,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 8,
        vertical: dense ? 8 : 14,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: tone ?? lx.accent),
            const SizedBox(height: 6),
          ],
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _text(
              context,
              size: dense ? 16 : 20,
              color: tone ?? lx.text,
              weight: FontWeight.w700,
            ),
          ),
          SizedBox(height: dense ? 0 : 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _text(context, size: 12, color: lx.textMuted),
          ),
        ],
      ),
    );
    if (onTap == null && !selected) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ColoredBox(
        color: selected
            ? _selectedTint(lx, tone)
            : _selectedTint(lx, tone).withValues(alpha: 0),
        child: content,
      ),
    );
  }
}

/// Equal-width stat tiles in one card, separated by 1 px dividers.
class LxStatRow extends StatelessWidget {
  final List<LxStatTile> tiles;

  const LxStatRow({super.key, required this.tiles});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final children = <Widget>[];
    for (var i = 0; i < tiles.length; i++) {
      if (i > 0) {
        children.add(Container(width: 1, color: lx.border));
      }
      children.add(Expanded(child: tiles[i]));
    }
    return GlassSurface(
      glass: lx.glass,
      radius: LxRadius.lg,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// Bottom sheet on phone, centered dialog panel on desktop. Re-provides the
/// caller's FTheme and LxScope because overlay routes sit outside the shell.
Future<T?> showLxSheet<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
  bool scrollable = true,
  List<Widget> headerActions = const [],
}) {
  final theme = FTheme.of(context);
  final scope = LxScope.of(context);

  Widget wrap(Widget child) => FTheme(
    data: theme,
    child: LxScope(
      glass: scope.glass,
      compact: scope.compact,
      accent: scope.accent,
      child: child,
    ),
  );

  if (scope.compact) {
    return showFSheet<T>(
      context: context,
      side: FLayout.btt,
      mainAxisMaxRatio: 0.85,
      builder: (ctx) => wrap(
        _LxSheetFrame(
          title: title,
          builder: builder,
          compact: true,
          scrollable: scrollable,
          headerActions: headerActions,
        ),
      ),
    );
  }

  return showFDialog<T>(
    context: context,
    builder: (ctx, style, animation) => wrap(
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: _LxSheetFrame(
            title: title,
            builder: builder,
            compact: false,
            scrollable: scrollable,
            headerActions: headerActions,
          ),
        ),
      ),
    ),
  );
}

class _LxSheetFrame extends StatelessWidget {
  final String title;
  final WidgetBuilder builder;
  final bool compact;
  final bool scrollable;
  final List<Widget> headerActions;

  const _LxSheetFrame({
    required this.title,
    required this.builder,
    required this.compact,
    this.scrollable = true,
    this.headerActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final maxHeight =
        MediaQuery.sizeOf(context).height * (compact ? 0.85 : 0.8);
    final radius = compact
        ? const BorderRadius.vertical(top: Radius.circular(LxRadius.xl))
        : BorderRadius.circular(LxRadius.lg);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: lx.glass ? const Color(0xEE141826) : lx.surface,
          borderRadius: radius,
          border: Border.all(color: lx.border),
          boxShadow: lx.isDark ? null : lxCardShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (compact)
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: lx.borderStrong,
                      borderRadius: BorderRadius.circular(LxRadius.pill),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, compact ? 4 : 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: _text(
                        context,
                        size: 17,
                        color: lx.text,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (final action in headerActions) action,
                  LxIconAction(
                    icon: FIcons.x,
                    tooltip: '关闭',
                    onPress: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: scrollable
                  ? SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(20, 4, 20, 16 + bottomInset),
                      child: RepaintBoundary(child: Builder(builder: builder)),
                    )
                  : Padding(
                      padding: EdgeInsets.fromLTRB(20, 4, 20, 16 + bottomInset),
                      child: RepaintBoundary(child: Builder(builder: builder)),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
