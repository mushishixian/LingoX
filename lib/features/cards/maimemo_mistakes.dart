import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/features/capture/capture_card.dart';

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

/// Adds one word card per word: looked up in [dict] (`dict.lookup(word)`, a
/// `DictLookup?`) and built with `captureCardDraftFromDict(hit)` from
/// lib/features/capture/capture_card.dart. Saved with
/// `repo.addStudyCard(source: 'maimemo', sourceLabel: '墨墨错词', ...)`.
/// A `DuplicateStudyCardException` counts as skipped. A word with no
/// dictionary hit goes to notFound (no card).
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
    final draft = captureCardDraftFromDict(hit);
    try {
      await repo.addStudyCard(
        source: 'maimemo',
        sourceLabel: '墨墨错词',
        category: draft.category,
        front: draft.front,
        back: draft.back,
        typingAnswer: draft.typingAnswer,
        kind: draft.kind,
        tags: const [kMaiMemoMistakeTag],
      );
      added++;
    } on DuplicateStudyCardException {
      skipped++;
    }
  }
  return (added: added, skipped: skipped, notFound: notFound);
}
