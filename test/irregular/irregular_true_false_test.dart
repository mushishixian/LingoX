// 不规则动词 true/false questions: the statement names a form and is really
// right or wrong, the wrong form is one a learner writes, and the header is
// the base form with its meaning.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/irregular/irregular_question.dart';
import 'package:lingox/core/practice/practice_question.dart';

import '../practice/practice_test_support.dart';
import 'irregular_fixtures.dart';

final _statement = RegExp(r'^(\S+) 的(过去式|过去分词)是 (\S+)。$');

void main() {
  final verbs = fixtureVerbs();

  test('a learning verb gets true/false statements that are right or wrong', () {
    var trues = 0;
    var falses = 0;
    for (final verb in verbs) {
      for (var n = 0; n < 16; n++) {
        final q = irregularQuestionFor(
          verb,
          n,
          fuzzyProgress(verb.id),
          verbs,
        );
        if (q is! PracticeTrueFalseQuestion) continue;
        final m = _statement.firstMatch(q.statement);
        expect(m, isNotNull, reason: '${verb.id} n=$n: ${q.statement}');
        expect(m!.group(1), verb.base);
        final form = m.group(2) == '过去式'
            ? IrregularForm.past
            : IrregularForm.participle;
        final shown = m.group(3)!;
        final right = verb.accepts(form, shown);
        expect(right, q.isTrue, reason: '${verb.id} n=$n: ${q.statement}');
        if (q.isTrue) {
          trues++;
        } else {
          falses++;
          expect(verb.accepts(form, shown), isFalse);
        }
        expect(q.context, '${verb.base}（${verb.shortMeaning}）');
      }
    }
    expect(trues, greaterThan(0));
    expect(falses, greaterThan(0));
  });

  test('the wrong form is the regularised one or the other form', () {
    final go = verbs.firstWhere((v) => v.id == 'go');
    final wrongs = <String>{};
    for (var n = 0; n < 16; n++) {
      final q = irregularQuestionFor(go, n, fuzzyProgress('go'), verbs);
      if (q is! PracticeTrueFalseQuestion || q.isTrue) continue;
      wrongs.add(_statement.firstMatch(q.statement)!.group(3)!);
    }
    expect(wrongs, everyElement(anyOf('goed', 'went', 'gone')));
    expect(wrongs, isNotEmpty);
  });
}
