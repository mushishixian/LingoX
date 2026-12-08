import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/grammar/grammar_card.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/grammar/grammar_question.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/grammar/grammar_detail.dart';
import 'package:lingox/features/practice/shared/practice_review.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// Review of today's grammar items: blank choices and whole-sentence choices.
/// The review itself is shared (PracticeReviewView); this file supplies the
/// prompts and the detail panel.
class GrammarReviewView extends StatelessWidget {
  const GrammarReviewView({
    super.key,
    required this.controller,
    required this.catalog,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;

  /// The set; its items are in review order.
  final GrammarCatalog catalog;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  @override
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeReviewView<GrammarItem, PracticeQuestion>(
      controller: controller,
      items: catalog.items,
      progress: progress,
      onProgress: onProgress,
      questionFor: (item, n, progress) => grammarQuestionFor(
        item,
        n,
        catalog,
        progress: progress,
        quizKind: controller.settings.grammarQuizKind,
      ),
      promptBuilder: (context, question, chosen) =>
          _buildPrompt(context, question, chosen: chosen),
      detailBuilder: (context, item) => GrammarDetailPanel(
        item: item,
        topic: catalog.topicOf(item),
        source: catalog.sourceOf(item),
      ),
      noun: '语法题',
      newLabel: '每日新题',
      newPerDayOf: (s) => s.grammarNewPerDay,
      onNewPerDay: (n) => controller.updateSettings(
        controller.settings.copyWith(grammarNewPerDay: n),
      ),
      quizKindOf: (s) => s.grammarQuizKind,
      onQuizKind: (k) => controller.updateSettings(
        controller.settings.copyWith(grammarQuizKind: k),
      ),
      save: repo.saveGrammarProgress,
      addCard: (item) => addGrammarCard(repo, item, catalog),
      loadCardIds: () => grammarCardItemIds(repo),
      prefetchTexts: (item) => [if (item.right.isNotEmpty) item.right],
    );
  }

  Widget _buildPrompt(
    BuildContext context,
    PracticeQuestion question, {
    required String? chosen,
  }) {
    if (question is! GrammarQuestion) return const SizedBox.shrink();
    if (question.type == GrammarQuizType.blank) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _PromptLabel('选出正确的填法'),
          const SizedBox(height: LxSpace.md),
          PracticeBlankSentence(
            sentence: question.sentence,
            answer: question.answer,
            chosen: chosen,
          ),
        ],
      );
    }
    // The two sentences are the options, so the prompt only names the task.
    return const _PromptLabel('哪个句子语法正确？');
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
