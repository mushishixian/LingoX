import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/models/card_srs.dart';

/// Button haptics for the card review screen.
///
/// Android plays predefined vibrator effects through the 'lingox/haptics'
/// channel (MainActivity.kt) and falls back to [HapticFeedback] if that
/// channel is unavailable. iOS uses [HapticFeedback] only. Calls are
/// fire-and-forget and never throw.
class Haptics {
  Haptics._();

  static const MethodChannel _channel = MethodChannel('lingox/haptics');

  /// Test hook: receives the logical pattern name each time one is played.
  @visibleForTesting
  static void Function(String pattern)? onPlay;

  /// Whether button haptics exist on [p] (Android and iOS, never web).
  static bool supportedOn(TargetPlatform p) {
    if (kIsWeb) return false;
    return p == TargetPlatform.android || p == TargetPlatform.iOS;
  }

  /// Feedback for an answer button: again is strongest, easy the lightest.
  static Future<void> answer(CardRating rating, {bool enabled = true}) =>
      _play(patternFor(rating), enabled);

  /// Feedback when the answer is revealed.
  static Future<void> reveal({bool enabled = true}) =>
      _play('tick', enabled);

  /// Feedback for a generic tap.
  static Future<void> tap({bool enabled = true}) => _play('click', enabled);

  @visibleForTesting
  static String patternFor(CardRating r) => switch (r) {
        CardRating.again => 'buzz',
        CardRating.hard => 'thud',
        CardRating.good => 'click',
        CardRating.easy => 'happy',
      };

  static Future<void> _play(String pattern, bool enabled) async {
    if (!enabled || !supportedOn(defaultTargetPlatform)) return;
    onPlay?.call(pattern);
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          await _channel.invokeMethod<void>('play', {'pattern': pattern});
          return;
        } catch (_) {
          // No native channel (or it failed): use the generic path below.
        }
      }
      final Future<void> feedback = switch (pattern) {
        'tick' => HapticFeedback.lightImpact(),
        'buzz' => HapticFeedback.errorNotification(),
        'thud' => HapticFeedback.warningNotification(),
        'happy' => HapticFeedback.successNotification(),
        _ => HapticFeedback.selectionClick(),
      };
      await feedback;
    } catch (_) {
      // Haptics are best-effort; never surface an error to the review UI.
    }
  }
}
