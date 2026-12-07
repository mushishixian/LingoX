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
  final front = '辨析：$title\n\n$question';

  final lines = <String>['答案：${q.answer}'];
  if (isSentence && q.explanationZh.isNotEmpty) lines.add(q.explanationZh);
  lines.add('');
  for (var i = 0; i < group.words.length; i++) {
    final w = group.words[i];
    if (i > 0) lines.add('');
    lines.add(_wordLine(w));
    if (w.example.isNotEmpty) {
      final zh = w.exampleZh.isEmpty ? '' : ' — ${w.exampleZh}';
      lines.add('例：${w.example}$zh');
    }
  }
  if (group.note.isNotEmpty) {
    lines
      ..add('')
      ..add('辨析：')
      ..addAll([for (final n in group.note) '· $n']);
  }
  final tip = group.tip;
  if (tip != null && tip.isNotEmpty) {
    lines
      ..add('')
      ..add('口诀：$tip');
  }

  return PracticeCardDraft(
    front: front,
    back: lines.join('\n'),
    typingAnswer: q.answer,
    tags: [_cardTag, '$_groupTagPrefix${group.id}'],
    kind: 'confusable',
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
