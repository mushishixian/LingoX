import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// The frame of a practice module page: header with a back button, a
/// segmented control of tabs, and the body of the selected tab.
class PracticeModuleScaffold<V> extends StatelessWidget {
  const PracticeModuleScaffold({
    super.key,
    required this.title,
    required this.onBack,
    required this.backTooltip,
    this.actions = const [],
    required this.segments,
    required this.value,
    required this.onChanged,
    required this.body,
    this.maxWidth = 720,
  });

  final String title;

  /// When set, the header shows a back button that calls it.
  final VoidCallback? onBack;
  final String backTooltip;
  final List<Widget> actions;
  final List<LxSegment<V>> segments;
  final V value;
  final ValueChanged<V> onChanged;
  final double maxWidth;

  final Widget body;

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxPageHeader(
          title: title,
          actions: actions,
          leading: onBack == null
              ? null
              : LxIconAction(
                  icon: FIcons.arrowLeft,
                  tooltip: backTooltip,
                  onPress: onBack,
                ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, LxSpace.sm),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: LxSegmented<V>(
                expand: true,
                value: value,
                onChanged: onChanged,
                segments: segments,
              ),
            ),
          ),
        ),
        Expanded(child: body),
      ],
    );
  }
}
