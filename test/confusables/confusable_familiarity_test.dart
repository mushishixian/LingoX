import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/confusables/confusable_queue.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/srs/fsrs.dart';

const _group = ConfusableGroup(
  id: 'g',
  words: [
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
  quizzes: [],
);

final _now = DateTime.utc(2026, 12, 7, 12);

CardSchedule _schedule(double? stability) => CardSchedule(
  state: CardSrsState.review,
  step: null,
  stability: stability,
  difficulty: 5,
  due: _now,
  lastReview: _now,
);

ConfusableProgress _p({
  CardSchedule? schedule,
  int correct = 0,
  int wrong = 0,
  String? lastResult,
  String? manualLevel,
  List<PracticeAnswer> history = const [],
}) => ConfusableProgress(
  groupId: 'g',
  schedule: schedule,
  correct: correct,
  wrong: wrong,
  lastResult: lastResult,
  manualLevel: manualLevel,
  history: history,
);

/// A right typed answer: the recall that mastered (掌握) needs.
final _recalled = [
  PracticeAnswer(at: '2026-12-07T12:00:00.000Z', right: true, type: 'sentence', ms: 2000, kind: 'input'),
];

void main() {
  group('derived familiarity', () {
    test('unseen without progress or without a schedule', () {
      expect(confusableLevel(null), ConfusableLevel.unseen);
      expect(confusableDerivedLevel(_p()), ConfusableLevel.unseen);
    });

    test('unfamiliar after a wrong last answer', () {
      final p = _p(
        schedule: _schedule(30),
        correct: 3,
        wrong: 1,
        lastResult: 'wrong',
      );
      expect(confusableLevel(p), ConfusableLevel.unfamiliar);
    });

    test('unfamiliar when accuracy is below 50% with 2 or more answers', () {
      final p = _p(
        schedule: _schedule(30),
        correct: 1,
        wrong: 2,
        lastResult: 'right',
      );
      expect(confusableLevel(p), ConfusableLevel.unfamiliar);
    });

    test('a single answer does not make a group unfamiliar', () {
      final p = _p(
        schedule: _schedule(30),
        correct: 0,
        wrong: 1,
        lastResult: 'right',
        history: _recalled,
      );
      expect(confusableLevel(p), ConfusableLevel.mastered);
    });

    test('stability bands: fuzzy, familiar, mastered', () {
      ConfusableLevel at(double s, {List<PracticeAnswer> history = const []}) =>
          confusableLevel(
            _p(
              schedule: _schedule(s),
              correct: 1,
              lastResult: 'right',
              history: history,
            ),
          );
      expect(at(5, history: _recalled), ConfusableLevel.fuzzy);
      expect(at(10, history: _recalled), ConfusableLevel.familiar);
      expect(at(25, history: _recalled), ConfusableLevel.mastered);
      // Stability alone is not enough: 25 days without a typed answer.
      expect(at(25), ConfusableLevel.familiar);
    });

    test('labels are the Chinese level names', () {
      expect(ConfusableLevel.values.map((l) => l.label), [
        '未学',
        '陌生',
        '模糊',
        '熟悉',
        '掌握',
      ]);
    });
  });

  group('manual override', () {
    test(
      'manual mastered and manual unfamiliar override the derived level',
      () {
        final fuzzy = _p(
          schedule: _schedule(5),
          correct: 1,
          lastResult: 'right',
        );
        expect(confusableLevel(fuzzy), ConfusableLevel.fuzzy);

        final mastered = fuzzy.withManualLevel('mastered', now: _now);
        expect(confusableLevel(mastered), ConfusableLevel.mastered);
        expect(mastered.mastered, isTrue);
        expect(mastered.manualAt, _now.toIso8601String());

        final unfamiliar = _p(
          schedule: _schedule(25),
          correct: 1,
          lastResult: 'right',
        ).withManualLevel('unfamiliar', now: _now);
        expect(confusableLevel(unfamiliar), ConfusableLevel.unfamiliar);
        expect(unfamiliar.mastered, isFalse);
      },
    );

    test('clearing the manual level returns to the derived level', () {
      final p = _p(
        schedule: _schedule(25),
        correct: 1,
        lastResult: 'right',
        history: _recalled,
      ).withManualLevel('unfamiliar', now: _now);
      final cleared = p.withManualLevel(null, now: _now);
      expect(cleared.manualLevel, isNull);
      expect(cleared.manualAt, isNull);
      expect(confusableLevel(cleared), ConfusableLevel.mastered);
    });
  });

  group('history and answers', () {
    test('history is capped at 20 after 25 answers, oldest dropped', () {
      final config = FsrsConfig(enableFuzzing: false);
      ConfusableProgress? p;
      for (var i = 0; i < 25; i++) {
        p = applyConfusableAnswer(
          _group,
          p,
          correct: i.isEven,
          elapsed: const Duration(seconds: 3),
          config: config,
          now: _now.add(Duration(minutes: i)),
          fuzz: false,
        );
      }
      expect(p!.history.length, kConfusableHistoryLength);
      expect(
        p.history.first.at,
        _now.add(const Duration(minutes: 5)).toIso8601String(),
      );
      expect(
        p.history.last.at,
        _now.add(const Duration(minutes: 24)).toIso8601String(),
      );
      expect(p.history.last.right, isTrue);
      expect(p.history.last.type, 'sentence');
      expect(p.history.last.ms, 3000);
      expect(
        p.lastReviewedAt,
        _now.add(const Duration(minutes: 24)).toIso8601String(),
      );
      expect(p.attempts, 25);
    });

    test('a meaning answer is recorded with its type', () {
      final p = applyConfusableAnswer(
        _group,
        null,
        correct: true,
        elapsed: const Duration(seconds: 1),
        config: FsrsConfig(enableFuzzing: false),
        now: _now,
        fuzz: false,
        quizType: ConfusableQuizType.meaning,
      );
      expect(p.history.single.type, 'meaning');
      expect(p.history.single.right, isTrue);
    });

    test('an old row without the new fields parses with defaults', () {
      final p = ConfusableProgress.fromJson({
        'groupId': 'g',
        'correct': 2,
        'wrong': 1,
        'lastResult': 'right',
        'starred': false,
        'introducedAt': '2026-12-01T00:00:00.000Z',
        'updatedAt': '2026-12-01T00:00:00.000Z',
        'schedule': null,
      });
      expect(p.history, isEmpty);
      expect(p.manualLevel, isNull);
      expect(p.lastReviewedAt, isNull);
      expect(p.manualAt, isNull);
      expect(p.correct, 2);
    });

    test('malformed history entries are skipped', () {
      final p = ConfusableProgress.fromJson({
        'groupId': 'g',
        'history': [
          'nope',
          42,
          {
            'at': '2026-12-07T12:00:00.000Z',
            'right': true,
            'type': 'meaning',
            'ms': 900,
          },
        ],
      });
      expect(p.history.length, 1);
      expect(p.history.single.type, 'meaning');
      expect(p.history.single.ms, 900);
    });

    test('sync payload round trip keeps history and manual fields', () {
      final answered = applyConfusableAnswer(
        _group,
        null,
        correct: false,
        elapsed: const Duration(seconds: 4),
        config: FsrsConfig(enableFuzzing: false),
        now: _now,
        fuzz: false,
        quizType: ConfusableQuizType.meaning,
      );
      final original = answered.withManualLevel('unfamiliar', now: _now);
      final decoded = ConfusableProgress.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.history.length, 1);
      expect(decoded.history.single.right, isFalse);
      expect(decoded.history.single.type, 'meaning');
      expect(decoded.history.single.at, original.history.single.at);
      expect(decoded.lastReviewedAt, original.lastReviewedAt);
      expect(decoded.manualLevel, 'unfamiliar');
      expect(decoded.manualAt, original.manualAt);
      expect(decoded.schedule!.stability, original.schedule!.stability);
    });
  });
}
