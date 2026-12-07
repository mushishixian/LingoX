import 'package:lingox/core/practice/practice_progress.dart';

/// The kinds of question a practice item can get.
enum PracticeKind { choice, trueFalse, input }

/// The question kind preferences a learner can pick per module: 'auto' (the
/// rule below) or one fixed kind.
const kQuizKinds = ['auto', 'choice', 'trueFalse', 'input'];

/// The shared rule for the kind of the [n]-th attempt on an item, by how well
/// the learner knows it:
/// - new (未学), unfamiliar (陌生) or answered wrong last time: choice;
/// - learning (模糊): choice and true/false in turn;
/// - familiar or mastered (熟悉, 掌握): input, with a choice every fourth try.
///
/// [quizKind] is the learner's preference: 'auto' (the default) uses the rule
/// above. 'choice', 'trueFalse' or 'input' always gives that kind, when the
/// item supports it. Any other value counts as 'auto'.
///
/// A kind the item cannot support falls back to choice, which every item
/// supports. [n] varies the kind, so one attempt always gets the same kind.
PracticeKind practiceKindFor(
  int n,
  PracticeProgress? progress, {
  bool canTrueFalse = true,
  bool canInput = true,
  String quizKind = 'auto',
}) {
  final kind = switch (quizKind) {
    'choice' => PracticeKind.choice,
    'trueFalse' => PracticeKind.trueFalse,
    'input' => PracticeKind.input,
    _ => _preferredKind(n, progress),
  };
  if (kind == PracticeKind.trueFalse && !canTrueFalse) {
    return PracticeKind.choice;
  }
  if (kind == PracticeKind.input && !canInput) return PracticeKind.choice;
  return kind;
}

PracticeKind _preferredKind(int n, PracticeProgress? progress) {
  if (progress?.lastResult == 'wrong') return PracticeKind.choice;
  return switch (familiarityLevel(progress)) {
    FamiliarityLevel.unseen ||
    FamiliarityLevel.unfamiliar => PracticeKind.choice,
    FamiliarityLevel.fuzzy =>
      n.isEven ? PracticeKind.choice : PracticeKind.trueFalse,
    FamiliarityLevel.familiar || FamiliarityLevel.mastered =>
      n % 4 == 3 ? PracticeKind.choice : PracticeKind.input,
  };
}
