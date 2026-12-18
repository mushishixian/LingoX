import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/core/practice/practice_srs.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// Items per round of 再练一组.
const kPracticeRoundSize = 5;

/// The most inputs a typed question has (the typing drill has two).
const kPracticeMaxFields = 2;

/// Today's items of one practice module, one question each, then the detail
/// panel after each answer. Answers update the FSRS schedule; 再练一组
/// practises random items without touching it.
///
/// The module supplies what differs: the question for an item, the prompt of
/// its own kinds, the detail panel and the card and save calls. The queue,
/// the question kinds (choice, true/false, input), retry, keys, focus and the
/// familiarity record are shared. A [PracticeTypedQuestion] is answered by
/// typing; any other question by choosing one of its options (true/false
/// offers 对 and 错).
class PracticeReviewView<T extends PracticeItem, Q extends PracticeQuestion>
    extends StatefulWidget {
  const PracticeReviewView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
    required this.onProgress,
    required this.questionFor,
    required this.promptBuilder,
    required this.detailBuilder,
    required this.noun,
    required this.newLabel,
    required this.newPerDayOf,
    required this.onNewPerDay,
    required this.quizKindOf,
    required this.onQuizKind,
    required this.save,
    required this.addCard,
    required this.loadCardIds,
    this.extraFeedback,
    this.prefetchTexts,
  });

  final AppController controller;
  final List<T> items;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  /// The question for the [quizIndex]-th attempt on [item]. [progress] is the
  /// item's progress now (the kind of question depends on it).
  final Q Function(T item, int quizIndex, PracticeProgress? progress)
  questionFor;

  /// The prompt of a choice or irregular typed question, above the options
  /// or inputs. [chosen] is null until answered. For a typed question it is
  /// the answer once right, else what was typed. True/false and single-input
  /// prompts are shown by the review itself.
  final Widget Function(BuildContext context, Q question, String? chosen)
  promptBuilder;

  /// The detail panel shown after an answer.
  final Widget Function(BuildContext context, T item) detailBuilder;

  /// The module's noun in the messages, for example 易混词 or 短语.
  final String noun;

  /// The label of the daily new-item limit, for example 每日新词组.
  final String newLabel;

  final int Function(AppSettings settings) newPerDayOf;
  final Future<void> Function(int n) onNewPerDay;

  /// The 题型 setting: 'auto', 'choice', 'trueFalse' or 'input'. A change
  /// applies from the next question; the current one is kept.
  final String Function(AppSettings settings) quizKindOf;
  final Future<void> Function(String kind) onQuizKind;

  /// Stores a progress change (returns the stored copy).
  final Future<PracticeProgress> Function(PracticeProgress) save;

  /// Adds the item's study card.
  final Future<PracticeCardResult> Function(T item) addCard;

  /// The item ids that already have a study card.
  final Future<Set<String>> Function() loadCardIds;

  /// Optional extra feedback after an answer (never before), shown between
  /// the record panel and the detail panel: for example 短语's similar
  /// phrases. [chosen] is the option picked (or the typed text).
  final Widget Function(
    BuildContext context,
    T item,
    Q question,
    String? chosen,
  )?
  extraFeedback;

  /// Optional English example texts to prefetch in the background as soon as
  /// [item] is answered, so tapping a speak button starts immediately.
  final List<String> Function(T item)? prefetchTexts;

  @override
  State<PracticeReviewView<T, Q>> createState() =>
      _PracticeReviewViewState<T, Q>();
}

/// The kind of a question, as recorded with the answer: true/false, typed
/// (input) or, for every other question, choice.
PracticeKind _kindOf(PracticeQuestion question) => switch (question) {
  PracticeTrueFalseQuestion() => PracticeKind.trueFalse,
  PracticeTypedQuestion() => PracticeKind.input,
  _ => PracticeKind.choice,
};

/// One question. The question is made once, when the item is put in the
/// session, so that the answer does not change it. [retry] items come back
/// after a wrong answer and are not counted or saved again; [practice] items
/// never touch the schedule.
class _Item<T, Q> {
  const _Item(
    this.item, {
    required this.quizIndex,
    required this.question,
    required this.quizKind,
    this.retry = false,
    this.practice = false,
  });

  final T item;
  final int quizIndex;
  final Q question;

  /// The 题型 setting the question was made with (see [_kindNote]).
  final String quizKind;
  final bool retry;
  final bool practice;
}

/// The 题型 labels, in the order of the chips.
const _quizKindLabels = {
  'auto': '自动',
  'choice': '选择',
  'trueFalse': '判断',
  'input': '填写',
};

class _PracticeReviewViewState<
  T extends PracticeItem,
  Q extends PracticeQuestion
>
    extends State<PracticeReviewView<T, Q>> {
  final _keyFocus = FocusNode(debugLabel: 'practice-keys');
  final _random = math.Random();

  /// The inputs of a typed question (the first one is used by a sentence).
  final _fieldCtrls = [for (var i = 0; i < kPracticeMaxFields; i++) TextEditingController()];
  final _fieldFocus = [
    for (var i = 0; i < kPracticeMaxFields; i++)
      FocusNode(debugLabel: 'practice-field-$i'),
  ];

  List<_Item<T, Q>> _items = const [];
  int _total = 0;
  int _done = 0;
  int _index = 0;
  bool _practice = false;

  /// The option picked for a choice question, null until answered.
  String? _chosen;

  /// The typed inputs and whether each one was right (typed questions only).
  List<String>? _typed;
  List<bool>? _fieldResults;

  /// Whether the answer was right, null until answered.
  bool? _correct;
  bool _saving = false;
  DateTime _shownAt = DateTime.now();

  /// The familiarity before the current answer, and the progress saved for it
  /// (replaced again by the manual actions). Null until answered.
  FamiliarityLevel? _levelBefore;
  PracticeProgress? _saved;

  /// Item ids that already have a study card; null until loaded.
  Set<String>? _cardIds;

  @override
  void initState() {
    super.initState();
    _startQueue();
    _loadCardIds();
    unawaited(TtsService.instance.warmUp());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reading TickerMode and the route makes a tab switch or a closed dialog
    // call this again, which takes the focus back for this view.
    TickerMode.valuesOf(context);
    ModalRoute.of(context);
    _focusKeys();
  }

  Future<void> _loadCardIds() async {
    try {
      final ids = await widget.loadCardIds();
      if (mounted) setState(() => _cardIds = ids);
    } catch (_) {
      // Unknown: the add button stays enabled.
    }
  }

  @override
  void dispose() {
    _keyFocus.dispose();
    for (final c in _fieldCtrls) {
      c.dispose();
    }
    for (final f in _fieldFocus) {
      f.dispose();
    }
    super.dispose();
  }

  _Item<T, Q>? get _current => _index < _items.length ? _items[_index] : null;

  bool get _answered => _correct != null;

  void _startQueue() {
    final settings = widget.controller.settings;
    final queue = PracticeQueue.build(
      widget.items,
      widget.progress,
      now: DateTime.now(),
      dayStartHour: settings.srsDayStartHour,
      newPerDay: widget.newPerDayOf(settings),
    );
    _setItems([
      for (final item in queue.all)
        _makeItem(item, widget.progress[item.id]?.attempts ?? 0),
    ], practice: false);
  }

  void _startPractice() {
    final pool = [...widget.items]..shuffle(_random);
    _setItems([
      for (final item in pool.take(kPracticeRoundSize))
        _makeItem(item, _random.nextInt(100), practice: true),
    ], practice: true);
  }

  _Item<T, Q> _makeItem(T item, int quizIndex, {bool practice = false}) {
    final kind = widget.quizKindOf(widget.controller.settings);
    return _Item(
      item,
      quizIndex: quizIndex,
      practice: practice,
      quizKind: kind,
      question: widget.questionFor(item, quizIndex, widget.progress[item.id]),
    );
  }

  void _setItems(List<_Item<T, Q>> items, {required bool practice}) {
    setState(() {
      _items = items;
      _total = items.length;
      _done = 0;
      _index = 0;
      _practice = practice;
      _resetAnswer();
    });
    _focusKeys();
  }

  /// Clears the answer state for the next question. Call inside setState.
  void _resetAnswer() {
    _chosen = null;
    _typed = null;
    _fieldResults = null;
    _correct = null;
    _saved = null;
    _levelBefore = null;
    _shownAt = DateTime.now();
    for (final c in _fieldCtrls) {
      c.clear();
    }
  }

  /// Whether the current question takes typed input (and it is open).
  bool get _typingOpen {
    final item = _current;
    return item != null && !_answered && item.question is PracticeTypedQuestion;
  }

  /// Whether a text field outside this review has the focus.
  static bool _typingElsewhere() =>
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<
        EditableText
      >() !=
      null;

  /// Whether this view may take the focus: it is the visible tab and no
  /// dialog or sheet covers it.
  bool _canTakeFocus() {
    final route = ModalRoute.of(context);
    return mounted &&
        TickerMode.valuesOf(context).enabled &&
        (route == null || route.isCurrent);
  }

  /// Gives the focus to the question once it is built: the first input of a
  /// typed question, else the key handler (numbers, Enter, Space, 对/错 keys).
  /// It never takes the focus from a text field, a tab or a dialog.
  ///
  /// Touch (compact) layouts: a new typed question does not take the focus,
  /// because that would open the keyboard; the user taps the field. A field
  /// that still has the focus when the question appears keeps it.
  void _focusKeys() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canTakeFocus()) return;
      final touch = LxScope.of(context).compact;
      final ownField = _fieldFocus.any((f) => f.hasFocus);
      if (_typingOpen) {
        if (ownField || _typingElsewhere()) return;
        if (!touch) {
          _fieldFocus.first.requestFocus();
          return;
        }
      }
      // A field of this review that is now disabled gives the keys the focus.
      if (_keyFocus.hasFocus || (!ownField && _typingElsewhere())) return;
      _keyFocus.requestFocus();
    });
  }

  /// A pointer click on the review (not on a text field) gives the focus
  /// back to the keys.
  void _regrabKeys() {
    if (_typingOpen) return;
    _focusKeys();
  }

  /// Options in a stable random order per question (so the answer is not
  /// always in the same place). True/false keeps 对 and 错 in order.
  List<String> _optionsFor(_Item<T, Q> item) {
    final question = item.question;
    if (question is PracticeTrueFalseQuestion) return question.options;
    final seed = (item.item.id.hashCode * 31 + item.quizIndex).abs();
    return [...question.options]..shuffle(math.Random(seed));
  }

  /// Answers a choice question with [option].
  Future<void> _choose(String option) async {
    final item = _current;
    if (item == null || _answered || _saving) return;
    final question = item.question;
    if (question is PracticeTypedQuestion) return;
    await _answer(
      item,
      question,
      correct: option == question.answer,
      chosen: option,
    );
  }

  /// Checks the typed inputs of the current question. Enter on the last
  /// input and the button both call this; a blank input moves the cursor to
  /// it instead.
  void _submitTyped() {
    final item = _current;
    if (item == null || _answered || _saving) return;
    final question = item.question;
    if (question is! PracticeTypedQuestion) return;
    final count = question.fieldLabels.length;
    final inputs = [for (var i = 0; i < count; i++) _fieldCtrls[i].text.trim()];
    final blank = inputs.indexWhere((s) => s.isEmpty);
    if (blank != -1) {
      _fieldFocus[blank].requestFocus();
      return;
    }
    final results = question.checkFields(inputs);
    _answer(
      item,
      question,
      correct: results.every((r) => r),
      typed: inputs,
      fieldResults: results,
    );
  }

  Future<void> _answer(
    _Item<T, Q> item,
    Q question, {
    required bool correct,
    String? chosen,
    List<String>? typed,
    List<bool>? fieldResults,
  }) async {
    final now = DateTime.now();
    final previous = widget.progress[item.item.id];
    setState(() {
      _chosen = chosen;
      _typed = typed;
      _fieldResults = fieldResults;
      _correct = correct;
      _levelBefore = familiarityLevel(previous);
      if (!item.retry) _done++;
      if (!correct && !item.retry) {
        // Show the same question again at the end of this session.
        _items = [
          ..._items,
          _Item(
            item.item,
            quizIndex: item.quizIndex,
            question: item.question,
            quizKind: item.quizKind,
            retry: true,
            practice: item.practice,
          ),
        ];
      }
    });
    _focusKeys();
    final prefetch = widget.prefetchTexts?.call(item.item);
    if (prefetch != null) {
      for (final text in prefetch.where((s) => s.trim().isNotEmpty).take(3)) {
        TtsService.instance.prefetch(text, language: 'en-US');
      }
    }
    if (item.practice || item.retry) return;
    _saving = true;
    try {
      final next = applyPracticeAnswer(
        item.item.id,
        previous,
        correct: correct,
        elapsed: now.difference(_shownAt),
        config: FsrsConfig.fromSettings(widget.controller.settings),
        now: now,
        quizType: question.quizType,
        kind: _kindOf(question),
      );
      final saved = await widget.save(next);
      if (mounted) {
        setState(() => _saved = saved);
        widget.onProgress(saved);
      }
    } finally {
      _saving = false;
    }
  }

  void _next() {
    if (!_answered) return;
    setState(() {
      _index++;
      _resetAnswer();
    });
    _focusKeys();
  }

  void _onManualSaved(PracticeProgress saved) {
    setState(() => _saved = saved);
    widget.onProgress(saved);
  }

  Future<void> _setNewPerDay(int n) async {
    if (n == widget.newPerDayOf(widget.controller.settings)) return;
    await widget.onNewPerDay(n);
    if (mounted) _startQueue();
  }

  /// Stores the 题型 setting. The current question keeps its kind; the
  /// questions after it are made again with the new one.
  Future<void> _setQuizKind(String kind) async {
    if (kind == widget.quizKindOf(widget.controller.settings)) return;
    await widget.onQuizKind(kind);
    if (!mounted) return;
    setState(() {
      _items = [
        for (var i = 0; i < _items.length; i++)
          if (i <= _index) _items[i] else _remake(_items[i]),
      ];
    });
  }

  _Item<T, Q> _remake(_Item<T, Q> old) => _Item(
    old.item,
    quizIndex: old.quizIndex,
    practice: old.practice,
    retry: old.retry,
    quizKind: widget.quizKindOf(widget.controller.settings),
    question: widget.questionFor(
      old.item,
      old.quizIndex,
      widget.progress[old.item.id],
    ),
  );

  /// The shared "show examples" switch: the display itself lives in card
  /// review (examples under the front while looking at the question), but
  /// the toggle is offered here too, next to the other practice settings.
  Widget _showExamplesSwitch({VoidCallback? refresh}) => FSwitch(
    label: const Text('单词/词组显示例句'),
    description: const Text('卡片复习看题时展示全部例句（仅英文，不含翻译）'),
    value: widget.controller.settings.reviewShowExamples,
    onChange: (v) async {
      await widget.controller.updateSettings(
        widget.controller.settings.copyWith(reviewShowExamples: v),
      );
      refresh?.call();
      if (mounted) setState(() {});
    },
  );

  /// The settings of the phone sheet and the desktop rows.
  Future<void> _openSettings() {
    return showLxSheet<void>(
      context,
      title: '学习设置',
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final settings = widget.controller.settings;
          void refresh() {
            if (ctx.mounted) setSheet(() {});
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PracticeNewPerDayRow(
                label: widget.newLabel,
                current: widget.newPerDayOf(settings),
                options: kPracticeNewPerDayOptions,
                onSelect: (n) async {
                  await _setNewPerDay(n);
                  refresh();
                },
              ),
              const SizedBox(height: LxSpace.md),
              _QuizKindRow(
                current: widget.quizKindOf(settings),
                onSelect: (k) async {
                  await _setQuizKind(k);
                  refresh();
                },
              ),
              const SizedBox(height: LxSpace.md),
              _showExamplesSwitch(refresh: refresh),
            ],
          );
        },
      ),
    );
  }

  /// The phone's one-line summary of the two settings, with the sheet button.
  Widget _buildSettingsSummary(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final settings = widget.controller.settings;
    final kind = _quizKindLabels[widget.quizKindOf(settings)] ?? '自动';
    return Row(
      children: [
        Expanded(
          child: Text(
            '${widget.newLabel} ${widget.newPerDayOf(settings)} · 题型 $kind',
            style: typography.xs.copyWith(
              color: lx.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        FButton.icon(
          variant: FButtonVariant.outline,
          size: FButtonSizeVariant.xs,
          onPress: _openSettings,
          child: const Icon(FIcons.slidersHorizontal, size: 15),
        ),
      ],
    );
  }

  Future<void> _addCard(T item) async {
    try {
      final result = await widget.addCard(item);
      if (!mounted) return;
      switch (result) {
        case PracticeCardResult.added:
          setState(() => _cardIds = {...?_cardIds, item.id});
          showFToast(
            context: context,
            icon: const Icon(FIcons.check),
            title: const Text('已加入卡片'),
          );
        case PracticeCardResult.exists:
          showFToast(context: context, title: const Text('卡片已存在'));
      }
    } catch (_) {
      if (mounted) showFToast(context: context, title: const Text('加入失败'));
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final item = _current;
    if (item == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final question = item.question;
    final typed = question is PracticeTypedQuestion;
    if (_answered) {
      // Space would type into a typed question, so only Enter moves on there.
      final next =
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          (!typed && key == LogicalKeyboardKey.space);
      if (!next) return KeyEventResult.ignored;
      _next();
      return KeyEventResult.handled;
    }
    // The inputs of a typed question take the keys.
    if (typed) return KeyEventResult.ignored;
    if (question is PracticeTrueFalseQuestion) {
      // Y or ← is 对, N or → is 错.
      if (key == LogicalKeyboardKey.keyY ||
          key == LogicalKeyboardKey.arrowLeft) {
        _choose(kTrueLabel);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyN ||
          key == LogicalKeyboardKey.arrowRight) {
        _choose(kFalseLabel);
        return KeyEventResult.handled;
      }
    }
    final options = _optionsFor(item);
    const digits = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];
    final n = digits.indexOf(key);
    if (n == -1 && !_isNumpadDigit(key)) return KeyEventResult.ignored;
    final idx = n != -1 ? n : _numpadIndex(key);
    if (idx < 0 || idx >= options.length) return KeyEventResult.ignored;
    _choose(options[idx]);
    return KeyEventResult.handled;
  }

  static bool _isNumpadDigit(LogicalKeyboardKey key) => _numpadIndex(key) != -1;

  static int _numpadIndex(LogicalKeyboardKey key) {
    const pad = [
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8,
      LogicalKeyboardKey.numpad9,
    ];
    return pad.indexOf(key);
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final item = _current;
    // A phone keeps the answer controls in a bottom bar, in thumb reach: the
    // question scrolls above it. The bar lifts above the keyboard.
    final bottomBar = compact && item != null;
    final showDesktopFooter = !compact && item != null && _answered;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildProgress(context),
        if (!_practice && widget.items.isNotEmpty) ...[
          const SizedBox(height: LxSpace.xs),
          // A phone keeps both settings behind the sheet button.
          if (compact)
            _buildSettingsSummary(context)
          else ...[
            PracticeNewPerDayRow(
              label: widget.newLabel,
              current: widget.newPerDayOf(widget.controller.settings),
              options: kPracticeNewPerDayOptions,
              onSelect: _setNewPerDay,
            ),
            const SizedBox(height: LxSpace.xs),
            _QuizKindRow(
              current: widget.quizKindOf(widget.controller.settings),
              onSelect: (k) => _setQuizKind(k),
            ),
            const SizedBox(height: LxSpace.xs),
            _showExamplesSwitch(),
          ],
        ],
        const SizedBox(height: LxSpace.sm),
        if (item == null)
          _buildDone(context, compact: compact)
        else
          _buildQuestion(context, item, compact: compact),
      ],
    );

    final scroll = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        pad,
        4,
        pad,
        (bottomBar || showDesktopFooter) ? LxSpace.md : pad + LxSpace.lg,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: content,
        ),
      ),
    );

    final Widget body = bottomBar
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: scroll),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  pad,
                  8,
                  pad,
                  10 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ..._answerControls(context, item, compact: true),
                        if (_answered)
                          Padding(
                            padding: const EdgeInsets.only(top: LxSpace.sm),
                            child: _nextButton(context, compact: true),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          )
        : showDesktopFooter
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: scroll),
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 10, pad, 16),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: _nextButton(context, compact: false),
                  ),
                ),
              ),
            ],
          )
        : scroll;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerUp: (_) => _regrabKeys(),
      child: Focus(
        focusNode: _keyFocus,
        onKeyEvent: _onKey,
        child: body,
      ),
    );
  }

  Widget _nextButton(BuildContext context, {required bool compact}) {
    if (compact) {
      return FButton(onPress: _next, child: const Text('下一题'));
    }
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return FButton(
      onPress: _next,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Text('下一题'),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: lx.onAccent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              'Enter',
              style: typography.xs.copyWith(
                fontSize: 11,
                height: 1.0,
                leadingDistribution: TextLeadingDistribution.even,
                color: lx.onAccent.withValues(alpha: 0.9),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgress(BuildContext context) {
    if (_practice) {
      final lx = LxColors.of(context);
      final typography = context.theme.typography;
      return Row(
        children: [
          Expanded(
            child: Text(
              '练习模式 · 不影响复习计划',
              style: typography.xs.copyWith(color: lx.textMuted),
            ),
          ),
          FButton(
            variant: FButtonVariant.outline,
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            onPress: _startQueue,
            child: const Text('结束练习'),
          ),
        ],
      );
    }
    return PracticeProgressBar(done: _done, total: _total);
  }

  Widget _buildDone(BuildContext context, {required bool compact}) {
    final noItems = widget.items.isEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: LxSpace.xxl),
      child: LxEmptyState(
        icon: FIcons.circleCheckBig,
        title: noItems
            ? '还没有${widget.noun}'
            : (_practice ? '这一轮练完了' : '今天的${widget.noun}都复习完了'),
        message: noItems ? null : (_practice ? null : '做完后会按记忆曲线安排下一次复习。'),
        actionLabel: noItems ? null : '再练一组',
        onAction: noItems ? null : _startPractice,
      ),
    );
  }

  Widget _buildQuestion(
    BuildContext context,
    _Item<T, Q> item, {
    required bool compact,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final question = item.question;
    final answered = _answered;
    final bodyPad = compact ? 16.0 : 24.0;

    final card = LxCard(
      padding: EdgeInsets.fromLTRB(bodyPad, 14, bodyPad, bodyPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  question.context,
                  style: typography.xs.copyWith(
                    color: lx.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (item.retry)
                Text(
                  '再练一次',
                  style: typography.xs.copyWith(color: lx.warning),
                ),
            ],
          ),
          const SizedBox(height: LxSpace.md),
          _buildPrompt(context, question),
          if (_kindNote(item) case final note?) ...[
            const SizedBox(height: LxSpace.md),
            Text(
              note,
              textAlign: TextAlign.center,
              style: typography.xs.copyWith(color: lx.textMuted),
            ),
          ],
        ],
      ),
    );

    if (compact) {
      // The controls are in the bottom bar; the feedback scrolls here.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          card,
          if (answered) ...[
            const SizedBox(height: LxSpace.sm),
            _buildFeedback(context, item, question, compact: compact),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        const SizedBox(height: LxSpace.sm),
        ..._answerControls(context, item, compact: false),
        if (answered) ...[
          const SizedBox(height: LxSpace.sm),
          _buildFeedback(context, item, question, compact: compact),
        ],
      ],
    );
  }

  /// Set when the 题型 setting asked for a kind this question does not have:
  /// it is then a plain choice.
  String? _kindNote(_Item<T, Q> item) {
    final question = item.question;
    if (question is PracticeTrueFalseQuestion ||
        question is PracticeTypedQuestion) {
      return null;
    }
    return switch (item.quizKind) {
      'trueFalse' => '此题不支持判断，已改为选择题',
      'input' => '此题不支持填写，已改为选择题',
      _ => null,
    };
  }

  /// The prompt inside the card: true/false and single-input questions are
  /// shown here, the others by the module.
  Widget _buildPrompt(BuildContext context, Q question) {
    final chosen = _promptChosen(question);
    if (question is PracticeTrueFalseQuestion) {
      return PracticeStatementPrompt(
        label: question.label,
        statement: question.statement,
      );
    }
    if (question is PracticeInput) {
      return PracticeInputPrompt(question: question, chosen: chosen);
    }
    return widget.promptBuilder(context, question, chosen);
  }

  /// The options (choice and true/false) or the inputs and submit button
  /// (typed), with the answer state. The next button is added by the caller.
  List<Widget> _answerControls(
    BuildContext context,
    _Item<T, Q> item, {
    required bool compact,
  }) {
    final question = item.question;
    final answered = _answered;
    if (question is PracticeTypedQuestion) {
      return [
        PracticeTypedInputs(
          labels: question.fieldLabels,
          controllers: _fieldCtrls,
          focusNodes: _fieldFocus,
          enabled: !answered,
          onSubmit: _submitTyped,
          results: _fieldResults,
          answers: question.fieldAnswers,
        ),
        if (!answered) ...[
          const SizedBox(height: LxSpace.md),
          FButton(
            onPress: _submitTyped,
            child: Text(compact ? '提交' : '提交（Enter）'),
          ),
        ],
      ];
    }
    final options = _optionsFor(item);
    return _optionGrid(
      options: options,
      answer: question.answer,
      compact: compact,
      answered: answered,
    );
  }

  List<Widget> _optionGrid({
    required List<String> options,
    required String answer,
    required bool compact,
    required bool answered,
  }) {
    final maxLen = options.fold<int>(0, (m, o) => math.max(m, o.length));
    final int columns;
    if (options.length <= 1 || maxLen > (compact ? 22 : 36)) {
      columns = 1;
    } else if (options.length == 2) {
      columns = 2;
    } else if (options.length == 3 && maxLen <= (compact ? 12 : 18)) {
      columns = 3;
    } else {
      columns = 2;
    }

    Widget tileAt(int i) => PracticeOptionTile(
      index: i + 1,
      text: options[i],
      compact: compact,
      state: _optionState(options[i], answer, _chosen),
      onTap: answered ? null : () => _choose(options[i]),
    );

    if (columns == 1) {
      return [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(height: LxSpace.sm),
          tileAt(i),
        ],
      ];
    }

    final rows = <Widget>[];
    for (var start = 0; start < options.length; start += columns) {
      if (start > 0) rows.add(const SizedBox(height: LxSpace.sm));
      final end = math.min(start + columns, options.length);
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = start; i < end; i++) ...[
                if (i > start) const SizedBox(width: LxSpace.sm),
                Expanded(child: tileAt(i)),
              ],
            ],
          ),
        ),
      );
    }
    return rows;
  }

  /// What the prompt shows as the chosen answer (see [promptBuilder]).
  String? _promptChosen(PracticeQuestion question) {
    if (question is! PracticeTypedQuestion) return _chosen;
    if (!_answered) return null;
    return _correct! ? question.answer : (_typed?.first ?? '');
  }

  PracticeOptionState _optionState(
    String option,
    String answer,
    String? chosen,
  ) {
    if (chosen == null) return PracticeOptionState.idle;
    if (option == answer) return PracticeOptionState.correct;
    if (option == chosen) return PracticeOptionState.wrong;
    return PracticeOptionState.dimmed;
  }

  /// The correct answer as text: the option, or each field's label and form
  /// (a field without a label gives its form alone).
  static String _answerText(PracticeQuestion question) {
    if (question is! PracticeTypedQuestion) return question.answer;
    return [
      for (var i = 0; i < question.fieldLabels.length; i++)
        question.fieldLabels[i].isEmpty
            ? question.fieldAnswers[i]
            : '${question.fieldLabels[i]} ${question.fieldAnswers[i]}',
    ].join('，');
  }

  Widget _buildFeedback(
    BuildContext context,
    _Item<T, Q> item,
    Q question, {
    required bool compact,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final right = _correct == true;
    final bodyPad = compact ? 16.0 : 24.0;
    final id = item.item.id;
    final progress = _saved ?? widget.progress[id];
    final cardAdded = _cardIds?.contains(id) ?? false;
    return LxCard(
      padding: EdgeInsets.fromLTRB(bodyPad, 14, bodyPad, bodyPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  right ? FIcons.circleCheck : FIcons.circleX,
                  size: 18,
                  color: right ? lx.success : lx.danger,
                ),
              ),
              const SizedBox(width: LxSpace.sm),
              Expanded(
                child: Wrap(
                  spacing: LxSpace.sm,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      right
                          ? '回答正确'
                          : '回答错误，正确答案是 ${_answerText(question)}',
                      style: typography.sm.copyWith(
                        fontWeight: FontWeight.w700,
                        color: right ? lx.success : lx.danger,
                      ),
                    ),
                    if (!item.practice)
                      PracticeFamiliarityChange(
                        levelBefore: _levelBefore,
                        levelAfter: familiarityLevel(progress),
                      ),
                  ],
                ),
              ),
              if (!item.practice) ...[
                const SizedBox(width: LxSpace.sm),
                FButton(
                  variant: cardAdded
                      ? FButtonVariant.outline
                      : FButtonVariant.secondary,
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  prefix: Icon(cardAdded ? FIcons.check : FIcons.plus, size: 13),
                  onPress: cardAdded ? null : () => _addCard(item.item),
                  child: Text(cardAdded ? '已加入' : '加入卡片'),
                ),
              ],
            ],
          ),
          if (question.explanation.isNotEmpty) ...[
            const SizedBox(height: LxSpace.sm),
            Text(
              question.explanation,
              style: typography.sm.copyWith(color: lx.textMuted, height: 1.5),
            ),
          ],
          if (!item.practice) ...[
            const SizedBox(height: LxSpace.md),
            PracticeRecordPanel(
              itemId: id,
              progress: progress,
              save: widget.save,
              onSaved: _onManualSaved,
            ),
          ],
          if (widget.extraFeedback case final extra?) ...[
            const SizedBox(height: LxSpace.lg),
            extra(context, item.item, question, _promptChosen(question)),
          ],
          const SizedBox(height: LxSpace.lg),
          widget.detailBuilder(context, item.item),
        ],
      ),
    );
  }
}

/// The 题型 chips in one row: the label, then the four kinds.
class _QuizKindRow extends StatelessWidget {
  const _QuizKindRow({required this.current, required this.onSelect});

  final String current;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Row(
      children: [
        Text(
          '题型',
          style: typography.xs.copyWith(
            color: lx.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: LxSpace.sm),
        Expanded(
          child: LxChipBar(
            children: [
              for (final e in _quizKindLabels.entries)
                LxChip(
                  label: e.value,
                  selected: e.key == current,
                  onTap: () => onSelect(e.key),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
