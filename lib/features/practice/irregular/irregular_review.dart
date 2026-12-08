import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/irregular/irregular_card.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/irregular/irregular_question.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/irregular/irregular_detail.dart';
import 'package:lingox/features/practice/shared/practice_review.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// Review of today's verbs: typed past and participle, sentence blanks and
/// choices. The review itself is shared (PracticeReviewView); this file
/// supplies the prompts and the detail panel.
class IrregularReviewView extends StatelessWidget {
  const IrregularReviewView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
    required this.onProgress,
  });

  final AppController controller;

  /// The catalog in review order.
  final List<IrregularVerb> items;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  @override
  Widget build(BuildContext context) {
    final repo = controller.repository;
    return PracticeReviewView<IrregularVerb, PracticeQuestion>(
      controller: controller,
      items: items,
      progress: progress,
      onProgress: onProgress,
      questionFor: (verb, n, progress) => irregularQuestionFor(
        verb,
        n,
        progress,
        items,
        quizKind: controller.settings.irregularQuizKind,
      ),
      promptBuilder: (context, question, chosen) =>
          _buildPrompt(context, question, chosen: chosen),
      detailBuilder: (context, verb) =>
          IrregularDetailPanel(verb: verb, tip: patternTip(verb, items)),
      noun: '不规则动词',
      newLabel: '每日新动词',
      newPerDayOf: (s) => s.irregularNewPerDay,
      onNewPerDay: (n) => controller.updateSettings(
        controller.settings.copyWith(irregularNewPerDay: n),
      ),
      quizKindOf: (s) => s.irregularQuizKind,
      onQuizKind: (k) => controller.updateSettings(
        controller.settings.copyWith(irregularQuizKind: k),
      ),
      save: repo.saveIrregularProgress,
      addCard: (verb) => addIrregularCard(repo, verb),
      loadCardIds: () => irregularCardItemIds(repo),
      prefetchTexts: (verb) => [
        for (final e in verb.examples)
          if (e.en.isNotEmpty) e.en,
      ],
    );
  }

  Widget _buildPrompt(
    BuildContext context,
    PracticeQuestion question, {
    required String? chosen,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final label = typography.sm.copyWith(color: lx.textMuted);
    final big = typography.lg.copyWith(
      fontSize: 26,
      fontWeight: FontWeight.w700,
      height: 1.4,
      color: lx.text,
    );
    return switch (question) {
      IrregularChoiceQuestion(:final verb, :final form) => Column(
        children: [
          Text('选择正确的形式', style: label),
          const SizedBox(height: LxSpace.md),
          Text(
            '${verb.base} 的${form.label}是？',
            textAlign: TextAlign.center,
            style: big,
          ),
        ],
      ),
      IrregularTypedQuestion(quizType: 'sentence', :final sentence) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '填入正确的形式（${question.fieldLabels.first}）',
            textAlign: TextAlign.center,
            style: label,
          ),
          const SizedBox(height: LxSpace.md),
          PracticeBlankSentence(
            sentence: sentence,
            answer: question.answer,
            chosen: chosen,
          ),
        ],
      ),
      IrregularTypedQuestion() => Text(
        '写出过去式和过去分词',
        textAlign: TextAlign.center,
        style: big,
      ),
      _ => const SizedBox.shrink(),
    };
  }
}
