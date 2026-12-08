import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/phrases/phrase_card.dart';
import 'package:lingox/core/phrases/phrase_catalog.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/phrases/phrase_question.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/phrases/phrase_similar_panel.dart';
import 'package:lingox/features/practice/phrases/phrases_detail.dart';
import 'package:lingox/features/practice/shared/practice_review.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// Review of today's phrases: particle and phrase fill-ins, and meaning
/// choices. The review itself is shared (PracticeReviewView); this file
/// supplies the 短语 prompts and the detail panel.
class PhrasesReviewView extends StatelessWidget {
  const PhrasesReviewView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;

  /// The catalog in review order (see interleavePhraseOrder).
  final List<PhraseItem> items;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  @override
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeReviewView<PhraseItem, PracticeQuestion>(
      controller: controller,
      items: items,
      progress: progress,
      onProgress: onProgress,
      questionFor: (item, n, progress) => phraseQuestionFor(
        item,
        n,
        items,
        progress: progress,
        quizKind: controller.settings.phraseQuizKind,
      ),
      promptBuilder: (context, question, chosen) =>
          _buildPrompt(context, question, chosen: chosen),
      detailBuilder: (context, item) =>
          PhraseDetailPanel(item: item, related: relatedPhrases(item, items)),
      noun: '短语',
      newLabel: '每日新短语',
      newPerDayOf: (s) => s.phraseNewPerDay,
      onNewPerDay: (n) => controller.updateSettings(
        controller.settings.copyWith(phraseNewPerDay: n),
      ),
      quizKindOf: (s) => s.phraseQuizKind,
      onQuizKind: (k) => controller.updateSettings(
        controller.settings.copyWith(phraseQuizKind: k),
      ),
      save: repo.savePhraseProgress,
      addCard: (item) => addPhraseCard(repo, item),
      loadCardIds: () => phraseCardItemIds(repo),
      prefetchTexts: (item) => [
        for (final e in item.examples)
          if (e.en.isNotEmpty) e.en,
      ],
      extraFeedback: (context, item, question, chosen) =>
          question is PhraseQuestion
          ? PhraseSimilarPanel(
              controller: controller,
              catalog: items,
              item: item,
              question: question,
              chosen: chosen,
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildPrompt(
    BuildContext context,
    PracticeQuestion question, {
    required String? chosen,
  }) {
    if (question is! PhraseQuestion) return const SizedBox.shrink();
    if (question.type != PhraseQuizType.meaning) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PromptLabel(
            question.type == PhraseQuizType.particle ? '填入合适的小品词' : '填入合适的短语',
          ),
          const SizedBox(height: LxSpace.md),
          PracticeBlankSentence(
            sentence: question.sentence,
            answer: question.answer,
            chosen: chosen,
          ),
        ],
      );
    }
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Column(
      children: [
        const _PromptLabel('这个意思对应哪个短语？'),
        const SizedBox(height: LxSpace.md),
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
      ],
    );
  }
}

class _PromptLabel extends StatelessWidget {
  const _PromptLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Text(
      text,
      textAlign: TextAlign.center,
      style: context.theme.typography.sm.copyWith(color: lx.textMuted),
    );
  }
}
