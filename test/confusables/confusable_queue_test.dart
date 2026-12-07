import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/confusables/confusable_queue.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/models/confusable_models.dart';

void main() {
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
        quizzes: const [],
      ),
  ];
  final now = DateTime.utc(2026, 12, 7, 12);

  CardSchedule schedule(DateTime due, {double stability = 30}) => CardSchedule(
    state: CardSrsState.review,
    step: null,
    stability: stability,
    difficulty: 5,
    due: due,
    lastReview: now.subtract(const Duration(days: 30)),
  );

  ConfusableQueue build(
    Map<String, ConfusableProgress> progress, {
    int newPerDay = kConfusableNewPerDay,
    List<ConfusableGroup>? input,
  }) => ConfusableQueue.build(
    input ?? groups,
    progress,
    now: now,
    dayStartHour: 4,
    newPerDay: newPerDay,
  );

  test('a manually mastered group is excluded from due and fresh', () {
    final q = build({
      // Fresh candidate, marked mastered by hand.
      'g0': const ConfusableProgress(groupId: 'g0', manualLevel: 'mastered'),
      // Due review, marked mastered by hand.
      'g1': ConfusableProgress(
        groupId: 'g1',
        schedule: schedule(now.subtract(const Duration(days: 1))),
        lastResult: 'wrong',
        manualLevel: 'mastered',
      ),
    });
    expect(q.due, isEmpty);
    expect(q.fresh.any((g) => g.id == 'g0' || g.id == 'g1'), isFalse);
    expect(q.fresh.length, kConfusableNewPerDay);
  });

  test('a manually unfamiliar group is due first, even when not due yet', () {
    final q = build({
      'g3': ConfusableProgress(
        groupId: 'g3',
        schedule: schedule(now.subtract(const Duration(days: 1))),
      ),
      'g5': ConfusableProgress(
        groupId: 'g5',
        schedule: schedule(now.add(const Duration(days: 5))),
        manualLevel: 'unfamiliar',
      ),
    });
    expect(q.due.map((g) => g.id), ['g5', 'g3']);
  });

  test(
    'a manually unfamiliar group without a schedule goes to due, not fresh',
    () {
      final q = build({
        'g6': const ConfusableProgress(
          groupId: 'g6',
          manualLevel: 'unfamiliar',
        ),
      }, newPerDay: 0);
      expect(q.due.map((g) => g.id), ['g6']);
      expect(q.fresh, isEmpty);
    },
  );

  test(
    'a derived unfamiliar group that is due comes before other due groups',
    () {
      final q = build({
        // Older due review, answered right.
        'g2': ConfusableProgress(
          groupId: 'g2',
          schedule: schedule(now.subtract(const Duration(days: 3))),
          correct: 3,
          lastResult: 'right',
        ),
        // Newer due review, last answer wrong (derived unfamiliar).
        'g4': ConfusableProgress(
          groupId: 'g4',
          schedule: schedule(now.subtract(const Duration(days: 1))),
          correct: 3,
          wrong: 1,
          lastResult: 'wrong',
        ),
      });
      expect(q.due.map((g) => g.id), ['g4', 'g2']);
    },
  );

  test('fresh groups keep catalog order and respect newPerDay', () {
    final q = build({}, newPerDay: 5);
    expect(q.fresh.map((g) => g.id), ['g0', 'g1', 'g2', 'g3', 'g4']);
  });

  test('a group introduced today uses up the new limit', () {
    final q = build({
      'g0': ConfusableProgress(
        groupId: 'g0',
        schedule: schedule(now.add(const Duration(days: 5))),
        introducedAt: now.toIso8601String(),
      ),
    }, newPerDay: 5);
    expect(q.newDoneToday, 1);
    expect(q.fresh.map((g) => g.id), ['g1', 'g2', 'g3', 'g4']);
  });
}
