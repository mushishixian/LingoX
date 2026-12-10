import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

/// Today's 墨墨 words first answered 忘记 (FORGET) or 模糊 (VAGUE): FORGET
/// first, then VAGUE, each in 墨墨 order (`order`), de-duplicated
/// case-insensitively by spelling.
List<MaiMemoTodayItem> maimemoMistakes(List<MaiMemoTodayItem> items) {
  final forget = <MaiMemoTodayItem>[];
  final vague = <MaiMemoTodayItem>[];
  for (final item in items) {
    if (item.firstResponse == 'FORGET') {
      forget.add(item);
    } else if (item.firstResponse == 'VAGUE') {
      vague.add(item);
    }
  }
  forget.sort((a, b) => a.order.compareTo(b.order));
  vague.sort((a, b) => a.order.compareTo(b.order));
  final seen = <String>{};
  return [
    for (final item in [...forget, ...vague])
      if (seen.add(item.spelling.toLowerCase())) item,
  ];
}

/// 忘记 / 模糊 / 认识 / 熟知 / 取消熟知 for a 墨墨 response, null otherwise.
String? maimemoResponseLabel(String? response) => switch (response) {
  'FORGET' => '忘记',
  'VAGUE' => '模糊',
  'FAMILIAR' => '认识',
  'WELL_FAMILIAR' => '熟知',
  'CANCEL_WELL_FAMILIAR' => '取消熟知',
  _ => null,
};

const kMaiMemoMistakeTag = '墨墨错词';

/// Source marking for cards created by practicing a 墨墨 word in the
/// 墨墨单词/墨墨顽固词 review (as opposed to the mistake-collection flow
/// above): sourceLabel/tags keep the origin clear in the card list.
const kMaiMemoPracticeTag = '墨墨背词';
const kMaiMemoPracticeSourceLabel = '墨墨背词';

/// Adds one word card per word: looked up in [dict] (`dict.lookup(word)`, a
/// `DictLookup?`) and built with the shared word-card template
/// (`buildWordCardDraft` with `source: 'maimemo'`, `sourceLabel: '墨墨错词'`
/// and the [kMaiMemoMistakeTag] tag), saved through `addWordCard`.
/// A duplicate front counts as skipped. A word with no dictionary hit
/// goes to notFound (no card).
Future<({int added, int skipped, List<String> notFound})>
addMaiMemoMistakeCards(
  LingoRepository repo,
  OfflineDictionary dict,
  List<String> words,
) async {
  var added = 0;
  var skipped = 0;
  final notFound = <String>[];
  for (final word in words) {
    final hit = dict.lookup(word);
    if (hit == null) {
      notFound.add(word);
      continue;
    }
    final draft = buildWordCardDraft(
      front: hit.entry.word,
      dict: hit,
      source: 'maimemo',
      sourceLabel: '墨墨错词',
      tags: const [kMaiMemoMistakeTag],
    );
    (await addWordCard(repo, draft)) == WordCardAddResult.added
        ? added++
        : skipped++;
  }
  return (added: added, skipped: skipped, notFound: notFound);
}
