import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/dictionary/dict_example_store.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/ui/ai_streaming.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/capture/capture_card.dart';

/// A card already in the study cards, found by its front. [id] is null for a
/// card that is still waiting in the Android inbox.
typedef CaptureSavedCard = ({int? id, String front, String createdAt});

/// The 划词翻译 popup body. It fills the space it is given: the header and
/// action bar stay fixed and the result scrolls.
class CapturePopup extends StatefulWidget {
  const CapturePopup({
    super.key,
    required this.settings,
    required this.aiClient,
    required this.initialText,
    required this.onClose,
    required this.onSaveCard,
    this.onFindCard,
    this.onOpenInQuery,
    this.onPinChanged,
    this.onDragStart,
    this.dictionary,
    this.exampleStore,
  });

  final AppSettings settings;
  final AiClient aiClient;

  /// The offline dictionary; null uses [OfflineDictionary.instance]. Tests
  /// inject a fixture here.
  final Future<OfflineDictionary>? dictionary;

  /// Store for AI-generated examples; null uses DictExampleStore.instance.
  /// Tests inject a temp-dir store.
  final DictExampleStore? exampleStore;

  /// '' opens input mode: no request yet and the source field is focused.
  final String initialText;
  final VoidCallback onClose;
  final Future<void> Function(CaptureCardDraft draft) onSaveCard;

  /// Looks up a card with the same front as the draft. Null skips the check.
  final Future<CaptureSavedCard?> Function(String front)? onFindCard;

  /// Null hides 深入查询.
  final void Function(String text)? onOpenInQuery;

  /// Null hides the pin button.
  final ValueChanged<bool>? onPinChanged;

  /// Called when a drag starts on the header (outside its buttons), so the
  /// window can be moved. Null disables dragging.
  final VoidCallback? onDragStart;

  @override
  State<CapturePopup> createState() => _CapturePopupState();
}

class _CapturePopupState extends State<CapturePopup> {
  late final TextEditingController _source = TextEditingController(
    text: widget.initialText,
  );
  final FocusNode _sourceFocus = FocusNode();

  late String _target = _validTarget(widget.settings.captureTarget);
  bool _pinned = false;

  /// Bumped by every request; a response from an older request is dropped.
  int _requestId = 0;

  /// The text of the current request, trimmed.
  String _requestText = '';

  /// Dictionary and AI-only states: the first lookup (or the AI call when
  /// there is no dictionary hit) is in flight.
  bool _loading = false;

  /// The AI call is in flight (shown under a dictionary hit).
  bool _aiLoading = false;

  bool _examplesLoading = false;

  /// The AI was asked for the current text, so 'AI 详解' is no longer offered.
  bool _aiAsked = false;
  bool _failed = false;
  bool _unconfigured = false;
  CaptureTranslation? _result;

  /// Live translation (or 详解) of the AI call in flight.
  final ValueNotifier<AiStreamUpdate?> _stream = ValueNotifier(null);

  /// Cancels the AI call in flight when a new text starts or the popup closes.
  AiCancelToken? _cancel;

  /// Dictionary hit for an English term; the AI is not called for it until
  /// the user asks (see [_askAi]).
  DictLookup? _dict;
  bool _copied = false;
  bool _saving = false;
  bool _saved = false;

  /// The draft's front is already a card: found by [onFindCard] or refused as
  /// a duplicate on save. [_existing] gives the date when it is known.
  bool _inCards = false;
  CaptureSavedCard? _existing;

  @override
  void initState() {
    super.initState();
    final text = widget.initialText.trim();
    if (text.isNotEmpty) {
      _startRequest(text);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sourceFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _stream.dispose();
    _source.dispose();
    _sourceFocus.dispose();
    super.dispose();
  }

  static String _validTarget(String raw) =>
      const {'auto', 'zh', 'en'}.contains(raw) ? raw : 'auto';

  bool get _aiReady {
    final s = widget.settings;
    if (s.aiApiKey.trim().isNotEmpty) return true;
    final url = s.aiBaseUrl;
    return url.contains('localhost') || url.contains('127.0.0.1');
  }

  /// Resets the result state and starts a request. Call inside setState, or
  /// before the first build.
  void _startRequest(String text) {
    final id = ++_requestId;
    _cancel?.cancel();
    _cancel = AiCancelToken();
    _stream.value = null;
    _requestText = text;
    _loading = true;
    _aiLoading = false;
    _examplesLoading = false;
    _aiAsked = false;
    _failed = false;
    _unconfigured = false;
    _result = null;
    _dict = null;
    _copied = false;
    _saving = false;
    _saved = false;
    _inCards = false;
    _existing = null;
    _fetch(id, text);
  }

  /// The card the popup would save for the current result, or null.
  CaptureCardDraft? get _draft {
    final dict = _dict;
    final result = _result;
    if (dict != null) return captureCardDraftFromDict(dict, ai: result);
    if (result != null) return captureCardDraft(result);
    return null;
  }

  /// Checks whether the draft's front is already a card. A reply for an older
  /// request ([id]) is dropped.
  Future<void> _checkExisting(int id) async {
    final find = widget.onFindCard;
    final front = _draft?.front.trim() ?? '';
    if (find == null || front.isEmpty) return;
    CaptureSavedCard? card;
    try {
      card = await find(front);
    } catch (_) {
      return;
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      _existing = card;
      _inCards = card != null || _inCards;
    });
  }

  Future<CaptureTranslation?> _callAi(String text, int id) async {
    final cancel = _cancel;
    try {
      return await widget.aiClient.captureTranslate(
        settings: widget.settings,
        text: text,
        target: _target,
        onUpdate: (update) {
          if (mounted && id == _requestId) _stream.value = update;
        },
        cancel: cancel,
      );
    } catch (_) {
      return null;
    }
  }

  /// Dictionary hit for an English word or phrase; null otherwise.
  Future<DictLookup?> _lookupDict(String text) async {
    if (!OfflineDictionary.looksLikeEnglishTerm(text)) return null;
    try {
      final dict = await (widget.dictionary ?? OfflineDictionary.instance());
      return dict.lookup(text);
    } catch (_) {
      return null;
    }
  }

  /// The dictionary answers first. The AI is called only when there is no
  /// dictionary hit; on a hit it waits for [_askAi].
  Future<void> _fetch(int id, String text) async {
    final dict = await _lookupDict(text);
    if (!mounted || id != _requestId) return;
    if (dict == null) {
      await _requestAi(id, text);
      return;
    }
    setState(() {
      _dict = dict;
      _loading = false;
    });
    if (_aiReady && (dict.entry.extras?.examples.length ?? 0) < 2) {
      unawaited(_fillExamples(id, dict));
    }
    if (widget.settings.captureAutoCopy) _copy();
    unawaited(_checkExisting(id));
  }

  Future<void> _fillExamples(int id, DictLookup dict) async {
    if (!mounted || id != _requestId) return;
    setState(() => _examplesLoading = true);
    try {
      final existing = dict.entry.extras?.examples ?? const <DictExample>[];
      final meaningZh = [
        for (final s in dict.entry.senses.take(3))
          if (s.meaning.trim().isNotEmpty) s.meaning.trim(),
      ].join('；');
      final result = await widget.aiClient.generateExamples(
        settings: widget.settings,
        word: dict.entry.word,
        meaningZh: meaningZh,
        count: 2 - existing.length,
        cancel: _cancel,
      );
      if (!mounted || id != _requestId) return;
      if (result.isEmpty) return;
      await (widget.exampleStore ?? DictExampleStore.instance).add(
        dict.entry.word,
        result,
      );
      if (!mounted || id != _requestId) return;
      final current = _dict;
      if (current == null) return;
      final oldExamples =
          current.entry.extras?.examples ?? const <DictExample>[];
      setState(() {
        _dict = DictLookup(
          entry: current.entry.copyWith(
            extras: (current.entry.extras ?? const DictExtras()).copyWith(
              examples: [...oldExamples, ...result],
            ),
          ),
          query: current.query,
          inflectionNote: current.inflectionNote,
        );
      });
    } catch (_) {
      // generateExamples and store.add already swallow failures; this is
      // defensive.
    } finally {
      if (mounted && id == _requestId && _examplesLoading) {
        setState(() => _examplesLoading = false);
      }
    }
  }

  /// Calls the AI for the current request and shows the result when it
  /// arrives. Caller resets the state first.
  Future<void> _requestAi(int id, String text) async {
    _stream.value = null;
    setState(() {
      _aiAsked = true;
      _aiLoading = true;
      _failed = false;
    });
    final result = await _callAi(text, id);
    if (!mounted || id != _requestId) return;
    setState(() {
      _loading = false;
      _aiLoading = false;
      _result = result;
      _failed = result == null && _aiReady;
      _unconfigured = result == null && !_aiReady;
    });
    if (result != null && widget.settings.captureAutoCopy) _copy();
    if (result != null) unawaited(_checkExisting(id));
  }

  /// 'AI 详解' under a dictionary hit: offered once per text when AI is set up.
  bool get _canAskAi => _dict != null && !_aiAsked && _aiReady;

  void _askAi() => _requestAi(_requestId, _requestText);

  void _askAiFromKeyboard() {
    if (_canAskAi) _askAi();
  }

  /// 重试: under a dictionary hit only the AI is called again; otherwise the
  /// whole translation runs again.
  void _onRetry() {
    if (_dict != null) {
      _askAi();
    } else {
      _retranslate();
    }
  }

  /// Ctrl+Enter (⌘+Enter on macOS) asks the AI when that is offered.
  static bool get _aiShortcutDown {
    final keys = HardwareKeyboard.instance;
    return keys.isControlPressed ||
        (defaultTargetPlatform == TargetPlatform.macOS && keys.isMetaPressed);
  }

  void _retranslate() {
    final text = _source.text.trim();
    if (text.isEmpty) return;
    setState(() => _startRequest(text));
  }

  void _setTarget(String value) {
    if (value == _target) return;
    setState(() => _target = value);
    // Re-translate only when there is something to translate.
    if (_source.text.trim().isNotEmpty) _retranslate();
  }

  void _togglePin() {
    setState(() => _pinned = !_pinned);
    widget.onPinChanged?.call(_pinned);
  }

  /// True when there is something to copy: the AI translation or the
  /// dictionary senses.
  bool get _hasResult => _result != null || _dict != null;

  /// The AI translation when there is one, else the dictionary senses on one
  /// line, e.g. `vt. 放弃, 抛弃；n. 放任` (first 3 senses).
  String? get _copyText {
    final result = _result;
    if (result != null) return result.translation;
    final dict = _dict;
    if (dict == null) return null;
    final parts = [
      for (final s in dict.entry.senses.take(3))
        s.pos.isEmpty ? s.meaning : '${s.pos} ${s.meaning}',
    ];
    return parts.isEmpty ? null : parts.join('；');
  }

  void _copy() {
    final text = _copyText;
    if (text == null) return;
    Clipboard.setData(ClipboardData(text: text));
    setState(() => _copied = true);
  }

  void _copyFromKeyboard() {
    if (_hasResult) _copy();
  }

  Future<void> _save() async {
    if (_saving || _saved || _inCards) return;
    final draft = _draft;
    if (draft == null) return;
    final id = _requestId;
    setState(() => _saving = true);
    try {
      await widget.onSaveCard(draft);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      if (_isDuplicateError(e)) {
        if (id == _requestId) {
          setState(() => _inCards = true);
          unawaited(_checkExisting(id));
        }
        return;
      }
      showFToast(context: context, title: const Text('加入卡片失败'));
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (id == _requestId) _saved = true;
    });
  }

  /// The save was refused because the card already exists (the native relay
  /// passes it back as a PlatformException with code 'DUPLICATE').
  static bool _isDuplicateError(Object e) =>
      e is PlatformException && e.code == 'DUPLICATE';

  /// '今天', '昨天', or 'M月D日' (with the year when it is not this year), in
  /// local time. Null when [createdAt] does not parse.
  static String? _addedOn(String createdAt) {
    final date = DateTime.tryParse(createdAt)?.toLocal();
    if (date == null) return null;
    final now = DateTime.now();
    final day = DateTime(date.year, date.month, date.day);
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    final md = '${date.month}月${date.day}日';
    return date.year == now.year ? md : '${date.year}年$md';
  }

  /// Enter translates; Shift+Enter inserts a newline. Enter during IME
  /// composition is left to the input method.
  KeyEventResult _onSourceKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    if (_aiShortcutDown) {
      _askAiFromKeyboard();
      return KeyEventResult.handled;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (_source.value.composing.isValid) return KeyEventResult.ignored;
    _retranslate();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
            _save(),
        const SingleActivator(LogicalKeyboardKey.keyC, control: true):
            _copyFromKeyboard,
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _askAiFromKeyboard,
        if (defaultTargetPlatform == TargetPlatform.macOS)
          const SingleActivator(LogicalKeyboardKey.enter, meta: true):
              _askAiFromKeyboard,
      },
      child: Focus(
        autofocus: true,
        child: ColoredBox(
          color: lx.canvas,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(lx, typo),
                const SizedBox(height: 8),
                _sourceField(lx, typo),
                const SizedBox(height: 8),
                Expanded(
                  child: LxCard(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    child: SingleChildScrollView(
                      child: LxSelectable(child: _resultBody(lx, typo)),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                LxNoSelect(child: _actionBar()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(LxColors lx, FTypography typo) {
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          _dragArea(
            Text(
              '划词翻译',
              style: typo.md.copyWith(
                fontWeight: FontWeight.w600,
                color: lx.text,
              ),
            ),
          ),
          const SizedBox(width: 12),
          LxSegmented<String>(
            segments: const [
              LxSegment('auto', '自动'),
              LxSegment('zh', '译中'),
              LxSegment('en', '译英'),
            ],
            value: _target,
            onChanged: _setTarget,
          ),
          Expanded(child: _dragArea(const SizedBox.expand())),
          if (widget.onPinChanged != null)
            LxIconAction(
              icon: _pinned ? FIcons.pin : FIcons.pinOff,
              tooltip: _pinned ? '取消置顶' : '置顶',
              active: _pinned,
              onPress: _togglePin,
            ),
          LxIconAction(icon: FIcons.x, tooltip: '关闭', onPress: widget.onClose),
        ],
      ),
    );
  }

  /// Wraps a header piece so that dragging it moves the window. Taps are
  /// unaffected, so the title keeps working as plain text.
  Widget _dragArea(Widget child) {
    final onDragStart = widget.onDragStart;
    if (onDragStart == null) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => onDragStart(),
      child: child,
    );
  }

  Widget _sourceField(LxColors lx, FTypography typo) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Focus(
            onKeyEvent: _onSourceKey,
            child: FTextField(
              control: FTextFieldControl.managed(controller: _source),
              focusNode: _sourceFocus,
              hint: '输入或粘贴文本，Enter 翻译',
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
            ),
          ),
        ),
        // Speaks the English part of the source, when there is any.
        ListenableBuilder(
          listenable: _source,
          builder: (context, _) => Padding(
            padding: const EdgeInsets.only(left: 4),
            child: LxSpeakInline(
              text: TtsService.englishForSpeech(_source.text) ?? '',
              id: 'capture-src',
              lineHeight: 36,
            ),
          ),
        ),
        const SizedBox(width: 8),
        FButton(
          size: FButtonSizeVariant.sm,
          variant: FButtonVariant.outline,
          onPress: _retranslate,
          child: const Text('翻译'),
        ),
      ],
    );
  }

  Widget _resultBody(LxColors lx, FTypography typo) {
    final muted = typo.sm.copyWith(color: lx.textMuted);

    // A dictionary hit is shown at once; the AI part follows underneath.
    final dict = _dict;
    if (dict != null) return _dictBody(lx, typo, dict);

    if (_loading) return _streamingTranslation(lx, typo);
    if (_unconfigured) {
      return Text('请先在 设置 → AI 中配置模型', style: muted);
    }
    if (_failed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '翻译失败，请检查网络或 AI 设置后重试。',
            style: typo.sm.copyWith(color: lx.danger),
          ),
          const SizedBox(height: 8),
          FButton(
            size: FButtonSizeVariant.sm,
            variant: FButtonVariant.outline,
            onPress: _retranslate,
            child: const Text('重试'),
          ),
        ],
      );
    }

    final result = _result;
    if (result == null) {
      return Text('输入文本后按 Enter 或点击「翻译」', style: muted);
    }

    final showDetails = result.isTerm && widget.settings.captureShowDetails;
    final pos = typo.xs.copyWith(
      color: lx.textMuted,
      fontStyle: FontStyle.italic,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          result.translation,
          style: typo.md.copyWith(
            fontSize: 16,
            height: 1.5,
            fontWeight: FontWeight.w500,
            color: lx.text,
          ),
        ),
        if (showDetails) ...[
          if (result.phonetic.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(result.phonetic, style: muted),
          ],
          for (final sense in result.senses)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 44, child: Text(sense.pos, style: pos)),
                  Expanded(
                    child: Text(
                      sense.meaning,
                      style: typo.sm.copyWith(color: lx.text),
                    ),
                  ),
                ],
              ),
            ),
          if (result.exampleEn.isNotEmpty || result.exampleZh.isNotEmpty) ...[
            const SizedBox(height: 12),
            if (result.exampleEn.isNotEmpty)
              _speakableLine(
                result.exampleEn,
                typo.sm.copyWith(color: lx.text),
                'capture-ex',
              ),
            if (result.exampleZh.isNotEmpty)
              Text(result.exampleZh, style: muted),
          ],
          if (result.note.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(result.note, style: typo.xs.copyWith(color: lx.textSubtle)),
          ],
        ],
      ],
    );
  }

  /// The translation while it streams in, with a caret; a spinner until the
  /// first token. Only this part rebuilds on each update.
  Widget _streamingTranslation(LxColors lx, FTypography typo) {
    final muted = typo.sm.copyWith(color: lx.textMuted);
    return ValueListenableBuilder<AiStreamUpdate?>(
      valueListenable: _stream,
      builder: (context, update, _) {
        final text = update?.text ?? '';
        if (text.isEmpty) {
          return Row(
            children: [
              const FCircularProgress(size: FCircularProgressSizeVariant.sm),
              const SizedBox(width: 8),
              Text('翻译中…', style: muted),
            ],
          );
        }
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(text: text),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: AiStreamingCaret(color: lx.accent),
                ),
              ),
            ],
          ),
          style: typo.md.copyWith(
            fontSize: 16,
            height: 1.5,
            fontWeight: FontWeight.w500,
            color: lx.text,
          ),
        );
      },
    );
  }

  /// Dictionary block first (instant), then the AI extras underneath.
  Widget _dictBody(LxColors lx, FTypography typo, DictLookup lookup) {
    final entry = lookup.entry;
    final extras = entry.extras;
    final dictExamples =
        extras?.examples.take(2).toList() ?? const <DictExample>[];
    final isNoun = entry.senses.any(
      (s) => s.pos == 'n.' || s.pos.startsWith('n.'),
    );
    final details = widget.settings.captureShowDetails;
    final senses = details ? entry.senses : entry.senses.take(3).toList();
    final hasAnyPill =
        entry.tags.isNotEmpty ||
        entry.collins > 0 ||
        entry.oxford3000 ||
        (isNoun && extras != null && extras.countability.isNotEmpty) ||
        (extras != null &&
            (extras.cefr.isNotEmpty || extras.variantWord.isNotEmpty));

    final hasExtraPanel =
        details &&
        (entry.forms.isNotEmpty ||
            (extras != null &&
                (extras.collocations.isNotEmpty ||
                    extras.synonyms.isNotEmpty ||
                    extras.antonyms.isNotEmpty ||
                    extras.family.isNotEmpty)));

    final hasHeaderMeta =
        details && (hasAnyPill || lookup.inflectionNote != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            Text(
              entry.word,
              style: typo.md.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                height: 1.2,
                color: lx.text,
              ),
            ),
            if (entry.phonetic.isNotEmpty)
              Text(
                '/${entry.phonetic}/',
                style: typo.sm.copyWith(
                  fontSize: 13.5,
                  color: lx.textMuted,
                  height: 1.4,
                ),
              ),
            LxSpeakInline(
              text: entry.word,
              id: 'dict:${entry.word}',
              lineHeight: 26,
            ),
          ],
        ),
        if (details && hasAnyPill) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (extras != null && extras.cefr.isNotEmpty)
                _pill(
                  lx,
                  typo,
                  'CEFR ${extras.cefr}',
                  fg: lx.accent,
                  bg: lx.accentSoft,
                ),
              if (entry.collins > 0)
                _pill(
                  lx,
                  typo,
                  '柯林斯 ${'★' * entry.collins.clamp(1, 5)}',
                  fg: lx.warning,
                  bg: lx.warningSoft,
                ),
              if (isNoun && extras?.countability == 'U')
                _pill(lx, typo, 'n. 不可数 [U]', fg: lx.danger, bg: lx.dangerSoft),
              if (isNoun && extras?.countability == 'CU')
                _pill(lx, typo, 'n. 可数/不可数 [C/U]'),
              if (extras != null && extras.variantWord.isNotEmpty)
                _pill(
                  lx,
                  typo,
                  '${extras.variantType == 'US' ? '美式' : '英式'} ${extras.variantWord}',
                ),
              if (entry.oxford3000) _pill(lx, typo, '牛津3000'),
              for (final tag in entry.tags) _pill(lx, typo, tag),
            ],
          ),
        ],
        if (details && lookup.inflectionNote != null) ...[
          const SizedBox(height: 8),
          Text(
            lookup.inflectionNote!,
            style: typo.xs.copyWith(color: lx.textSubtle, height: 1.45),
          ),
        ],
        if (senses.isNotEmpty) ...[
          if (hasHeaderMeta) ...[
            const SizedBox(height: 14),
            Container(height: 1, color: lx.border.withValues(alpha: 0.6)),
            const SizedBox(height: 12),
          ] else
            const SizedBox(height: 12),
          for (var i = 0; i < senses.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                if (senses[i].pos.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 38),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        senses[i].pos,
                        style: typo.xs.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          fontStyle: FontStyle.italic,
                          color: lx.textMuted,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    senses[i].meaning,
                    style: typo.sm.copyWith(
                      fontSize: 14.5,
                      height: 1.5,
                      color: lx.text,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
        if (extras != null && extras.confusables.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: lx.warningSoft,
              borderRadius: BorderRadius.circular(LxRadius.sm),
            ),
            child: Text(
              '易混淆：${extras.confusables.take(3).map((c) => c.displayHint.isEmpty ? c.word : '${c.word} (${c.displayHint})').join(' · ')}',
              style: typo.xs.copyWith(
                fontSize: 12,
                color: lx.warning,
                height: 1.45,
              ),
            ),
          ),
        ],
        if (hasExtraPanel) ...[
          const SizedBox(height: 14),
          _dictExtraPanel(lx, typo, entry, extras),
        ],
        if (details &&
            extras != null &&
            (_result == null || _result!.exampleEn.trim().isEmpty)) ...[
          if (dictExamples.isNotEmpty) ...[
            for (var i = 0; i < dictExamples.length; i++) ...[
              const SizedBox(height: 12),
              _exampleCard(
                lx,
                typo,
                en: dictExamples[i].en,
                zh: dictExamples[i].zh,
                ai: dictExamples[i].ai,
                ttsId: 'dict:ex:${entry.word}:$i',
              ),
            ],
          ] else if (extras.phrasalExample.isNotEmpty) ...[
            const SizedBox(height: 12),
            _exampleCard(
              lx,
              typo,
              en: extras.phrasalExample,
              ttsId: 'dict:ex:${entry.word}',
            ),
          ],
          if (_examplesLoading) ...[
            const SizedBox(height: 8),
            Text('正在生成例句…', style: typo.xs.copyWith(color: lx.textMuted)),
          ],
        ],
        _aiExtras(lx, typo),
      ],
    );
  }

  Widget _dictExtraPanel(
    LxColors lx,
    FTypography typo,
    DictEntry entry,
    DictExtras? extras,
  ) {
    final rows = <Widget>[
      if (entry.forms.isNotEmpty)
        _dictMetaRowWidget(
          lx,
          typo,
          '词形',
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final e in entry.forms.entries)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${e.key} ',
                        style: typo.xs.copyWith(
                          fontSize: 12,
                          color: lx.textSubtle,
                          height: 1.45,
                        ),
                      ),
                      TextSpan(
                        text: e.value,
                        style: typo.xs.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: lx.text,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      if (extras != null && extras.collocations.isNotEmpty)
        _dictMetaRow(
          lx,
          typo,
          '搭配',
          extras.collocations.join(' · '),
          valueColor: lx.text,
        ),
      if (extras != null && extras.synonyms.isNotEmpty)
        _dictMetaRow(lx, typo, '近义', extras.synonyms.join(', ')),
      if (extras != null && extras.antonyms.isNotEmpty)
        _dictMetaRow(lx, typo, '反义', extras.antonyms.join(', ')),
      if (extras != null && extras.family.isNotEmpty)
        _dictMetaRow(lx, typo, '词族', extras.family.join(' · ')),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: lx.surfaceMuted.withValues(alpha: lx.isDark ? 0.85 : 0.72),
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: lx.border.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _dictMetaRow(
    LxColors lx,
    FTypography typo,
    String label,
    String value, {
    Color? valueColor,
  }) {
    return _dictMetaRowWidget(
      lx,
      typo,
      label,
      Text(
        value,
        style: typo.xs.copyWith(
          fontSize: 12.5,
          height: 1.45,
          color: valueColor ?? lx.textMuted,
        ),
      ),
    );
  }

  Widget _dictMetaRowWidget(
    LxColors lx,
    FTypography typo,
    String label,
    Widget child,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 40,
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              label,
              style: typo.xs.copyWith(
                fontSize: 12,
                color: lx.textSubtle,
                fontWeight: FontWeight.w600,
                height: 1.45,
              ),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }

  Widget _exampleCard(
    LxColors lx,
    FTypography typo, {
    required String en,
    String? zh,
    bool ai = false,
    required String ttsId,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: lx.surfaceMuted.withValues(alpha: lx.isDark ? 0.85 : 0.65),
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 3,
              decoration: BoxDecoration(
                color: lx.accent.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (ai) ...[
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        'AI',
                        style: typo.xs.copyWith(
                          color: lx.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  _speakableLine(
                    en,
                    typo.sm.copyWith(
                      fontSize: 13.5,
                      height: 1.5,
                      color: lx.text,
                    ),
                    ttsId,
                  ),
                  if (zh != null && zh.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      zh,
                      style: typo.xs.copyWith(
                        fontSize: 12.5,
                        height: 1.45,
                        color: lx.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// An English sentence with a speaker after it (the speaker is omitted when
  /// the text has no English).
  Widget _speakableLine(String text, TextStyle style, String id) {
    return Row(
      children: [
        Expanded(child: Text(text, style: style)),
        LxSpeakInline(
          text: TtsService.englishForSpeech(text) ?? '',
          id: id,
          lineHeight: 20,
        ),
      ],
    );
  }

  Widget _pill(
    LxColors lx,
    FTypography typo,
    String label, {
    Color? fg,
    Color? bg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg ?? lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        label,
        style: typo.xs.copyWith(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: fg ?? lx.textMuted,
          height: 1.25,
        ),
      ),
    );
  }

  /// The AI part under the dictionary block: the 'AI 详解' button (or the
  /// setup hint), loading, failure, and the AI example and note.
  Widget _aiExtras(LxColors lx, FTypography typo) {
    final muted = typo.sm.copyWith(color: lx.textMuted);
    if (_aiLoading) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: ValueListenableBuilder<AiStreamUpdate?>(
          valueListenable: _stream,
          builder: (context, update, _) {
            final text = update?.text ?? '';
            if (text.isEmpty) {
              return Row(
                children: [
                  const FCircularProgress(
                    size: FCircularProgressSizeVariant.sm,
                  ),
                  const SizedBox(width: 8),
                  Text('AI 补充中…', style: typo.xs.copyWith(color: lx.textMuted)),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(child: Text(text, style: muted)),
                const SizedBox(width: 4),
                AiStreamingCaret(color: lx.accent),
              ],
            );
          },
        ),
      );
    }
    if (_failed) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          children: [
            Text('AI 补充失败', style: typo.xs.copyWith(color: lx.textMuted)),
            const SizedBox(width: 8),
            FButton(
              size: FButtonSizeVariant.sm,
              variant: FButtonVariant.outline,
              onPress: _onRetry,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_dict != null && !_aiAsked) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: _aiReady
            ? FButton(
                size: FButtonSizeVariant.sm,
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                prefix: const Icon(FIcons.sparkles),
                onPress: _askAi,
                child: const Text('AI 详解'),
              )
            : Text(
                '配置 AI 后可显示例句和讲解',
                style: typo.xs.copyWith(color: lx.textMuted),
              ),
      );
    }
    final result = _result;
    if (result == null) return const SizedBox.shrink();
    if (result.exampleEn.isEmpty &&
        result.exampleZh.isEmpty &&
        result.note.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (result.exampleEn.isNotEmpty)
            _exampleCard(
              lx,
              typo,
              en: result.exampleEn,
              zh: result.exampleZh,
              ttsId: 'capture-ex',
            )
          else if (result.exampleZh.isNotEmpty)
            Text(result.exampleZh, style: muted),
          if (result.note.isNotEmpty) ...[
            if (result.exampleEn.isNotEmpty || result.exampleZh.isNotEmpty)
              const SizedBox(height: 10),
            Text(
              result.note,
              style: typo.xs.copyWith(color: lx.textSubtle, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _actionBar() {
    final hasResult = _hasResult;
    final inCards = _saved || _inCards;
    final addedOn = _existing == null ? null : _addedOn(_existing!.createdAt);
    final muted = context.theme.typography.xs.copyWith(
      color: LxColors.of(context).textSubtle,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        FButton(
          size: FButtonSizeVariant.sm,
          variant: FButtonVariant.outline,
          mainAxisSize: MainAxisSize.min,
          prefix: Icon(_copied ? FIcons.check : FIcons.copy),
          onPress: hasResult ? _copy : null,
          child: Text(_copied ? '已复制' : '复制'),
        ),
        const SizedBox(width: 8),
        FButton(
          size: FButtonSizeVariant.sm,
          variant: inCards ? FButtonVariant.outline : FButtonVariant.primary,
          mainAxisSize: MainAxisSize.min,
          prefix: Icon(inCards ? FIcons.check : FIcons.bookPlus),
          onPress: (!hasResult || _saving || inCards) ? null : _save,
          child: Text(
            _saved
                ? '已加入'
                : _inCards
                ? '已在卡片中'
                : (_saving ? '加入中…' : '加入卡片'),
          ),
        ),
        if (addedOn != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '已于 $addedOn 加入',
              style: muted,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        if (widget.onOpenInQuery != null) ...[
          const SizedBox(width: 8),
          FButton(
            size: FButtonSizeVariant.sm,
            variant: FButtonVariant.outline,
            mainAxisSize: MainAxisSize.min,
            prefix: const Icon(FIcons.search),
            onPress: !hasResult
                ? null
                : () => widget.onOpenInQuery!(_result?.source ?? _dict!.query),
            child: const Text('深入查询'),
          ),
        ],
      ],
    );
  }
}
