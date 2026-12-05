// SelectionArea only exists in the material library.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show SelectionArea;
import 'package:flutter/widgets.dart';

/// Makes the text inside [child] selectable and copyable: drag with the mouse
/// or long-press on touch, then Ctrl/Cmd+C or the right-click / toolbar menu.
///
/// Wrap content (a card body, a chat message, a result), not tappable rows:
/// a long-press on a selectable text starts a selection. Buttons inside it
/// should be wrapped in [LxNoSelect], so their labels show the click cursor
/// and are left out of the selection.
class LxSelectable extends StatelessWidget {
  final Widget child;

  const LxSelectable({super.key, required this.child});

  @override
  Widget build(BuildContext context) => SelectionArea(child: child);
}

/// Excludes [child] (action rows, buttons, tags) from an enclosing
/// [LxSelectable].
class LxNoSelect extends StatelessWidget {
  final Widget child;

  const LxNoSelect({super.key, required this.child});

  @override
  Widget build(BuildContext context) =>
      SelectionContainer.disabled(child: child);
}
