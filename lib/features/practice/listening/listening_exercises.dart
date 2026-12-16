import 'dart:math' as math;

import 'package:lingox/core/models/models.dart';

const _clozeStopwords = <String>{
  'the',
  'and',
  'that',
  'this',
  'with',
  'from',
  'have',
  'been',
  'were',
  'they',
  'their',
  'your',
  'what',
  'when',
  'where',
  'which',
  'would',
  'could',
  'should',
  'there',
  'about',
  'into',
  'just',
  'very',
  'some',
  'also',
  'then',
  'than',
  'them',
  'here',
  'will',
  'does',
  'dont',
  'cant',
  'wont',
  'isnt',
  'arent',
  'youre',
  'theyre',
  'thats',
  'whats',
  'because',
  'really',
  'think',
  'going',
};

final _wordPattern = RegExp(r"[A-Za-z]+(?:['’][A-Za-z]+)*");

/// One blanked word in a [ClozePrompt].
class ClozeBlank {
  const ClozeBlank({required this.tokenIndex, required this.answer});

  final int tokenIndex;
  final String answer;
}

/// Tokenized sentence with 1–3 selected [blanks] for cloze dictation.
class ClozePrompt {
  const ClozePrompt({required this.tokens, required this.blanks});

  final List<String> tokens;
  final List<ClozeBlank> blanks;
}

/// Tokenizes [sentence] while preserving punctuation/spacing and picks 1–3
/// content words as cloze blanks.
ClozePrompt buildListeningCloze(String sentence, {int? seed}) {
  final tokens = <String>[];
  final wordIndices = <int>[];
  var cursor = 0;
  for (final match in _wordPattern.allMatches(sentence)) {
    if (match.start > cursor) {
      tokens.add(sentence.substring(cursor, match.start));
    }
    wordIndices.add(tokens.length);
    tokens.add(match.group(0)!);
    cursor = match.end;
  }
  if (cursor < sentence.length) {
    tokens.add(sentence.substring(cursor));
  }

  if (wordIndices.isEmpty) {
    return ClozePrompt(tokens: tokens, blanks: const []);
  }

  final wordCount = wordIndices.length;
  final targetBlanks = wordCount <= 5 ? 1 : (wordCount <= 11 ? 2 : 3);
  final rng = math.Random(seed ?? sentence.hashCode);

  // Prefer non-stopwords with length >= 4; fall back to any word >= 2 chars.
  final preferred = <int>[];
  final fallback = <int>[];
  for (final idx in wordIndices) {
    final normalized = tokens[idx].toLowerCase().replaceAll(RegExp(r"['’]"), '');
    if (normalized.length >= 4 && !_clozeStopwords.contains(normalized)) {
      preferred.add(idx);
    } else if (normalized.length >= 2) {
      fallback.add(idx);
    }
  }

  final candidates = preferred.isNotEmpty ? preferred : fallback;
  if (candidates.isEmpty) {
    final firstIdx = wordIndices.first;
    return ClozePrompt(
      tokens: tokens,
      blanks: [ClozeBlank(tokenIndex: firstIdx, answer: tokens[firstIdx])],
    );
  }

  final scored = <({int index, double score})>[
    for (final idx in candidates)
      (
        index: idx,
        score: math.min(tokens[idx].length, 10).toDouble() + rng.nextDouble() * 3,
      ),
  ]..sort((a, b) => b.score.compareTo(a.score));

  final chosen = [
    for (var i = 0; i < math.min(targetBlanks, scored.length); i++)
      scored[i].index,
  ]..sort();

  return ClozePrompt(
    tokens: tokens,
    blanks: [
      for (final idx in chosen) ClozeBlank(tokenIndex: idx, answer: tokens[idx]),
    ],
  );
}

/// Compares a learner's cloze [input] against [answer], ignoring case,
/// curly apostrophes, and surrounding whitespace/punctuation.
bool checkClozeAnswer(String input, String answer) {
  String clean(String s) => s
      .trim()
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(RegExp(r'^[^a-z0-9]+|[^a-z0-9]+$'), '');
  final normalizedInput = clean(input);
  return normalizedInput.isNotEmpty && normalizedInput == clean(answer);
}

/// Multiple-choice meaning question built from other listening cards' backs.
class ListeningChoiceQuestion {
  const ListeningChoiceQuestion({
    required this.options,
    required this.correctIndex,
  });

  final List<String> options;
  final int correctIndex;
}

/// Builds a 2–4 option Chinese meaning question for [target] using [pool], or
/// returns null when [target] has no Chinese meaning or fewer than 2 unique
/// meanings exist in [pool].
ListeningChoiceQuestion? buildListeningChoices(
  StudyCard target,
  List<StudyCard> pool, {
  int? seed,
}) {
  final answer = target.back.trim();
  if (answer.isEmpty) return null;

  final seen = <String>{answer};
  final distractors = <String>[];
  for (final card in pool) {
    final back = card.back.trim();
    if (back.isEmpty || !seen.add(back)) continue;
    distractors.add(back);
  }
  if (distractors.isEmpty) return null;

  final rng = math.Random(seed ?? target.id);
  distractors.shuffle(rng);
  final picked = distractors.take(3).toList();

  final options = <String>[answer, ...picked]..shuffle(rng);
  final correctIndex = options.indexOf(answer);
  return ListeningChoiceQuestion(options: options, correctIndex: correctIndex);
}
