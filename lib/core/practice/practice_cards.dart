import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

/// The study card a practice module adds: front, back, typed answer and tags.
class PracticeCardDraft {
  final String front;
  final String back;
  final String typingAnswer;
  final List<String> tags;

  /// Card kind (see `kCardKinds`), set by the module that builds the draft.
  final String kind;

  /// The item the card is about (a phrase, a group title, a verb), shown as
  /// the card's origin context.
  final String originContext;

  const PracticeCardDraft({
    required this.front,
    required this.back,
    required this.typingAnswer,
    required this.tags,
    required this.kind,
    this.originContext = '',
  });
}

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
  try {
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: sourceLabel,
      category: WritingIssueCategory.vocabulary,
      front: draft.front,
      back: draft.back,
      typingAnswer: draft.typingAnswer,
      tags: draft.tags,
      kind: draft.kind,
      originApp: 'LingoX',
      originTitle: sourceLabel,
      originContext: draft.originContext,
    );
    return PracticeCardResult.added;
  } on DuplicateStudyCardException {
    return PracticeCardResult.exists;
  }
}
