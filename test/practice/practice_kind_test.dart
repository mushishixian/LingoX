// The shared rule for the kind of question (choice, true/false, input) and
// the rating of a true/false answer (never Easy).

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_srs.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/srs/fsrs.dart';

import 'practice_test_support.dart';

void main() {
  group('practiceKindFor', () {
    test('a new item, an unfamiliar one or one answered wrong: choice', () {
      for (var n = 0; n < 8; n++) {
        expect(practiceKindFor(n, null), PracticeKind.choice);
        expect(
          practiceKindFor(n, practiceProgressAt('a', stability: 10, lastResult: 'wrong')),
          PracticeKind.choice,
          reason: 'wrong last, n=$n',
        );
      }
    });

    test('a learning item mixes choice and true/false', () {
      final p = fuzzyProgress('a');
      expect(practiceKindFor(0, p), PracticeKind.choice);
      expect(practiceKindFor(1, p), PracticeKind.trueFalse);
      expect(practiceKindFor(2, p), PracticeKind.choice);
      expect(practiceKindFor(3, p), PracticeKind.trueFalse);
    });

    test('a familiar or mastered item is mostly input', () {
      for (final p in [
        familiarProgress('a'),
        practiceProgressAt('a', stability: 30, correct: 4),
      ]) {
        final kinds = [for (var n = 0; n < 8; n++) practiceKindFor(n, p)];
        expect(kinds.where((k) => k == PracticeKind.input), hasLength(6));
        expect(kinds.where((k) => k == PracticeKind.choice), hasLength(2));
        expect(kinds, isNot(contains(PracticeKind.trueFalse)));
      }
    });

    test('a kind the item cannot support falls back to choice', () {
      expect(
        practiceKindFor(1, fuzzyProgress('a'), canTrueFalse: false),
        PracticeKind.choice,
      );
      expect(
        practiceKindFor(0, familiarProgress('a'), canInput: false),
        PracticeKind.choice,
      );
      expect(
        practiceKindFor(3, familiarProgress('a'), canInput: false),
        PracticeKind.choice,
      );
    });
  });

  group('rating', () {
    test('a true/false answer right by chance is Good, never Easy', () {
      expect(
        ratingForAnswer(
          correct: true,
          elapsed: const Duration(seconds: 1),
          guessable: true,
        ),
        CardRating.good,
      );
      expect(
        ratingForAnswer(correct: true, elapsed: const Duration(seconds: 1)),
        CardRating.easy,
      );
      expect(
        ratingForAnswer(
          correct: false,
          elapsed: const Duration(seconds: 1),
          guessable: true,
        ),
        CardRating.again,
      );
    });

    test('applyPracticeAnswer stores the guessable answer as Good', () {
      final config = FsrsConfig();
      final now = DateTime.utc(2026, 12, 7, 10);
      final quick = applyPracticeAnswer(
        'a',
        null,
        correct: true,
        elapsed: const Duration(seconds: 1),
        config: config,
        now: now,
        quizType: 'trueFalse',
        guessable: true,
        fuzz: false,
      );
      final easy = applyPracticeAnswer(
        'a',
        null,
        correct: true,
        elapsed: const Duration(seconds: 1),
        config: config,
        now: now,
        quizType: 'trueFalse',
        fuzz: false,
      );
      expect(quick.history.single.right, isTrue);
      expect(quick.schedule!.stability, isNot(easy.schedule!.stability));
    });
  });
}
