import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/confusables/confusable_question.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

const _cardTag = '易混词';
const _groupTagPrefix = 'confusable:';

/// The group ids that already have a study card (from the card tags).
Future<Set<String>> confusableCardGroupIds(LingoRepository repo) =>
    practiceCardItemIds(repo, tagPrefix: _groupTagPrefix);

/// The result of adding a card: see [PracticeCardResult].
typedef ConfusableCardResult = PracticeCardResult;

/// Adds a study card for [group] (first question, see [confusableCardDraft]).
/// Returns [ConfusableCardResult.exists] when a card with the same front is
/// already there.
Future<ConfusableCardResult> addConfusableCard(
  LingoRepository repo,
  ConfusableGroup group,
) => addPracticeCard(
  repo,
  draft: confusableCardDraft(group),
  sourceLabel: _cardTag,
);

/// The study card draft of a group (see [PracticeCardDraft]).
typedef ConfusableCardDraft = PracticeCardDraft;

/// The study card for [group], built from its first question. Pure.
ConfusableCardDraft confusableCardDraft(ConfusableGroup group) {
  final q = confusableChoiceFor(group, 0);
  final title = group.title;
  final isSentence = q.type == ConfusableQuizType.sentence;

  final String question;
  if (isSentence) {
    question = '${q.sentence}（$title）';
  } else {
    final pos = q.pos.isEmpty ? '' : '（${q.pos}）';
    question = '哪个词表示「${q.meaningZh}$pos」？（$title）';
  }
  final tip = group.tip;
  return buildWordCardDraft(
    front: '辨析：$title',
    frontQuestion: question,
    headerBackLines: [
      '答案：${q.answer}',
      if (isSentence && q.explanationZh.isNotEmpty) q.explanationZh,
      '',
      for (var i = 0; i < group.words.length; i++) ...[
        if (i > 0) '',
        _wordLine(group.words[i]),
      ],
    ],
    examples: [
      for (final w in group.words)
        if (w.example.isNotEmpty)
          WordCardExample(en: w.example, zh: w.exampleZh),
    ],
    // One example per word in the group, not the shared cap of two.
    maxExamples: group.words.length,
    extraBackLines: [
      if (group.note.isNotEmpty) ...[
        '辨析：',
        for (final n in group.note) '· $n',
      ],
      if (tip != null && tip.isNotEmpty) ...['', '口诀：$tip'],
    ],
    typingAnswer: q.answer,
    tags: [_cardTag, '$_groupTagPrefix${group.id}'],
    kind: 'confusable',
    source: 'manual',
    sourceLabel: _cardTag,
    originContext: group.title,
  );
}

String _wordLine(ConfusableWord w) {
  final phonetic = w.phonetic;
  final parts = <String>[
    w.word,
    if (phonetic != null) phonetic.startsWith('/') ? phonetic : '/$phonetic/',
    if (w.pos.isNotEmpty) w.pos,
    w.meaningZh,
  ];
  return parts.join(' ');
}
