import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/ai_enrich_existing.dart';
import 'package:lingox/core/dictionary/ai_info_sync.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/platform/capture_channel.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/cursor_word.dart';

/// Popup size in logical pixels; the native side sizes and places the window
/// (see windows/runner) from the monitor's DPI.
const int capturePopupWidth = 420;
const int capturePopupHeight = 460;

/// 划词翻译 popup size (logical px). Roomy enough for a dictionary entry with
/// its tags, confusables, extra panel, example and AI button without cramping.
const int captureTranslatePopupWidth = 560;
const int captureTranslatePopupHeight = 720;

const int captureQueryPopupWidth = 580;
const int captureQueryPopupHeight = 720;

/// 划词翻译 state on the main engine: global hotkeys, whether the popup
/// window is open, and the actions it triggers. The popup itself is a
/// separate native window with its own engine (capture_window_app.dart);
/// native owns its focus, pin and click-away behaviour. Off Windows the
/// native calls are no-ops, so [open] and [close] still work as plain state
/// (used by tests).
class CaptureService extends ChangeNotifier {
  CaptureService(this.controller);

  final AppController controller;

  bool _started = false;
  bool _disposed = false;
  bool _suspended = false;
  bool _isOpen = false;

  /// Mode of the open popup ('translate' | 'query'); null when closed.
  String? _openMode;

  /// Where the text in the open translate popup was taken from; saved with
  /// the card. Empty when unknown (input or clipboard).
  ({String app, String title}) _popupOrigin = (app: '', title: '');
  String _popupOriginUrl = '';

  /// Word and sentence the open popup was opened with (指针取词 path); the
  /// sentence is saved as the card's origin context when the saved front
  /// still is that word. Reset by every [open]/[openQuery].
  String _popupWord = '';
  String _popupContext = '';
  bool _capturing = false;
  DateTime? _lastBrowserOpenAt;
  static const Duration _browserPriorityWindow = Duration(seconds: 1);
  Map<String, bool> _hotkeyStatus = const {};

  bool get _browserPriorityActive =>
      _lastBrowserOpenAt != null &&
      DateTime.now().difference(_lastBrowserOpenAt!) < _browserPriorityWindow;

  /// Settings key the hotkeys were last registered for; null means never.
  String? _appliedKey;

  /// Same for the double-click hook.
  String? _appliedDoubleClickKey;

  StreamSubscription<String>? _hotkeySub;
  StreamSubscription<({int x, int y})>? _doubleClickSub;
  StreamSubscription<void>? _popupClosedSub;
  StreamSubscription<({String text, int? recordId})>? _popupOpenInQuerySub;

  bool get isSupported => CaptureChannel.isSupported;

  /// Hotkey id ('selection' | 'clipboard' | 'input' | 'cursor' | 'query') ->
  /// registered OK. Only ids with a non-empty accelerator appear.
  Map<String, bool> get hotkeyStatus => Map.unmodifiable(_hotkeyStatus);

  /// True from [open] until the popup reports it was hidden.
  bool get isOpen => _isOpen;

  /// Mode of the open popup ('translate' | 'query'); null when closed.
  String? get openMode => _openMode;

  /// Registers the hotkeys and starts listening to the native events and to
  /// settings changes. Does nothing on non-Windows platforms.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    controller.addListener(_onControllerChanged);
    CaptureChannel.onPopupSaveCard = _saveCardFromPopup;
    CaptureChannel.onPopupSaveQuery = _saveQueryFromPopup;
    CaptureChannel.onPopupFindCard = _findCardFromPopup;
    CaptureChannel.onPopupLoadAiInfo = _loadAiInfoFromPopup;
    CaptureChannel.onPopupSaveAiInfo = _saveAiInfoFromPopup;
    _hotkeySub = CaptureChannel.hotkeys.listen(_onHotkey);
    _doubleClickSub = CaptureChannel.doubleClicks.listen(
      (_) => unawaited(_translateDoubleClick()),
    );
    _popupClosedSub = CaptureChannel.popupClosed.listen((_) => _setOpen(false));
    _popupOpenInQuerySub = CaptureChannel.popupOpenInQuery.listen(
      _onPopupOpenInQuery,
    );
    await applyHotkeys();
    await applyDoubleClick();
  }

  /// Settings key the double-click hook was last applied for.
  String _doubleClickKey() {
    final s = controller.settings;
    return [
      s.captureEnabled,
      s.captureDoubleClick,
      s.captureDoubleClickModifier,
    ].join('|');
  }

  /// (Re)installs the double-click hook from the current settings. Off while
  /// the hotkey recorder is open, like the hotkeys.
  Future<void> applyDoubleClick() async {
    _appliedDoubleClickKey = _doubleClickKey();
    final s = controller.settings;
    await CaptureChannel.setDoubleClick(
      enabled: s.captureEnabled && s.captureDoubleClick && !_suspended,
      modifier: s.captureDoubleClickModifier,
    );
  }

  /// Hotkeys that should be registered for the current settings.
  String _settingsKey() {
    final s = controller.settings;
    return [
      s.captureEnabled,
      s.captureHotkey,
      s.captureClipboardHotkey,
      s.captureInputHotkey,
      s.captureCursorHotkey,
      s.queryPopupHotkey,
    ].join('|');
  }

  /// (Re)registers the hotkeys from the current settings. With capture
  /// disabled, or while suspended, none are registered.
  Future<void> applyHotkeys() async {
    _appliedKey = _settingsKey();
    final s = controller.settings;
    final hotkeys = <CaptureHotkey>[];
    if (!_suspended && s.queryPopupHotkey.trim().isNotEmpty) {
      // Independent of captureEnabled: the AI查询 popup has its own switch.
      hotkeys.add(CaptureHotkey('query', s.queryPopupHotkey));
    }
    if (s.captureEnabled && !_suspended) {
      if (s.captureHotkey.trim().isNotEmpty) {
        hotkeys.add(CaptureHotkey('selection', s.captureHotkey));
      }
      if (s.captureClipboardHotkey.trim().isNotEmpty) {
        hotkeys.add(CaptureHotkey('clipboard', s.captureClipboardHotkey));
      }
      if (s.captureInputHotkey.trim().isNotEmpty) {
        hotkeys.add(CaptureHotkey('input', s.captureInputHotkey));
      }
      if (s.captureCursorHotkey.trim().isNotEmpty) {
        hotkeys.add(CaptureHotkey('cursor', s.captureCursorHotkey));
      }
    }
    final status = await CaptureChannel.registerHotkeys(hotkeys);
    if (_disposed) return;
    _hotkeyStatus = status;
    notifyListeners();
  }

  /// Unregisters all hotkeys, e.g. while the settings page records a new
  /// shortcut.
  Future<void> suspendHotkeys() async {
    _suspended = true;
    // Both native calls go out together so the recorder opens without waiting
    // for the second one.
    final registering = CaptureChannel.registerHotkeys(const []);
    final doubleClick = applyDoubleClick();
    final status = await registering;
    await doubleClick;
    if (_disposed) return;
    _hotkeyStatus = status;
    notifyListeners();
  }

  Future<void> resumeHotkeys() async {
    _suspended = false;
    await Future.wait([applyHotkeys(), applyDoubleClick()]);
  }

  /// Shows the popup in translate mode with [text] ('' = input mode).
  Future<void> open({
    String text = '',
    ({String app, String title}) origin = (app: '', title: ''),
    String originUrl = '',
    String context = '',
    bool fromBrowser = false,
  }) async {
    if (fromBrowser) _lastBrowserOpenAt = DateTime.now();
    _openMode = 'translate';
    _popupOrigin = origin;
    _popupOriginUrl = originUrl;
    _popupWord = text;
    _popupContext = context;
    _setOpen(true);
    await CaptureChannel.showPopup(
      text: text,
      settingsJson: jsonEncode(controller.settings.toJson()),
      context: context,
      position: controller.settings.capturePosition,
      closeOnBlur: controller.settings.captureCloseOnBlur,
      mode: 'translate',
      width: captureTranslatePopupWidth,
      height: captureTranslatePopupHeight,
    );
  }

  /// Shows the popup in AI查询 (query) mode, centred on the monitor.
  Future<void> openQuery({String text = ''}) async {
    _openMode = 'query';
    _popupOrigin = (app: '', title: '');
    _popupOriginUrl = '';
    _popupWord = '';
    _popupContext = '';
    _setOpen(true);
    await CaptureChannel.showPopup(
      text: text,
      settingsJson: jsonEncode(controller.settings.toJson()),
      position: 'center',
      closeOnBlur: controller.settings.captureCloseOnBlur,
      mode: 'query',
      width: captureQueryPopupWidth,
      height: captureQueryPopupHeight,
    );
  }

  /// Hides the popup and gives focus back to the previous app.
  Future<void> close() async {
    _setOpen(false);
    await CaptureChannel.hidePopup(restoreFocus: true);
  }

  void _setOpen(bool value) {
    if (!value) _openMode = null;
    if (_isOpen == value) return;
    _isOpen = value;
    notifyListeners();
  }

  Future<void> saveCard(
    CaptureCardDraft d, {
    ({String app, String title}) origin = (app: '', title: ''),
    String originUrl = '',
  }) async {
    // Cards from the AI查询 popup come through here too; they keep their own
    // source and origin, not the app the text was captured from.
    final fromQuery = d.source == 'query';
    // A card saved from a 指针取词 popup keeps the sentence its word came
    // from, when the draft has no context of its own and its front still
    // is the word the popup was opened with.
    final usePopupContext =
        !fromQuery &&
        d.originContext.isEmpty &&
        _popupContext.isNotEmpty &&
        _popupWord.isNotEmpty &&
        d.front.trim().toLowerCase() == _popupWord.trim().toLowerCase();
    final draft = d.toWordCardDraft().copyWith(
      originContext: usePopupContext ? _popupContext : null,
      sourceLabel: d.sourceLabel.isNotEmpty
          ? d.sourceLabel
          : (fromQuery ? 'AI查询' : '划词翻译'),
      originApp: fromQuery
          ? (d.originApp.isNotEmpty ? d.originApp : 'LingoX')
          : origin.app,
      originTitle: fromQuery
          ? (d.originTitle.isNotEmpty ? d.originTitle : 'AI查询')
          : origin.title,
      originUrl: fromQuery ? '' : originUrl,
    );
    // Duplicates still throw so popup callers can show “already a card”.
    if (await addWordCard(controller.repository, draft) ==
        WordCardAddResult.exists) {
      final existing = await controller.repository.findStudyCardByFront(
        d.front,
      );
      if (existing != null) throw DuplicateStudyCardException(existing);
    }
    controller.notifyCardsChanged();
  }

  Future<void> _saveCardFromPopup(String draftJson) async {
    final decoded = jsonDecode(draftJson) as Map<String, dynamic>;
    try {
      await saveCard(
        CaptureCardDraft.fromJson(decoded),
        origin: _popupOrigin,
        originUrl: _popupOriginUrl,
      );
    } on DuplicateStudyCardException catch (error) {
      throw PlatformException(code: 'DUPLICATE', message: error.existing.front);
    }
  }

  /// Saves an AI查询 answer from the popup and returns the saved record's id.
  Future<int> _saveQueryFromPopup(String recordJson) async {
    final decoded = jsonDecode(recordJson) as Map<String, dynamic>;
    final saved = await controller.repository.saveAiQuery(
      AiQueryRecord.fromJson(decoded),
    );
    controller.notifyQueriesChanged();
    return saved.id;
  }

  /// The card with the draft front the popup is about to save, or null.
  Future<Map<String, Object?>?> _findCardFromPopup(String front) async {
    final card = await controller.repository.findStudyCardByFront(front);
    if (card == null) return null;
    return {'id': card.id, 'front': card.front, 'createdAt': card.createdAt};
  }

  /// The stored AI info for [word] as JSON, or null. Read by the popup
  /// engine over the channel (it never touches the repository itself).
  Future<String?> _loadAiInfoFromPopup(String word) async {
    final info = await controller.repository.getAiWordInfo(word);
    return info == null ? null : jsonEncode(info.toJson());
  }

  /// Saves one AI kind generated in the popup. The three AI kinds are stored
  /// separately, so a stale popup record can never overwrite another kind;
  /// the enrich map is pruned against the dictionary entry again here in the
  /// main engine, so AI data can never overwrite dictionary categories.
  Future<void> _saveAiInfoFromPopup(String infoJson) async {
    final decoded = jsonDecode(infoJson) as Map<String, dynamic>;
    final info = AiWordInfo.fromJson(decoded);
    if (info.word.isEmpty) return;
    DictEntry? entry;
    try {
      entry = (await OfflineDictionary.instance()).lookup(info.word)?.entry;
    } catch (_) {
      entry = null;
    }
    final kind = AiInfoKind.fromName(decoded['saveKind']?.toString());
    final kinds = <AiInfoKind>[
      if (kind != null)
        kind
      else ...[
        if (info.enrich.isNotEmpty) AiInfoKind.enrich,
        if (info.mnemonics.isNotEmpty || info.mnemonicsManual)
          AiInfoKind.mnemonic,
        if (info.supplements.isNotEmpty) AiInfoKind.supplement,
      ],
    ];
    if (kinds.isEmpty) return;
    final ts = info.updatedAt.isNotEmpty
        ? info.updatedAt
        : DateTime.now().toUtc().toIso8601String();
    for (final k in kinds) {
      switch (k) {
        case AiInfoKind.enrich:
          final pruned = pruneAiEnrichAgainstEntry(info.enrich, entry);
          if (pruned.isNotEmpty) {
            await controller.repository.saveAiEnrich(
              info.word,
              pruned,
              updatedAt: ts,
            );
          }
        case AiInfoKind.mnemonic:
          final list = [
            for (final m in info.mnemonics)
              if (m.trim().isNotEmpty) m.trim(),
          ];
          if (list.isNotEmpty || info.mnemonicsManual) {
            await controller.repository.saveAiMnemonic(
              info.word,
              list,
              manual: info.mnemonicsManual,
              updatedAt: ts,
            );
          }
        case AiInfoKind.supplement:
          final text = info.supplements.isNotEmpty
              ? normalizeAiSupplementText(info.supplements.last)
              : '';
          if (text.isNotEmpty) {
            await controller.repository.saveAiSupplement(
              info.word,
              text,
              updatedAt: ts,
            );
          }
      }
    }
    final aggregate = await controller.repository.getAiWordInfo(info.word);
    if (aggregate != null) {
      await syncAiInfoAfterSave(
        controller.repository,
        aggregate,
        lemma: entry?.word,
        addSupplementTag: kinds.contains(AiInfoKind.supplement),
      );
    }
    controller.notifyCardsChanged();
  }

  /// Native has already hidden the popup and shown the main window. With a
  /// [recordId] the AI查询 tab selects that saved record; otherwise it opens
  /// with the text in its input, not sent.
  void _onPopupOpenInQuery(({String text, int? recordId}) request) {
    _setOpen(false);
    controller.setTab(LxTabs.query);
    final recordId = request.recordId;
    if (recordId != null) {
      controller.showQueryRecord(recordId);
    } else {
      controller.setQueryDraft(request.text);
    }
  }

  void _onControllerChanged() {
    if (_settingsKey() != _appliedKey) {
      unawaited(applyHotkeys());
    }
    if (_doubleClickKey() != _appliedDoubleClickKey) {
      unawaited(applyDoubleClick());
    }
  }

  void _onHotkey(String id) {
    switch (id) {
      case 'selection':
        unawaited(_translateSelection());
      case 'clipboard':
        unawaited(_translateClipboard());
      case 'input':
        // Closes a translate popup; an open query popup is switched to translate.
        unawaited(_isOpen && _openMode == 'translate' ? close() : open());
      case 'cursor':
        unawaited(_translateAtCursor());
      case 'query':
        unawaited(_isOpen && _openMode == 'query' ? close() : openQuery());
    }
  }

  Future<void> _translateSelection() async {
    final sw = Stopwatch()..start();
    // Native hides a visible popup itself, so the copy reaches the user's app.
    final sel = await CaptureChannel.captureSelection(
      restoreClipboard: controller.settings.captureRestoreClipboard,
    );
    final captureMs = sw.elapsedMilliseconds;
    // LingoX itself was in front: native can't copy from it, so read the
    // selection here.
    final text =
        (sel.method == 'own' ? LxSelectionTracker.currentSelection() : sel.text)
            .trim();
    if (text.isEmpty) {
      debugPrint(
        '[capture] hotkey=selection method=${sel.method} chars=0 captureMs=$captureMs',
      );
      return;
    }
    sw.reset();
    await open(
      text: text,
      origin: _originOf(sel),
      // LingoX's own window has no surrounding paragraph to read.
      context: sel.method == 'own' ? '' : contextSentenceFor(text, sel.context),
    );
    debugPrint(
      '[capture] hotkey=selection method=${sel.method} chars=${text.length} captureMs=$captureMs showMs=${sw.elapsedMilliseconds}',
    );
  }

  /// Origin of a native capture: the source app and window title, or the
  /// LingoX page the selection was read from.
  ({String app, String title}) _originOf(CaptureSelection sel) {
    if (sel.method == 'own') {
      return (app: 'LingoX', title: _lingoxPageLabel());
    }
    return (app: captureOriginAppLabel(sel.app), title: sel.title.trim());
  }

  String _lingoxPageLabel() => switch (controller.currentTab) {
    LxTabs.chat => 'AI对话',
    LxTabs.translation => '英语练习',
    LxTabs.query => 'AI查询',
    LxTabs.cards => '卡片整理',
    LxTabs.review => '卡片复习',
    _ => '设置',
  };

  /// 指针取词: find the word under the mouse cursor (no selection needed)
  /// and open the popup with it. Ignored while a capture is still running.
  /// No popup — and never input mode — when no word is found.
  Future<void> _translateAtCursor() async {
    if (_capturing) return;
    _capturing = true;
    try {
      final sel = await CaptureChannel.captureAtCursor();
      final word = cleanCursorWord(sel.text);
      debugPrint(
        '[capture] hotkey=cursor method=${sel.method} error=${sel.error} chars=${word.length}',
      );
      if (word.isEmpty) return;
      await open(
        text: word,
        origin: _originOf(sel),
        context: contextSentenceFor(word, sel.context),
      );
    } finally {
      _capturing = false;
    }
  }

  /// A double-click in another app: capture the word it selected and open
  /// the popup with it (replacing an open popup's text). Ignored while a
  /// previous double-click capture is still running.
  Future<void> _translateDoubleClick() async {
    if (_capturing || _browserPriorityActive) return;
    _capturing = true;
    try {
      final sel = await CaptureChannel.captureSelection(
        restoreClipboard: controller.settings.captureRestoreClipboard,
        source: 'doubleClick',
      );
      if (_browserPriorityActive) return;
      final text = sel.text.trim();
      debugPrint(
        '[capture] doubleClick method=${sel.method} chars=${text.length}',
      );
      // Not a word (or a whole paragraph): no popup, and never input mode.
      if (text.isEmpty || text.runes.length > 60) return;
      await open(
        text: text,
        origin: _originOf(sel),
        context: contextSentenceFor(text, sel.context),
      );
    } finally {
      _capturing = false;
    }
  }

  Future<void> _translateClipboard() async {
    String text = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text?.trim() ?? '';
    } catch (_) {}
    debugPrint(
      '[capture] hotkey=clipboard method=clipboard chars=${text.length}',
    );
    await open(text: text);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_started) controller.removeListener(_onControllerChanged);
    if (CaptureChannel.onPopupSaveCard == _saveCardFromPopup) {
      CaptureChannel.onPopupSaveCard = null;
    }
    if (CaptureChannel.onPopupSaveQuery == _saveQueryFromPopup) {
      CaptureChannel.onPopupSaveQuery = null;
    }
    if (CaptureChannel.onPopupFindCard == _findCardFromPopup) {
      CaptureChannel.onPopupFindCard = null;
    }
    if (CaptureChannel.onPopupLoadAiInfo == _loadAiInfoFromPopup) {
      CaptureChannel.onPopupLoadAiInfo = null;
    }
    if (CaptureChannel.onPopupSaveAiInfo == _saveAiInfoFromPopup) {
      CaptureChannel.onPopupSaveAiInfo = null;
    }
    _hotkeySub?.cancel();
    _doubleClickSub?.cancel();
    _popupClosedSub?.cancel();
    _popupOpenInQuerySub?.cancel();
    super.dispose();
  }
}
