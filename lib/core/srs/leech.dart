import 'package:lingox/core/models/models.dart';

/// Tag added to leeches (cards forgotten again and again).
const kLeechTag = '难记';

/// Anki's leech rule: a card is a leech when its lapses reach [threshold], and
/// again every half threshold after that. 0 turns leeches off.
bool isLeechLapse(int lapses, int threshold) {
  if (threshold <= 0 || lapses < threshold) return false;
  final half = threshold ~/ 2 < 1 ? 1 : threshold ~/ 2;
  return (lapses - threshold) % half == 0;
}

/// True when answering the card just turned it into a leech: the answer added
/// a lapse ([after] has more lapses than [before]) and it lands on the rule.
bool becameLeech({
  required CardSchedule? before,
  required CardSchedule after,
  required int threshold,
}) =>
    after.lapses > (before?.lapses ?? 0) &&
    isLeechLapse(after.lapses, threshold);

/// The card after its leech action: always tagged 难记; with [action] ==
/// 'suspend' it is also suspended. Returns [card] unchanged when nothing is
/// left to do.
StudyCard applyLeechAction(StudyCard card, {required String action}) {
  final tags = card.tags.contains(kLeechTag)
      ? card.tags
      : [...card.tags, kLeechTag];
  final suspend = action == 'suspend';
  if (tags == card.tags && (!suspend || card.suspended)) return card;
  return card.copyWith(tags: tags, suspended: suspend || card.suspended);
}
