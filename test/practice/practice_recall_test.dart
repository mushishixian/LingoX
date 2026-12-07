// Recall: answering by typing counts for more than recognising the answer.
// Mastered (掌握) needs a right typed (input) answer among the last
// kPracticeRecallWindow answers. Choice and true/false answers do not count,
// nor do answers recorded without a kind.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/practice/practice_progress.dart';

import 'practice_test_support.dart';

/// Stability 30 days: the stability rule alone gives mastered.
const _stable = 30.0;

PracticeAnswer _answer(String? kind, {bool right = true}) => PracticeAnswer(
  at: '2026-12-07T10:00:00.000Z',
  right: right,
  type: 'meaning',
  ms: 1000,
  kind: kind,
);

/// A stable item whose history is [history], oldest first.
PracticeProgress _withHistory(List<PracticeAnswer> history) {
  final right = history.where((a) => a.right).length;
  return practiceProgressAt('a', stability: _stable, correct: right).copyWith(
    history: history,
  );
}

void main() {
  group('PracticeAnswer JSON', () {
    test('writes the kind when it is set and reads it back', () {
      final json = _answer('input').toJson();
      expect(json['kind'], 'input');
      expect(PracticeAnswer.fromJson(json).kind, 'input');
    });

    test('writes no kind key when it is null', () {
      final json = _answer(null).toJson();
      expect(json.containsKey('kind'), isFalse);
      expect(PracticeAnswer.fromJson(json).kind, isNull);
    });

    test('old history JSON without a kind parses with kind null', () {
      final progress = PracticeProgress.fromJson({
        'itemId': 'a',
        'history': [
          {'at': '2026-12-07T10:00:00.000Z', 'right': true, 'type': 'meaning', 'ms': 900},
        ],
      });
      expect(progress.history.single.kind, isNull);
      expect(progress.history.single.ms, 900);
    });
  });

  group('mastered needs recall', () {
    test('high stability with only choice answers is familiar', () {
      final p = _withHistory([for (var i = 0; i < 5; i++) _answer('choice')]);
      expect(familiarityDerivedLevel(p), FamiliarityLevel.familiar);
      expect(familiarityLevel(p), FamiliarityLevel.familiar);
    });

    test('choice and true/false answers together are still familiar', () {
      final p = _withHistory([
        for (var i = 0; i < 5; i++) _answer(i.isEven ? 'choice' : 'trueFalse'),
      ]);
      expect(familiarityLevel(p), FamiliarityLevel.familiar);
    });

    test('one right input answer among the last 5 is mastered', () {
      final last = _withHistory([
        for (var i = 0; i < 4; i++) _answer('choice'),
        _answer('input'),
      ]);
      expect(familiarityLevel(last), FamiliarityLevel.mastered);

      final first = _withHistory([
        _answer('input'),
        for (var i = 0; i < 4; i++) _answer('choice'),
      ]);
      expect(familiarityLevel(first), FamiliarityLevel.mastered);
    });

    test('a right input answer older than the last 5 is familiar', () {
      final p = _withHistory([
        _answer('input'),
        for (var i = 0; i < 5; i++) _answer('choice'),
      ]);
      expect(familiarityLevel(p), FamiliarityLevel.familiar);
    });

    test('a wrong input answer does not count as recall', () {
      final p = _withHistory([
        _answer('input', right: false),
        for (var i = 0; i < 4; i++) _answer('choice'),
      ]);
      expect(familiarityLevel(p), FamiliarityLevel.familiar);
    });

    test('a right answer with no kind (old history) does not count', () {
      final p = _withHistory([for (var i = 0; i < 5; i++) _answer(null)]);
      expect(familiarityLevel(p), FamiliarityLevel.familiar);
    });

    test('a manual mastered override is mastered without recall', () {
      final base = _withHistory([for (var i = 0; i < 5; i++) _answer('choice')]);
      final marked = base.withManualLevel(
        'mastered',
        now: DateTime.utc(2026, 12, 7, 10),
      );
      expect(familiarityLevel(marked), FamiliarityLevel.mastered);
      expect(marked.mastered, isTrue);
      expect(familiarityDerivedLevel(marked), FamiliarityLevel.familiar);
    });

    test('stability below the mastered band stays familiar or fuzzy', () {
      final p = practiceProgressAt('a', stability: 10, correct: 1).copyWith(
        history: [_answer('input')],
      );
      expect(familiarityLevel(p), FamiliarityLevel.familiar);
    });
  });
}
