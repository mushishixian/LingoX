import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One global hotkey: [id] is ours ('selection', 'clipboard', 'input',
/// 'cursor', 'query'), [accelerator] like 'Alt+Q'.
class CaptureHotkey {
  const CaptureHotkey(this.id, this.accelerator);

  final String id;
  final String accelerator;
}

/// Result of [CaptureChannel.captureSelection]. [x]/[y] are physical screen
/// pixels of the mouse cursor at capture time.
class CaptureSelection {
  const CaptureSelection({
    required this.text,
    required this.x,
    required this.y,
    this.method = 'none',
    this.app = '',
    this.title = '',
    this.context = '',
    this.error = '',
  });

  final String text;
  final int x;
  final int y;

  /// Raw surrounding text the word came from (paragraph or OCR line, for a
  /// cursor capture; paragraph around the selection, for a selection
  /// capture); '' when unknown.
  final String context;

  /// Why a cursor capture found nothing: '' | 'ocr-unavailable' | 'busy';
  /// '' for other captures and on success.
  final String error;

  /// How the text was got: 'uia', 'clipboard', 'own', 'ocr' or 'none'.
  final String method;

  /// Source window's app (process exe name without .exe, e.g. 'msedge');
  /// 'LingoX' for LingoX's own windows; '' when unknown or an older native
  /// build that does not send it.
  final String app;

  /// Source window title (for a browser, the page title); '' when unknown.
  final String title;
}

const int _modAlt = 0x1;
const int _modCtrl = 0x2;
const int _modShift = 0x4;
const int _modWin = 0x8;

const int _vkSpace = 0x20;

/// Punctuation keys usable in accelerators, mapped to their Win32 VK codes.
const Map<String, int> _punctuationVk = {
  '`': 0xC0,
  '-': 0xBD,
  '=': 0xBB,
  '[': 0xDB,
  ']': 0xDD,
  ';': 0xBA,
  "'": 0xDE,
  ',': 0xBC,
  '.': 0xBE,
  '/': 0xBF,
  '\\': 0xDC,
};

final RegExp _functionKey = RegExp(r'^f([1-9]|1[0-9]|2[0-4])$');

/// Parses an accelerator such as 'Alt+Q' or 'ctrl + shift + f1' into Win32
/// modifiers and a virtual-key code. Returns null when invalid or empty.
///
/// Exactly one non-modifier key is required. Without any modifier only
/// F-keys are allowed.
({int modifiers, int vk})? parseAccelerator(String text) {
  if (text.trim().isEmpty) return null;
  int modifiers = 0;
  int? vk;
  for (final raw in text.split('+')) {
    final token = raw.trim();
    if (token.isEmpty) return null;
    final lower = token.toLowerCase();
    switch (lower) {
      case 'ctrl':
      case 'control':
        modifiers |= _modCtrl;
      case 'alt':
        modifiers |= _modAlt;
      case 'shift':
        modifiers |= _modShift;
      case 'win':
      case 'meta':
      case 'super':
        modifiers |= _modWin;
      default:
        if (vk != null) return null;
        final keyVk = _keyToVk(lower);
        if (keyVk == null) return null;
        vk = keyVk;
    }
  }
  if (vk == null) return null;
  final isFunctionKey = _functionKey.hasMatch(text.trim().toLowerCase());
  if (modifiers == 0 && !isFunctionKey) return null;
  return (modifiers: modifiers, vk: vk);
}

int? _keyToVk(String lower) {
  if (lower == 'space') return _vkSpace;
  if (lower.length == 1) {
    final c = lower.codeUnitAt(0);
    if (c >= 0x61 && c <= 0x7A) return c - 0x20; // A-Z
    if (c >= 0x30 && c <= 0x39) return c; // 0-9
    return _punctuationVk[lower];
  }
  final fn = _functionKey.firstMatch(lower);
  if (fn != null) return 0x70 + int.parse(fn.group(1)!) - 1; // F1-F24
  return null;
}

/// Builds the canonical accelerator text 'Ctrl+Alt+Shift+Win+Key'.
String formatAccelerator({
  required bool ctrl,
  required bool alt,
  required bool shift,
  required bool win,
  required String key,
}) {
  final parts = <String>[
    if (ctrl) 'Ctrl',
    if (alt) 'Alt',
    if (shift) 'Shift',
    if (win) 'Win',
    key.trim().toLowerCase() == 'space' ? 'Space' : key.trim().toUpperCase(),
  ];
  return parts.join('+');
}

final Map<LogicalKeyboardKey, String> _logicalKeyNames = {
  LogicalKeyboardKey.keyA: 'A',
  LogicalKeyboardKey.keyB: 'B',
  LogicalKeyboardKey.keyC: 'C',
  LogicalKeyboardKey.keyD: 'D',
  LogicalKeyboardKey.keyE: 'E',
  LogicalKeyboardKey.keyF: 'F',
  LogicalKeyboardKey.keyG: 'G',
  LogicalKeyboardKey.keyH: 'H',
  LogicalKeyboardKey.keyI: 'I',
  LogicalKeyboardKey.keyJ: 'J',
  LogicalKeyboardKey.keyK: 'K',
  LogicalKeyboardKey.keyL: 'L',
  LogicalKeyboardKey.keyM: 'M',
  LogicalKeyboardKey.keyN: 'N',
  LogicalKeyboardKey.keyO: 'O',
  LogicalKeyboardKey.keyP: 'P',
  LogicalKeyboardKey.keyQ: 'Q',
  LogicalKeyboardKey.keyR: 'R',
  LogicalKeyboardKey.keyS: 'S',
  LogicalKeyboardKey.keyT: 'T',
  LogicalKeyboardKey.keyU: 'U',
  LogicalKeyboardKey.keyV: 'V',
  LogicalKeyboardKey.keyW: 'W',
  LogicalKeyboardKey.keyX: 'X',
  LogicalKeyboardKey.keyY: 'Y',
  LogicalKeyboardKey.keyZ: 'Z',
  LogicalKeyboardKey.digit0: '0',
  LogicalKeyboardKey.digit1: '1',
  LogicalKeyboardKey.digit2: '2',
  LogicalKeyboardKey.digit3: '3',
  LogicalKeyboardKey.digit4: '4',
  LogicalKeyboardKey.digit5: '5',
  LogicalKeyboardKey.digit6: '6',
  LogicalKeyboardKey.digit7: '7',
  LogicalKeyboardKey.digit8: '8',
  LogicalKeyboardKey.digit9: '9',
  LogicalKeyboardKey.f1: 'F1',
  LogicalKeyboardKey.f2: 'F2',
  LogicalKeyboardKey.f3: 'F3',
  LogicalKeyboardKey.f4: 'F4',
  LogicalKeyboardKey.f5: 'F5',
  LogicalKeyboardKey.f6: 'F6',
  LogicalKeyboardKey.f7: 'F7',
  LogicalKeyboardKey.f8: 'F8',
  LogicalKeyboardKey.f9: 'F9',
  LogicalKeyboardKey.f10: 'F10',
  LogicalKeyboardKey.f11: 'F11',
  LogicalKeyboardKey.f12: 'F12',
  LogicalKeyboardKey.f13: 'F13',
  LogicalKeyboardKey.f14: 'F14',
  LogicalKeyboardKey.f15: 'F15',
  LogicalKeyboardKey.f16: 'F16',
  LogicalKeyboardKey.f17: 'F17',
  LogicalKeyboardKey.f18: 'F18',
  LogicalKeyboardKey.f19: 'F19',
  LogicalKeyboardKey.f20: 'F20',
  LogicalKeyboardKey.f21: 'F21',
  LogicalKeyboardKey.f22: 'F22',
  LogicalKeyboardKey.f23: 'F23',
  LogicalKeyboardKey.f24: 'F24',
  LogicalKeyboardKey.space: 'Space',
  LogicalKeyboardKey.backquote: '`',
  LogicalKeyboardKey.minus: '-',
  LogicalKeyboardKey.equal: '=',
  LogicalKeyboardKey.bracketLeft: '[',
  LogicalKeyboardKey.bracketRight: ']',
  LogicalKeyboardKey.semicolon: ';',
  LogicalKeyboardKey.quote: "'",
  LogicalKeyboardKey.comma: ',',
  LogicalKeyboardKey.period: '.',
  LogicalKeyboardKey.slash: '/',
  LogicalKeyboardKey.backslash: '\\',
};

/// Builds an accelerator from a key press for a "press your shortcut"
/// recorder. Uses [HardwareKeyboard] for modifier state. Returns null while
/// only modifiers are held, for unsupported keys, and for combinations that
/// [parseAccelerator] would reject (e.g. a bare 'Q').
String? acceleratorFromKeyEvent(KeyEvent event) {
  if (event is KeyUpEvent) return null;
  final key = _logicalKeyNames[event.logicalKey];
  if (key == null) return null;
  final keyboard = HardwareKeyboard.instance;
  final accelerator = formatAccelerator(
    ctrl: keyboard.isControlPressed,
    alt: keyboard.isAltPressed,
    shift: keyboard.isShiftPressed,
    win: keyboard.isMetaPressed,
    key: key,
  );
  return parseAccelerator(accelerator) == null ? null : accelerator;
}

/// Display form of an accelerator: 'Alt+Q' -> 'Alt + Q'. Empty -> '未设置'.
String displayAccelerator(String accelerator) {
  final parts = accelerator
      .split('+')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty);
  if (parts.isEmpty) return '未设置';
  return parts.join(' + ');
}

/// Native Windows capture layer: global hotkeys, selection capture and the
/// separate popup window, served by the `lingox/capture` channel in
/// windows/runner/flutter_window.cpp. Every method is a no-op on other
/// platforms and swallows platform errors (except [onPopupSaveCard] and
/// [onPopupSaveQuery], whose errors are passed back to native).
abstract final class CaptureChannel {
  static const MethodChannel _channel = MethodChannel('lingox/capture');

  static final StreamController<String> _hotkeyController =
      StreamController<String>.broadcast();
  static final StreamController<void> _popupClosedController =
      StreamController<void>.broadcast();
  static final StreamController<({String text, int? recordId})>
  _popupOpenInQueryController =
      StreamController<({String text, int? recordId})>.broadcast();
  static final StreamController<({int x, int y})> _doubleClickController =
      StreamController<({int x, int y})>.broadcast();
  static bool _handlerSet = false;

  /// Handles the popup's 加入卡片 request. [draftJson] is the card draft as
  /// JSON. Its future completes when the card is saved; a thrown error is
  /// returned to the popup as a failed save. Set by CaptureService.
  static Future<void> Function(String draftJson)? onPopupSaveCard;

  /// Handles the popup's AI查询 save request. [recordJson] is the record as
  /// JSON. Completes with the saved record's id; a thrown error is returned
  /// to the popup as a failed save. Set by CaptureService.
  static Future<int> Function(String recordJson)? onPopupSaveQuery;

  /// Handles the popup's duplicate check. [front] is the draft front. Completes
  /// with a map {id, front, createdAt} of the card with that front, or null.
  /// Set by CaptureService.
  static Future<Map<String, Object?>?> Function(String front)? onPopupFindCard;

  /// Handles the popup's stored-AI-info lookup. [word] is the entry word;
  /// completes with the AiWordInfo as JSON, or null when none is stored.
  /// Set by CaptureService.
  static Future<String?> Function(String word)? onPopupLoadAiInfo;

  /// Handles the popup's AI-info save. [infoJson] is the AiWordInfo as JSON.
  /// Set by CaptureService.
  static Future<void> Function(String infoJson)? onPopupSaveAiInfo;

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Hotkey ids emitted by the native `onHotkey` callback.
  static Stream<String> get hotkeys {
    _ensureHandler();
    return _hotkeyController.stream;
  }

  /// Emits when the popup was hidden for any reason (`onPopupClosed`).
  static Stream<void> get popupClosed {
    _ensureHandler();
    return _popupClosedController.stream;
  }

  /// Emits the text (and, when the popup had saved its answer, the record id)
  /// of a 深入查询 request (`onPopupOpenInQuery`), after native has shown the
  /// main window.
  static Stream<({String text, int? recordId})> get popupOpenInQuery {
    _ensureHandler();
    return _popupOpenInQueryController.stream;
  }

  /// Screen position (physical pixels) of a double-click in another app
  /// (`onDoubleClick`). Emitted only while [setDoubleClick] is enabled.
  static Stream<({int x, int y})> get doubleClicks {
    _ensureHandler();
    return _doubleClickController.stream;
  }

  static void _ensureHandler() {
    if (_handlerSet || !isSupported) return;
    _handlerSet = true;
    _channel.setMethodCallHandler(handleNativeCall);
  }

  /// Dispatches a call from native. Public for tests; the channel handler is
  /// installed on Windows only.
  @visibleForTesting
  static Future<dynamic> handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onHotkey':
        final id = call.arguments;
        if (id is String && !_hotkeyController.isClosed) {
          _hotkeyController.add(id);
        }
      case 'onPopupClosed':
        if (!_popupClosedController.isClosed) {
          _popupClosedController.add(null);
        }
      case 'onPopupOpenInQuery':
        final args = call.arguments;
        if (_popupOpenInQueryController.isClosed) break;
        if (args is String) {
          _popupOpenInQueryController.add((text: args, recordId: null));
        } else if (args is Map) {
          _popupOpenInQueryController.add((
            text: args['text'] as String? ?? '',
            recordId: args['recordId'] as int?,
          ));
        }
      case 'onDoubleClick':
        final args = call.arguments;
        if (args is Map && !_doubleClickController.isClosed) {
          _doubleClickController.add((
            x: args['x'] as int? ?? 0,
            y: args['y'] as int? ?? 0,
          ));
        }
      case 'onPopupSaveCard':
        final handler = onPopupSaveCard;
        if (handler == null) {
          throw PlatformException(
            code: 'no_handler',
            message: 'No card saver is registered',
          );
        }
        try {
          await handler(call.arguments as String);
        } on PlatformException {
          rethrow; // e.g. DUPLICATE: the popup tells it apart by code.
        } catch (e) {
          throw PlatformException(code: 'save_failed', message: '$e');
        }
      case 'onPopupSaveQuery':
        final handler = onPopupSaveQuery;
        if (handler == null) {
          throw PlatformException(
            code: 'no_handler',
            message: 'No query saver is registered',
          );
        }
        try {
          return await handler(call.arguments as String);
        } on PlatformException {
          rethrow;
        } catch (e) {
          throw PlatformException(code: 'save_failed', message: '$e');
        }
      case 'onPopupFindCard':
        final handler = onPopupFindCard;
        if (handler == null) return null;
        return handler(call.arguments as String);
      case 'onPopupLoadAiInfo':
        final handler = onPopupLoadAiInfo;
        if (handler == null) return null;
        return handler(call.arguments as String);
      case 'onPopupSaveAiInfo':
        final handler = onPopupSaveAiInfo;
        if (handler == null) {
          throw PlatformException(
            code: 'no_handler',
            message: 'No AI info saver is registered',
          );
        }
        try {
          await handler(call.arguments as String);
        } on PlatformException {
          rethrow;
        } catch (e) {
          throw PlatformException(code: 'save_failed', message: '$e');
        }
    }
    return null;
  }

  static Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    if (!isSupported) return null;
    _ensureHandler();
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Registers [hotkeys] (replacing all earlier ones). Invalid accelerators
  /// are skipped and reported as false. Returns id -> registered.
  static Future<Map<String, bool>> registerHotkeys(
    List<CaptureHotkey> hotkeys,
  ) async {
    if (!isSupported) return {};
    final result = <String, bool>{};
    final payload = <Map<String, Object>>[];
    for (final hotkey in hotkeys) {
      final parsed = parseAccelerator(hotkey.accelerator);
      if (parsed == null) {
        result[hotkey.id] = false;
        continue;
      }
      payload.add({
        'id': hotkey.id,
        'modifiers': parsed.modifiers,
        'vk': parsed.vk,
      });
    }
    final reply = await _invoke<Map<Object?, Object?>>(
      'registerHotkeys',
      payload,
    );
    for (final entry in payload) {
      final id = entry['id']! as String;
      result[id] = reply?[id] == true;
    }
    return result;
  }

  /// Installs ([enabled]) or removes the global double-click hook. [modifier]
  /// is 'none' | 'ctrl' | 'alt' | 'shift': the key that must be held at the
  /// second click. Idempotent; a no-op off Windows.
  static Future<void> setDoubleClick({
    required bool enabled,
    required String modifier,
  }) async {
    if (!isSupported) return;
    await _invoke<void>('setDoubleClick', {
      'enabled': enabled,
      'modifier': modifier,
    });
  }

  /// Copies the current selection of the foreground app (Ctrl+C) and returns
  /// its text plus the cursor position. Empty text when nothing was copied.
  /// [source] is 'hotkey' (default) or 'doubleClick' (native applies extra
  /// safety rules to the clipboard fallback for double-clicks).
  static Future<CaptureSelection> captureSelection({
    bool restoreClipboard = true,
    String source = 'hotkey',
  }) async {
    const empty = CaptureSelection(text: '', x: 0, y: 0);
    final reply = await _invoke<Map<Object?, Object?>>('captureSelection', {
      'restoreClipboard': restoreClipboard,
      'source': source,
    });
    if (reply == null) return empty;
    return CaptureSelection(
      text: reply['text'] as String? ?? '',
      x: reply['x'] as int? ?? 0,
      y: reply['y'] as int? ?? 0,
      method: reply['method'] as String? ?? 'none',
      app: reply['app'] as String? ?? '',
      title: reply['title'] as String? ?? '',
      context: reply['context'] as String? ?? '',
    );
  }

  /// Finds the word under the mouse cursor (no selection needed) via UI
  /// Automation, falling back to Windows OCR. Returns the raw word in
  /// [CaptureSelection.text] (may carry punctuation) plus the raw paragraph
  /// or OCR line in [CaptureSelection.context]. Empty when unsupported or
  /// nothing was found ([CaptureSelection.error] says why).
  static Future<CaptureSelection> captureAtCursor() async {
    const empty = CaptureSelection(text: '', x: 0, y: 0);
    final reply = await _invoke<Map<Object?, Object?>>('captureAtCursor');
    if (reply == null) return empty;
    return CaptureSelection(
      text: reply['text'] as String? ?? '',
      x: reply['x'] as int? ?? 0,
      y: reply['y'] as int? ?? 0,
      method: reply['method'] as String? ?? 'none',
      app: reply['app'] as String? ?? '',
      title: reply['title'] as String? ?? '',
      context: reply['context'] as String? ?? '',
      error: reply['error'] as String? ?? '',
    );
  }

  /// Whether Windows OCR is available and has an English recognizer.
  /// (false, false, '') when unsupported or the native side is missing.
  static Future<({bool available, bool english, String language})>
  ocrStatus() async {
    final reply = await _invoke<Map<Object?, Object?>>('ocrStatus');
    if (reply == null) return (available: false, english: false, language: '');
    return (
      available: reply['available'] as bool? ?? false,
      english: reply['english'] as bool? ?? false,
      language: reply['language'] as String? ?? '',
    );
  }

  /// Shows the popup window with [text] ('' = input mode). [settingsJson] is
  /// `jsonEncode(AppSettings.toJson())`; the popup engine reads settings only
  /// from it. [position] is 'cursor' or 'center'. [mode] is 'translate' or
  /// 'query'. [width] and [height] are logical pixels; native keeps its
  /// default size when they are null.
  static Future<void> showPopup({
    required String text,
    required String settingsJson,
    String context = '',
    String position = 'cursor',
    bool closeOnBlur = true,
    String mode = 'translate',
    int? width,
    int? height,
  }) async {
    await _invoke<void>('showPopup', {
      'text': text,
      'context': context,
      'settings': settingsJson,
      'position': position,
      'closeOnBlur': closeOnBlur,
      'mode': mode,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
    });
  }

  /// Hides the popup window. With [restoreFocus] the previous app is focused
  /// again.
  static Future<void> hidePopup({bool restoreFocus = true}) async {
    await _invoke<void>('hidePopup', {'restoreFocus': restoreFocus});
  }

  /// Whether the popup window is visible.
  static Future<bool> isPopupVisible() async {
    final visible = await _invoke<bool>('isPopupVisible');
    return visible == true;
  }
}
