// The truth of a true/false statement: a stable hash of the item id and
// the attempt number (see practiceStatementIsTrue), so a session is not
// almost all true statements.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/practice/practice_question.dart';

void main() {
  test('the same (id, n) always gives the same result', () {
    for (final id in ['item-0', 'blank', 'give-up']) {
      for (var n = 0; n < 8; n++) {
        final first = practiceStatementIsTrue(id, n);
        for (var i = 0; i < 5; i++) {
          expect(practiceStatementIsTrue(id, n), first, reason: '$id n=$n');
        }
      }
    }
  });

  test('at n=1, 40 items give both truths, each at least 10 times', () {
    var trues = 0;
    var falses = 0;
    for (var i = 0; i < 40; i++) {
      if (practiceStatementIsTrue('item-$i', 1)) {
        trues++;
      } else {
        falses++;
      }
    }
    expect(trues, greaterThanOrEqualTo(10));
    expect(falses, greaterThanOrEqualTo(10));
  });

  test('one item gives both truths over attempts 0..15', () {
    final truths = {
      for (var n = 0; n < 16; n++) practiceStatementIsTrue('item-0', n),
    };
    expect(truths, {true, false});
  });
}
