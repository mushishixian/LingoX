import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/features/cards/maimemo_mistakes.dart';

MaiMemoTodayItem _item(
  String spelling,
  int order, {
  String? firstResponse,
}) => MaiMemoTodayItem(
  vocId: 'v-$spelling',
  spelling: spelling,
  order: order,
  isNew: false,
  isFinished: true,
  firstResponse: firstResponse,
);

const String _entriesFixture =
    'abandon\tabandon\tə\'bændən\tvt. 放弃, 抛弃\\nn. 放任\tgk cet4 ky\t'
    'd:abandoned/p:abandoned/i:abandoning/3:abandons\t1\t1\t2057\n';

void main() {
  group('maimemoMistakes', () {
    test('FORGET first then VAGUE, each by order, deduped by spelling', () {
      final result = maimemoMistakes([
        _item('vague2', 2, firstResponse: 'VAGUE'),
        _item('forget2', 5, firstResponse: 'FORGET'),
        _item('known', 1, firstResponse: 'FAMILIAR'),
        _item('forget1', 3, firstResponse: 'FORGET'),
        _item('vague1', 1, firstResponse: 'VAGUE'),
        _item('unanswered', 0),
        _item('wellknown', 4, firstResponse: 'WELL_FAMILIAR'),
        _item('Forget1', 0, firstResponse: 'FORGET'),
      ]);

      expect(result.map((e) => e.spelling), [
        'Forget1',
        'forget2',
        'vague1',
        'vague2',
      ]);
      expect(result.map((e) => e.firstResponse), [
        'FORGET',
        'FORGET',
        'VAGUE',
        'VAGUE',
      ]);
    });

    test('empty and no-mistake inputs return empty', () {
      expect(maimemoMistakes(const []), isEmpty);
      expect(
        maimemoMistakes([
          _item('able', 1, firstResponse: 'FAMILIAR'),
          _item('go', 2),
        ]),
        isEmpty,
      );
    });
  });

  group('maimemoResponseLabel', () {
    test('maps known responses and null otherwise', () {
      expect(maimemoResponseLabel('FORGET'), '忘记');
      expect(maimemoResponseLabel('VAGUE'), '模糊');
      expect(maimemoResponseLabel('FAMILIAR'), '认识');
      expect(maimemoResponseLabel('WELL_FAMILIAR'), '熟知');
      expect(maimemoResponseLabel('CANCEL_WELL_FAMILIAR'), '取消熟知');
      expect(maimemoResponseLabel(null), isNull);
      expect(maimemoResponseLabel(''), isNull);
      expect(maimemoResponseLabel('GOOD'), isNull);
      expect(maimemoResponseLabel('forget'), isNull);
    });
  });

  group('addMaiMemoMistakeCards', () {
    test(
      'adds known word with maimemo source and tag, skips duplicate, '
      'reports unknown',
      () async {
        final repo = LocalFallbackRepository.inMemory();
        await repo.init();
        final dict = OfflineDictionary.fromStrings(_entriesFixture, '');

        final first = await addMaiMemoMistakeCards(repo, dict, [
          'abandon',
          'xyzzyqq',
        ]);
        expect(first.added, 1);
        expect(first.skipped, 0);
        expect(first.notFound, ['xyzzyqq']);

        final cards = await repo.listStudyCards();
        expect(cards, hasLength(1));
        expect(cards.single.front, 'abandon');
        expect(cards.single.source, 'maimemo');
        expect(cards.single.sourceLabel, '墨墨错词');
        expect(cards.single.tags, [kMaiMemoMistakeTag]);
        expect(cards.single.tags, ['墨墨错词']);

        final second = await addMaiMemoMistakeCards(repo, dict, ['abandon']);
        expect(second.added, 0);
        expect(second.skipped, 1);
        expect(second.notFound, isEmpty);
        expect(await repo.listStudyCards(), hasLength(1));
      },
    );
  });
}
