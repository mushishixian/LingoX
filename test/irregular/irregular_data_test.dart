// 不规则动词 data: the bundled set (assets/irregular/irregular_verbs.json)
// parses without drops, every quiz answer is an accepted form of its verb,
// every sentence has one blank, and the choice distractors never include a
// right spelling.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/irregular/irregular_question.dart';

const _assetPath = 'assets/irregular/irregular_verbs.json';

void main() {
  final raw = File(_assetPath).readAsStringSync();
  final rawItems = (jsonDecode(raw) as Map)['items'] as List;
  final verbs = parseIrregularSetLenient(raw);

  test('the bundled set parses every verb (no drops) in a sensible range', () {
    expect(verbs, hasLength(rawItems.length));
    expect(verbs.length, inInclusiveRange(150, 220));
    expect(verbs.first.id, 'be', reason: 'CEFR A1 and the most frequent first');
  });

  test('ids are unique and every pattern and form is valid', () {
    expect(verbs.map((v) => v.id).toSet(), hasLength(verbs.length));
    for (final v in verbs) {
      expect(kIrregularPatterns, contains(v.pattern), reason: v.id);
      expect(v.pastForms, isNotEmpty, reason: v.id);
      expect(v.participleForms, isNotEmpty, reason: v.id);
      expect(v.meaningZh, isNotEmpty, reason: v.id);
    }
    expect(
      verbs.map((v) => v.pattern).toSet(),
      containsAll(['AAA', 'ABB', 'ABA', 'ABC']),
    );
  });

  test('the known verbs carry the right forms and variants', () {
    final byId = {for (final v in verbs) v.id: v};
    expect(byId['go']!.pastForms, ['went']);
    expect(byId['go']!.participleForms, ['gone']);
    expect(byId['go']!.pattern, 'ABC');
    expect(byId['come']!.pattern, 'ABA');
    expect(byId['cut']!.pattern, 'AAA');
    expect(byId['buy']!.pattern, 'ABB');
    expect(byId['beat']!.pattern, 'AAB');
    expect(byId['learn']!.pastForms, containsAll(['learned', 'learnt']));
    expect(byId['get']!.participleForms, containsAll(['got', 'gotten']));
  });

  test('every quiz has one blank and its answer is an accepted form', () {
    var quizzes = 0;
    for (final v in verbs) {
      for (final q in v.quizzes) {
        quizzes++;
        expect(
          RegExp('___').allMatches(q.sentence),
          hasLength(1),
          reason: '${v.id}: ${q.sentence}',
        );
        expect(q.accepted, contains(normalizeAnswer(q.answer)), reason: v.id);
        final forms = {
          for (final f in v.formsOf(q.form)) normalizeAnswer(f),
        };
        expect(
          forms.containsAll(q.accepted),
          isTrue,
          reason: '${v.id}: accepted ${q.accepted} is not a ${q.form} form',
        );
      }
    }
    expect(quizzes, greaterThan(100));
  });

  test('every example has an English sentence and a Chinese translation', () {
    for (final v in verbs) {
      for (final e in v.examples) {
        expect(e.en, isNotEmpty, reason: v.id);
        expect(e.zh, isNotEmpty, reason: v.id);
      }
    }
  });

  test('a choice question has four distinct options and no other right form',
      () {
    for (final v in verbs) {
      for (final n in [0, 1]) {
        final q = irregularQuestionFor(v, n, null, verbs);
        expect(q, isA<IrregularChoiceQuestion>(), reason: v.id);
        final options = q.options;
        expect(options, hasLength(4), reason: '${v.id} n=$n');
        expect(options.first, q.answer, reason: v.id);
        expect(
          options.map(normalizeAnswer).toSet(),
          hasLength(4),
          reason: '${v.id} n=$n has duplicate options: $options',
        );
        final form = (q as IrregularChoiceQuestion).form;
        for (final wrong in options.skip(1)) {
          expect(
            v.accepts(form, wrong),
            isFalse,
            reason: '${v.id} n=$n: "$wrong" is a right ${form.name} form',
          );
        }
      }
    }
  });

  test('the pattern tip names the pattern and up to three verbs of it', () {
    final go = verbs.firstWhere((v) => v.id == 'go');
    final tip = patternTip(go, verbs);
    expect(tip, startsWith('ABC 型：'));
    expect(tip.split('：').last.split(', '), hasLength(3));
  });
}
