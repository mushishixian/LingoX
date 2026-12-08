import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/confusables/confusable_card.dart';
import 'package:lingox/core/confusables/confusable_question.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/shared/practice_review.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// Fill-in-the-blank review of today's confusable groups, then the 辨析 panel
/// after each answer. The review itself is shared (PracticeReviewView); this
/// file supplies the 易混词 prompt and the 辨析 panel.
class ConfusableReviewView extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeReviewView<ConfusableGroup, PracticeQuestion>(
      controller: controller,
      items: groups,
      progress: progress,
      onProgress: onProgress,
      questionFor: (group, n, progress) => confusableQuestionFor(
        group,
        n,
        progress: progress,
        quizKind: controller.settings.confusableQuizKind,
      ),
      promptBuilder: (context, question, chosen) =>
          _buildPrompt(context, question, chosen: chosen),
      detailBuilder: (context, group) => _StudyPanel(group: group),
      noun: '易混词',
      newLabel: '每日新词组',
      newPerDayOf: (s) => s.confusableNewPerDay,
      onNewPerDay: (n) => controller.updateSettings(
        controller.settings.copyWith(confusableNewPerDay: n),
      ),
      quizKindOf: (s) => s.confusableQuizKind,
      onQuizKind: (k) => controller.updateSettings(
        controller.settings.copyWith(confusableQuizKind: k),
      ),
      save: repo.saveConfusableProgress,
      addCard: (group) => addConfusableCard(repo, group),
      loadCardIds: () => confusableCardGroupIds(repo),
      prefetchTexts: (group) => [
        for (final w in group.words)
          if (w.example.isNotEmpty) w.example,
      ],
    );
  }
}

/// Sentence questions show the blank sentence; meaning questions show the
/// meaning and part of speech of the target word.
Widget _buildPrompt(
  BuildContext context,
  PracticeQuestion question, {
  required String? chosen,
}) {
  if (question is! ConfusableQuestion) return const SizedBox.shrink();
  if (question.type == ConfusableQuizType.sentence) {
    return PracticeBlankSentence(
      sentence: question.sentence,
      answer: question.answer,
      chosen: chosen,
    );
  }
  final lx = LxColors.of(context);
  final typography = context.theme.typography;
  return Column(
    children: [
      Text(
        '这个意思对应哪个词？',
        textAlign: TextAlign.center,
        style: typography.sm.copyWith(color: lx.textMuted),
      ),
      const SizedBox(height: LxSpace.md),
      Text(
        question.meaningZh,
        textAlign: TextAlign.center,
        style: typography.lg.copyWith(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          height: 1.4,
          color: lx.text,
        ),
      ),
      if (question.pos.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          question.pos,
          textAlign: TextAlign.center,
          style: typography.xs.copyWith(color: lx.textMuted),
        ),
      ],
    ],
  );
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
