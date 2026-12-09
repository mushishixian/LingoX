import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/tokens.dart';

/// A browse row that slides left to reveal 掌握 / 收藏 actions on its right.
///
/// [open] is controlled by the parent (only one row open at a time); drags
/// report the desired state through [onOpenChanged]. A right-click
/// ([onSecondaryTap]) toggles the row, the desktop equivalent of the swipe.
class PracticeSwipeRow extends StatefulWidget {
  const PracticeSwipeRow({
    super.key,
    required this.open,
    required this.onOpenChanged,
    required this.mastered,
    required this.starred,
    required this.onMaster,
    required this.onStar,
    required this.child,
  });

  final bool open;
  final ValueChanged<bool> onOpenChanged;

  /// Whether the item is manually marked mastered (掌握 / 取消掌握).
  final bool mastered;

  /// Whether the item is starred (收藏 / 取消收藏).
  final bool starred;

  final VoidCallback onMaster;
  final VoidCallback onStar;
  final Widget child;

  @override
  State<PracticeSwipeRow> createState() => _PracticeSwipeRowState();
}

class _PracticeSwipeRowState extends State<PracticeSwipeRow>
    with SingleTickerProviderStateMixin {
  /// Two 72px actions.
  static const double _actionsWidth = 144;

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      lowerBound: -_actionsWidth,
      upperBound: 0,
      value: widget.open ? -_actionsWidth : 0,
    );
  }

  @override
  void didUpdateWidget(PracticeSwipeRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open != widget.open) _animateTo(widget.open);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The controller value is the horizontal offset: 0 = closed,
  /// -144 = open.
  double get _offset => _controller.value;

  void _animateTo(bool open) {
    _controller.animateTo(
      open ? -_actionsWidth : 0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  void _onDragStart(DragStartDetails _) {
    _controller.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final next = (_offset + details.delta.dx).clamp(-_actionsWidth, 0.0);
    _controller.value = next;
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final shouldOpen = velocity > 300
        ? false
        : _offset < -_actionsWidth * 0.4 || velocity < -300;
    _animateTo(shouldOpen);
    if (shouldOpen != widget.open) widget.onOpenChanged(shouldOpen);
  }

  Widget _action({
    required Color background,
    required Color foreground,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Container(
      width: 72,
      color: background,
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: foreground),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(fontSize: 12, color: foreground)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return GestureDetector(
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: () => _animateTo(widget.open),
      onSecondaryTap: () => widget.onOpenChanged(!widget.open),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(LxRadius.lg),
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final offset = _offset;
            return Stack(
              children: [
                if (offset != 0)
                  Positioned.fill(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _action(
                          background: lx.successSoft,
                          foreground: lx.success,
                          icon: FIcons.circleCheck,
                          label: widget.mastered ? '取消掌握' : '掌握',
                          onTap: widget.onMaster,
                        ),
                        _action(
                          background: lx.warningSoft,
                          foreground: lx.warning,
                          icon: FIcons.star,
                          label: widget.starred ? '取消收藏' : '收藏',
                          onTap: widget.onStar,
                        ),
                      ],
                    ),
                  ),
                Transform.translate(
                  offset: Offset(offset, 0),
                  child: GestureDetector(
                    onTap: widget.open
                        ? () => widget.onOpenChanged(false)
                        : null,
                    behavior: HitTestBehavior.opaque,
                    child: AbsorbPointer(
                      absorbing: widget.open,
                      child: widget.child,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
