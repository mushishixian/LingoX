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
///
/// The selection is reported to [LxSelectionTracker], so the 划词翻译 hotkey
/// can capture text selected inside LingoX itself.
class LxSelectable extends StatefulWidget {
  final Widget child;

  const LxSelectable({super.key, required this.child});

  @override
  State<LxSelectable> createState() => _LxSelectableState();
}

class _LxSelectableState extends State<LxSelectable> {
  @override
  void dispose() {
    LxSelectionTracker._release(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    onSelectionChanged: (content) =>
        LxSelectionTracker._update(this, content?.plainText),
    child: widget.child,
  );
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

/// The text currently selected inside LingoX: the selection of the focused
/// text field, else the latest non-empty [LxSelectable] selection.
class LxSelectionTracker {
  LxSelectionTracker._();

  static Object? _owner;
  static String _text = '';

  /// The selected text in an [LxSelectable], or '' when there is none.
  static String get selectableText => _text;

  static void _update(Object owner, String? text) {
    final value = text ?? '';
    if (value.trim().isNotEmpty) {
      _owner = owner;
      _text = value;
    } else if (identical(_owner, owner)) {
      _owner = null;
      _text = '';
    }
  }

  static void _release(Object owner) => _update(owner, null);

  /// The selected text of the focused text field, or '' when none is focused
  /// or its selection is collapsed.
  static String focusedFieldSelection() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return '';
    final state =
        context is StatefulElement && context.state is EditableTextState
        ? context.state as EditableTextState
        : context.findAncestorStateOfType<EditableTextState>();
    if (state == null) return '';
    final value = state.textEditingValue;
    final selection = value.selection;
    if (!selection.isValid || selection.isCollapsed) return '';
    return selection.textInside(value.text);
  }

  /// What the 划词翻译 hotkey captures when LingoX itself is in front.
  static String currentSelection() {
    final field = focusedFieldSelection();
    return field.trim().isNotEmpty ? field : _text;
  }

  @visibleForTesting
  static void resetForTesting() {
    _owner = null;
    _text = '';
  }
}
