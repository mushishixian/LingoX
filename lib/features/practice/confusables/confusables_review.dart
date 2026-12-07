import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/confusables/confusable_queue.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Fill-in-the-blank review of today's confusable groups, then the 辨析 panel
/// after each answer. Answers update the FSRS schedule; 再练一组 practices
/// random groups without touching it.
class ConfusableReviewView extends StatefulWidget {
  const ConfusableReviewView({
    super.key,
    required this.controller,
    required this.groups,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;
  final List<ConfusableGroup> groups;
  final Map<String, ConfusableProgress> progress;
  final ValueChanged<ConfusableProgress> onProgress;

  @override
  State<ConfusableReviewView> createState() => _ConfusableReviewViewState();
}

/// One question. [retry] items come back after a wrong answer and are not
/// counted or saved again; [practice] items never touch the schedule.
class _Item {
  const _Item(
    this.group, {
    required this.quizIndex,
    this.retry = false,
    this.practice = false,
  });

  final ConfusableGroup group;
  final int quizIndex;
  final bool retry;
  final bool practice;

  ConfusableQuiz get quiz => group.quizFor(quizIndex);
}

const _kPracticeSize = 5;

class _ConfusableReviewViewState extends State<ConfusableReviewView> {
  final _keyFocus = FocusNode(debugLabel: 'confusables-keys');
  final _random = math.Random();

  List<_Item> _items = const [];
  int _total = 0;
  int _done = 0;
  int _index = 0;
  bool _practice = false;

  /// The word picked for the current question, null until answered.
  String? _chosen;
  bool _saving = false;
  DateTime _shownAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _startQueue();
  }

  @override
  void dispose() {
    _keyFocus.dispose();
    super.dispose();
  }

  _Item? get _current => _index < _items.length ? _items[_index] : null;

  void _startQueue() {
    final settings = widget.controller.settings;
    final queue = ConfusableQueue.build(
      widget.groups,
      widget.progress,
      now: DateTime.now(),
      dayStartHour: settings.srsDayStartHour,
      newPerDay: kConfusableNewPerDay,
    );
    _setItems([
      for (final g in queue.all)
        _Item(g, quizIndex: widget.progress[g.id]?.attempts ?? 0),
    ], practice: false);
  }

  void _startPractice() {
    final pool = [...widget.groups]..shuffle(_random);
    _setItems([
      for (final g in pool.take(_kPracticeSize))
        _Item(g, quizIndex: _random.nextInt(g.quizzes.length), practice: true),
    ], practice: true);
  }

  void _setItems(List<_Item> items, {required bool practice}) {
    setState(() {
      _items = items;
      _total = items.length;
      _done = 0;
      _index = 0;
      _chosen = null;
      _practice = practice;
      _shownAt = DateTime.now();
    });
  }

  /// Options in a stable random order per question (so the answer is not
  /// always in the same place).
  List<String> _optionsFor(_Item item) {
    final seed = (item.group.id.hashCode * 31 + item.quizIndex).abs();
    final words = item.group.wordStrings..shuffle(math.Random(seed));
    return words;
  }

  Future<void> _choose(String word) async {
    final item = _current;
    if (item == null || _chosen != null || _saving) return;
    final now = DateTime.now();
    final correct = word == item.quiz.answer;
    setState(() {
      _chosen = word;
      if (!item.retry) _done++;
      if (!correct && !item.retry) {
        // Show the same question again at the end of this session.
        _items = [
          ..._items,
          _Item(
            item.group,
            quizIndex: item.quizIndex,
            retry: true,
            practice: item.practice,
          ),
        ];
      }
    });
    if (item.practice || item.retry) return;
    _saving = true;
    try {
      final next = applyConfusableAnswer(
        item.group,
        widget.progress[item.group.id],
        correct: correct,
        elapsed: now.difference(_shownAt),
        config: FsrsConfig.fromSettings(widget.controller.settings),
        now: now,
      );
      final saved = await widget.controller.repository.saveConfusableProgress(
        next,
      );
      if (mounted) widget.onProgress(saved);
    } finally {
      _saving = false;
    }
  }

  void _next() {
    if (_chosen == null) return;
    setState(() {
      _index++;
      _chosen = null;
      _shownAt = DateTime.now();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final item = _current;
    if (item == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_chosen != null) {
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.space) {
        _next();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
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
    final Widget body = item == null
        ? _buildDone(context, compact: compact)
        : _buildQuestion(context, item, compact: compact);
    // On a phone the next button sits in a bottom bar, in thumb reach.
    final bottomBar = compact && item != null && _chosen != null;

    final scroll = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        pad,
        4,
        pad,
        bottomBar ? LxSpace.md : pad + LxSpace.lg,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildProgress(context, compact: compact),
              const SizedBox(height: LxSpace.md),
              body,
            ],
          ),
        ),
      ),
    );

    return Focus(
      focusNode: _keyFocus,
      autofocus: !compact,
      onKeyEvent: _onKey,
      child: !bottomBar
          ? scroll
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: scroll),
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: FButton(onPress: _next, child: const Text('下一题')),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildProgress(BuildContext context, {required bool compact}) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final fraction = _total == 0 ? 0.0 : (_done / _total).clamp(0.0, 1.0);
    if (_practice) {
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
            onPress: _startQueue,
            child: const Text('结束练习'),
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(LxRadius.pill),
            child: Container(
              height: 6,
              color: lx.surfaceMuted,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: fraction,
                child: Container(height: 6, color: lx.accentFill),
              ),
            ),
          ),
        ),
        const SizedBox(width: LxSpace.md),
        Text(
          _total == 0 ? '0 / 0' : '$_done / $_total',
          style: typography.xs.copyWith(
            color: lx.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildDone(BuildContext context, {required bool compact}) {
    final noGroups = widget.groups.isEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: LxSpace.xxl),
      child: LxEmptyState(
        icon: FIcons.circleCheckBig,
        title: noGroups ? '还没有易混词' : (_practice ? '这一轮练完了' : '今天的易混词都复习完了'),
        message: noGroups ? null : (_practice ? null : '做完后会按记忆曲线安排下一次复习。'),
        actionLabel: noGroups ? null : '再练一组',
        onAction: noGroups ? null : _startPractice,
      ),
    );
  }

  Widget _buildQuestion(
    BuildContext context,
    _Item item, {
    required bool compact,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final quiz = item.quiz;
    final options = _optionsFor(item);
    final answered = _chosen != null;
    final bodyPad = compact ? 16.0 : 24.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxCard(
          padding: EdgeInsets.fromLTRB(bodyPad, 14, bodyPad, bodyPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.group.title,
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
              const SizedBox(height: LxSpace.lg),
              _buildSentence(context, quiz, chosen: _chosen),
            ],
          ),
        ),
        const SizedBox(height: LxSpace.md),
        for (var i = 0; i < options.length; i++) ...[
          _OptionTile(
            index: i + 1,
            word: options[i],
            compact: compact,
            state: _optionState(options[i], quiz.answer, _chosen),
            onTap: answered ? null : () => _choose(options[i]),
          ),
          const SizedBox(height: LxSpace.sm),
        ],
        if (answered) ...[
          const SizedBox(height: LxSpace.sm),
          _buildFeedback(context, item, quiz, compact: compact),
          if (!compact) ...[
            const SizedBox(height: LxSpace.md),
            FButton(onPress: _next, child: const Text('下一题（Enter）')),
          ],
        ],
      ],
    );
  }

  Widget _buildSentence(
    BuildContext context,
    ConfusableQuiz quiz, {
    required String? chosen,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final parts = quiz.sentence.split('___');
    final base = typography.sm.copyWith(
      fontSize: 19,
      fontWeight: FontWeight.w600,
      height: 1.6,
      color: lx.text,
    );
    final Color blankColor;
    final String blankText;
    if (chosen == null) {
      blankColor = lx.accent;
      blankText = '      ';
    } else {
      final right = chosen == quiz.answer;
      blankColor = right ? lx.success : lx.danger;
      blankText = quiz.answer;
    }
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          for (var i = 0; i < parts.length; i++) ...[
            TextSpan(text: parts[i]),
            if (i < parts.length - 1)
              TextSpan(
                text: blankText,
                style: base.copyWith(
                  color: blankColor,
                  fontWeight: FontWeight.w700,
                  decoration: chosen == null
                      ? TextDecoration.underline
                      : TextDecoration.none,
                  decorationColor: lx.accent,
                ),
              ),
          ],
        ],
      ),
      textAlign: TextAlign.center,
    );
  }

  _OptionState _optionState(String word, String answer, String? chosen) {
    if (chosen == null) return _OptionState.idle;
    if (word == answer) return _OptionState.correct;
    if (word == chosen) return _OptionState.wrong;
    return _OptionState.dimmed;
  }

  Widget _buildFeedback(
    BuildContext context,
    _Item item,
    ConfusableQuiz quiz, {
    required bool compact,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final right = _chosen == quiz.answer;
    final bodyPad = compact ? 16.0 : 24.0;
    return LxCard(
      padding: EdgeInsets.fromLTRB(bodyPad, 14, bodyPad, bodyPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                right ? FIcons.circleCheck : FIcons.circleX,
                size: 18,
                color: right ? lx.success : lx.danger,
              ),
              const SizedBox(width: LxSpace.sm),
              Expanded(
                child: Text(
                  right ? '回答正确' : '回答错误，正确答案是 ${quiz.answer}',
                  style: typography.sm.copyWith(
                    fontWeight: FontWeight.w700,
                    color: right ? lx.success : lx.danger,
                  ),
                ),
              ),
            ],
          ),
          if (quiz.explanationZh.isNotEmpty) ...[
            const SizedBox(height: LxSpace.sm),
            Text(
              quiz.explanationZh,
              style: typography.sm.copyWith(color: lx.textMuted, height: 1.5),
            ),
          ],
          const SizedBox(height: LxSpace.lg),
          _StudyPanel(group: item.group),
        ],
      ),
    );
  }
}

enum _OptionState { idle, correct, wrong, dimmed }

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.index,
    required this.word,
    required this.compact,
    required this.state,
    required this.onTap,
  });

  final int index;
  final String word;
  final bool compact;
  final _OptionState state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final (Color bg, Color border, Color fg) = switch (state) {
      _OptionState.correct => (lx.successSoft, lx.success, lx.text),
      _OptionState.wrong => (lx.dangerSoft, lx.danger, lx.text),
      _OptionState.dimmed => (lx.surface, lx.border, lx.textSubtle),
      _OptionState.idle => (lx.surface, lx.border, lx.text),
    };
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: word,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: BoxConstraints(minHeight: compact ? 56 : 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(LxRadius.md),
            border: Border.all(
              color: border,
              width: state == _OptionState.idle ? 1 : 1.5,
            ),
          ),
          child: Row(
            children: [
              if (!compact) ...[
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: lx.borderStrong),
                  ),
                  child: Text(
                    '$index',
                    style: typography.xs.copyWith(
                      color: lx.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: LxSpace.md),
              ],
              Expanded(
                child: Text(
                  word,
                  style: typography.md.copyWith(
                    fontSize: compact ? 18 : 17,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
              if (state == _OptionState.correct)
                Icon(FIcons.check, size: 18, color: lx.success),
              if (state == _OptionState.wrong)
                Icon(FIcons.x, size: 18, color: lx.danger),
            ],
          ),
        ),
      ),
    );
  }
}

/// The 辨析 panel: each word with its phonetic, meaning and example, then the
/// group's notes and memory tip.
class _StudyPanel extends StatelessWidget {
  const _StudyPanel({required this.group});

  final ConfusableGroup group;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LxSectionTitle('辨析'),
        for (var i = 0; i < group.words.length; i++) ...[
          if (i > 0)
            Container(
              height: 1,
              margin: const EdgeInsets.symmetric(vertical: LxSpace.md),
              color: lx.border,
            ),
          _WordBlock(word: group.words[i]),
        ],
        if (group.note.isNotEmpty) ...[
          const SizedBox(height: LxSpace.md),
          for (final n in group.note)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '· $n',
                style: typography.sm.copyWith(color: lx.textMuted, height: 1.5),
              ),
            ),
        ],
        if (group.tip != null) ...[
          const SizedBox(height: LxSpace.sm),
          Container(
            padding: const EdgeInsets.all(LxSpace.md),
            decoration: BoxDecoration(
              color: lx.accentSoft,
              borderRadius: BorderRadius.circular(LxRadius.md),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(FIcons.sparkles, size: 16, color: lx.accent),
                const SizedBox(width: LxSpace.sm),
                Expanded(
                  child: Text(
                    group.tip!,
                    style: typography.sm.copyWith(color: lx.text, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _WordBlock extends StatelessWidget {
  const _WordBlock({required this.word});

  final ConfusableWord word;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: LxSpace.sm,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              word.word,
              style: typography.lg.copyWith(
                fontWeight: FontWeight.w700,
                color: lx.accent,
              ),
            ),
            if (word.phonetic != null)
              Text(
                word.phonetic!,
                style: typography.xs.copyWith(color: lx.textMuted),
              ),
            if (word.pos.isNotEmpty)
              Text(
                word.pos,
                style: typography.xs.copyWith(color: lx.textSubtle),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          word.meaningZh,
          style: typography.sm.copyWith(
            fontWeight: FontWeight.w600,
            color: lx.text,
          ),
        ),
        if (word.example.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  word.example,
                  style: typography.sm.copyWith(color: lx.text, height: 1.45),
                ),
              ),
              LxSpeakButton(
                text: word.example,
                language: 'en-US',
                tooltip: '朗读例句',
              ),
            ],
          ),
        ],
        if (word.exampleZh.isNotEmpty)
          Text(
            word.exampleZh,
            style: typography.xs.copyWith(color: lx.textMuted, height: 1.45),
          ),
      ],
    );
  }
}
