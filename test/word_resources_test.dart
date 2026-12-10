// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/dictionary/word_resources.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/ui/components.dart';

const _group = ConfusableGroup(
  id: 'affect-effect',
  words: [
    ConfusableWord(
      word: 'affect',
      pos: 'v.',
      meaningZh: '影响',
      example: 'The weather affects my mood.',
      exampleZh: '天气影响我的心情。',
    ),
    ConfusableWord(
      word: 'effect',
      pos: 'n.',
      meaningZh: '结果，效果',
      example: 'The effect was immediate.',
      exampleZh: '效果立刻显现。',
    ),
  ],
  note: ['affect 是动词，effect 是名词'],
  tip: 'Affect = Action',
  quizzes: [],
);

const _giveUp = PhraseItem(
  id: 'give-up',
  phrase: 'give up',
  kind: PhraseKind.phrasal,
  meaningZh: '放弃',
  examples: [PhraseExample(en: 'Never give up.', zh: '永不放弃。')],
  source: 'phrasal_verbs',
);

const _go = IrregularVerb(
  id: 'go',
  base: 'go',
  pastForms: ['went'],
  participleForms: ['gone'],
  meaningZh: '去',
  pattern: 'ABC',
  examples: [
    IrregularExample(
      en: 'Yesterday I went home.',
      zh: '昨天我回家了。',
      form: IrregularForm.past,
    ),
  ],
);

WordResourcesIndex _index() => WordResourcesIndex.build(
  confusableGroups: const [_group],
  phrases: const [_giveUp],
  verbs: const [_go],
);

void main() {
  group('WordResourcesIndex.build', () {
    test('indexes confusable groups, phrases and irregular verbs by word', () {
      final index = _index();

      final affect = index.forWord('Affect');
      expect(affect.confusableGroups, hasLength(1));
      expect(affect.confusableGroups.single.others, ['effect']);
      expect(affect.confusableGroups.single.tip, 'Affect = Action');
      expect(affect.confusableGroups.single.meaningZh, '影响');

      final give = index.forWord('give');
      expect(give.phrases.map((p) => p.phrase), contains('give up'));
      expect(index.forWord('give up').phrases, hasLength(1));

      final go = index.forWord('go');
      expect(go.irregular?.pastForms, ['went']);
      expect(go.irregular?.participleForms, ['gone']);
      expect(go.irregular?.examples.single.formLabel, '过去式');

      expect(index.forWord('unknown').isEmpty, isTrue);
      expect(const DictWordResources().isEmpty, isTrue);
    });
  });

  group('OfflineDictionary resources', () {
    final dict = OfflineDictionary.fromStrings(
      'give\tgive\tgiv\tvt. 给\t\t\t0\t0\t100\n'
          'go\tgo\tgou\tvi. 去\t\ti:going/p:went/d:gone/3:goes\t5\t1\t35\n',
      'went\tgo\tp\n',
      resources: _index(),
    );

    test('direct lookup carries phrases and irregular info', () {
      expect(
        dict.lookup('give')!.entry.resources.phrases.map((p) => p.phrase),
        contains('give up'),
      );
      expect(dict.lookup('go')!.entry.resources.irregular?.pastForms, ['went']);
    });

    test('inflected lookup attaches resources to the lemma entry', () {
      final went = dict.lookup('went')!;
      expect(went.entry.word, 'go');
      expect(went.inflectionNote, isNotNull);
      expect(went.entry.resources.irregular?.participleForms, ['gone']);
    });
  });

  group('word card back', () {
    DictLookup lookupFor(String word, DictWordResources resources) =>
        DictLookup(
          query: word,
          entry: DictEntry(
            word: word,
            phonetic: '',
            senses: const [DictSense(pos: '', meaning: '义项')],
            tags: const [],
            collins: 0,
            oxford3000: false,
            rank: 0,
            forms: const {},
            resources: resources,
          ),
        );

    test('includes the confusable tip and irregular forms', () {
      final index = _index();
      final affectBack = buildWordCardDraft(
        front: 'affect',
        dict: lookupFor('affect', index.forWord('affect')),
        source: 'manual',
        sourceLabel: '词典',
      ).back;
      expect(affectBack, contains('易混辨析（affect / effect）：Affect = Action'));

      final goBack = buildWordCardDraft(
        front: 'go',
        dict: lookupFor('go', index.forWord('go')),
        source: 'manual',
        sourceLabel: '词典',
      ).back;
      expect(goBack, contains('过去式 went；过去分词 gone'));

      final giveUpBack = buildWordCardDraft(
        front: 'give up',
        dict: lookupFor('give up', index.forWord('give up')),
        source: 'manual',
        sourceLabel: '词典',
      ).back;
      expect(giveUpBack, contains('短语义：give up = 放弃'));
    });
  });

  testWidgets('DictEntryView shows confusable, phrase and irregular sections', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final index = _index();
    final lookup = DictLookup(
      query: 'go',
      entry: DictEntry(
        word: 'go',
        phonetic: 'gou',
        senses: const [DictSense(pos: 'vi.', meaning: '去')],
        tags: const [],
        collins: 0,
        oxford3000: false,
        rank: 0,
        forms: const {},
        resources: DictWordResources(
          confusableGroups: index.forWord('affect').confusableGroups,
          phrases: index.forWord('give').phrases,
          irregular: index.forWord('go').irregular,
        ),
      ),
    );

    await tester.pumpWidget(
      Localizations(
        locale: const Locale('zh'),
        delegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => MediaQuery(
                  data: const MediaQueryData(size: Size(400, 1600)),
                  child: FTheme(
                    data: buildLingoTheme(
                      const AppSettings(),
                      Brightness.light,
                      touch: false,
                    ),
                    child: LxScope(
                      glass: false,
                      compact: false,
                      accent: 'indigo',
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: DictEntryView(lookup),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('易混词'), findsOneWidget);
    expect(find.text('affect / effect'), findsOneWidget);
    expect(find.textContaining('Affect = Action'), findsOneWidget);
    expect(find.text('短语'), findsOneWidget);
    expect(find.textContaining('give up'), findsWidgets);
    expect(find.text('不规则动词'), findsOneWidget);
    expect(find.textContaining('过去式 went'), findsOneWidget);
    expect(find.textContaining('Yesterday I went home.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
