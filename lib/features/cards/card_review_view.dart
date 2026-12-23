import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/ai_enrich_existing.dart';
import 'package:lingox/core/dictionary/ai_info_sync.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_stream.dart' show AiCancelToken;
import 'package:lingox/core/services/haptics.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/srs/easy_days.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/leech.dart';
import 'package:lingox/core/srs/review_queue.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/ui/rating_button.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/ui/word_hover_popup.dart';
import 'package:lingox/features/cards/answer_fx.dart';
import 'package:lingox/features/cards/card_ai_supplement_sheet.dart';

/// Width of the centred reveal button on desktop (see _buildRevealButton).
const _desktopRevealWidth = 240.0;

/// Content column width on compact/phone layouts.
const _reviewMaxWidth = 560.0;

/// Wider content column on desktop layouts, aligned with the 880px desktop
/// pages (设置 / AI 查询 / 翻译).
const _reviewMaxWidthDesktop = 880.0;

double _reviewWidthFor(bool compact) =>
    compact ? _reviewMaxWidth : _reviewMaxWidthDesktop;

/// In-app spaced-repetition review session for the 卡片整理 page. Embedded
/// under the page header; it has no header of its own.
class CardReviewView extends StatefulWidget {
  final AppController controller;

  /// Opens the card editor for [card]; the view reloads afterwards.
  final Future<void> Function(StudyCard card)? onEdit;

  /// When set, shows only this card as a preview: no queue, ratings, undo
  /// or timers; the review schedule is never changed.
  final int? previewCardId;

  /// Reports the session totals after each queue rebuild, so the host page
  /// header can update without rescanning every card itself.
  final void Function({required int remaining, required int answersToday})?
  onQueueStats;

  const CardReviewView({
    super.key,
    required this.controller,
    this.onEdit,
    this.previewCardId,
    this.onQueueStats,
  });

  @override
  State<CardReviewView> createState() => _CardReviewViewState();
}

class _UndoStep {
  final int cardId;
  final CardSchedule? previous;
  final String logId;

  /// The card before a leech action (tag / suspend) this answer caused.
  final StudyCard? leechBefore;

  const _UndoStep(this.cardId, this.previous, this.logId, {this.leechBefore});
}

class _CardReviewViewState extends State<CardReviewView>
    with TickerProviderStateMixin {
  static const _maxUndo = 50;
  static const _extraNewStep = 10;

  final _random = math.Random();
  final _typeCtrl = TextEditingController();
  final _typeFocus = FocusNode(debugLabel: 'card-review-type');
  final _keyFocus = FocusNode(debugLabel: 'card-review-keys');

  /// Stored AI info (AI完善 + AI助记） by normalized term, loaded with the
  /// cards and kept in sync here after each generation (same record the
  /// 墨墨 page and capture popup use).
  Map<String, AiWordInfo> _aiInfoByWord = {};

  /// Terms currently generating AI info, tracked per kind so AI完善 and
  /// AI助记 for the same term can run side by side (each button spins and
  /// disables only itself).
  final Set<String> _aiBusyEnrichWords = {};
  final Set<String> _aiBusyMnemonicWords = {};
  final Map<String, Map<String, dynamic>> _streamingEnrichByWord = {};
  final Map<String, String> _streamingMnemonicByWord = {};
  final List<AiCancelToken> _aiCancelTokens = [];

  OfflineDictionary? _dict;
  final _undoStack = <_UndoStep>[];
  late final AnswerFxController _fx;

  List<StudyCard> _cards = const [];
  bool _loaded = false;
  bool _busy = false;

  /// Dictionary/AI detail blocks (the heavy part of the back) enter the
  /// tree when the reveal effect finishes, so their first layout does
  /// not stall the reveal animation's opening frames. The card back
  /// text itself shows immediately. Reset on every (re)shown card.
  bool _detailReady = false;
  Timer? _detailTimer;

  bool get _showDetailBlocks => _preview || _detailReady;

  ReviewQueue? _queue;
  StudyCard? _current;
  bool _revealed = false;
  // Set when a new card is shown; the spelling field takes focus once it is
  // built and this view is the visible, unobscured route.
  bool _typeFocusPending = false;
  DateTime _shownAt = DateTime.now();
  String? _typedText;
  int _extraNew = 0;
  int? _pinnedId;
  int? _lastId;
  Timer? _dueTimer;
  // Once-a-second tick, only running while the elapsed label or auto advance
  // needs it (see _syncTicker). _tick notifies the label; _autoMs counts the
  // time the current card has been shown (or its answer) while active.
  Timer? _ticker;
  final _tick = ValueNotifier<int>(0);
  int _autoMs = 0;

  int _seenCardsVersion = -1;
  int _seenDataVersion = -1;
  int _lastTab = -1;

  /// The cards version our own [_answer] is about to publish: [_cards] is
  /// already updated locally then, so [_onControllerChanged] must not
  /// answer it with a full reload (queue rebuild + AI re-aggregation)
  /// right behind the tap.
  int _ownAnswerCardsVersion = -1;
  String _seenSettings = '';

  /// One-entry memo for the rating-row FSRS preview: the row rebuilds on
  /// every timer tick, and preview() plans all four ratings each time.
  Map<CardRating, FsrsReviewResult>? _previewCache;
  String _previewKey = '';

  /// Incremental DayLoad counts (due day -> cards due): rebuilt wholesale
  /// on reload, adjusted per card on replace — answering must not rescan
  /// every card's due date (that scan alone cost ~29ms in Debug).
  Map<DateTime, int> _dayLoadCounts = const {};
  int _dayLoadHour = -1;

  void _rebuildDayLoad(int hour) {
    _dayLoadCounts = DayLoad.fromCards(
      _cards,
      dayStartHour: hour,
    ).dueCounts;
    _dayLoadHour = hour;
  }

  void _bumpDayLoad(StudyCard? card, int delta) {
    final due = card?.srs?.due;
    if (due == null || _dayLoadHour < 0) return;
    final key = DayLoad.dayKey(due, _dayLoadHour);
    final v = (_dayLoadCounts[key] ?? 0) + delta;
    if (v <= 0) {
      _dayLoadCounts.remove(key);
    } else {
      _dayLoadCounts[key] = v;
    }
  }

  /// The load balancer's input for scheduling [current]: the incremental
  /// counts minus the card being scheduled (as the old fromCards scan of
  /// all other cards produced).
  DayLoad _dayLoadExcluding(StudyCard current) {
    final hour = _controller.settings.srsDayStartHour;
    if (hour != _dayLoadHour) _rebuildDayLoad(hour);
    final counts = Map<DateTime, int>.of(_dayLoadCounts);
    final due = current.srs?.due;
    if (due != null) {
      final key = DayLoad.dayKey(due, hour);
      final v = (counts[key] ?? 0) - 1;
      if (v <= 0) {
        counts.remove(key);
      } else {
        counts[key] = v;
      }
    }
    return DayLoad(dueCounts: counts, dayStartHour: hour);
  }

  AppController get _controller => widget.controller;

  bool get _preview => widget.previewCardId != null;

  /// Settings used for the queue: the stored ones plus this session's extra
  /// new-card allowance.
  AppSettings get _settings {
    final s = _controller.settings;
    return _extraNew == 0
        ? s
        : s.copyWith(srsNewPerDay: s.srsNewPerDay + _extraNew);
  }

  @override
  void initState() {
    super.initState();
    _fx = AnswerFxController(vsync: this);
    _seenCardsVersion = _controller.cardsVersion;
    _seenDataVersion = _controller.dataVersion;
    _lastTab = _controller.currentTab;
    _seenSettings = _settingsKey(_controller.settings);
    _controller.addListener(_onControllerChanged);
    HardwareKeyboard.instance.addHandler(_onGlobalKey);
    _reload();
    unawaited(_loadDict());
    // Loads the offline voice before the first card is spoken.
    unawaited(TtsService.instance.warmUp());
  }


  @override
  void dispose() {
    for (final token in _aiCancelTokens) {
      token.cancel();
    }
    _aiCancelTokens.clear();
    HardwareKeyboard.instance.removeHandler(_onGlobalKey);
    _controller.removeListener(_onControllerChanged);
    _dueTimer?.cancel();
    _detailTimer?.cancel();
    _ticker?.cancel();
    _tick.dispose();
    _fx.dispose();
    _typeCtrl.dispose();
    _typeFocus.dispose();
    _keyFocus.dispose();
    // After the frame: the speaker buttons are being torn down right now.
    Future<void>.microtask(_stopReviewSpeech);
    super.dispose();
  }

  /// Stops speech started by this view; leaves other speech alone.
  static void _stopReviewSpeech() {
    final playing = TtsService.instance.speaking.value;
    if (playing != null && playing.startsWith('card-review:')) {
      unawaited(TtsService.instance.stop());
    }
  }

  static String _speakId(StudyCard card, {required bool revealed}) =>
      'card-review:${card.id}:${revealed ? 'back' : 'front'}';

  /// English read for the visible side: the front before reveal; after reveal
  /// the back when pure English, else the front when pure English.
  static String? _speechFor(StudyCard card, {required bool revealed}) {
    if (!revealed) return TtsService.englishForSpeech(card.front);
    return TtsService.englishForSpeech(card.back) ??
        TtsService.englishForSpeech(card.front);
  }

  /// Speaks the visible side. Returns false when that side has no English.
  bool _speakSide(StudyCard card, {required bool revealed}) {
    final text = _speechFor(card, revealed: revealed);
    if (text == null) return false;
    unawaited(
      TtsService.instance.speak(text, id: _speakId(card, revealed: revealed)),
    );
    return true;
  }

  /// Synthesizes in the background the speech that comes next: the back of
  /// [card] and the front of the card after it. Skips sides without English.
  /// Also warms the current and next card's AI enrich/mnemonic (settings-gated
  /// inside [_maybeAutoGenerateAi], missing-only) while the current card is
  /// up, so revealing them does not wait on generation.
  void _prefetchAhead(StudyCard card) {
    final next = _queue?.order.where((c) => c.id != card.id).firstOrNull;
    final texts = [
      _speechFor(card, revealed: true),
      if (next != null) _speechFor(next, revealed: false),
    ];
    for (final text in texts) {
      if (text != null) TtsService.instance.prefetch(text);
    }
    // Warm the dictionary cache (Rust-backed when ready) so revealing the
    // card's detail does not re-lookup on the reveal frame.
    final dict = _dict;
    if (dict != null) {
      final term = _pureWordTerm(card) ?? _phraseTerm(card);
      if (term != null) unawaited(dict.lookupAsync(term));
      if (next != null) {
        final nextTerm = _pureWordTerm(next) ?? _phraseTerm(next);
        if (nextTerm != null) unawaited(dict.lookupAsync(nextTerm));
      }
    }
    unawaited(_maybeAutoGenerateAi(card));
    if (next != null) unawaited(_maybeAutoGenerateAi(next));
  }

  static String _settingsKey(AppSettings s) => jsonEncode(s.toJson());

  void _onControllerChanged() {
    if (!mounted) return;
    final c = _controller;
    final tab = c.currentTab;
    final becameReview = tab == LxTabs.review && _lastTab != LxTabs.review;
    _lastTab = tab;
    if (becameReview) {
      _seenCardsVersion = c.cardsVersion;
      _seenDataVersion = c.dataVersion;
      _seenSettings = _settingsKey(c.settings);
      _reload();
      return;
    }
    if (tab != LxTabs.review && !TickerMode.valuesOf(context).enabled) {
      // Offstage in the shell stack (its TickerMode is disabled there;
      // e.g. rating in 墨墨单词 bumps the cards version): a full reload
      // (AI re-aggregation + queue rebuild) per rating taxes that tab's
      // frames for nothing. Becoming visible reloads above. The
      // TickerMode check keeps standalone/preview mounts (tab is not
      // review there either) reacting to settings and version changes.
      _seenCardsVersion = c.cardsVersion;
      _seenDataVersion = c.dataVersion;
      _seenSettings = _settingsKey(c.settings);
      return;
    }
    if (c.cardsVersion == _ownAnswerCardsVersion &&
        c.dataVersion == _seenDataVersion) {
      _seenCardsVersion = c.cardsVersion;
      _seenSettings = _settingsKey(c.settings);
      return;
    }
    if (c.cardsVersion != _seenCardsVersion ||
        c.dataVersion != _seenDataVersion) {
      _seenCardsVersion = c.cardsVersion;
      _seenDataVersion = c.dataVersion;
      _seenSettings = _settingsKey(c.settings);
      _reload();
      return;
    }
    final key = _settingsKey(c.settings);
    if (key != _seenSettings) {
      _seenSettings = key;
      if (_loaded) setState(_rebuild);
    }
  }

  Future<void> _reload() async {
    final cards = await _controller.repository.listStudyCards();
    var aiInfos = const <AiWordInfo>[];
    try {
      aiInfos = await _controller.repository.listAiWordInfos();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cards = cards;
      _rebuildDayLoad(_controller.settings.srsDayStartHour);
      _aiInfoByWord = {for (final i in aiInfos) i.word: i};
      _loaded = true;
      _rebuild();
    });
  }

  Future<void> _loadDict() async {
    try {
      final dict = dictionaryIfReady() ?? await OfflineDictionary.instance();
      if (!mounted) return;
      setState(() => _dict = dict);
    } catch (_) {
      // No dictionary: lookups miss and the AI fallback takes over.
    }
  }

  Future<DictLookup?> _lookupTerm(String term) async {
    try {
      final dict =
          _dict ?? dictionaryIfReady() ?? await OfflineDictionary.instance();
      _dict = dict;
      return dict.lookup(term);
    } catch (_) {
      return null;
    }
  }

  /// Recomputes the queue and picks the current card. A passive rebuild
  /// (reload, settings change) keeps the current card; [advance] picks the
  /// next one after an answer or an undo.
  void _rebuild({bool advance = false}) {
    if (_preview) {
      final pick = _byId(_cards, widget.previewCardId!);
      _queue = null;
      _setCurrent(pick, DateTime.now(), force: advance);
      _syncTicker();
      return;
    }
    final now = DateTime.now();
    final queue = ReviewQueue.build(
      _cards,
      _settings,
      now,
      scope: _settings.reviewScope,
    );
    final list = queue.order;

    StudyCard? pick;
    if (_pinnedId != null) pick = _byId(list, _pinnedId!);
    if (pick == null && !advance && _current != null) {
      pick = _byId(list, _current!.id);
    }
    if (pick == null) {
      for (final c in list) {
        if (c.id != _lastId) {
          pick = c;
          break;
        }
      }
      pick ??= list.isEmpty ? null : list.first;
    }
    _pinnedId = null;
    _queue = queue;
    widget.onQueueStats?.call(
      remaining: queue.remaining,
      answersToday: queue.answersToday,
    );
    // After an answer or undo the card is shown again from its question side,
    // even when it is picked again (a learning card due soon).
    _setCurrent(pick, now, force: advance);
    _scheduleDueTimer(queue, now);
    _syncTicker();
  }

  static StudyCard? _byId(List<StudyCard> list, int id) {
    for (final c in list) {
      if (c.id == id) return c;
    }
    return null;
  }

  void _setCurrent(StudyCard? card, DateTime now, {bool force = false}) {
    if (force || card?.id != _current?.id) {
      _detailReady = false;
      _detailTimer?.cancel();
      _detailTimer = null;
      _revealed = false;
      _typedText = null;
      _typeCtrl.clear();
      _typeFocusPending = true;
      _shownAt = now;
      _autoMs = 0;
      // Leaving the previous card (answer, undo, next) ends its speech.
      _stopReviewSpeech();
      if (card != null) {
        // Autoplay + prefetch after this frame: their synchronous heads
        // (text splitting, dictionary bridge calls, AI checks) would
        // otherwise block the answer animation's early frames, since
        // _setCurrent runs inside the answer's setState.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _current?.id != card.id) return;
          if (_controller.settings.ttsAutoPlayReview &&
              _autoPlayable(card)) {
            _speakSide(card, revealed: false);
          }
          // After the speak above, so the current card's speech is queued
          // first.
          _prefetchAhead(card);
        });
      }
    }
    _current = card;
  }

  void _scheduleDueTimer(ReviewQueue queue, DateTime now) {
    _dueTimer?.cancel();
    _dueTimer = null;
    final due = queue.nextLearningDue;
    if (!queue.isEmpty || due == null) return;
    var wait = due.difference(now) + const Duration(seconds: 1);
    if (wait < const Duration(seconds: 1)) wait = const Duration(seconds: 1);
    _dueTimer = Timer(wait, () {
      if (mounted) _reload();
    });
  }

  void _replaceCard(int id, StudyCard? updated) {
    if (updated == null) return;
    final old = _cards.where((c) => c.id == id).firstOrNull;
    _bumpDayLoad(old, -1);
    _cards = [for (final c in _cards) c.id == id ? updated : c];
    _bumpDayLoad(updated, 1);
  }

  bool _typingEnabled(StudyCard card, AppSettings settings) =>
      settings.srsTypeAnswer && (card.typingAnswer ?? '').trim().isNotEmpty;

  static String _normalizeAnswer(String s) =>
      s.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  void _reveal({ReviewInput source = ReviewInput.key}) {
    final card = _current;
    if (card == null || _revealed) return;
    if (source == ReviewInput.tap) {
      unawaited(Haptics.reveal(enabled: _controller.settings.reviewHaptics));
    }
    _typeFocusPending = false;
    _detailReady = source == ReviewInput.auto;
    setState(() {
      _typedText =
          _typingEnabled(card, _settings) && _typeCtrl.text.trim().isNotEmpty
          ? _typeCtrl.text.trim()
          : null;
      _revealed = true;
    });
    _autoMs = 0;
    _syncTicker();
    if (source != ReviewInput.auto) {
      _detailTimer?.cancel();
      final revealCardId = card.id;
      _detailTimer = Timer(
        Duration(milliseconds: _fx.durationMsOf(AnswerFxKind.reveal)),
        () {
          if (mounted && _revealed && _current?.id == revealCardId) {
            setState(() => _detailReady = true);
          }
        },
      );
    }
    _keyFocus.requestFocus();
    if (_controller.settings.ttsAutoPlayReview && _autoPlayable(card)) {
      _speakSide(card, revealed: true);
    }
    unawaited(_maybeAutoGenerateAi(card));
  }

  void _coverAnswer() {
    if (_current == null || !_revealed) return;
    setState(() => _setCurrent(_current, DateTime.now(), force: true));
    _keyFocus.requestFocus();
  }

  /// Gives the spelling field focus once it is built, if this view is the
  /// visible tab and no dialog or sheet is covering it. Called from build so
  /// that a tab switch (which rebuilds through TickerMode) retries it.
  void _scheduleTypeFocus(BuildContext context) {
    if (!_typeFocusPending || !_canTakeFocus(context)) return;
    // Touch layouts: a new card never opens the keyboard; the user taps the
    // field. (Revealing a card removes the field, so a run of typed cards
    // cannot keep the focus here.)
    if (LxScope.of(context).compact) {
      _typeFocusPending = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_typeFocusPending || _revealed) return;
      if (!_canTakeFocus(context)) return;
      _typeFocusPending = false;
      _typeFocus.requestFocus();
    });
  }

  static bool _canTakeFocus(BuildContext context) {
    final tickerOn = TickerMode.valuesOf(context).enabled;
    final route = ModalRoute.of(context);
    return tickerOn && (route == null || route.isCurrent);
  }

  String _newLogId(DateTime now) {
    final hex = _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
    return 'rl_${now.microsecondsSinceEpoch}_$hex';
  }

  Future<void> _answer(
    CardRating rating, {
    ReviewInput source = ReviewInput.key,
  }) async {
    final card = _current;
    if (card == null || !_revealed || _busy) return;
    _busy = true;
    if (source == ReviewInput.tap) {
      unawaited(
        Haptics.answer(rating, enabled: _controller.settings.reviewHaptics),
      );
    }
    try {
      final base = _controller.settings;
      final repo = _controller.repository;
      final now = DateTime.now();
      final scheduler = FsrsScheduler(
        FsrsConfig.fromSettings(base),
        dayLoad: _dayLoadExcluding(card),
      );
      final result = scheduler.review(card.srs, rating, now);
      final logId = _newLogId(now);
      final durationMs = capAnswerDurationMs(
        now.difference(_shownAt),
        base.srsMaxAnswerSeconds,
      );
      final saved = await repo.saveCardReview(
        card.id,
        schedule: result.schedule,
        log: CardReviewLog(
          id: logId,
          rating: rating,
          stateBefore: card.srs?.state ?? CardSrsState.newCard,
          reviewedAt: now.toUtc(),
          elapsedDays: result.elapsedDays,
          scheduledSeconds: result.interval.inSeconds,
          durationMs: durationMs,
        ),
      );
      if (!mounted) return;
      var current = saved;
      StudyCard? leechBefore;
      if (saved != null &&
          becameLeech(
            before: card.srs,
            after: result.schedule,
            threshold: base.srsLeechThreshold,
          )) {
        final leeched = applyLeechAction(saved, action: base.srsLeechAction);
        if (!identical(leeched, saved)) {
          leechBefore = saved;
          current = await repo.updateStudyCard(leeched);
          if (!mounted) return;
          _showLeechToast(base.srsLeechAction);
        }
      }
      _undoStack.add(
        _UndoStep(card.id, card.srs, logId, leechBefore: leechBefore),
      );
      if (_undoStack.length > _maxUndo) _undoStack.removeAt(0);
      _lastId = card.id;
      _pinnedId = null;
      _replaceCard(card.id, current);
      _ownAnswerCardsVersion = _controller.cardsVersion + 1;
      _controller.notifyCardsChanged();
      setState(() => _rebuild(advance: true));
    } finally {
      _busy = false;
    }
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty || _busy) return;
    _busy = true;
    try {
      final step = _undoStack.removeLast();
      final repo = _controller.repository;
      var saved = await repo.undoCardReview(
        step.cardId,
        previous: step.previous,
        logId: step.logId,
      );
      final before = step.leechBefore;
      if (saved != null && before != null) {
        saved = await repo.updateStudyCard(
          saved.copyWith(tags: before.tags, suspended: before.suspended),
        );
      }
      if (!mounted) return;
      _replaceCard(step.cardId, saved);
      _pinnedId = step.cardId;
      _lastId = null;
      _controller.notifyCardsChanged();
      setState(() => _rebuild(advance: true));
    } finally {
      _busy = false;
    }
  }

  void _showLeechToast(String action) {
    if (context.findAncestorStateOfType<FToasterState>() == null) return;
    showFToast(
      context: context,
      title: Text(action == 'suspend' ? '这张卡片多次遗忘，已暂停' : '这张卡片多次遗忘，已标记为难记'),
    );
  }

  /// Starts the once-a-second tick when the elapsed label or auto advance
  /// needs it; stops it otherwise (so idle views keep no timers).
  void _syncTicker() {
    if (_preview) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    final s = _controller.settings;
    final autoOn = _revealed
        ? s.srsAutoAnswerSeconds > 0
        : s.srsAutoShowAnswerSeconds > 0;
    final needed = mounted && _current != null && (s.srsShowTimer || autoOn);
    if (needed) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  /// Auto advance runs only while this view is on screen and no dialog,
  /// sheet or other route covers it.
  bool _autoActive() {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    return TickerMode.valuesOf(context).enabled &&
        (route == null || route.isCurrent);
  }

  void _onTick() {
    if (!mounted) return;
    _tick.value++;
    final card = _current;
    if (card == null || !_autoActive()) return;
    _autoMs += 1000;
    if (_busy) return;
    final s = _controller.settings;
    if (!_revealed) {
      final after = s.srsAutoShowAnswerSeconds;
      if (after <= 0 || _autoMs < after * 1000) return;
      // A typed answer that is not submitted yet keeps the card hidden.
      if (_typingEnabled(card, _settings) && _typeCtrl.text.trim().isNotEmpty) {
        return;
      }
      _reveal(source: ReviewInput.auto);
    } else {
      final after = s.srsAutoAnswerSeconds;
      if (after <= 0 || _autoMs < after * 1000) return;
      _answer(_autoRating(s.srsAutoAnswerAction), source: ReviewInput.auto);
    }
  }

  static CardRating _autoRating(String action) => switch (action) {
    'hard' => CardRating.hard,
    'good' => CardRating.good,
    _ => CardRating.again,
  };

  static String _formatElapsed(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final sec = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$sec';
  }

  Future<void> _editCurrent(StudyCard card) async {
    final onEdit = widget.onEdit;
    if (onEdit == null) return;
    await onEdit(card);
    if (mounted) await _reload();
  }

  Future<void> _openAiSupplement(StudyCard card) async {
    // Word/phrase cards carry structured AI info: the joined explanation is
    // stored as its own supplement entry (shown/hidden/reordered like the
    // other word-detail blocks). Other cards have no AI record, so the text
    // appends to the back as before.
    final term = _pureWordTerm(card) ?? _phraseTerm(card);
    final added = await showCardAiSupplementSheet(
      context,
      controller: _controller,
      card: card,
    );
    if (!mounted || added == null || added.trim().isEmpty) return;
    if (term != null) {
      await _addSupplement(card, term, added);
      return;
    }

    final existing = card.back.trim();
    final updatedBack = existing.isEmpty
        ? added.trim()
        : '$existing\n\n${added.trim()}';
    _pinnedId = card.id;
    final saved = await _controller.repository.updateStudyCard(
      card.copyWith(
        back: updatedBack,
        tags: card.tags.contains(kAiSupplementTag)
            ? card.tags
            : [...card.tags, kAiSupplementTag],
      ),
    );
    if (!mounted) return;
    _replaceCard(card.id, saved);
    _controller.notifyCardsChanged();
    // Adding from the question side: flip to the answer so the new
    // explanation (or appended text) is visible immediately.
    if (!_revealed && _current?.id == card.id) _reveal();
    showFToast(context: context, title: const Text('已补充到卡片背面'));
  }

  /// Adds AI补充 text to [term]'s stored [AiWordInfo.supplements] (one
  /// entry per join), syncs the block into this card's back, and tags the
  /// card AI补充. The supplement lives separately from enrich/mnemonics, so
  /// regenerating AI助记 never touches it.
  Future<void> _addSupplement(StudyCard card, String term, String added) async {
    final key = normalizeAiWordKey(term);
    var existing = _aiInfoByWord[key];
    if (existing == null) {
      try {
        existing = await _controller.repository.getAiWordInfo(term);
      } catch (_) {}
      if (!mounted) return;
    }
    final text = normalizeAiSupplementText(added);
    if (text.isEmpty) return;
    final known = existing?.supplements ?? const <String>[];
    if (known.length == 1 && known.first == text) {
      _toastAiCard('已在补充解释中', '这段内容已经加入过了');
      return;
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = AiWordInfo(
      word: key,
      enrich: existing?.enrich ?? const {},
      mnemonics: existing?.mnemonics ?? const [],
      mnemonicsManual: existing?.mnemonicsManual ?? false,
      supplements: [text],
      updatedAt: now,
      enrichAttemptedAt: existing?.enrichAttemptedAt ?? '',
      mnemonicAttemptedAt: existing?.mnemonicAttemptedAt ?? '',
    );
    _pinnedId = card.id;
    try {
      // New AI补充 replaces the old one (per-kind record).
      await _controller.repository.saveAiSupplement(key, text, updatedAt: now);
    } catch (e) {
      if (mounted) _toastAiCard('加入补充解释失败', '$e');
      return;
    }
    if (!mounted) return;
    final latest = _aiInfoByWord[key];
    final merged = latest == null
        ? updated
        : updated.copyWith(
            enrich: latest.enrich,
            mnemonics: latest.mnemonics,
            mnemonicsManual: latest.mnemonicsManual,
            mnemonicAttemptedAt: latest.mnemonicAttemptedAt,
            enrichAttemptedAt: latest.enrichAttemptedAt,
          );
    setState(() => _aiInfoByWord[key] = merged);
    try {
      final saved = await _controller.repository.updateStudyCard(
        card.copyWith(
          back: appendAiInfoToCardBack(card.back, merged),
          tags: card.tags.contains(kAiSupplementTag)
              ? card.tags
              : [...card.tags, kAiSupplementTag],
        ),
      );
      if (!mounted) return;
      _replaceCard(card.id, saved);
    } catch (_) {
      // The stored supplement already saved (and shows in the AI 补充解释
      // section); only the synced back copy is stale.
    }
    _controller.notifyCardsChanged();
    // Adding from the question side: flip to the answer so the new
    // AI 补充解释 block is visible immediately.
    if (!_revealed && _current?.id == card.id) _reveal();
    showFToast(context: context, title: const Text('已加入 AI 补充解释'));
  }

  /// Manual edit of the stored AI补充 (pencil on a supplement block line):
  /// saves through the repository (synced) and replaces the card-back block
  /// so review and card editors stay in sync. Empty text deletes the entry.
  Future<void> _editSupplement(
    StudyCard card,
    String term,
    int index,
    String current,
  ) async {
    final key = normalizeAiWordKey(term);
    final info = _aiInfoByWord[key];
    if (info == null || index < 0 || index >= info.supplements.length) return;
    final saved = await showAiSupplementEditor(context, current);
    if (saved == null || !mounted) return;
    final text = normalizeAiSupplementText(saved);
    final next = [...info.supplements];
    if (text.isEmpty) {
      next.removeAt(index);
    } else {
      next[index] = text;
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = AiWordInfo(
      word: info.word,
      enrich: info.enrich,
      mnemonics: info.mnemonics,
      mnemonicsManual: info.mnemonicsManual,
      supplements: next,
      updatedAt: now,
      enrichAttemptedAt: info.enrichAttemptedAt,
      mnemonicAttemptedAt: info.mnemonicAttemptedAt,
    );
    try {
      await _controller.repository.saveAiSupplements(
        info.word,
        next,
        updatedAt: now,
      );
    } catch (e) {
      if (mounted) _toastAiCard('补充解释保存失败', '$e');
      return;
    }
    if (!mounted) return;
    final latest = _aiInfoByWord[key];
    final merged = latest == null
        ? updated
        : updated.copyWith(
            enrich: latest.enrich,
            mnemonics: latest.mnemonics,
            mnemonicsManual: latest.mnemonicsManual,
            enrichAttemptedAt: latest.enrichAttemptedAt,
            mnemonicAttemptedAt: latest.mnemonicAttemptedAt,
          );
    setState(() => _aiInfoByWord[key] = merged);
    try {
      final target = _current?.id == card.id ? _current! : card;
      final newBack = appendAiInfoToCardBack(target.back, merged);
      if (newBack != target.back) {
        final savedCard = await _controller.repository.updateStudyCard(
          target.copyWith(back: newBack),
        );
        if (mounted) setState(() => _replaceCard(target.id, savedCard));
      }
    } catch (_) {
      // The stored supplement already saved (and shows in the AI 补充解释
      // block); only the synced back copy is stale.
    }
    _controller.notifyCardsChanged();
    _toastAiCard(
      text.isEmpty ? '已删除补充解释' : '补充解释已保存',
      '已云同步，其他设备也能看到',
    );
  }

  // --- AI完善 / AI助记： same AiWordInfo record as the 墨墨 page. Pure
  // word cards get both actions; phrase cards get 助记 only. ---

  /// The bare term of a pure single-word card, or null.
  static String? _pureWordTerm(StudyCard card) =>
      isPureEnglishWord(card.front) ? plainCardFront(card.front) : null;

  static final _phraseLike = RegExp(r'^[^\n.!?;:,，。？！；：、…]{1,60}$');

  static bool _looksLikePhrase(String term) {
    final tokens = term.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).length;
    return tokens >= 1 && tokens <= 5 && _phraseLike.hasMatch(term);
  }

  /// The phrase term of a phrase card: the practice cards record it in
  /// `originContext` and as a `短语：…` first front line; capture cards
  /// carry it as the whole front. Anything sentence-like is rejected.
  static String? _phraseTerm(StudyCard card) {
    if (card.effectiveKind != 'phrase') return null;
    for (final raw in [card.originContext, card.front]) {
      var t = plainCardFront(raw).split('\n').first.trim();
      for (final prefix in ['短语：', '短语:']) {
        if (t.startsWith(prefix)) t = t.substring(prefix.length).trim();
      }
      if (_looksLikePhrase(t)) return t;
    }
    return null;
  }

  static final _englishPhraseRe = RegExp(r"^[A-Za-z][A-Za-z'\- ]*$");

  /// Whether [card] may auto-play audio: a pure English word, or an
  /// English phrase card. Other cards (sentences, grammar questions,
  /// Chinese terms) never auto-play; manual speak/R still works.
  static bool _autoPlayable(StudyCard card) {
    if (isPureEnglishWord(card.front)) return true;
    final term = _phraseTerm(card);
    return term != null && _englishPhraseRe.hasMatch(term);
  }

  /// Stamps an automatic attempt both in the repository (survives restarts
  /// and syncs) and in the local aggregate (so the cooldown applies within
  /// this session too).
  Future<void> _recordAutoAttempt(
    String key, {
    bool enrich = false,
    bool mnemonic = false,
  }) async {
    final at = DateTime.now().toUtc();
    final ts = at.toIso8601String();
    try {
      await _controller.repository.recordAiAttempt(
        key,
        enrich: enrich,
        mnemonic: mnemonic,
        at: at,
      );
    } catch (_) {}
    if (!mounted) return;
    final existing = _aiInfoByWord[key];
    setState(() {
      _aiInfoByWord[key] = AiWordInfo(
        word: key,
        enrich: existing?.enrich ?? const {},
        mnemonics: existing?.mnemonics ?? const [],
        mnemonicsManual: existing?.mnemonicsManual ?? false,
        supplements: existing?.supplements ?? const [],
        updatedAt: existing?.updatedAt ?? ts,
        enrichAttemptedAt: enrich ? ts : (existing?.enrichAttemptedAt ?? ''),
        mnemonicAttemptedAt: mnemonic
            ? ts
            : (existing?.mnemonicAttemptedAt ?? ''),
      );
    });
  }

  /// Auto-generation on reveal / prefetch (settings-gated, silent): enrich
  /// pure words whose record is still empty, mnemonic word/phrase cards with
  /// no mnemonic yet. Enrich and mnemonic run in parallel; manual mnemonics
  /// are never auto-overwritten.
  Future<void> _maybeAutoGenerateAi(StudyCard card) async {
    final settings = _controller.settings;
    if (!settings.autoAiEnrich && !settings.autoAiMnemonic) return;
    if (!_controller.aiClient.isConfigured(settings)) return;
    final pure = _pureWordTerm(card);
    final term = pure ?? _phraseTerm(card);
    if (term == null) return;
    final key = normalizeAiWordKey(term);
    final info = _aiInfoByWord[key];
    final tasks = <Future<void>>[];
    if (pure != null &&
        settings.autoAiEnrich &&
        (info == null || info.enrich.isEmpty) &&
        !(info?.enrichAttemptedWithin(kAiAutoAttemptCooldown) ?? false)) {
      tasks.add(_runAiEnrich(card, term, silent: true, auto: true));
    }
    if (settings.autoAiMnemonic) {
      final hasMnemonic =
          info?.mnemonics.any((m) => m.trim().isNotEmpty) ?? false;
      if (!hasMnemonic &&
          !(info?.mnemonicsManual ?? false) &&
          !(info?.mnemonicAttemptedWithin(kAiAutoAttemptCooldown) ?? false)) {
        tasks.add(_runAiMnemonic(card, term, silent: true, auto: true));
      }
    }
    if (tasks.isNotEmpty) await Future.wait(tasks);
  }

  Set<String> _aiBusyKindsFor(String term) {
    final key = normalizeAiWordKey(term);
    return {
      if (_aiBusyEnrichWords.contains(key)) 'enrich',
      if (_aiBusyMnemonicWords.contains(key)) 'mnemonic',
    };
  }

  void _toastAiCard(String title, [String? description]) {
    if (context.findAncestorStateOfType<FToasterState>() == null) return;
    showFToast(
      context: context,
      title: Text(title),
      description: description == null ? null : Text(description),
    );
  }

  /// The term's first known Chinese meaning (dictionary, else stored AI
  /// senses, else the card back), used as the hint for AI generation.
  String _meaningHint(StudyCard card, String term, DictLookup? lookup) {
    if (lookup != null && lookup.entry.senses.isNotEmpty) {
      return lookup.entry.senses.first.meaning;
    }
    final senses = _aiInfoByWord[normalizeAiWordKey(term)]?.enrich['senses'];
    if (senses is List) {
      for (final s in senses) {
        if (s is Map && (s['meaning']?.toString().trim().isNotEmpty ?? false)) {
          return s['meaning'].toString().trim();
        }
      }
    }
    final cjk = RegExp(r'[㐀-鿿豈-﫿]');
    for (final raw in card.back.split('\n')) {
      var line = raw.trim();
      if (line.isEmpty || line.startsWith('/') || line.startsWith('>')) {
        continue;
      }
      final dash = line.indexOf(' — ');
      if (dash > 0) {
        final rhs = line.substring(dash + 3).trim();
        if (rhs.isNotEmpty) return rhs;
      }
      line = line.replaceFirst(RegExp(r'^-\s*(?:\*\S+\*\s*)?'), '');
      if (line.startsWith('/')) continue;
      if (cjk.hasMatch(line)) {
        return line.length > 100 ? line.substring(0, 100) : line;
      }
    }
    return '';
  }

  /// AI完善： generates the detail categories for [term] in one request
  /// and persists them (cloud-synced) merged over any existing AI info.
  /// [silent] suppresses toasts (used when adding a dictionary-miss word
  /// from the word popup, which toasts the add outcome itself).
  Future<void> _runAiEnrich(
    StudyCard card,
    String term, {
    bool silent = false,
    bool auto = false,
  }) async {
    final key = normalizeAiWordKey(term);
    if (_aiBusyEnrichWords.contains(key)) return;
    final settings = _controller.settings;
    if (!_controller.aiClient.isConfigured(settings)) {
      if (!silent) _toastAiCard('AI 未配置', '在设置里填写 AI API Key 后可用');
      return;
    }
    // Mark busy before the first await so a rapid double-tap cannot launch
    // two requests (and so auto and manual runs cannot overlap).
    setState(() {
      _aiBusyEnrichWords.add(key);
      _streamingEnrichByWord.remove(key);
    });
    AiCancelToken? cancel;
    try {
      final lookup = await _lookupTerm(term);
      if (!mounted) return;
      final entry = lookup?.entry;
      final missing = missingAiEnrichCategories(entry);
      if (entry != null && missing.isEmpty) {
        if (auto) {
          await _recordAutoAttempt(key, enrich: true);
        }
        if (!silent) _toastAiCard('词典信息已完整', '该词的类别词典都有，无需 AI 完善');
        return;
      }
      cancel = AiCancelToken();
      _aiCancelTokens.add(cancel);
      final raw = await _controller.aiClient.enrichWord(
        settings: settings,
        word: term,
        meaningZhHint: _meaningHint(card, term, lookup),
        existingContext: aiEnrichExistingContext(entry),
        missingCategories: missing,
        cancel: cancel,
        onUpdate: (partial) {
          if (!mounted || cancel!.isCancelled) return;
          final pruned = pruneAiEnrichAgainstEntry(partial, entry);
          if (pruned.isEmpty) return;
          setState(() => _streamingEnrichByWord[key] = pruned);
        },
      );
      if (!mounted || cancel.isCancelled) return;
      if (raw == null) {
        if (auto) {
          await _recordAutoAttempt(key, enrich: true);
        }
        if (!silent) _toastAiCard('AI 完善失败', '检查 AI 设置或网络后重试');
        return;
      }
      final enrich = pruneAiEnrichAgainstEntry(raw, entry);
      if (enrich.isEmpty) {
        if (auto) {
          await _recordAutoAttempt(key, enrich: true);
        }
        if (!silent) {
          if (entry != null) {
            _toastAiCard('AI 未发现缺失信息', '词典已有信息完整，AI 返回的都是重复内容');
          } else {
            _toastAiCard('AI 完善失败', '检查 AI 设置后重试');
          }
        }
        return;
      }
      // New AI完善 replaces the old AI完善 record only; AI助记 and AI补充
      // are stored separately and stay untouched.
      final now = DateTime.now().toUtc().toIso8601String();
      try {
        await _controller.repository.saveAiEnrich(key, enrich, updatedAt: now);
      } catch (e) {
        if (mounted && !silent) _toastAiCard('AI 完善失败', '$e');
        return;
      }
      if (!mounted) return;
      final existing = _aiInfoByWord[key];
      final info = AiWordInfo(
        word: key,
        enrich: enrich,
        mnemonics: existing?.mnemonics ?? const [],
        mnemonicsManual: existing?.mnemonicsManual ?? false,
        supplements: existing?.supplements ?? const [],
        updatedAt: now,
        enrichAttemptedAt: '',
        mnemonicAttemptedAt: existing?.mnemonicAttemptedAt ?? '',
      );
      setState(() => _aiInfoByWord[key] = info);
      _controller.notifyCardsChanged();
      unawaited(syncAiInfoAfterSave(_controller.repository, info));
      if (!silent) _toastAiCard('AI 完善已保存', '已云同步，其他设备也能看到');
    } catch (e) {
      if (auto) {
        await _recordAutoAttempt(key, enrich: true);
      }
      if (mounted && !silent) _toastAiCard('AI 完善失败', '$e');
    } finally {
      _streamingEnrichByWord.remove(key);
      if (cancel != null) _aiCancelTokens.remove(cancel);
      if (mounted) setState(() => _aiBusyEnrichWords.remove(key));
    }
  }

  /// AI助记： generates one memory hook for [term] and replaces the stored
  /// mnemonics with it (synced). When the current mnemonics carry manual
  /// edits, asks first — generating overwrites them.
  Future<void> _runAiMnemonic(
    StudyCard card,
    String term, {
    bool silent = false,
    bool auto = false,
  }) async {
    final key = normalizeAiWordKey(term);
    if (_aiBusyMnemonicWords.contains(key)) return;
    final settings = _controller.settings;
    if (!_controller.aiClient.isConfigured(settings)) {
      if (!silent) _toastAiCard('AI 未配置', '在设置里填写 AI API Key 后可用');
      return;
    }
    setState(() {
      _aiBusyMnemonicWords.add(key);
      _streamingMnemonicByWord.remove(key);
    });
    AiCancelToken? cancel;
    try {
      final before = _aiInfoByWord[key];
      if (before != null &&
          before.mnemonicsManual &&
          before.mnemonics.any((m) => m.trim().isNotEmpty)) {
        // Silent (auto) generation never overwrites a manual mnemonic.
        if (auto) return;
        final ok = await showMnemonicOverwriteConfirm(context);
        if (!ok || !mounted) return;
      }
      final lookup = await _lookupTerm(term);
      if (!mounted) return;
      cancel = AiCancelToken();
      _aiCancelTokens.add(cancel);
      final result = await _controller.aiClient.generateMnemonic(
        settings: settings,
        word: term,
        meaningZh: _meaningHint(card, term, lookup),
        cancel: cancel,
        onUpdate: (update) {
          if (!mounted || cancel!.isCancelled) return;
          final text = update.text.trim();
          if (text.isEmpty) return;
          setState(() => _streamingMnemonicByWord[key] = text);
        },
      );
      if (!mounted || cancel.isCancelled) return;
      if (result == null || result.mnemonic.trim().isEmpty) {
        if (auto) {
          await _recordAutoAttempt(key, mnemonic: true);
        }
        if (!silent) _toastAiCard('AI 助记失败', '检查 AI 设置或网络后重试');
        return;
      }
      final mnemonic = result.mnemonic.trim();
      final now = DateTime.now().toUtc().toIso8601String();
      try {
        // New AI助记 replaces the old hook only.
        await _controller.repository.saveAiMnemonic(
          key,
          [mnemonic],
          manual: false,
          updatedAt: now,
        );
      } catch (e) {
        if (mounted && !silent) _toastAiCard('AI 助记失败', '$e');
        return;
      }
      if (!mounted) return;
      final existing = _aiInfoByWord[key];
      final info = AiWordInfo(
        word: key,
        enrich: existing?.enrich ?? const {},
        mnemonics: [mnemonic],
        mnemonicsManual: false,
        supplements: existing?.supplements ?? const [],
        updatedAt: now,
        enrichAttemptedAt: existing?.enrichAttemptedAt ?? '',
        mnemonicAttemptedAt: '',
      );
      setState(() => _aiInfoByWord[key] = info);
      _controller.notifyCardsChanged();
      unawaited(
        syncAiInfoAfterSave(_controller.repository, info, toDictionary: false),
      );
      if (!silent) _toastAiCard('AI 助记已保存', '已云同步，其他设备也能看到');
    } catch (e) {
      if (auto) {
        await _recordAutoAttempt(key, mnemonic: true);
      }
      if (mounted && !silent) _toastAiCard('AI 助记失败', '$e');
    } finally {
      _streamingMnemonicByWord.remove(key);
      if (cancel != null) _aiCancelTokens.remove(cancel);
      if (mounted) setState(() => _aiBusyMnemonicWords.remove(key));
    }
  }

  /// Long-press on the AI助记 button: pick the active mnemonic prompt
  /// preset (saved to synced settings, so later manual and automatic
  /// generations use it).
  Future<void> _showAiMnemonicPromptPicker() async {
    final settings = _controller.settings;
    final picked = await showAiMnemonicPromptPicker(
      context,
      presets: settings.aiMnemonicPrompts,
      activePromptId: settings.aiMnemonicActivePromptId,
    );
    if (picked == null || !mounted) return;
    if (picked == _controller.settings.aiMnemonicActivePromptId) return;
    await _controller.updateSettings(
      _controller.settings.copyWith(aiMnemonicActivePromptId: picked),
    );
    if (!mounted) return;
    _toastAiCard(
      'AI 助记提示',
      '已切换为「${_controller.settings.activeAiMnemonicPrompt.name}」'
          '，点击 AI 助记将按此生成',
    );
  }

  /// Manual mnemonic edit from the pencil on a mnemonic line: saves
  /// through the repository (synced) and marks the record manually
  /// edited, so the next AI助记 asks before overwriting.
  Future<void> _editMnemonic(String term, int index, String current) async {
    final info = _aiInfoByWord[normalizeAiWordKey(term)];
    if (info == null || index < 0 || index >= info.mnemonics.length) return;
    final saved = await showMnemonicEditor(context, current);
    if (saved == null || !mounted) return;
    final next = [...info.mnemonics];
    final trimmed = saved.trim();
    if (trimmed.isEmpty) {
      next.removeAt(index);
    } else {
      next[index] = trimmed;
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = AiWordInfo(
      word: info.word,
      enrich: info.enrich,
      mnemonics: next,
      mnemonicsManual: true,
      supplements: info.supplements,
      updatedAt: now,
      enrichAttemptedAt: info.enrichAttemptedAt,
      mnemonicAttemptedAt: info.mnemonicAttemptedAt,
    );
    try {
      await _controller.repository.saveAiMnemonic(
        info.word,
        next,
        manual: true,
        updatedAt: now,
      );
    } catch (e) {
      if (mounted) _toastAiCard('助记保存失败', '$e');
      return;
    }
    if (!mounted) return;
    final latest = _aiInfoByWord[info.word];
    final merged = latest == null
        ? updated
        : updated.copyWith(
            enrich: latest.enrich,
            supplements: latest.supplements,
            enrichAttemptedAt: latest.enrichAttemptedAt,
          );
    setState(() => _aiInfoByWord[info.word] = merged);
    _controller.notifyCardsChanged();
    unawaited(
      syncAiInfoAfterSave(_controller.repository, merged, toDictionary: false),
    );
    _toastAiCard('助记已保存', '已云同步，其他设备也能看到');
  }

  bool _addingWord = false;

  /// Card draft built from the stored AI info for a dictionary-miss word
  /// (first AI sense as meaning, AI examples), or null when no AI senses
  /// are stored.
  WordCardDraft? _aiInfoCardDraft(String word) {
    final enrich = _aiInfoByWord[normalizeAiWordKey(word)]?.enrich ?? const {};
    if (enrich.isEmpty) return null;
    String? firstMeaning;
    final senses = enrich['senses'];
    if (senses is List) {
      for (final s in senses) {
        if (s is Map && (s['meaning']?.toString().trim().isNotEmpty ?? false)) {
          firstMeaning = s['meaning'].toString().trim();
          break;
        }
      }
    }
    final examples = <WordCardExample>[];
    final rawExamples = enrich['examples'];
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
    return buildWordCardDraft(
      front: word,
      fallbackMeaning: firstMeaning,
      examples: examples,
      source: 'manual',
      sourceLabel: '卡片复习',
    );
  }

  /// Adds the tapped [word] as a card and returns the toast title for the
  /// outcome. Dictionary hits build from the entry; misses fall back to
  /// stored AI info, generating it silently on the spot when absent
  /// (same flow as the 墨墨 page's add).
  Future<String> _addWordCardFromReview(StudyCard card, String word) async {
    final lookup = await _lookupTerm(word);
    if (lookup != null) {
      final draft = buildWordCardDraft(
        front: lookup.entry.word,
        dict: lookup,
        source: 'manual',
        sourceLabel: '卡片复习',
      );
      final added = await addWordCard(_controller.repository, draft);
      _controller.notifyCardsChanged();
      return added == WordCardAddResult.added ? '已加入卡片' : '卡片已存在';
    }
    if ((_aiInfoByWord[normalizeAiWordKey(word)]?.enrich.isEmpty ?? true)) {
      await _runAiEnrich(card, word, silent: true);
    }
    final draft = _aiInfoCardDraft(word);
    if (draft == null) return '词典未收录';
    final added = await addWordCard(_controller.repository, draft);
    _controller.notifyCardsChanged();
    return added == WordCardAddResult.added ? '已加入卡片' : '卡片已存在';
  }

  /// Bilingual example lines for under the front (English only while looking
  /// at the question; the Chinese translation joins the same line after the
  /// answer is revealed) when the "show examples" setting is on for
  /// word/phrase cards.
  List<({String en, String zh})> _reviewExamples(
    StudyCard card,
    AppSettings settings,
  ) {
    if (!settings.reviewShowExamples) return const [];
    final kind = card.effectiveKind;
    if (kind != 'word' && kind != 'phrase') return const [];
    final out = <({String en, String zh})>[];
    for (final raw in markedCardExamples(card.back)) {
      final cut = raw.indexOf(' — ');
      final en = (cut >= 0 ? raw.substring(0, cut) : raw).trim();
      final zh = (cut >= 0 ? raw.substring(cut + 3) : '').trim();
      if (en.isNotEmpty) out.add((en: en, zh: zh));
    }
    return out;
  }

  /// Word-popup 已加入 check: the tapped word already has a card when its
  /// lemma front is in the loaded queue (`_cards`).
  Future<bool> _wordInCards(String word) async =>
      wordPopupInCards(_controller, word);

  /// Plus-button handler from the word popup: adds [word] and toasts the
  /// outcome. ([_current] is captured so a rating advancing the queue
  /// mid-add cannot redirect the meaning hint.)
  Future<void> _addWordFromReview(String word) async {
    final card = _current;
    if (card == null || _addingWord) return;
    setState(() => _addingWord = true);
    try {
      final title = await _addWordCardFromReview(card, word);
      if (!mounted) return;
      if (context.findAncestorStateOfType<FToasterState>() != null) {
        showFToast(
          context: context,
          icon: title == '已加入卡片' ? const Icon(FIcons.check) : null,
          title: Text(title),
        );
      }
    } catch (e) {
      if (!mounted) return;
      if (context.findAncestorStateOfType<FToasterState>() != null) {
        showFToast(
          context: context,
          title: const Text('加入失败'),
          description: Text('$e'),
        );
      }
    } finally {
      if (mounted) setState(() => _addingWord = false);
    }
  }

  AiWordInfo? _displayAiInfoFor(String term) {
    final key = normalizeAiWordKey(term);
    return mergeStreamingAiWordInfo(
      key: key,
      base: _aiInfoByWord[key],
      streamingEnrich: _streamingEnrichByWord[key],
      streamingMnemonic: _streamingMnemonicByWord[key],
    );
  }

  /// The revealed back as shown on the card. When the stored AI info
  /// carries mnemonics (and the AI助记 block is visible), the structured AI
  /// section below renders them; hide the synced copy in the card back so
  /// the hook is not shown twice. The same applies to AI补充 supplements,
  /// which are always stripped when present so hiding that block hides it.
  String _displayBack(StudyCard card) {
    final term = _pureWordTerm(card) ?? _phraseTerm(card);
    if (term == null) return card.back;
    var back = card.back;
    final info = _displayAiInfoFor(term);
    if (info != null && info.supplements.isNotEmpty) {
      back = cardBackWithoutSupplements(back);
    }
    if (info == null || info.mnemonics.isEmpty) return back;
    // Always strip the synced copy: when visible the structured AI助记 block
    // renders it, when hidden the block must stay hidden too.
    return cardBackWithoutMnemonics(back);
  }

  /// Stored AI sections + action row under the revealed back: both
  /// actions for a pure word, 助记 only for a phrase, nothing otherwise.
  Widget? _buildCardAiSection(
    BuildContext context,
    StudyCard card, {
    required bool compact,
  }) {
    final pure = _pureWordTerm(card);
    final term = pure ?? _phraseTerm(card);
    if (term == null) return null;
    final info = _displayAiInfoFor(term);
    final entry = _lookupSync(term)?.entry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (info != null && !info.isEmpty)
          AiWordInfoSections(
            info: info,
            entry: entry,
            order: _settings.wordDetailOrder,
            hiddenBlocks: _settings.wordDetailHiddenBlocks,
            aiBusyKinds: _aiBusyKindsFor(term),
            onEditMnemonic: (i, t) => _editMnemonic(term, i, t),
            onEditSupplement: (i, t) => _editSupplement(card, term, i, t),
            onAddWord: _addWordFromReview,
            inCards: _wordInCards,
          ),
        if (info != null && !info.isEmpty) const SizedBox(height: LxSpace.md),
        AiWordActionRow(
          onEnrich: pure != null ? () => _runAiEnrich(card, term) : null,
          onMnemonic: () => _runAiMnemonic(card, term),
          onMnemonicLongPress: _showAiMnemonicPromptPicker,
          busyKinds: _aiBusyKindsFor(term),
          compact: compact,
        ),
      ],
    );
  }

  void _addNewCards() {
    setState(() {
      _extraNew += _extraNewStep;
      _rebuild();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    return _handleReviewKey(event)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Global fallback for review keys when the primary focus sits outside
  /// this subtree (a sidebar/tab button after switching pages, say):
  /// the focused [_keyFocus] handler never sees those events, so space
  /// would just re-press that button. Only fires while this view is the
  /// visible, unobscured route (offstage tabs keep their ticker off).
  bool _onGlobalKey(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    if (!_canTakeFocus(context)) return false;
    // Returning true does not stop focus dispatch, so only act when the
    // event would not reach [_onKey] anyway: primary focus outside this
    // subtree (or nowhere). Inside, [_onKey] owns the key.
    var node = FocusManager.instance.primaryFocus;
    while (node != null) {
      if (node == _keyFocus) return false;
      node = node.parent;
    }
    return _handleReviewKey(event);
  }

  /// The term whose mnemonic R should refresh on the revealed back, or
  /// null when R means speak instead: desktop layout only, revealed
  /// word/phrase card, and no mnemonic generation already running.
  String? _mnemonicRefreshTerm(StudyCard card) {
    if (!_revealed) return null;
    if (LxScope.of(context).compact) return null;
    final term = _pureWordTerm(card) ?? _phraseTerm(card);
    if (term == null) return null;
    if (_aiBusyMnemonicWords.contains(normalizeAiWordKey(term))) return null;
    return term;
  }

  /// Shared key handling for [_onKey] and [_onGlobalKey]. Returns whether
  /// the key was consumed.
  bool _handleReviewKey(KeyDownEvent event) {
    // Keys typed into the spelling field belong to the field.
    if (_typeFocus.hasFocus) return false;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      if ((keys.isControlPressed || keys.isMetaPressed) &&
          !keys.isShiftPressed &&
          key == LogicalKeyboardKey.keyZ) {
        if (_preview) return false;
        _undo();
        return true;
      }
      return false;
    }
    if (_current == null) return false;
    if (key == LogicalKeyboardKey.keyR) {
      // Desktop, revealed back of a word/phrase card: R refreshes the AI
      // mnemonic (the AiWordActionRow handler does the same; whichever
      // hardware-keyboard handler runs first wins, the other never fires).
      // Everywhere else R keeps its speak-the-visible-side meaning.
      final term = _mnemonicRefreshTerm(_current!);
      if (term != null) {
        unawaited(_runAiMnemonic(_current!, term));
        return true;
      }
      return _speakSide(_current!, revealed: _revealed);
    }
    if (!_revealed) {
      if (key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        _reveal();
        return true;
      }
      return false;
    }
    if (_preview) {
      if (key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        _coverAnswer();
        return true;
      }
      return false;
    }
    final rating = switch (key) {
      LogicalKeyboardKey.digit1 ||
      LogicalKeyboardKey.numpad1 => CardRating.again,
      LogicalKeyboardKey.digit2 ||
      LogicalKeyboardKey.numpad2 => CardRating.hard,
      LogicalKeyboardKey.digit3 ||
      LogicalKeyboardKey.numpad3 => CardRating.good,
      LogicalKeyboardKey.digit4 ||
      LogicalKeyboardKey.numpad4 => CardRating.easy,
      _ => null,
    };
    if (rating == null) return false;
    _answer(rating);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;

    Widget content = const SizedBox.shrink();
    List<Widget>? cardSections;
    Widget? countsWidget;
    // The answer button / rating row is pinned to a bottom bar on every
    // layout (thumb reach on phone, always visible on desktop) instead of
    // scrolling away under long card backs.
    Widget? actionBar;
    if (!_loaded) {
      content = const SizedBox.shrink();
    } else if (_preview) {
      final card = _current;
      if (card == null) {
        content = const LxEmptyState(
          icon: FIcons.layers,
          title: '卡片已删除',
          message: '这张卡片已不存在。',
        );
      } else {
        final settings = _settings;
        actionBar = _buildActionBar(
          context,
          AnswerFxStage(
            controller: _fx,
            child: _buildAction(context, card, settings, compact: compact),
          ),
        );
        cardSections = _buildReviewSections(
          context,
          card,
          compact: compact,
          showAction: false,
        );
      }
    } else if (_cards.isEmpty) {
      content = _buildNoCards(context);
    } else if (_queue == null || _queue!.isEmpty) {
      content = _buildDone(context, compact: compact);
    } else {
      final card = _current!;
      final settings = _settings;
      actionBar = _buildActionBar(
        context,
        AnswerFxStage(
          controller: _fx,
          child: _buildAction(context, card, settings, compact: compact),
        ),
      );
      countsWidget = _buildCounts(context, _queue!);
      cardSections = _buildReviewSections(
        context,
        card,
        compact: compact,
        showAction: false,
      );
    }

    // Sliver scroll: sections lay out lazily as they enter the viewport,
    // so reveal/answer frames only pay for the visible part of the card
    // (the previous single-column scroll laid out the full dictionary
    // detail up front on every transition). DecoratedSliver
    // reproduces the LxCard surface around the whole section list.
    final lx = LxColors.of(context);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final sidePad = math.max(
      pad,
      (viewportWidth - _reviewWidthFor(compact)) / 2,
    );
    final bottomPad = actionBar == null ? pad + LxSpace.lg : pad;
    final Widget scroll;
    if (cardSections != null) {
      final sections = cardSections;
      scroll = CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(sidePad, pad, sidePad, 0),
            sliver: SliverMainAxisGroup(
              slivers: [
                if (countsWidget != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: LxSpace.lg),
                      child: countsWidget,
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.only(bottom: bottomPad),
                  sliver: DecoratedSliver(
                    decoration: BoxDecoration(
                      color: lx.glass
                          ? lx.surface.withValues(alpha: 0.55)
                          : lx.surface,
                      borderRadius: BorderRadius.circular(LxRadius.lg),
                      border: Border.all(color: lx.border),
                      boxShadow: lx.isDark ? null : lxCardShadow,
                    ),
                    sliver: SliverPadding(
                      padding: EdgeInsets.all(compact ? 16 : 20),
                      sliver: SliverList.builder(
                        itemCount: sections.length,
                        itemBuilder: (context, index) =>
                            RepaintBoundary(child: sections[index]),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    } else {
      scroll = CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(sidePad, pad, sidePad, bottomPad),
            sliver: SliverToBoxAdapter(child: content),
          ),
        ],
      );
    }
    final shakenScroll = AnswerFxShake(controller: _fx, child: scroll);

    final built = Focus(
      focusNode: _keyFocus,
      autofocus: !compact,
      onKeyEvent: _onKey,
      child: actionBar == null
          ? shakenScroll
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: shakenScroll),
                actionBar,
              ],
            ),
    );
    return built;
  }

  /// Pinned bottom bar (all layouts): hairline top border, page background,
  /// and the answer action centred within the same max width as the content.
  Widget _buildActionBar(BuildContext context, Widget action) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: lx.canvas,
        border: Border(top: BorderSide(color: lx.border)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, 8, pad, 8),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _reviewWidthFor(compact)),
            child: SizedBox(width: double.infinity, child: action),
          ),
        ),
      ),
    );
  }

  Widget _buildAction(
    BuildContext context,
    StudyCard card,
    AppSettings settings, {
    required bool compact,
  }) {
    if (!_revealed) {
      return _buildRevealButton(compact: compact);
    }
    if (_preview) {
      return _buildCoverButton(compact: compact);
    }
    final rating = _buildRatingRow(context, card, settings, compact: compact);
    final term = _pureWordTerm(card);
    if (term == null) return rating;
    // Same placement as the 墨墨单词 bottom bar: compact AI actions above
    // the rating row once a word card is revealed.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AiWordActionRow(
          compact: true,
          busyKinds: _aiBusyKindsFor(term),
          onEnrich: () => _runAiEnrich(card, term),
          onMnemonic: () => _runAiMnemonic(card, term),
          onMnemonicLongPress: _showAiMnemonicPromptPicker,
        ),
        const SizedBox(height: 8),
        rating,
      ],
    );
  }

  Widget _buildCounts(BuildContext context, ReviewQueue queue) {
    final lx = LxColors.of(context);
    final style = context.theme.typography.sm.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '新卡 ${queue.fresh.length}',
          style: style.copyWith(color: lx.accent),
        ),
        Text(
          '学习中 ${queue.learning.length}',
          style: style.copyWith(color: lx.warning),
        ),
        Text(
          '待复习 ${queue.review.length}',
          style: style.copyWith(color: lx.success),
        ),
        Text(
          '今日已答 ${queue.answersToday}',
          style: style.copyWith(
            fontWeight: FontWeight.w400,
            color: lx.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _buildNoCards(BuildContext context) {
    return const LxEmptyState(
      icon: FIcons.layers,
      title: '还没有卡片',
      message:
          '在 AI对话、英语练习 → 翻译练习 或 AI查询 里把内容加入卡片，'
          '也可以点击上方「新建卡片」手动添加。',
    );
  }

  Widget _buildDone(BuildContext context, {required bool compact}) {
    final queue = _queue!;
    final settings = _settings;
    final due = queue.nextLearningDue;
    final limitReached = queue.newTotal > 0 && queue.fresh.isEmpty;
    final lines = <String>[
      '今天已答 ${queue.answersToday} 张',
      if (limitReached)
        '今日新卡上限（${settings.srsNewPerDay} 张）已到，还有 ${queue.newTotal} 张新卡未学',
      if (due != null) '下一张学习卡将于 ${_clock(due)} 到期',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxEmptyState(
          icon: FIcons.circleCheckBig,
          title: '今日复习完成',
          message: lines.join('\n'),
        ),
        if (limitReached) ...[
          const SizedBox(height: LxSpace.sm),
          Center(
            child: SizedBox(
              width: compact ? double.infinity : 240,
              child: FButton(
                variant: FButtonVariant.outline,
                onPress: _addNewCards,
                child: const Text('再学 $_extraNewStep 张新卡'),
              ),
            ),
          ),
        ],
        if (_undoStack.isNotEmpty) ...[
          const SizedBox(height: LxSpace.sm),
          Center(
            child: SizedBox(
              width: compact ? double.infinity : 240,
              child: FButton(
                variant: FButtonVariant.outline,
                prefix: const Icon(FIcons.undo2, size: 16),
                onPress: _busy ? null : _undo,
                child: const Text('返回上一个'),
              ),
            ),
          ),
        ],
      ],
    );
  }

  static String _clock(DateTime utc) {
    final l = utc.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:'
        '${l.minute.toString().padLeft(2, '0')}';
  }

  /// Sections memo: rebuilding every section widget on each build (and
  /// relayouting the hover-span paragraphs) on any notify is the
  /// periodic hitch during reading/answering. Identical section widgets
  /// let Flutter skip the subtree rebuild/layout entirely.
  List<Widget>? _sectionsCache;
  String _sectionsCacheKey = '';

  final Map<String, DictLookup?> _lookupMemo = {};
  int _lookupMemoDictId = -1;

  DictLookup? _lookupSync(String term) {
    final d = _dict;
    if (d == null) return null;
    final id = identityHashCode(d);
    if (id != _lookupMemoDictId) {
      _lookupMemo.clear();
      _lookupMemoDictId = id;
    }
    if (!_lookupMemo.containsKey(term)) {
      _lookupMemo[term] = d.lookup(term);
    }
    return _lookupMemo[term];
  }

  List<Widget> _buildReviewSections(
    BuildContext context,
    StudyCard card, {
    required bool compact,
    bool showAction = true,
  }) {
    final term = _pureWordTerm(card) ?? _phraseTerm(card);
    final lookup = term == null ? null : _lookupSync(term);
    final info = term == null ? null : _displayAiInfoFor(term);
    final key = StringBuffer()
      ..write(identityHashCode(card))
      ..write('|$_revealed|$_typedText|$_detailReady|$compact')
      ..write('|${_settingsKey(_settings)}')
      ..write('|${identityHashCode(_dict)}')
      ..write('|${identityHashCode(lookup)}|${identityHashCode(info)}')
      ..write('|${identityHashCode(_streamingEnrichByWord[term])}')
      ..write('|${identityHashCode(_streamingMnemonicByWord[term])}')
      ..write('|${term == null ? '' : _aiBusyKindsFor(term).join(',')}');
    final k = key.toString();
    if (k == _sectionsCacheKey && _sectionsCache != null) {
      return _sectionsCache!;
    }
    final sections = _buildReviewSectionsUncached(
      context,
      card,
      compact: compact,
      showAction: showAction,
    );
    _sectionsCache = sections;
    _sectionsCacheKey = k;
    return sections;
  }

  List<Widget> _buildReviewSectionsUncached(
    BuildContext context,
    StudyCard card, {
    required bool compact,
    bool showAction = true,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final settings = _settings;
    final typing = !_revealed && _typingEnabled(card, settings);
    if (typing) _scheduleTypeFocus(context);
    final pureTerm = _pureWordTerm(card);
    final isWordCard = pureTerm != null;
    // Pure word cards use the 墨墨单词 card layout: word + speaker on top,
    // then pills/actions, examples, and the shared structured word detail
    // (DictEntryView, which includes the AI 补充解释 block) on the back.
    final aiSection = !isWordCard && _revealed && _showDetailBlocks
        ? _buildCardAiSection(context, card, compact: compact)
        : null;
    // Preview only: a word card's marked examples sit under its front as
    // context. Phrase cards are excluded — their front is a cloze question
    // and a full example would give the answer away (it stays on the back).
    final previewExamples = _preview && card.effectiveKind == 'word'
        ? markedCardExamples(card.back).take(2).toList()
        : const <String>[];
    // Optional examples under the front while looking at the question
    // (English only, no translation) for word/phrase cards: every marked
    // example on the card, shown before reveal as context for recall, with
    // the term (and its inflected forms) highlighted inside each sentence.
    final frontExamples = _reviewExamples(card, settings);
    final frontTerm = pureTerm ?? _phraseTerm(card);
    final frontHighlightWords = frontTerm == null
        ? const <String>{}
        : exampleHighlightWords(
            frontTerm,
            _lookupSync(frontTerm)?.entry.forms.values ?? const <String>[],
          );
    final frontExampleStyle = typography.sm.copyWith(
      fontSize: 14,
      height: 1.6,
      color: lx.textMuted,
    );

    return <Widget>[
                if (isWordCard) ...[
                  _buildWordTitleRow(context, pureTerm, card),
                  const SizedBox(height: LxSpace.md),
                  _buildMetaRow(context, card, showSpeak: false),
                ] else ...[
                  _buildMetaRow(context, card),
                  const SizedBox(height: LxSpace.lg),
                  LxSelectable(
                    child: LxMarkdown(
                      card.front,
                      textAlign: TextAlign.center,
                      style: typography.sm.copyWith(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        height: 1.5,
                        color: lx.text,
                      ),
                      hoverWords: true,
                      onAddWord: _addWordFromReview,
                      inCards: _wordInCards,
                    ),
                  ),
                ],
                if (frontExamples.isNotEmpty) ...[
                  const SizedBox(height: LxSpace.md),
                  LxSelectable(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '例句',
                          textAlign: TextAlign.left,
                          style: typography.sm.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: lx.textMuted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final ex in frontExamples)
                          hoverEnglishText(
                            _revealed && ex.zh.isNotEmpty
                                ? '${ex.en} — ${ex.zh}'
                                : ex.en,
                            frontExampleStyle,
                            onAddWord: _addWordFromReview,
                            inCards: _wordInCards,
                            highlightedWords: frontHighlightWords,
                            highlightStyle: frontExampleStyle.copyWith(
                              color: lx.accent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                ] else if (previewExamples.isNotEmpty) ...[
                  const SizedBox(height: LxSpace.md),
                  LxSelectable(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < previewExamples.length; i++) ...[
                          if (i > 0) const SizedBox(height: 4),
                          Text(
                            '例：${previewExamples[i]}',
                            textAlign: TextAlign.center,
                            style: typography.sm.copyWith(
                              fontSize: 14,
                              height: 1.6,
                              color: lx.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_revealed && _typedText != null) ...[
                  const SizedBox(height: LxSpace.md),
                  _buildTypeResult(context, card, _typedText!),
                ],
                if (typing) ...[
                  const SizedBox(height: LxSpace.lg),
                  // Enter on a hardware keyboard reveals directly; onSubmit covers
                  // the platform's keyboard action (phone "done").
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent) return KeyEventResult.ignored;
                      final key = event.logicalKey;
                      if (key != LogicalKeyboardKey.enter &&
                          key != LogicalKeyboardKey.numpadEnter) {
                        return KeyEventResult.ignored;
                      }
                      _reveal();
                      return KeyEventResult.handled;
                    },
                    child: FTextField(
                      key: ValueKey('type-${card.id}'),
                      control: FTextFieldControl.managed(controller: _typeCtrl),
                      focusNode: _typeFocus,
                      label: const Text('输入拼写答案（可选）'),
                      onSubmit: (_) => _reveal(),
                    ),
                  ),
                ],
                if (_revealed) ...[
                  const SizedBox(height: LxSpace.lg),
                  Container(height: 1, color: lx.border),
                  const SizedBox(height: LxSpace.lg),
                  if (isWordCard)
                    RepaintBoundary(
                      child: _buildWordDetail(context, card, pureTerm),
                    )
                  else
                    RepaintBoundary(
                      child: LxSelectable(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            LxMarkdown(
                              _displayBack(card),
                              style: typography.sm.copyWith(
                                fontSize: 16,
                                height: 1.6,
                                color: lx.text,
                              ),
                              hoverWords: true,
                              onAddWord: _addWordFromReview,
                              inCards: _wordInCards,
                            ),
                            if (card.originalText.isNotEmpty ||
                                card.suggestionText.isNotEmpty) ...[
                              const SizedBox(height: LxSpace.md),
                              _buildCorrection(context, card),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (aiSection != null) ...[
                    const SizedBox(height: LxSpace.md),
                    _detailFadeIn(aiSection),
                  ],
                ],
        if (showAction) ...[
          const SizedBox(height: LxSpace.lg),
          AnswerFxStage(
            controller: _fx,
            revealWidth: compact ? null : _desktopRevealWidth,
            child: _buildAction(context, card, settings, compact: compact),
          ),
        ],
    ];
  }

  /// The 墨墨单词 front header: the word on the left with its speaker.
  Widget _buildWordTitleRow(BuildContext context, String word, StudyCard card) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: LxSelectable(
                  child: Text(
                    word,
                    style: typography.sm.copyWith(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      color: lx.text,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: LxSpace.sm),
              LxSpeakButton(
                text: word,
                id: _speakId(card, revealed: _revealed),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The revealed back of a pure word card: the shared word detail used by
  /// 墨墨单词 (dictionary blocks merged with AI blocks in the saved
  /// `wordDetailOrder`, including AI 补充解释). Custom card backs that the
  /// dictionary/AI record does not already cover stay visible above it.
  /// Fades a detail block in as it enters after the reveal. The child
  /// subtree is passed through [TweenAnimationBuilder.child], so the
  /// fade ticks only rebuild this thin wrapper, not the block itself.
  Widget _detailFadeIn(Widget child) {
    final reduce =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: reduce
          ? Duration.zero
          : const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      builder: (context, value, child) =>
          Opacity(opacity: value, child: child),
      child: child,
    );
  }

  Widget _buildWordDetail(BuildContext context, StudyCard card, String term) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final settings = _settings;
    final lookup = _lookupSync(term);
    final info = _displayAiInfoFor(term);
    final showBack = !_backCoveredByCardData(card.back, lookup, info);
    // Until the detail blocks are due (see _detailReady), always show the
    // card back text; the structured blocks replace/extend it after the
    // reveal animation.
    final back = (!_showDetailBlocks || showBack) ? _displayBack(card) : '';
    final children = <Widget>[];
    if (back.trim().isNotEmpty) {
      children.add(
        LxSelectable(
          child: LxMarkdown(
            back,
            style: typography.sm.copyWith(
              fontSize: 16,
              height: 1.6,
              color: lx.text,
            ),
            hoverWords: true,
            onAddWord: _addWordFromReview,
            inCards: _wordInCards,
          ),
        ),
      );
      if (_showDetailBlocks &&
          (lookup != null || (info != null && !info.isEmpty))) {
        children.add(const SizedBox(height: LxSpace.md));
      }
    }
    if (_showDetailBlocks && lookup != null) {
      children.add(
        _detailFadeIn(DictEntryView(
          lookup,
          aiInfo: info,
          aiBusyKinds: _aiBusyKindsFor(term),
          showAiActions: false,
          detailOrder: settings.wordDetailOrder,
          hiddenBlocks: settings.wordDetailHiddenBlocks,
          onAiEnrich: () => _runAiEnrich(card, term),
          onAiMnemonic: () => _runAiMnemonic(card, term),
          onEditMnemonic: (i, t) => _editMnemonic(term, i, t),
          onEditSupplement: (i, t) => _editSupplement(card, term, i, t),
          onAddWord: _addWordFromReview,
          inCards: _wordInCards,
        )),
      );
    } else if (_showDetailBlocks) {
      if (back.trim().isEmpty) {
        children.add(
          Text(
            '词典未收录',
            style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
          ),
        );
      }
      if (info != null && !info.isEmpty) {
        if (children.isNotEmpty) {
          children.add(const SizedBox(height: LxSpace.md));
        }
        children.add(
          _detailFadeIn(AiWordInfoSections(
            info: info,
            order: settings.wordDetailOrder,
            hiddenBlocks: settings.wordDetailHiddenBlocks,
            aiBusyKinds: _aiBusyKindsFor(term),
            onEditMnemonic: (i, t) => _editMnemonic(term, i, t),
            onEditSupplement: (i, t) => _editSupplement(card, term, i, t),
            onAddWord: _addWordFromReview,
            inCards: _wordInCards,
          )),
        );
      }
    }
    if (card.originalText.isNotEmpty || card.suggestionText.isNotEmpty) {
      children.add(const SizedBox(height: LxSpace.md));
      children.add(_buildCorrection(context, card));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  /// Whether the stored card back is already represented by the dictionary
  /// entry / AI info (so the structured detail replaces it instead of
  /// duplicating it). Custom backs stay rendered above the detail.
  static bool _backCoveredByCardData(
    String back,
    DictLookup? lookup,
    AiWordInfo? info,
  ) {
    final text = back.trim();
    if (text.isEmpty) return true;
    final entry = lookup?.entry;
    if (entry != null) {
      if (entry.phonetic.isNotEmpty && text.contains('/${entry.phonetic}/')) {
        return true;
      }
      for (final sense in entry.senses) {
        final meaning = sense.meaning.trim();
        if (meaning.isNotEmpty && text.contains(meaning)) return true;
      }
    }
    if (info != null) {
      final senses = info.enrich['senses'];
      if (senses is List) {
        for (final sense in senses) {
          if (sense is Map) {
            final meaning = sense['meaning']?.toString().trim() ?? '';
            if (meaning.isNotEmpty && text.contains(meaning)) return true;
          }
        }
      }
      for (final m in info.mnemonics) {
        final line = m.trim();
        if (line.isNotEmpty && text.contains(line)) return true;
      }
      for (final s in info.supplements) {
        final line = s.trim();
        if (line.isNotEmpty && text.contains(line)) return true;
      }
    }
    return false;
  }

  Widget _buildMetaRow(
    BuildContext context,
    StudyCard card, {
    bool showSpeak = true,
  }) {
    final lx = LxColors.of(context);
    final state = card.srs?.state ?? CardSrsState.newCard;
    final (stateFg, stateBg) = switch (state) {
      CardSrsState.learning ||
      CardSrsState.relearning => (lx.warning, lx.warningSoft),
      CardSrsState.review => (lx.success, lx.successSoft),
      _ => (lx.accent, lx.accentSoft),
    };
    final canUndo = _undoStack.isNotEmpty && !_busy;
    final onEdit = widget.onEdit;
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _Pill(
                label: card.category.labelZh,
                fg: lx.textMuted,
                bg: lx.surfaceMuted,
              ),
              _Pill(
                label: CardSrsState.labelZh(state),
                fg: stateFg,
                bg: stateBg,
              ),
            ],
          ),
        ),
        if (!_preview && _controller.settings.srsShowTimer)
          ValueListenableBuilder<int>(
            valueListenable: _tick,
            builder: (context, _, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                _formatElapsed(DateTime.now().difference(_shownAt)),
                style: context.theme.typography.xs.copyWith(
                  fontWeight: FontWeight.w600,
                  color: lx.textMuted,
                ),
              ),
            ),
          ),
        if (!_preview)
          LxIconAction(
            icon: FIcons.undo2,
            tooltip: '返回上一个',
            onPress: canUndo ? _undo : null,
          ),
        if (showSpeak)
          LxSpeakButton(
            text: _speechFor(card, revealed: _revealed) ?? '',
            id: _speakId(card, revealed: _revealed),
            matchToolbar: true,
          ),
        LxIconAction(
          icon: FIcons.sparkles,
          tooltip: 'AI 补充',
          onPress: _busy ? null : () => _openAiSupplement(card),
        ),
        LxIconAction(
          icon: FIcons.pencil,
          tooltip: '编辑',
          onPress: onEdit == null ? null : () => _editCurrent(card),
        ),
      ],
    );
  }

  Widget _buildTypeResult(BuildContext context, StudyCard card, String typed) {
    final lx = LxColors.of(context);
    final expected = card.typingAnswer!.trim();
    final ok = _normalizeAnswer(typed) == _normalizeAnswer(expected);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ok ? '✓' : '✗',
          style: context.theme.typography.sm.copyWith(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: ok ? lx.success : lx.danger,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            ok ? '拼写正确：$expected' : '拼写有误，正确答案：$expected',
            style: context.theme.typography.sm.copyWith(
              fontSize: 14,
              color: ok ? lx.success : lx.danger,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCorrection(BuildContext context, StudyCard card) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final hasBoth =
        card.originalText.isNotEmpty && card.suggestionText.isNotEmpty;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (card.originalText.isNotEmpty)
          Text(
            card.originalText,
            style: typography.sm.copyWith(
              fontSize: 13,
              decoration: TextDecoration.lineThrough,
              color: lx.textMuted,
            ),
          ),
        if (hasBoth)
          Text('→', style: typography.sm.copyWith(color: lx.textMuted)),
        if (card.suggestionText.isNotEmpty)
          Text(
            card.suggestionText,
            style: typography.sm.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: lx.success,
            ),
          ),
      ],
    );
  }

  Widget _buildRevealButton({required bool compact}) {
    final button = FButton(
      onPress: () => _reveal(source: ReviewInput.tap),
      child: Text(compact ? '显示答案' : '显示答案（空格）'),
    );
    if (compact) {
      return SizedBox(height: 48, child: button);
    }
    return Center(
      child: SizedBox(width: _desktopRevealWidth, height: 44, child: button),
    );
  }

  Widget _buildCoverButton({required bool compact}) {
    final button = FButton(
      variant: FButtonVariant.outline,
      onPress: _coverAnswer,
      child: Text(compact ? '再看一遍' : '再看一遍（空格）'),
    );
    if (compact) {
      return SizedBox(height: 48, child: button);
    }
    return Center(
      child: SizedBox(width: _desktopRevealWidth, height: 44, child: button),
    );
  }

  Widget _buildRatingRow(
    BuildContext context,
    StudyCard card,
    AppSettings settings, {
    required bool compact,
  }) {
    Map<CardRating, FsrsReviewResult>? intervals;
    if (settings.srsShowIntervals) {
      final s = card.srs;
      final key =
          '${card.id}|${s?.state}|${s?.step}|${s?.stability}|'
          '${s?.difficulty}|${s?.due}|${s?.lastReview}|${s?.reps}|${s?.lapses}|'
          '${_settingsKey(_controller.settings)}';
      if (key != _previewKey || _previewCache == null) {
            _previewCache = FsrsScheduler(
          FsrsConfig.fromSettings(_controller.settings),
        ).preview(card.srs, DateTime.now(), fuzz: false);
        _previewKey = key;
      }
      intervals = _previewCache;
    }
    LxRatingTone toneOf(CardRating rating) => switch (rating) {
      CardRating.again => LxRatingTone.again,
      CardRating.hard => LxRatingTone.hard,
      CardRating.good => LxRatingTone.good,
      CardRating.easy => LxRatingTone.easy,
    };
    return Row(
      children: [
        for (final rating in CardRating.values)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                left: rating == CardRating.again ? 0 : 8,
              ),
              child: LxRatingButton(
                label: rating.labelZh,
                sublabel: intervals == null
                    ? null
                    : formatSrsInterval(intervals[rating]!.interval),
                tone: toneOf(rating),
                onPress: () => _answer(rating, source: ReviewInput.tap),
              ),
            ),
          ),
      ],
    );
  }
}

/// Small pill label for category and state.
class _Pill extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;

  const _Pill({required this.label, required this.fg, required this.bg});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.theme.typography.xs.copyWith(
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      ),
    );
  }
}
