import 'dart:async' show Timer, unawaited;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Hover/tap English-word popups shared by the word detail
/// (`DictEntryView`, via its `_hoverEnglishText` wrapper) and card
/// review markdown: hovering (mouse) or tapping (touch) an English
/// token pops up that word's dictionary explanation. Only one popup
/// exists at a time and its content carries no hover words, so popups
/// never nest. A host may pass [WordPopupAddCallback] to show a
/// plus button in the popup.

/// Callback that adds a word as a study card.
typedef WordPopupAddCallback = Future<void> Function(String word);

/// Callback that reports whether [word] already has a study card. When a
/// host supplies one, the popup shows a check （已加入） instead of the
/// plus button for words already in the library.
typedef WordPopupInCardsCallback = Future<bool> Function(String word);

/// Inherited default [WordPopupAddCallback] for every [HoverWord] below
/// (word details, AI query results, etc.) when an explicit callback is not
/// passed directly to [hoverEnglishText] / [hoverEnglishSpans].
class WordPopupAddScope extends InheritedWidget {
  final WordPopupAddCallback? onAddWord;
  final WordPopupInCardsCallback? inCards;

  const WordPopupAddScope({
    super.key,
    required this.onAddWord,
    this.inCards,
    required super.child,
  });

  static WordPopupAddCallback? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WordPopupAddScope>()
      ?.onAddWord;

  static WordPopupInCardsCallback? maybeInCardsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WordPopupAddScope>()?.inCards;

  @override
  bool updateShouldNotify(WordPopupAddScope oldWidget) =>
      onAddWord != oldWidget.onAddWord || inCards != oldWidget.inCards;
}

/// Whether [word] already has a study card in [controller]'s repository
/// (matched by front through the dictionary lemma when the token is an
/// inflected form). The popup's 已加入 check uses this via
/// [WordPopupInCardsCallback]; failures read as "not in cards".
Future<bool> wordPopupInCards(AppController controller, String word) async {
  try {
    final token = word.trim();
    if (token.isEmpty) return false;
    if (await controller.repository.findStudyCardByFront(token) != null) {
      return true;
    }
    final lookup = (await OfflineDictionary.instance()).lookup(token);
    final lemma = lookup?.entry.word.trim() ?? '';
    if (lemma.isEmpty || lemma == token) return false;
    return await controller.repository.findStudyCardByFront(lemma) != null;
  } catch (_) {
    return false;
  }
}

/// Standard plus-button handler for in-app word/card details: looks [word] up
/// in the offline dictionary (falling back to stored AI info when absent),
/// adds it as a study card, notifies [controller], and shows a toast.
Future<void> addWordFromPopup(
  BuildContext context,
  AppController controller,
  String word, {
  required String sourceLabel,
}) async {
  try {
    final dict = await OfflineDictionary.instance();
    final lookup = dict.lookup(word);
    WordCardDraft? draft;
    if (lookup != null) {
      draft = buildWordCardDraft(
        front: lookup.entry.word,
        dict: lookup,
        source: 'manual',
        sourceLabel: sourceLabel,
      );
    } else {
      final info = await controller.repository.getAiWordInfo(
        normalizeAiWordKey(word),
      );
      if (info != null && info.enrich.isNotEmpty) {
        final rawSenses = info.enrich['senses'];
        String? firstMeaning;
        if (rawSenses is List) {
          for (final s in rawSenses) {
            if (s is Map) {
              final m = s['meaning']?.toString().trim() ?? '';
              if (m.isNotEmpty) {
                firstMeaning = m;
                break;
              }
            }
          }
        }
        final examples = <WordCardExample>[];
        final rawExamples = info.enrich['examples'];
        if (rawExamples is List) {
          for (final e in rawExamples) {
            if (e is Map && (e['en']?.toString().trim().isNotEmpty ?? false)) {
              examples.add(
                WordCardExample(
                  en: e['en'].toString().trim(),
                  zh: e['zh']?.toString().trim() ?? '',
                ),
              );
            }
          }
        }
        if (firstMeaning != null || examples.isNotEmpty) {
          draft = buildWordCardDraft(
            front: word.trim(),
            fallbackMeaning: firstMeaning,
            examples: examples,
            source: 'manual',
            sourceLabel: sourceLabel,
          );
        }
      }
    }
    String title;
    if (draft == null) {
      title = '词典未收录';
    } else {
      final added = await addWordCard(controller.repository, draft);
      controller.notifyCardsChanged();
      title = added == WordCardAddResult.added ? '已加入卡片' : '卡片已存在';
    }
    if (!context.mounted) return;
    if (context.findAncestorStateOfType<FToasterState>() != null) {
      showFToast(
        context: context,
        icon: title == '已加入卡片' ? const Icon(FIcons.check) : null,
        title: Text(title),
      );
    }
  } catch (e) {
    if (!context.mounted) return;
    if (context.findAncestorStateOfType<FToasterState>() != null) {
      showFToast(
        context: context,
        title: const Text('加入失败'),
        description: Text('$e'),
      );
    }
  }
}

/// Every English token in [text] becomes a [HoverWord]: hovering (mouse) or
/// tapping (touch) it pops up that word's dictionary explanation. Non-English
/// runs (Chinese, punctuation) stay plain text, so wrapping is unchanged.
/// Tokens whose lower-cased form is in [highlightedWords] (the entry being
/// exemplified, incl. inflected forms) render with [highlightStyle] instead
/// of [style] — example sentences highlight their headword that way.
Widget hoverEnglishText(
  String text,
  TextStyle style, {
  WordPopupAddCallback? onAddWord,
  WordPopupInCardsCallback? inCards,
  Set<String> highlightedWords = const {},
  TextStyle? highlightStyle,
}) {
  final spans = hoverEnglishSpans(
    text,
    style,
    onAddWord: onAddWord,
    inCards: inCards,
    highlightedWords: highlightedWords,
    highlightStyle: highlightStyle,
  );
  return Text.rich(
    TextSpan(style: style, children: spans),
    textAlign: TextAlign.start,
  );
}

/// [hoverEnglishText] as inline spans, for embedding in a larger
/// TextSpan tree (markdown). English tokens become [HoverWord]s
/// carrying [style]; everything else stays plain spans with [style].
List<InlineSpan> hoverEnglishSpans(
  String text,
  TextStyle style, {
  WordPopupAddCallback? onAddWord,
  WordPopupInCardsCallback? inCards,
  Set<String> highlightedWords = const {},
  TextStyle? highlightStyle,
}) {
  final spans = <InlineSpan>[];
  var start = 0;
  for (final m in _englishTokenRe.allMatches(text)) {
    if (m.start > start) {
      spans.add(TextSpan(text: text.substring(start, m.start), style: style));
    }
    final word = m.group(0)!;
    final tokenStyle = highlightedWords.contains(word.toLowerCase())
        ? (highlightStyle ?? style)
        : style;
    spans.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: HoverWord(
          lookupText: word,
          onAddWord: onAddWord,
          inCards: inCards,
          child: Text(word, style: tokenStyle),
        ),
      ),
    );
    start = m.end;
  }
  if (start == 0) return [TextSpan(text: text, style: style)];
  if (start < text.length) {
    spans.add(TextSpan(text: text.substring(start), style: style));
  }
  return spans;
}

final RegExp _englishTokenRe = RegExp(r"[A-Za-z][A-Za-z'\-]*");

/// Makes [child] (a word in the detail) pop up its dictionary explanation:
/// mouse hover shows it while hovered, a touch tap pins it until tapped
/// away. Only one popup exists at a time and its content carries no
/// [HoverWord], so popups never nest （最多一层套娃）.
class HoverWord extends StatefulWidget {
  final String lookupText;
  final Widget child;
  final WordPopupAddCallback? onAddWord;
  final WordPopupInCardsCallback? inCards;

  const HoverWord({
    super.key,
    required this.lookupText,
    required this.child,
    this.onAddWord,
    this.inCards,
  });

  @override
  State<HoverWord> createState() => HoverWordState();
}

class HoverWordState extends State<HoverWord> {
  final GlobalKey _anchorKey = GlobalKey();
  Timer? _showTimer;

  String get _word => widget.lookupText.trim();

  Rect? _anchorRect() {
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  WordPopupAddCallback? _effectiveOnAddWord() =>
      widget.onAddWord ?? WordPopupAddScope.maybeOf(context);

  WordPopupInCardsCallback? _effectiveInCards() =>
      widget.inCards ?? WordPopupAddScope.maybeInCardsOf(context);

  void _show({required bool modal}) {
    final rect = _anchorRect();
    if (rect == null || !mounted) return;
    _WordPopup.show(
      context,
      _word,
      rect,
      modal: modal,
      onAddWord: _effectiveOnAddWord(),
      inCards: _effectiveInCards(),
    );
  }

  @override
  void dispose() {
    _showTimer?.cancel();
    _WordPopup.hideFor(_word);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_word.isEmpty) return widget.child;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        _WordPopup.hoverEnter(_word);
        _showTimer?.cancel();
        _showTimer = Timer(const Duration(milliseconds: 300), () {
          if (mounted) _show(modal: false);
        });
      },
      onExit: (_) {
        _showTimer?.cancel();
        _WordPopup.hoverExit(_word);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          // Touch/stylus only: mouse is served by hover above, and a tap
          // there would fight the hover popup. Tapping pins the popup.
          if (details.kind == PointerDeviceKind.touch ||
              details.kind == PointerDeviceKind.stylus) {
            _showTimer?.cancel();
            final rect = _anchorRect();
            if (rect != null) {
              _WordPopup.toggle(
                context,
                _word,
                rect,
                onAddWord: _effectiveOnAddWord(),
                inCards: _effectiveInCards(),
              );
            }
          }
        },
        child: KeyedSubtree(key: _anchorKey, child: widget.child),
      ),
    );
  }
}

/// The single word-explanation popup （一层）. Hover popups follow the mouse
/// (hide shortly after leaving the word); touch popups are pinned behind a
/// transparent barrier that any outside tap dismisses.
class _WordPopup {
  _WordPopup._();

  static OverlayEntry? _entry;
  static String? _word;
  static bool _modal = false;
  static final GlobalKey _popupKey = GlobalKey();
  static Timer? _hideTimer;
  static Timer? _lifetimeTimer;
  static WordPopupAddCallback? _onAddWord;
  static WordPopupInCardsCallback? _inCards;

  /// Normalized word currently under the mouse (any HoverWord instance),
  /// or null when the mouse is over no word. The popup hides only when this
  /// becomes null — entering another word never cancels the hide of the
  /// previous one without a following show/exit managing it.
  static String? _hoverKey;

  /// Screen rect of the word the popup is anchored to (for the global
  /// pointer listeners below).
  static Rect? _anchor;

  static String _key(String word) => word.trim().toLowerCase();

  static void hoverEnter(String word) {
    _hoverKey = _key(word);
    cancelPendingHide();
  }

  static void hoverExit(String word) {
    if (_hoverKey == _key(word)) _hoverKey = null;
    if (_modal || _entry == null || _hoverKey != null) return;
    _scheduleHide(const Duration(milliseconds: 180));
  }

  static void cancelPendingHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  /// Hides on the next event-loop turn (safe to call mid pointer dispatch).
  static void _hideSoon() {
    cancelPendingHide();
    _hideTimer = Timer(Duration.zero, hide);
  }

  static void _scheduleHide(Duration delay) {
    cancelPendingHide();
    _hideTimer = Timer(delay, hide);
  }

  static void hideFor(String word) {
    if (_key(word) == _word) hide();
  }

  /// Whether [pos] is inside the popup container itself (e.g. pressing
  /// its plus button must not count as an outside tap).
  static bool _insidePopup(Offset pos) {
    final box = _popupKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(pos);
  }

  static void hide() {
    cancelPendingHide();
    _lifetimeTimer?.cancel();
    _lifetimeTimer = null;
    _entry?.remove();
    _entry = null;
    _word = null;
    _modal = false;
    _anchor = null;
    _onAddWord = null;
    _inCards = null;
  }

  static void toggle(
    BuildContext context,
    String word,
    Rect anchor, {
    WordPopupAddCallback? onAddWord,
    WordPopupInCardsCallback? inCards,
  }) {
    if (_key(word) == _word && _entry != null && _modal) {
      hide();
      return;
    }
    show(
      context,
      word,
      anchor,
      modal: true,
      onAddWord: onAddWord,
      inCards: inCards,
    );
  }

  static Future<DictLookup?> _lookup(String word) async {
    try {
      return (await OfflineDictionary.instance()).lookup(word);
    } catch (_) {
      return null;
    }
  }

  static void show(
    BuildContext context,
    String word,
    Rect anchor, {
    required bool modal,
    WordPopupAddCallback? onAddWord,
    WordPopupInCardsCallback? inCards,
  }) {
    hide();
    final screen = MediaQuery.of(context).size;
    final width = screen.width - 24 < 300 ? screen.width - 24 : 300.0;
    var left = anchor.left;
    if (left + width > screen.width - 12) left = screen.width - 12 - width;
    if (left < 12) left = 12;
    // Below the word unless that would run off the bottom of the screen.
    final below = anchor.bottom + 170 < screen.height;
    final future = _lookup(word);
    _word = _key(word);
    _modal = modal;
    _anchor = anchor;
    _onAddWord = onAddWord;
    _inCards = inCards;
    if (!modal) {
      // Failsafe: a hover popup never outlives this, even when no exit
      // event ever arrives (wheel-scrolled away under a stationary mouse,
      // window focus lost, word unmounted without disposal, ...).
      _lifetimeTimer = Timer(const Duration(seconds: 6), hide);
    }
    _entry = OverlayEntry(
      builder: (overlayContext) {
        final lx = LxColors.of(overlayContext);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (modal)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: hide,
                child: const SizedBox.expand(),
              ),
            Positioned(
              left: left,
              top: below ? anchor.bottom + 6 : null,
              bottom: below ? null : screen.height - anchor.top + 6,
              width: width,
              // Moving into the popup (e.g. to press its plus button)
              // keeps a hover popup alive; leaving it re-arms the hide.
              child: MouseRegion(
                onEnter: (_) => cancelPendingHide(),
                onExit: (_) {
                  if (!_modal) {
                    _scheduleHide(const Duration(milliseconds: 180));
                  }
                },
                child: Container(
                  key: _popupKey,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: lx.surface,
                    borderRadius: BorderRadius.circular(LxRadius.md),
                    border: Border.all(color: lx.border),
                    boxShadow: lxCardShadow,
                  ),
                  child: _WordPopupCard(
                    word: word,
                    future: future,
                    onAddWord: _onAddWord,
                    inCards: _inCards,
                  ),
                ),
              ),
            ),
            // Screen-wide, non-absorbing pointer watch: scrolling (wheel
            // signal, or a touch drag that leaves the anchor), or pressing
            // anywhere away from the word, dismisses the popup. These are
            // the cases where the word's own hover-exit may never fire.
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) _hideSoon();
              },
              onPointerDown: (event) {
                final a = _anchor;
                if (a != null &&
                    !a.inflate(16).contains(event.position) &&
                    !_insidePopup(event.position)) {
                  _hideSoon();
                }
              },
              onPointerMove: (event) {
                final a = _anchor;
                if (a != null &&
                    _modal &&
                    !a.inflate(40).contains(event.position) &&
                    !_insidePopup(event.position)) {
                  _hideSoon();
                }
              },
              child: const SizedBox.expand(),
            ),
          ],
        );
      },
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }
}

/// One sense as text: 'vt. 放弃, 抛弃', or just the meaning when pos is empty.
String _senseLine(DictSense sense) =>
    sense.pos.isEmpty ? sense.meaning : '${sense.pos} ${sense.meaning}';

/// Plain dictionary summary shown in the [_WordPopup] (no nested hover
/// words): headword, phonetic, inflection note, first senses, plus a
/// 「加入卡片」plus button when the host passed an add callback.
class _WordPopupCard extends StatefulWidget {
  final String word;
  final Future<DictLookup?> future;
  final WordPopupAddCallback? onAddWord;
  final WordPopupInCardsCallback? inCards;

  const _WordPopupCard({
    required this.word,
    required this.future,
    this.onAddWord,
    this.inCards,
  });

  @override
  State<_WordPopupCard> createState() => _WordPopupCardState();
}

class _WordPopupCardState extends State<_WordPopupCard> {
  bool _adding = false;
  bool? _alreadyInCards;
  bool _justAdded = false;

  @override
  void initState() {
    super.initState();
    final check = widget.inCards;
    if (check != null) {
      unawaited(
        check(widget.word).then((inCards) {
          if (mounted) setState(() => _alreadyInCards = inCards);
        }),
      );
    }
  }

  bool get _inCards => _justAdded || (_alreadyInCards ?? false);

  Widget _headerRow(
    String title,
    String phonetic,
    TextStyle titleStyle,
    TextStyle phoneticStyle,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 6,
            children: [
              Text(title, style: titleStyle),
              if (phonetic.isNotEmpty)
                Text('/$phonetic/', style: phoneticStyle),
            ],
          ),
        ),
        if (widget.onAddWord != null)
          if (_inCards)
            LxIconAction(icon: FIcons.check, tooltip: '已加入卡片', onPress: null)
          else
            LxIconAction(
              icon: FIcons.plus,
              tooltip: '加入卡片',
              onPress: _adding
                  ? null
                  : () async {
                      setState(() => _adding = true);
                      try {
                        await widget.onAddWord!(widget.word);
                        // The add callbacks toast 已加入卡片/卡片已存在； either
                        // outcome means the word is in the library now.
                        if (mounted) setState(() => _justAdded = true);
                      } finally {
                        if (mounted) setState(() => _adding = false);
                      }
                    },
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    TextStyle t(double size, Color color, {FontWeight? weight}) =>
        typo.sm.copyWith(fontSize: size, color: color, fontWeight: weight);

    return FutureBuilder<DictLookup?>(
      future: widget.future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Text('正在加载词典…', style: t(13, lx.textMuted));
        }
        final lookup = snapshot.data;
        if (lookup == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _headerRow(
                widget.word,
                '',
                t(15, lx.text, weight: FontWeight.w700),
                t(13, lx.textMuted),
              ),
              const SizedBox(height: 4),
              Text('词典未收录', style: t(13, lx.textMuted)),
            ],
          );
        }
        final entry = lookup.entry;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _headerRow(
              entry.word,
              entry.phonetic,
              t(15, lx.text, weight: FontWeight.w700),
              t(13, lx.textMuted),
            ),
            if (lookup.inflectionNote != null) ...[
              const SizedBox(height: 2),
              Text(lookup.inflectionNote!, style: t(12, lx.textMuted)),
            ],
            for (var i = 0; i < entry.senses.length && i < 3; i++) ...[
              const SizedBox(height: 4),
              Text(
                _senseLine(entry.senses[i]),
                style: typo.sm.copyWith(
                  fontSize: 13,
                  color: lx.text,
                  height: 1.45,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
