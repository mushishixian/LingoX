import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Built-in global chat style. Used while the user has not set their own
/// (`AppSettings.chatGlobalPrompt` is stored empty until it is edited).
const String kDefaultChatGlobalPrompt =
    'Talk like a real person texting a friend, not like an assistant. '
    'Vary the length of each reply from turn to turn, the way people really '
    'text: often just a word or a quick reaction ("What?", "No way!", '
    '"Haha, true."), often one short sentence, sometimes a few sentences, '
    'sometimes two or three separate short messages in a row. Never fall into '
    'a fixed pattern, and don\'t copy the length of your earlier replies. '
    'Use contractions and casual phrasing. Ask something back only when it '
    'feels natural. Don\'t lecture, don\'t make lists, don\'t overuse emoji, '
    'and never say you are an AI unless asked.';

/// The global style to send: the user's text, or the built-in default.
String effectiveChatGlobalPrompt(String stored) {
  final trimmed = stored.trim();
  return trimmed.isEmpty ? kDefaultChatGlobalPrompt : trimmed;
}

/// The shape one chat reply should take, picked per turn so that replies vary.
enum ChatReplyShape { reaction, oneSentence, fewSentences, multiMessage }

/// Picks a shape: reaction 25 %, one sentence 40 %, a few sentences 15 %,
/// several messages 20 %.
ChatReplyShape pickChatReplyShape(Random random) {
  final roll = random.nextDouble();
  if (roll < 0.25) return ChatReplyShape.reaction;
  if (roll < 0.65) return ChatReplyShape.oneSentence;
  if (roll < 0.80) return ChatReplyShape.fewSentences;
  return ChatReplyShape.multiMessage;
}

/// The instruction for [shape], added to the system prompt for this turn.
String chatReplyShapeInstruction(ChatReplyShape shape) => switch (shape) {
      ChatReplyShape.reaction =>
        'This reply: a quick reaction of one to five words, e.g. "What?", '
            '"No way!" or "Ha, nice." — unless the user asked something that '
            'needs a real answer.',
      ChatReplyShape.oneSentence => 'This reply: one short sentence.',
      ChatReplyShape.fewSentences =>
        'This reply: two or three sentences in one message.',
      ChatReplyShape.multiMessage =>
        'This reply: two or three separate short messages joined with |||.',
    };

/// Token the model puts between consecutive chat messages in one reply.
const String kChatReplySeparator = '|||';

/// Most separate messages one reply is split into.
const int kChatReplyMaxParts = 3;

final RegExp _separatorPattern = RegExp(r'(?:\s*\|\|\|\s*)+');

/// Splits a reply into the separate chat messages it contains. Parts are
/// trimmed and empty parts dropped. More than [kChatReplyMaxParts] parts are
/// merged into the last one.
List<String> splitChatReply(String raw) {
  final parts = [
    for (final piece in raw.split(_separatorPattern))
      if (piece.trim().isNotEmpty) piece.trim(),
  ];
  if (parts.length <= kChatReplyMaxParts) return parts;
  return [
    ...parts.take(kChatReplyMaxParts - 1),
    parts.skip(kChatReplyMaxParts - 1).join(' '),
  ];
}

/// The reply in its canonical stored form: parts joined by [kChatReplySeparator].
String normalizeChatReply(String raw) =>
    splitChatReply(raw).join(kChatReplySeparator);

/// The reply as one plain block of text (parts on their own lines), for
/// translation, word lookup and anything that is not a chat bubble.
String chatReplyPlainText(String stored) => splitChatReply(stored).join('\n');

/// Parts of a reply that is still streaming. A separator still being written
/// at the very end (`|`, `||`, `|||`) is not shown yet.
List<String> liveChatParts(String streamed) =>
    splitChatReply(streamed.replaceFirst(RegExp(r'\|{1,3}$'), ''));

/// Pause before a new part appears, counted from the length of the part
/// before it: 350 ms + 20 ms per character, at most 1.5 s. With reduced motion
/// it is at most 300 ms.
Duration chatTypingPause(String previousPart, {bool reducedMotion = false}) {
  final ms = (350 + 20 * previousPart.runes.length).clamp(0, 1500).toInt();
  return Duration(milliseconds: reducedMotion ? ms.clamp(0, 300).toInt() : ms);
}

/// Decides how many parts of a reply are shown, so separate messages appear
/// one after another with a typing pause in between. The first part shows at
/// once; each later part waits for [chatTypingPause]. Timers only: saving and
/// everything else never wait for it, and dropping the object stops it.
class ChatReplyReveal extends ChangeNotifier {
  List<String> _parts = const [];
  int _visible = 0;
  bool _typing = false;
  Timer? _timer;

  /// Set before a reply starts; reduced motion shortens the pauses.
  bool reducedMotion = false;

  /// Parts shown so far.
  int get visibleCount => _visible;

  /// True while a typing pause runs before the next part.
  bool get typing => _typing;

  /// True while some parts are still hidden.
  bool get hidingParts => _visible < _parts.length;

  /// Forgets the current reply and stops any pause.
  void reset() {
    _timer?.cancel();
    _timer = null;
    _parts = const [];
    _visible = 0;
    _typing = false;
    notifyListeners();
  }

  /// The parts of the reply so far. Growing or changing them later is fine.
  void setParts(List<String> parts) {
    _parts = parts;
    if (_visible > parts.length) _visible = parts.length;
    if (_visible == 0 && parts.isNotEmpty) {
      _visible = 1;
      notifyListeners();
    }
    _schedule();
  }

  void _schedule() {
    if (_timer != null || _visible >= _parts.length) return;
    final pause = chatTypingPause(
      _parts[_visible - 1],
      reducedMotion: reducedMotion,
    );
    _typing = true;
    notifyListeners();
    _timer = Timer(pause, () {
      _timer = null;
      _visible++;
      _typing = false;
      notifyListeners();
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
