import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

const grammarCardTag = '语法';
const grammarTagPrefix = 'grammar:';

/// The item ids that already have a study card (from the card tags).
Future<Set<String>> grammarCardItemIds(LingoRepository repo) =>
    practiceCardItemIds(repo, tagPrefix: grammarTagPrefix);

/// Adds a study card for [item] (see [grammarCardDraft]).
Future<PracticeCardResult> addGrammarCard(
  LingoRepository repo,
  GrammarItem item,
  GrammarCatalog catalog,
) => addPracticeCard(
  repo,
  draft: grammarCardDraft(item, catalog),
  sourceLabel: grammarCardTag,
);

/// The study card of a grammar item. A blank item asks for the corrected part
/// with its options; the others ask for the correction of the sentence. The
/// back gives the correction, the error, the note and the topic summary. Pure.
PracticeCardDraft grammarCardDraft(GrammarItem item, GrammarCatalog catalog) {
  final topic = catalog.topicOf(item);
  final header = topic == null ? '语法' : '语法 · ${topic.nameZh}';
  final question = item.hasBlank
      ? '${item.blank}（${item.choiceOptions.join(' / ')}）'
      : '改正这个句子：\n${item.wrong}';
  return buildWordCardDraft(
    front: header,
    frontQuestion: question,
    headerBackLines: [
      '答案：${item.hasBlank ? item.answer : item.right}',
      '正确：${item.right}',
      '错误：${item.wrong}',
      if (item.note.isNotEmpty) item.note,
      if (topic != null) ...['', '${topic.nameZh}：${topic.summaryZh}'],
    ],
    typingAnswer: item.hasBlank ? item.answer : item.right,
    tags: [grammarCardTag, '$grammarTagPrefix${item.id}'],
    kind: 'grammar',
    source: 'manual',
    sourceLabel: grammarCardTag,
    originContext: item.right,
  );
}
