import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/features/practice/maimemo/maimemo_session.dart';

MaiMemoWordEntry _w(String spelling, [String? response]) =>
    MaiMemoWordEntry(spelling: spelling, response: response);

/// A today-queue word 墨墨 has not finished yet.
MaiMemoWordEntry _due(String spelling, [String? response]) =>
    MaiMemoWordEntry(spelling: spelling, response: response, isFinished: false);

List<String> _spellings(MaiMemoReviewSession s) {
  final out = <String>[];
  while (true) {
    final cur = s.current;
    if (cur == null) break;
    out.add(cur.spelling);
    s.rate(MaiMemoRating.familiar);
  }
  return out;
}

void main() {
  group('MaiMemoReviewSession', () {
    test('groups forget before vague before familiar, shuffled within', () {
      final session = MaiMemoReviewSession([
        _w('familiar1', 'FAMILIAR'),
        _w('forget1', 'FORGET'),
        _w('vague1', 'VAGUE'),
        _w('forget2', 'FORGET'),
        _w('unknown1'),
        _w('well1', 'WELL_FAMILIAR'),
      ], random: Random(7));

      final order = _spellings(session);
      expect(order.sublist(0, 2).toSet(), {'forget1', 'forget2'});
      expect(order[2], 'vague1');
      expect(order[3], 'familiar1');
      expect(order[4], 'well1');
      expect(order[5], 'unknown1');
      expect(session.isFinished, isTrue);
      expect(session.completedDistinct, 6);
    });

    test('today unfinished words come before finished weak words', () {
      final session = MaiMemoReviewSession([
        _w('familiar1', 'FAMILIAR'),
        _w('forget1', 'FORGET'),
        _due('due1'),
        _due('due2', 'FORGET'),
      ], random: Random(7));

      final order = _spellings(session);
      expect(order.sublist(0, 2).toSet(), {'due1', 'due2'});
      expect(order[2], 'forget1');
      expect(order[3], 'familiar1');
    });

    test('familiar rating leaves the round immediately', () {
      final session = MaiMemoReviewSession([_w('a'), _w('b')]);
      final first = session.current!;
      session.rate(MaiMemoRating.familiar);
      expect(session.current!.spelling, isNot(first.spelling));
      expect(session.ratingOfEntry(first), MaiMemoRating.familiar);
      expect(session.countOf(MaiMemoRating.familiar), 1);
    });

    test('forgotten word reappears after 3 other cards', () {
      final session = MaiMemoReviewSession([
        for (var i = 0; i < 5; i++) _w('w$i'),
      ], random: Random(3));
      final first = session.current!;
      session.rate(MaiMemoRating.forget);
      expect(session.current!.spelling, isNot(first.spelling));
      expect(session.ratingOfEntry(first), MaiMemoRating.forget);
      expect(session.completedDistinct, 0);
      // Walk the queue with familiar ratings until the word returns.
      var seen = 0;
      while (session.current != null && seen < 10) {
        final cur = session.current!.spelling;
        if (cur == first.spelling) break;
        seen++;
        session.rate(MaiMemoRating.familiar);
      }
      expect(session.current!.spelling, first.spelling);
      expect(seen, 3, reason: 'three other cards in between');
      expect(session.repeatsOfCurrent, 1);
    });

    test('vague word requeues once after 5 cards, then finishes', () {
      final session = MaiMemoReviewSession([_w('only')]);
      session.rate(MaiMemoRating.vague);
      expect(session.current?.spelling, 'only');
      session.rate(MaiMemoRating.vague);
      expect(session.isFinished, isTrue);
      expect(session.countOf(MaiMemoRating.vague), 1);
      expect(session.completedDistinct, 1);
    });

    test('forgotten word repeats at most twice more, then finishes', () {
      final session = MaiMemoReviewSession([_w('only')]);
      session.rate(MaiMemoRating.forget);
      expect(session.current?.spelling, 'only');
      session.rate(MaiMemoRating.forget);
      expect(session.current?.spelling, 'only');
      session.rate(MaiMemoRating.forget);
      expect(session.isFinished, isTrue);
      expect(session.countOf(MaiMemoRating.forget), 1);
    });

    test('latest rating wins counts, but ever-weak survives for retry', () {
      final session = MaiMemoReviewSession([_w('a'), _w('b')]);
      final a = session.current!.spelling;
      session.rate(MaiMemoRating.forget); // a requeues behind b, then rated
      session.rate(MaiMemoRating.familiar); // b
      expect(session.current!.spelling, a);
      session.rate(MaiMemoRating.familiar); // a now familiar
      expect(session.countOf(MaiMemoRating.forget), 0);
      expect(session.countOf(MaiMemoRating.familiar), 2);
      expect(session.weakWordsFrom([_w('a'), _w('b')]), isEmpty);
      // a was forgotten first — passing minutes later in the same round
      // does not erase that it was struggled with.
      expect(session.everWeakCount, 1);
      expect(
        session.everWeakWordsFrom([_w('a'), _w('b')]).map((w) => w.spelling),
        [a],
      );
    });

    test('empty session is finished and rating is a no-op', () {
      final session = MaiMemoReviewSession(const []);
      expect(session.current, isNull);
      expect(session.isFinished, isTrue);
      session.rate(MaiMemoRating.forget);
      expect(session.total, 0);
    });

    test('rating codes round-trip the MaiMemo responses', () {
      for (final rating in MaiMemoRating.values) {
        expect(MaiMemoRating.fromResponseCode(rating.responseCode), rating);
      }
      expect(
        MaiMemoRating.fromResponseCode('CANCEL_WELL_FAMILIAR'),
        MaiMemoRating.wellFamiliar,
      );
      expect(MaiMemoRating.fromResponseCode('GOOD'), isNull);
      expect(MaiMemoRating.fromResponseCode(null), isNull);
    });

    test('undo after familiar rating restores word and counts', () {
      final session = MaiMemoReviewSession([_w('a'), _w('b')]);
      expect(session.canUndo, isFalse);
      final first = session.current!;
      session.rate(MaiMemoRating.familiar);
      expect(session.canUndo, isTrue);
      expect(session.completedDistinct, 1);
      expect(session.current!.spelling, isNot(first.spelling));

      final restored = session.undo();
      expect(restored?.spelling, first.spelling);
      expect(session.current?.spelling, first.spelling);
      expect(session.completedDistinct, 0);
      expect(session.ratingOfEntry(first), isNull);
      expect(session.canUndo, isFalse);
    });

    test('undo after weak rating removes requeued duplicate and repeats', () {
      final session = MaiMemoReviewSession([
        for (var i = 0; i < 5; i++) _w('w$i'),
      ], random: Random(3));
      final first = session.current!;
      session.rate(MaiMemoRating.forget);
      expect(session.remainingExposures, 5);
      expect(session.everWeakCount, 1);

      final restored = session.undo();
      expect(restored?.spelling, first.spelling);
      expect(session.current?.spelling, first.spelling);
      expect(session.remainingExposures, 5);
      expect(session.repeatsOfCurrent, 0);
      expect(session.everWeakCount, 0);
      expect(session.ratingOfEntry(first), isNull);
    });

    test('undo from finished session reopens the round at the last word', () {
      final session = MaiMemoReviewSession([_w('only')]);
      session.rate(MaiMemoRating.familiar);
      expect(session.isFinished, isTrue);
      expect(session.canUndo, isTrue);

      final restored = session.undo();
      expect(restored?.spelling, 'only');
      expect(session.isFinished, isFalse);
      expect(session.current?.spelling, 'only');
      expect(session.completedDistinct, 0);
    });
  });
}
