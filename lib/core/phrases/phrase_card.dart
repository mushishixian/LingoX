import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

const phraseCardTag = '短语';
const phraseTagPrefix = 'phrase:';

/// The item ids that already have a study card (from the card tags).
Future<Set<String>> phraseCardItemIds(LingoRepository repo) =>
    practiceCardItemIds(repo, tagPrefix: phraseTagPrefix);

/// Adds a study card for [item] (see [phraseCardDraft]).
Future<PracticeCardResult> addPhraseCard(
  LingoRepository repo,
  PhraseItem item,
) => addPracticeCard(
  repo,
  draft: phraseCardDraft(item),
  sourceLabel: phraseCardTag,
);

/// The study card of a phrase. The front shows the phrase and its first
/// particle or phrase quiz with the options; without a quiz it asks for the
/// phrase by its meaning. Pure.
PracticeCardDraft phraseCardDraft(PhraseItem item) {
  PhraseQuiz? quiz;
  for (final q in item.quizzes) {
    if (q.type == PhraseQuizType.particle) {
      quiz = q;
      break;
    }
  }
  quiz ??= item.quizzes.isEmpty ? null : item.quizzes.first;

  final String question;
  final String answer;
  if (quiz != null) {
    question = '${quiz.sentence}（${quiz.options.join(' / ')}）';
    answer = quiz.answer;
  } else {
    question = '「${item.meaningForQuiz}」用哪个短语表达？';
    answer = item.phrase;
  }
  return buildWordCardDraft(
    front: '短语：${item.phrase}',
    frontQuestion: question,
    headerBackLines: [
      '答案：$answer',
      if (quiz != null && quiz.explanationZh.isNotEmpty) quiz.explanationZh,
      '',
      item.meaningZh.isEmpty
          ? item.phrase
          : '${item.phrase} — ${item.meaningZh}',
      if (item.meaningEn.isNotEmpty) item.meaningEn,
    ],
    examples: [
      for (final e in item.examples) WordCardExample(en: e.en, zh: e.zh),
    ],
    extraBackLines: [
      if (item.forms.isNotEmpty) '形式：${item.forms.join(', ')}',
      if (item.synonyms.isNotEmpty) '近义：${item.synonyms.join(', ')}',
    ],
    typingAnswer: answer,
    tags: [phraseCardTag, '$phraseTagPrefix${item.id}'],
    kind: 'phrase',
    source: 'manual',
    sourceLabel: phraseCardTag,
    originContext: item.phrase,
  );
}
