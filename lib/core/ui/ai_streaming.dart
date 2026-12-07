import 'package:flutter/widgets.dart';

/// A blinking caret shown at the end of text that is still streaming. It is
/// the only animation a streaming surface adds; it is removed when the stream
/// ends.
class AiStreamingCaret extends StatefulWidget {
  const AiStreamingCaret({
    super.key,
    required this.color,
    this.height = 16,
    this.width = 2,
  });

  final Color color;
  final double height;
  final double width;

  @override
  State<AiStreamingCaret> createState() => _AiStreamingCaretState();
}

class _AiStreamingCaretState extends State<AiStreamingCaret>
    with SingleTickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _blink,
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }
}
