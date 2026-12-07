import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/confusables/confusable_catalog.dart';
import 'package:lingox/core/confusables/confusable_queue.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_kind.dart';
import 'package:lingox/core/srs/fsrs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('starter.json', () {
    late List<ConfusableGroup> groups;

    setUpAll(() {
      groups = parseConfusableSet(
        File('assets/confusables/starter.json').readAsStringSync(),
      );
    });

    test('parses at least 20 groups with unique ids and source starter', () {
      expect(groups.length, greaterThanOrEqualTo(20));
      expect(groups.map((g) => g.id).toSet().length, groups.length);
      expect(groups.every((g) => g.source == 'starter'), isTrue);
    });

    test('every quiz has one blank and an answer that is one of the words', () {
      for (final g in groups) {
        expect(g.quizzes.length, 2, reason: g.id);
        for (final q in g.quizzes) {
          expect(q.sentence.split('___').length, 2, reason: '${g.id}: blank');
          expect(g.wordStrings, contains(q.answer), reason: g.id);
          expect(q.explanationZh, isNotEmpty, reason: g.id);
        }
      }
    });

    test('every group has 2 or more words with meanings and examples', () {
      for (final g in groups) {
        expect(g.words.length, greaterThanOrEqualTo(2), reason: g.id);
        for (final w in g.words) {
          expect(w.meaningZh, isNotEmpty, reason: g.id);
          expect(w.example, contains(w.word), reason: '${g.id}: example');
        }
      }
    });

    test(
      'loadConfusableGroups loads the bundled set from the asset bundle',
      () async {
        final loaded = await loadConfusableGroups();
        expect(loaded.map((g) => g.id), containsAll(groups.map((g) => g.id)));
      },
    );
  });

  group('parseConfusableSet', () {
    String group(String extra) =>
        '{"groups":[{"id":"x","words":[{"word":"a","pos":"n.","meaningZh":"甲",'
        '"example":"a","exampleZh":"甲"},{"word":"b","pos":"n.","meaningZh":"乙",'
        '"example":"b","exampleZh":"乙"}],"quizzes":[$extra]}]}';

    test('rejects an answer that is not one of the words', () {
      expect(
        () => parseConfusableSet(
          group('{"sentence":"x ___ y","answer":"c","explanationZh":""}'),
        ),
        throwsFormatException,
      );
    });

    test('rejects a sentence without exactly one blank', () {
      expect(
        () => parseConfusableSet(
          group('{"sentence":"no blank","answer":"a","explanationZh":""}'),
        ),
        throwsFormatException,
      );
    });

    test('accepts a valid group and uses the file source', () {
      final groups = parseConfusableSet(
        '{"source":"mine","groups":[{"id":"x","words":[{"word":"a","pos":"n.",'
        '"meaningZh":"甲","example":"a","exampleZh":"甲"},{"word":"b","pos":"n.",'
        '"meaningZh":"乙","example":"b","exampleZh":"乙"}],"quizzes":['
        '{"sentence":"x ___ y","answer":"b","explanationZh":"因为"}]}]}',
      );
      expect(groups.single.source, 'mine');
      expect(groups.single.title, 'a / b');
    });
  });

  group('FSRS answer updates', () {
    final group = parseConfusableSet(
      File('assets/confusables/starter.json').readAsStringSync(),
    ).first;
    final config = FsrsConfig(enableFuzzing: false);
    final now = DateTime.utc(2026, 12, 7, 12);

    test('rating: wrong is Again; a right typed answer is Good, or Easy when quick', () {
      expect(
        ratingForAnswer(
          correct: false,
          elapsed: const Duration(seconds: 1),
          kind: PracticeKind.input,
        ),
        CardRating.again,
      );
      expect(
        ratingForAnswer(
          correct: true,
          elapsed: const Duration(seconds: 20),
          kind: PracticeKind.input,
        ),
        CardRating.good,
      );
      expect(
        ratingForAnswer(
          correct: true,
          elapsed: const Duration(seconds: 2),
          kind: PracticeKind.input,
        ),
        CardRating.easy,
      );
    });

    test('a wrong answer keeps the group in learning and counts it', () {
      final p = applyConfusableAnswer(
        group,
        null,
        correct: false,
        elapsed: const Duration(seconds: 3),
        config: config,
        now: now,
      );
      expect(p.wrong, 1);
      expect(p.correct, 0);
      expect(p.lastResult, 'wrong');
      expect(p.schedule!.state, CardSrsState.learning);
      expect(p.schedule!.due.isAfter(now), isTrue);
      expect(p.introducedAt, now.toIso8601String());
      expect(p.isNew, isFalse);
    });

    test(
      'a quick right typed answer on a new group is Easy: a review card in days',
      () {
        final p = applyConfusableAnswer(
          group,
          null,
          correct: true,
          elapsed: const Duration(seconds: 2),
          config: config,
          now: now,
          kind: PracticeKind.input,
        );
        expect(p.correct, 1);
        expect(p.lastResult, 'right');
        expect(p.schedule!.state, CardSrsState.review);
        expect(p.schedule!.due.difference(now).inDays, greaterThanOrEqualTo(1));
      },
    );

    test('a later wrong answer on a reviewed group counts as a lapse', () {
      final first = applyConfusableAnswer(
        group,
        null,
        correct: true,
        elapsed: const Duration(seconds: 2),
        config: config,
        now: now,
        kind: PracticeKind.input,
      );
      final later = now.add(const Duration(days: 10));
      final second = applyConfusableAnswer(
        group,
        first,
        correct: false,
        elapsed: const Duration(seconds: 3),
        config: config,
        now: later,
      );
      expect(second.wrong, 1);
      expect(second.correct, 1);
      expect(second.schedule!.lapses, 1);
      expect(second.introducedAt, first.introducedAt);
    });

    test('quiz rotation uses the number of attempts', () {
      expect(group.quizFor(0).sentence, isNot(group.quizFor(1).sentence));
      expect(group.quizFor(2).sentence, group.quizFor(0).sentence);
    });
  });

  group('ConfusableQueue', () {
    final groups = [
      for (var i = 0; i < 15; i++)
        ConfusableGroup(
          id: 'g$i',
          words: const [
            ConfusableWord(
              word: 'a',
              pos: 'n.',
              meaningZh: '甲',
              example: 'a',
              exampleZh: '甲',
            ),
            ConfusableWord(
              word: 'b',
              pos: 'n.',
              meaningZh: '乙',
              example: 'b',
              exampleZh: '乙',
            ),
          ],
          quizzes: const [
            ConfusableQuiz(sentence: 'x ___', answer: 'a', explanationZh: ''),
          ],
        ),
    ];
    final now = DateTime.utc(2026, 12, 7, 12);

    CardSchedule scheduleDue(DateTime due) => CardSchedule(
      state: CardSrsState.review,
      step: null,
      stability: 30,
      difficulty: 5,
      due: due,
      lastReview: now.subtract(const Duration(days: 30)),
    );

    test('new groups are limited to the daily limit', () {
      final q = ConfusableQueue.build(
        groups,
        const {},
        now: now,
        dayStartHour: 4,
        newPerDay: kConfusableNewPerDay,
      );
      expect(q.fresh.length, kConfusableNewPerDay);
      expect(q.due, isEmpty);
    });

    test(
      'due reviews come first, oldest first; introduced-today reduces new',
      () {
        final progress = {
          'g3': ConfusableProgress(
            groupId: 'g3',
            schedule: scheduleDue(now.subtract(const Duration(days: 1))),
            introducedAt: now
                .subtract(const Duration(days: 40))
                .toIso8601String(),
          ),
          'g5': ConfusableProgress(
            groupId: 'g5',
            schedule: scheduleDue(now.subtract(const Duration(days: 3))),
            introducedAt: now
                .subtract(const Duration(days: 40))
                .toIso8601String(),
          ),
          'g0': ConfusableProgress(
            groupId: 'g0',
            schedule: scheduleDue(now.add(const Duration(days: 5))),
            introducedAt: now.toIso8601String(),
          ),
        };
        final q = ConfusableQueue.build(
          groups,
          progress,
          now: now,
          dayStartHour: 4,
          newPerDay: 10,
        );
        expect(q.due.map((g) => g.id), ['g5', 'g3']);
        expect(q.newDoneToday, 1);
        expect(q.fresh.length, 9);
        expect(q.fresh.any((g) => g.id == 'g0'), isFalse);
      },
    );
  });
}
