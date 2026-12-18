import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/models/ai_word_info.dart';

/// One `show` from native: the text to translate ('' = input mode), the
/// sentence it came from ('' when none), the settings as JSON
/// (`jsonEncode(AppSettings.toJson())`) and the popup mode:
/// 'translate' (划词翻译) or 'query' (AI 查询). Missing mode = 'translate'.
typedef CapturePopupShow = ({
  String text,
  String context,
  String settingsJson,
  String mode,
});

/// Popup engine side of the 划词翻译 window, served by the
/// `lingox/capture_popup` channel (windows/runner, popup window). Runs in the
/// popup's own Flutter engine, so it never touches the repository or the kv
/// store. Off Windows every call is a no-op.
abstract final class CapturePopupChannel {
  static const MethodChannel _channel = MethodChannel('lingox/capture_popup');

  // Single-subscription, so events that arrive before the widget listens are
  // buffered rather than lost.
  static final StreamController<CapturePopupShow> _showsController =
      StreamController<CapturePopupShow>();
  static final StreamController<void> _hiddenController =
      StreamController<void>();
  static bool _attached = false;

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Each time the popup is shown with new text.
  static Stream<CapturePopupShow> get shows => _showsController.stream;

  /// The popup was hidden (any reason).
  static Stream<void> get hidden => _hiddenController.stream;

  /// Installs the native call handler, then tells native the engine is
  /// ready to receive `show`. Call once, after the first listeners are set up.
  static Future<void> attach() async {
    if (!isSupported || _attached) return;
    _attached = true;
    _channel.setMethodCallHandler(_onMethodCall);
    try {
      await _channel.invokeMethod<void>('attach');
    } on PlatformException {
      // Native side not available; nothing to show.
    } on MissingPluginException {
      // Ditto.
    }
  }

  static Future<dynamic> _onMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'show':
        final args = call.arguments as Map<Object?, Object?>;
        if (!_showsController.isClosed) {
          _showsController.add((
            text: args['text'] as String? ?? '',
            context: args['context'] as String? ?? '',
            settingsJson: args['settings'] as String? ?? '{}',
            mode: args['mode'] as String? ?? 'translate',
          ));
        }
      case 'hidden':
        if (!_hiddenController.isClosed) _hiddenController.add(null);
    }
    return null;
  }

  static Future<void> _invoke(String method, [Object? arguments]) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // Ignored: nothing to recover here.
    } on MissingPluginException {
      // Ignored.
    }
  }

  /// The latest `show` has been rendered; native may now move the window on
  /// screen and focus it.
  static Future<void> ready() => _invoke('ready');

  /// Esc or the close button: hide and restore focus to the previous app.
  static Future<void> close() => _invoke('close');

  /// 加入卡片. [draftJson] is the card draft as JSON. Completes when the main
  /// engine has saved the card; throws a [PlatformException] if it failed.
  static Future<void> saveCard(String draftJson) async {
    if (!isSupported) return;
    await _channel.invokeMethod<void>('saveCard', {'draft': draftJson});
  }

  /// The card whose front matches [front], or null (none, or no popup
  /// channel). The record's [id] is null for a card still in the Android
  /// inbox; on Windows it is always set. Errors count as no card.
  static Future<({int? id, String front, String createdAt})?> findCard(
    String front,
  ) async {
    if (!isSupported) return null;
    try {
      final reply = await _channel.invokeMapMethod<Object?, Object?>(
        'findCard',
        {'front': front},
      );
      if (reply == null) return null;
      final cardFront = reply['front'];
      if (cardFront is! String) return null;
      return (
        id: (reply['id'] as num?)?.toInt(),
        front: cardFront,
        createdAt: reply['createdAt'] as String? ?? '',
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The stored AI info for [word] from the main engine, or null (none
  /// stored, or no popup channel). Errors count as none.
  static Future<AiWordInfo?> loadAiInfo(String word) async {
    if (!isSupported) return null;
    try {
      final json = await _channel.invokeMethod<String>('loadAiInfo', {
        'word': word,
      });
      if (json == null || json.isEmpty) return null;
      return AiWordInfo.fromJson(jsonDecode(json) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Saves one AI kind generated in the popup ([info]) via the main engine;
  /// throws a [PlatformException] if it failed, like [saveCard]. [kind] is
  /// encoded inside the relayed JSON (native forwards the string unchanged).
  static Future<void> saveAiInfo(AiWordInfo info, AiInfoKind kind) async {
    if (!isSupported) return;
    await _channel.invokeMethod<void>('saveAiInfo', {
      'info': jsonEncode({...info.toJson(), 'saveKind': kind.name}),
    });
  }

  /// Saves an AI query record ([recordJson] = `jsonEncode(record.toJson())`)
  /// in the main engine and returns its id. Unlike the other calls this one
  /// throws a [PlatformException] when saving fails, so the UI can say so.
  /// Null when the platform has no popup channel.
  static Future<int?> saveQuery(String recordJson) async {
    if (!isSupported) return null;
    return _channel.invokeMethod<int>('saveQuery', {'record': recordJson});
  }

  /// 深入查询: native hides the popup and shows the main window with [text].
  /// With [recordId] the main window shows that saved record instead of
  /// asking again.
  static Future<void> openInQuery(String text, {int? recordId}) => _invoke(
    'openInQuery',
    {'text': text, if (recordId != null) 'recordId': recordId},
  );

  /// While pinned, clicking elsewhere does not hide the popup.
  static Future<void> setPinned(bool pinned) =>
      _invoke('setPinned', {'pinned': pinned});

  /// Starts moving the window, e.g. from a header drag.
  static Future<void> startDrag() => _invoke('startDrag');
}
