import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

const irregularCardTag = '不规则动词';
const irregularTagPrefix = 'irregular:';

/// The verb ids that already have a study card (from the card tags).
Future<Set<String>> irregularCardItemIds(LingoRepository repo) =>
    practiceCardItemIds(repo, tagPrefix: irregularTagPrefix);

/// Adds a study card for [verb] (see [irregularCardDraft]).
Future<PracticeCardResult> addIrregularCard(
  LingoRepository repo,
  IrregularVerb verb,
) => addPracticeCard(
  repo,
  draft: irregularCardDraft(verb),
  sourceLabel: irregularCardTag,
);

/// The study card of a verb: the front asks for the past and the past
/// participle; the back gives the three forms, phonetics, the pattern and one
/// example. Pure.
PracticeCardDraft irregularCardDraft(IrregularVerb verb) {
  final phonetics = [
    for (final key in ['base', 'past', 'pp'])
      if (verb.phonetics[key] case final p?) p,
  ];
  final example = verb.examples.isEmpty ? null : verb.examples.first;
  return buildWordCardDraft(
    front: '不规则动词：${verb.base}（${verb.shortMeaning}）',
    frontQuestion: '过去式 / 过去分词？',
    headerBackLines: [
      '${verb.base} — ${verb.formText(IrregularForm.past)} — '
          '${verb.formText(IrregularForm.participle)}',
      if (phonetics.isNotEmpty) phonetics.join(' — '),
      '${verb.pattern} 型'
          '${verb.meaningZh.isEmpty ? '' : '：${verb.meaningZh}'}',
    ],
    examples: [
      if (example != null) WordCardExample(en: example.en, zh: example.zh),
    ],
    typingAnswer: '${verb.pastPrimary} ${verb.participlePrimary}',
    tags: [irregularCardTag, '$irregularTagPrefix${verb.id}'],
    kind: 'irregular',
    source: 'manual',
    sourceLabel: irregularCardTag,
    originContext: verb.base,
  );
}
