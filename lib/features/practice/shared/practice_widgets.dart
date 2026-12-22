import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Small familiarity pill (未学 / 陌生 / 模糊 / 熟悉 / 掌握).
class PracticeLevelBadge extends StatelessWidget {
  const PracticeLevelBadge({super.key, required this.level});

  final FamiliarityLevel level;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final (fg, bg) = switch (level) {
      FamiliarityLevel.unseen => (lx.textSubtle, lx.surfaceMuted),
      FamiliarityLevel.unfamiliar => (lx.danger, lx.dangerSoft),
      FamiliarityLevel.fuzzy => (lx.warning, lx.warningSoft),
      FamiliarityLevel.familiar => (lx.accent, lx.accentSoft),
      FamiliarityLevel.mastered => (lx.success, lx.successSoft),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: LxSpace.sm, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        level.label,
        style: typography.xs.copyWith(color: fg, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Colored familiarity badge(s): `before → after` when changed, else `after`.
class PracticeFamiliarityChange extends StatelessWidget {
  const PracticeFamiliarityChange({
    super.key,
    required this.levelBefore,
    required this.levelAfter,
  });

  final FamiliarityLevel? levelBefore;
  final FamiliarityLevel levelAfter;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final before = levelBefore ?? levelAfter;
    final label = before == levelAfter
        ? '熟悉度：${levelAfter.label}'
        : '熟悉度：${before.label} → ${levelAfter.label}';
    return Semantics(
      label: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (before != levelAfter) ...[
            PracticeLevelBadge(level: before),
            const SizedBox(width: 4),
            Text(
              '→',
              style: typography.xs.copyWith(
                color: lx.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
          ],
          PracticeLevelBadge(level: levelAfter),
        ],
      ),
    );
  }
}

/// One dot per answer, oldest first (green right, red wrong).
class PracticeHistoryDots extends StatelessWidget {
  const PracticeHistoryDots({super.key, required this.history});

  final List<PracticeAnswer> history;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    if (history.isEmpty) {
      return Text(
        '暂无记录',
        style: context.theme.typography.xs.copyWith(color: lx.textMuted),
      );
    }
    return Wrap(
      spacing: LxSpace.xs,
      runSpacing: LxSpace.xs,
      children: [
        for (final a in history)
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: a.right ? lx.success : lx.danger,
              shape: BoxShape.circle,
            ),
          ),
      ],
    );
  }
}

/// Manual familiarity overrides: mark as mastered (or undo), or mark as
/// unfamiliar to practise more (or undo). [save] stores the change.
class PracticeManualActions extends StatefulWidget {
  const PracticeManualActions({
    super.key,
    required this.itemId,
    required this.progress,
    required this.save,
    required this.onSaved,
  });

  final String itemId;
  final PracticeProgress? progress;
  final Future<PracticeProgress> Function(PracticeProgress) save;
  final ValueChanged<PracticeProgress> onSaved;

  @override
  State<PracticeManualActions> createState() => _PracticeManualActionsState();
}

class _PracticeManualActionsState extends State<PracticeManualActions> {
  bool _busy = false;

  Future<void> _set(String? level) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final base = widget.progress ?? PracticeProgress(itemId: widget.itemId);
      final saved = await widget.save(
        base.withManualLevel(level, now: DateTime.now()),
      );
      if (!mounted) return;
      widget.onSaved(saved);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final manual = widget.progress?.manualLevel;
    final masteredOn = manual == 'mastered';
    final unfamiliarOn = manual == 'unfamiliar';
    return Wrap(
      spacing: LxSpace.sm,
      runSpacing: LxSpace.sm,
      children: [
        FButton(
          variant: FButtonVariant.outline,
          size: FButtonSizeVariant.xs,
          mainAxisSize: MainAxisSize.min,
          onPress: _busy ? null : () => _set(masteredOn ? null : 'mastered'),
          child: Text(masteredOn ? '取消已掌握' : '已掌握，不用再练'),
        ),
        FButton(
          variant: FButtonVariant.outline,
          size: FButtonSizeVariant.xs,
          mainAxisSize: MainAxisSize.min,
          onPress: _busy
              ? null
              : () => _set(unfamiliarOn ? null : 'unfamiliar'),
          child: Text(unfamiliarOn ? '取消加强' : '还不熟，加强练习'),
        ),
      ],
    );
  }
}

/// After a non-practice answer: the manual overrides.
class PracticeRecordPanel extends StatelessWidget {
  const PracticeRecordPanel({
    super.key,
    required this.itemId,
    required this.progress,
    required this.save,
    required this.onSaved,
  });

  final String itemId;
  final PracticeProgress? progress;
  final Future<PracticeProgress> Function(PracticeProgress) save;
  final ValueChanged<PracticeProgress> onSaved;

  @override
  Widget build(BuildContext context) {
    return PracticeManualActions(
      itemId: itemId,
      progress: progress,
      save: save,
      onSaved: onSaved,
    );
  }
}

/// Level badge, answer counts, last and next review, recent answers and the
/// manual level actions (the detail page of an item).
class PracticeStudyStatus extends StatelessWidget {
  const PracticeStudyStatus({
    super.key,
    required this.itemId,
    required this.progress,
    required this.save,
    required this.onSaved,
  });

  final String itemId;
  final PracticeProgress? progress;
  final Future<PracticeProgress> Function(PracticeProgress) save;
  final ValueChanged<PracticeProgress> onSaved;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final p = progress;
    final correct = p?.correct ?? 0;
    final wrong = p?.wrong ?? 0;
    final attempts = correct + wrong;
    final pct = attempts == 0 ? '—' : '${(correct * 100 / attempts).round()}%';
    final history = p?.history ?? const <PracticeAnswer>[];
    final recent = history.length > kPracticeHistoryLength
        ? history.sublist(history.length - kPracticeHistoryLength)
        : history;
    final muted = typography.xs.copyWith(color: lx.textMuted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: LxSpace.sm,
          runSpacing: LxSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PracticeLevelBadge(level: familiarityLevel(p)),
            Text(
              '正确 $correct · 错误 $wrong · 正确率 $pct',
              style: typography.sm.copyWith(color: lx.text),
            ),
          ],
        ),
        const SizedBox(height: LxSpace.sm),
        Text(
          '上次复习：${fmtPracticeDate(DateTime.tryParse(p?.lastReviewedAt ?? ''))}',
          style: muted,
        ),
        Text('下次复习：${fmtPracticeDate(p?.schedule?.due)}', style: muted),
        const SizedBox(height: LxSpace.sm),
        Row(
          children: [
            Text('最近 $kPracticeHistoryLength 次', style: muted),
            const SizedBox(width: LxSpace.sm),
            Expanded(child: PracticeHistoryDots(history: recent)),
          ],
        ),
        const SizedBox(height: LxSpace.md),
        PracticeManualActions(
          itemId: itemId,
          progress: p,
          save: save,
          onSaved: onSaved,
        ),
      ],
    );
  }
}

/// `yyyy-MM-dd HH:mm` in local time, or `—`.
String fmtPracticeDate(DateTime? time) {
  if (time == null) return '—';
  final d = time.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} '
      '${two(d.hour)}:${two(d.minute)}';
}

enum PracticeOptionState { idle, correct, wrong, dimmed }

/// One answer choice: numbered (wide screens), with the right and wrong
/// highlight after an answer.
class PracticeOptionTile extends StatelessWidget {
  const PracticeOptionTile({
    super.key,
    required this.index,
    required this.text,
    required this.compact,
    required this.state,
    required this.onTap,
  });

  final int index;
  final String text;
  final bool compact;
  final PracticeOptionState state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final (Color bg, Color border, Color fg) = switch (state) {
      PracticeOptionState.correct => (lx.successSoft, lx.success, lx.text),
      PracticeOptionState.wrong => (lx.dangerSoft, lx.danger, lx.text),
      PracticeOptionState.dimmed => (lx.surface, lx.border, lx.textSubtle),
      PracticeOptionState.idle => (lx.surface, lx.border, lx.text),
    };
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: text,
      child: LxPressable(
        onTap: onTap,
        builder: (context, pressed, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
          constraints: BoxConstraints(minHeight: compact ? 42 : 40),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 12 : 14,
            vertical: 8,
          ),
          decoration: BoxDecoration(
            // Hover tints a little, pressed (idle only, answered tiles
            // have no onTap) tints more; both light the border.
            color: pressed
                ? Color.lerp(bg, lx.accent, 0.25) ?? bg
                : hovered
                ? Color.lerp(bg, lx.accent, 0.12) ?? bg
                : bg,
            borderRadius: BorderRadius.circular(LxRadius.md),
            border: Border.all(
              color: pressed || hovered ? lx.accent : border,
              width: state == PracticeOptionState.idle ? 1 : 1.5,
            ),
          ),
          child: compact
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        text,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typography.md.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                    if (state == PracticeOptionState.correct) ...[
                      const SizedBox(width: 6),
                      Icon(FIcons.check, size: 16, color: lx.success),
                    ],
                    if (state == PracticeOptionState.wrong) ...[
                      const SizedBox(width: 6),
                      Icon(FIcons.x, size: 16, color: lx.danger),
                    ],
                  ],
                )
              : Row(
                  children: [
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
                    Expanded(
                      child: Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typography.md.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                    if (state == PracticeOptionState.correct)
                      Icon(FIcons.check, size: 16, color: lx.success),
                    if (state == PracticeOptionState.wrong)
                      Icon(FIcons.x, size: 16, color: lx.danger),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A sentence with one `___` blank. Before an answer the blank is an
/// underlined gap; after it, the answer in green or red.
class PracticeBlankSentence extends StatelessWidget {
  const PracticeBlankSentence({
    super.key,
    required this.sentence,
    required this.answer,
    required this.chosen,
  });

  final String sentence;
  final String answer;
  final String? chosen;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final parts = sentence.split('___');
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
      final right = chosen == answer;
      blankColor = right ? lx.success : lx.danger;
      blankText = answer;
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
}

/// The prompt of a true/false question: its label, then the statement. The
/// 对 and 错 tiles come below it, as the options.
class PracticeStatementPrompt extends StatelessWidget {
  const PracticeStatementPrompt({
    super.key,
    required this.label,
    required this.statement,
  });

  final String label;
  final String statement;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Column(
      children: [
        Text(
          label,
          textAlign: TextAlign.center,
          style: typography.sm.copyWith(color: lx.textMuted),
        ),
        const SizedBox(height: LxSpace.md),
        Text(
          statement,
          textAlign: TextAlign.center,
          style: typography.lg.copyWith(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            height: 1.5,
            color: lx.text,
          ),
        ),
      ],
    );
  }
}

/// The prompt of a single-input question: its label, the sentence with its
/// blank (or the meaning to put into words), and the hint under it.
class PracticeInputPrompt extends StatelessWidget {
  const PracticeInputPrompt({
    super.key,
    required this.question,
    required this.chosen,
  });

  final PracticeInput question;

  /// What the blank shows (see PracticeBlankSentence).
  final String? chosen;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          question.label,
          textAlign: TextAlign.center,
          style: typography.sm.copyWith(color: lx.textMuted),
        ),
        const SizedBox(height: LxSpace.md),
        if (question.sentence.isNotEmpty)
          PracticeBlankSentence(
            sentence: question.sentence,
            answer: question.correct,
            chosen: chosen,
          )
        else
          Text(
            question.meaning,
            textAlign: TextAlign.center,
            style: typography.lg.copyWith(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              height: 1.4,
              color: lx.text,
            ),
          ),
        if (question.hint.isNotEmpty) ...[
          const SizedBox(height: LxSpace.sm),
          Text(
            question.hint,
            textAlign: TextAlign.center,
            style: typography.sm.copyWith(color: lx.textMuted),
          ),
        ],
      ],
    );
  }
}

/// The daily new-item limit: one line of choices.
class PracticeNewPerDayRow extends StatelessWidget {
  const PracticeNewPerDayRow({
    super.key,
    required this.label,
    required this.current,
    required this.options,
    required this.onSelect,
  });

  final String label;
  final int current;
  final List<int> options;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Wrap(
      spacing: LxSpace.sm,
      runSpacing: LxSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          label,
          style: typography.xs.copyWith(
            color: lx.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
        for (final n in options)
          LxChip(label: '$n', selected: n == current, onTap: () => onSelect(n)),
      ],
    );
  }
}

/// The thin progress bar with `done / total` on its right.
class PracticeProgressBar extends StatelessWidget {
  const PracticeProgressBar({
    super.key,
    required this.done,
    required this.total,
  });

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final fraction = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(LxRadius.pill),
            child: Container(
              height: 5,
              color: lx.surfaceMuted,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: fraction,
                child: Container(height: 5, color: lx.accentFill),
              ),
            ),
          ),
        ),
        const SizedBox(width: LxSpace.sm),
        Text(
          total == 0 ? '0 / 0' : '$done / $total',
          style: typography.xs.copyWith(
            fontSize: 11,
            color: lx.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// One filter row of single-choice chips (a [LxChipBar]). [values] are the
/// labels with their counts; [selected] is the index of the chosen one.
class PracticeFilterRow extends StatelessWidget {
  const PracticeFilterRow({
    super.key,
    required this.values,
    required this.selected,
    required this.onSelect,
  });

  /// Label and optional count per chip.
  final List<(String, int?)> values;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return LxChipBar(
      children: [
        for (var i = 0; i < values.length; i++)
          LxChip(
            label: values[i].$1,
            count: values[i].$2,
            selected: i == selected,
            onTap: () => onSelect(i),
          ),
      ],
    );
  }
}

/// Colour per familiarity level, for the distribution bar and its legend.
Map<FamiliarityLevel, Color> familiarityColors(LxColors lx) => {
  FamiliarityLevel.unseen: lx.textSubtle,
  FamiliarityLevel.unfamiliar: lx.danger,
  FamiliarityLevel.fuzzy: lx.warning,
  FamiliarityLevel.familiar: lx.accent,
  FamiliarityLevel.mastered: lx.success,
};

/// The text inputs of a typed question, one per field with its label. Enter
/// in a field moves to the next one; Enter in the last one (or the platform's
/// done key) calls [onSubmit]. Spelling aids are off: the phone keyboard does
/// not correct or suggest. After the answer [results] marks each field right
/// or wrong, and [answers] gives the correct text of the wrong ones.
class PracticeTypedInputs extends StatelessWidget {
  const PracticeTypedInputs({
    super.key,
    required this.labels,
    required this.controllers,
    required this.focusNodes,
    required this.enabled,
    required this.onSubmit,
    this.results,
    this.answers,
  });

  /// The label of each field (one to kPracticeMaxFields).
  final List<String> labels;

  /// The controllers and focus nodes, at least one per label, in order.
  final List<TextEditingController> controllers;
  final List<FocusNode> focusNodes;
  final bool enabled;
  final VoidCallback onSubmit;

  /// Per field, after the answer: whether it was right.
  final List<bool>? results;

  /// Per field, the correct text (shown when the field was wrong).
  final List<String>? answers;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final last = labels.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0) const SizedBox(height: LxSpace.md),
          FTextField(
            key: ValueKey('practice-typed-$i'),
            control: FTextFieldControl.managed(controller: controllers[i]),
            focusNode: focusNodes[i],
            label: labels[i].isEmpty ? null : Text(labels[i]),
            enabled: enabled,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.none,
            onSubmit: (_) {
              if (i < last) {
                focusNodes[i + 1].requestFocus();
              } else {
                onSubmit();
              }
            },
          ),
          if (results case final r? when i < r.length)
            Padding(
              padding: const EdgeInsets.only(top: LxSpace.xs),
              child: Row(
                children: [
                  Icon(
                    r[i] ? FIcons.check : FIcons.x,
                    size: 16,
                    color: r[i] ? lx.success : lx.danger,
                  ),
                  const SizedBox(width: LxSpace.xs),
                  Expanded(
                    child: Text(
                      r[i] ? '正确' : '正确答案：${answers?[i] ?? ''}',
                      style: typography.xs.copyWith(
                        color: r[i] ? lx.success : lx.danger,
                        fontWeight: FontWeight.w600,
                      ),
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

/// Keeps the timers of a debounced search in one place.
class PracticeDebounce {
  PracticeDebounce(this.delay);

  final Duration delay;
  Timer? _timer;

  void call(VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() => _timer?.cancel();
}
