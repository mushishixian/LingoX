// Similar phrases (相似短语): the ranking tiers, the exclusions (same meaning,
// the target itself), placeholders and multi-particle phrases, the meaning
// distractors from the similar set, real-phrase particle options, and the
// speed on a 3,000-item catalog.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/phrases/phrase_question.dart';
import 'package:lingox/core/phrases/phrase_similar.dart';

PhraseItem _phrasal(
  String id,
  String phrase,
  String zh, {
  String level = 'B1',
  List<String> related = const [],
  List<PhraseQuiz> quizzes = const [],
}) => PhraseItem(
  id: id,
  phrase: phrase,
  kind: PhraseKind.phrasal,
  level: level,
  meaningZh: zh,
  related: related,
  quizzes: quizzes,
  source: 'phrasal_verbs',
);

PhraseItem _idiom(String id, String phrase, String zh, {String level = 'B1'}) =>
    PhraseItem(
      id: id,
      phrase: phrase,
      kind: PhraseKind.phrase,
      level: level,
      meaningZh: zh,
      source: 'oxford_phrases',
    );

final _lookAfter = _phrasal(
  'look-after',
  'look after',
  '照顾',
  related: ['look for'],
);
final _lookFor = _phrasal('look-for', 'look for', '寻找', level: 'A2');
final _lookUp = _phrasal('look-up', 'look up', '查找', level: 'A1');
final _giveUp = _phrasal('give-up', 'give up', '放弃');
final _takeAfter = _phrasal('take-after', 'take after', '相像', level: 'C1');
final _takeUp = _phrasal('take-up', 'take up', '开始');
final _lookAfterSb = _phrasal('look-after-sb', 'look after sb', '照顾');
final _ranking = [
  _lookAfter,
  _lookFor,
  _lookUp,
  _giveUp,
  _takeAfter,
  _takeUp,
  _lookAfterSb,
];

List<String> _phrases(List<PhraseItem> items) => [
  for (final i in items) i.phrase,
];

void main() {
  group('phraseParts', () {
    test('the first word is the verb, the rest the particle', () {
      final p = phraseParts('look after');
      expect(p.verb, 'look');
      expect(p.particle, 'after');
    });

    test('multi-particle phrases keep all particles', () {
      final p = phraseParts('get on with');
      expect(p.verb, 'get');
      expect(p.particle, 'on with');
    });

    test('placeholders are dropped', () {
      expect(phraseParts('agree with sb').particle, 'with');
      expect(phraseParts('give sb sth').particle, '');
      expect(phraseParts('make sth up').particle, 'up');
      expect(phraseParts('take sb/sth in').particle, 'in');
      expect(phraseParts("pull one's socks up").particle, 'socks up');
      expect(phraseParts('pull oneself together').particle, 'together');
    });
  });

  group('similarPhrases', () {
    test('related, then same verb, then same particle, then same level', () {
      expect(_phrases(similarPhrases(_lookAfter, _ranking)), [
        'look for', // related
        'look up', // same verb, other particle
        'take after', // same particle, other verb
        'give up', // same level (B1, phrasal)
        'take up', // same level (B1, phrasal)
      ]);
    });

    test('the target and same-text phrases are never listed', () {
      final out = _phrases(similarPhrases(_lookAfter, _ranking));
      expect(out, isNot(contains('look after')));
      expect(out, isNot(contains('look after sb')));
    });

    test('a phrase with the same meaning is excluded', () {
      // 照顾 is the target's meaning: "look after sb" would also be right.
      final out = _phrases(similarPhrases(_lookAfter, _ranking));
      expect(out, isNot(contains('look after sb')));
    });

    test(
      'a meaning whose keywords are all in the target meaning is excluded',
      () {
        final target = _phrasal('stop-on', 'stop on', '停止，放弃');
        final same = _phrasal('quit-off', 'quit off', '放弃，停止');
        final near = _phrasal('bail-out', 'bail out', '退出，放弃');
        final out = _phrases(similarPhrases(target, [target, same, near]));
        expect(out, ['bail out']);
      },
    );

    test('a single shared keyword is a near-synonym and is kept', () {
      final out = _phrases(
        similarPhrases(_giveUp, [
          _giveUp,
          _phrasal('quit-on', 'quit on', '退出，放弃', level: 'C1'),
        ]),
      );
      expect(out, ['quit on']);
    });

    test(
      'a placeholder phrase links to the same verb with another particle',
      () {
        final agreeWith = _phrasal('agree-with', 'agree with sb', '同意');
        final agreeTo = _phrasal(
          'agree-to',
          'agree to sth',
          '赞同，支持',
          level: 'C1',
        );
        final out = _phrases(similarPhrases(agreeWith, [agreeWith, agreeTo]));
        expect(out, ['agree to sth']);
      },
    );

    test('idioms link by their main content word', () {
      final inCharge = _idiom('in-charge-of', 'in charge of', '负责');
      final takeCharge = _idiom(
        'take-charge',
        'take charge',
        '主管',
        level: 'C1',
      );
      final out = similarPhrases(inCharge, [inCharge, takeCharge]);
      expect(_phrases(out), ['take charge']);
    });

    test('a meaning keyword links near-synonyms', () {
      final out = _phrases(
        similarPhrases(_giveUp, [
          _giveUp,
          _phrasal('quit-on', 'quit on', '退出，放弃', level: 'C1'),
          _phrasal('nothing', 'nothing', '无关', level: 'C1'),
        ]),
      );
      expect(out, contains('quit on'));
      expect(out, isNot(contains('nothing')));
    });
  });

  group('phraseDistractors', () {
    test('meaning distractors come from the similar phrases', () {
      final catalog = [
        _lookAfter,
        _lookFor,
        _lookUp,
        _phrasal('look-into', 'look into', '调查', level: 'B2'),
        _idiom('big-cat', 'big cat', '大猫', level: 'B2'),
        _idiom('zebra', 'zebra crossing', '斑马线', level: 'B2'),
      ];
      for (var seed = 1; seed <= 20; seed++) {
        final out = phraseDistractors(_lookAfter, catalog, seed: seed);
        expect(out, hasLength(kPhraseMeaningDistractors));
        for (final phrase in out) {
          expect(phrase, startsWith('look '), reason: 'seed $seed');
        }
      }
    });

    test('the same seed gives the same distractors', () {
      final a = phraseDistractors(_lookAfter, _ranking, seed: 7);
      final b = phraseDistractors(_lookAfter, _ranking, seed: 7);
      expect(a, b);
    });
  });

  group('3,000-item catalog', () {
    const cjk = [
      '放弃',
      '照顾',
      '寻找',
      '查找',
      '开始',
      '停止',
      '退出',
      '负责',
      '同意',
      '进入',
      '离开',
      '出现',
      '继续',
      '返回',
      '解决',
      '检查',
      '准备',
      '取消',
      '增加',
      '减少',
      '接受',
      '拒绝',
      '完成',
      '保持',
      '联系',
      '邀请',
      '讨论',
      '注意',
      '发现',
      '选择',
    ];
    final catalog = <PhraseItem>[];
    for (var i = 0; i < 3000; i++) {
      final verb = 'verb${i % 300}';
      final particle = ['up', 'out', 'in', 'off', 'on', 'away'][i % 6];
      final zh = '${cjk[i % cjk.length]}，${cjk[(i * 7) % cjk.length]}';
      if (i % 3 == 0) {
        catalog.add(
          PhraseItem(
            id: 'p$i',
            phrase: '$verb $particle',
            kind: PhraseKind.phrasal,
            level: ['A1', 'A2', 'B1', 'B2', 'C1'][i % 5],
            meaningZh: zh,
            source: 'phrasal_verbs',
          ),
        );
      } else {
        catalog.add(
          PhraseItem(
            id: 'o$i',
            phrase: 'idiom ${cjk[i % cjk.length]} $i',
            kind: PhraseKind.phrase,
            level: ['A1', 'A2', 'B1', 'B2', 'C1'][i % 5],
            meaningZh: zh,
            source: 'oxford_phrases',
          ),
        );
      }
    }

    test('the index builds once and each question is quick', () {
      final build = Stopwatch()..start();
      PhraseSimilarIndex.of(catalog);
      build.stop();
      expect(build.elapsedMilliseconds, lessThan(500));

      var worst = 0;
      for (var n = 0; n < 300; n++) {
        final target = catalog[(n * 37) % catalog.length];
        final watch = Stopwatch()..start();
        final out = phraseDistractors(target, catalog, seed: n);
        watch.stop();
        worst = watch.elapsedMilliseconds > worst
            ? watch.elapsedMilliseconds
            : worst;
        expect(out, hasLength(kPhraseMeaningDistractors));
        expect(out, isNot(contains(target.phrase)));
      }
      expect(worst, lessThan(50));
    });
  });
}
