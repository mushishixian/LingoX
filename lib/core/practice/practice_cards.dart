import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

/// The study card a practice module adds. Practice drafts are
/// [WordCardDraft]s (the shared template in `core/cards/`): modules set the
/// front question, typing answer, tags and kind; the back is assembled by
/// `buildWordCardDraft` like every other word card.
typedef PracticeCardDraft = WordCardDraft;

enum PracticeCardResult { added, exists }

/// The item ids that already have a study card, read from tags of the form
/// `<tagPrefix><id>` (for example `confusable:affect-effect`).
Future<Set<String>> practiceCardItemIds(
  LingoRepository repo, {
  required String tagPrefix,
}) async {
  final cards = await repo.listStudyCards();
  return {
    for (final c in cards)
      for (final t in c.tags)
        if (t.startsWith(tagPrefix)) t.substring(tagPrefix.length),
  };
}

/// Adds [draft] as a vocabulary card from [sourceLabel]. Returns
/// [PracticeCardResult.exists] when a card with the same front is there.
Future<PracticeCardResult> addPracticeCard(
  LingoRepository repo, {
  required PracticeCardDraft draft,
  required String sourceLabel,
}) async {
  final effective = draft.copyWith(
    sourceLabel: sourceLabel,
    originApp: 'LingoX',
    originTitle: sourceLabel,
  );
  return await addWordCard(repo, effective) == WordCardAddResult.added
      ? PracticeCardResult.added
      : PracticeCardResult.exists;
}
