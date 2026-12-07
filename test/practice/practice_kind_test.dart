// The shared rule for the kind of question (choice, true/false, input) and
// the rating of an answer by its kind (see ratingForAnswer).

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_srs.dart';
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

    test('a fixed quiz kind is used at every n when the item supports it', () {
      for (final p in [fuzzyProgress('a'), familiarProgress('a')]) {
        for (var n = 0; n < 8; n++) {
          expect(
            practiceKindFor(n, p, quizKind: 'choice'),
            PracticeKind.choice,
            reason: 'choice, n=$n',
          );
          expect(
            practiceKindFor(n, p, quizKind: 'trueFalse'),
            PracticeKind.trueFalse,
            reason: 'trueFalse, n=$n',
          );
          expect(
            practiceKindFor(n, p, quizKind: 'input'),
            PracticeKind.input,
            reason: 'input, n=$n',
          );
        }
      }
    });

    test('a fixed quiz kind the item cannot support gives choice', () {
      for (var n = 0; n < 8; n++) {
        expect(
          practiceKindFor(
            n,
            fuzzyProgress('a'),
            canTrueFalse: false,
            quizKind: 'trueFalse',
          ),
          PracticeKind.choice,
          reason: 'trueFalse without a wrong form, n=$n',
        );
        expect(
          practiceKindFor(
            n,
            familiarProgress('a'),
            canInput: false,
            quizKind: 'input',
          ),
          PracticeKind.choice,
          reason: 'input without a typed form, n=$n',
        );
      }
    });

    test('auto and unknown quiz kinds follow the familiarity rule', () {
      for (final p in [null, fuzzyProgress('a'), familiarProgress('a')]) {
        for (var n = 0; n < 8; n++) {
          final rule = practiceKindFor(n, p);
          expect(practiceKindFor(n, p, quizKind: 'auto'), rule, reason: 'n=$n');
          expect(
            practiceKindFor(n, p, quizKind: 'essay'),
            rule,
            reason: 'unknown kind, n=$n',
          );
        }
      }
    });
  });

  group('rating', () {
    const quick = Duration(seconds: 1);
    const slow = Duration(seconds: 20);

    test('wrong is Again for every kind, fast or slow', () {
      for (final kind in PracticeKind.values) {
        for (final elapsed in [quick, slow]) {
          expect(
            ratingForAnswer(correct: false, elapsed: elapsed, kind: kind),
            CardRating.again,
            reason: '$kind after $elapsed',
          );
        }
      }
    });

    test('a right choice or true/false answer is Hard, fast or slow', () {
      for (final kind in [PracticeKind.choice, PracticeKind.trueFalse]) {
        for (final elapsed in [quick, slow]) {
          expect(
            ratingForAnswer(correct: true, elapsed: elapsed, kind: kind),
            CardRating.hard,
            reason: '$kind after $elapsed',
          );
        }
      }
    });

    test('a right typed answer is Easy when quick, Good when slow', () {
      expect(
        ratingForAnswer(correct: true, elapsed: quick, kind: PracticeKind.input),
        CardRating.easy,
      );
      expect(
        ratingForAnswer(correct: true, elapsed: slow, kind: PracticeKind.input),
        CardRating.good,
      );
    });

    test('the Easy threshold: under it Easy, at it Good', () {
      expect(
        ratingForAnswer(
          correct: true,
          elapsed: kPracticeEasyThreshold - const Duration(milliseconds: 1),
          kind: PracticeKind.input,
        ),
        CardRating.easy,
      );
      expect(
        ratingForAnswer(
          correct: true,
          elapsed: kPracticeEasyThreshold,
          kind: PracticeKind.input,
        ),
        CardRating.good,
      );
    });

    test('applyPracticeAnswer records the kind and rates by it', () {
      final config = FsrsConfig(enableFuzzing: false);
      final now = DateTime.utc(2026, 12, 7, 10);
      PracticeProgress answer(PracticeKind kind) => applyPracticeAnswer(
        'a',
        null,
        correct: true,
        elapsed: quick,
        config: config,
        now: now,
        quizType: 'meaning',
        kind: kind,
        fuzz: false,
      );
      final choice = answer(PracticeKind.choice);
      final typed = answer(PracticeKind.input);
      expect(choice.history.single.kind, 'choice');
      expect(typed.history.single.kind, 'input');
      expect(choice.lastResult, 'right');
      expect(typed.schedule!.stability, greaterThan(choice.schedule!.stability!));
    });
  });
}
