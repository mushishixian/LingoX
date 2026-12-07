// The 详情 section: rows come from the card, empty rows are hidden, the
// dates are local yyyy-MM-dd HH:mm, and the Anki row only shows with Anki on.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/card_familiarity.dart';
import 'package:lingox/features/cards/card_details.dart';

CardSchedule _schedule({double? stability, double? difficulty}) => CardSchedule(
  state: CardSrsState.review,
  step: null,
  stability: stability,
  difficulty: difficulty,
  due: DateTime(2026, 2, 1, 9, 30),
  lastReview: DateTime(2026, 1, 28, 8, 5),
  reps: 4,
  lapses: 1,
);

StudyCard _card({CardSchedule? srs}) => StudyCard(
  id: 1,
  source: 'capture',
  sourceLabel: '划词翻译',
  category: WritingIssueCategory.vocabulary,
  front: 'give up',
  back: 'to stop',
  createdAt: '2026-01-02T03:04:00Z',
  updatedAt: '2026-01-03T05:06:00Z',
  tags: const ['LingoX', 'phrasal'],
  srs: srs,
  originApp: 'Microsoft Edge',
  originTitle: 'Example page',
  originContext: 'They never gave up.',
  originUrl: 'https://example.com/a',
);

String? _value(List<CardDetailRow> rows, String label) {
  for (final r in rows) {
    if (r.label == label) return r.value;
  }
  return null;
}

void main() {
  test('dates format as local yyyy-MM-dd HH:mm', () {
    expect(formatCardDetailDateTime(DateTime(2026, 1, 2, 3, 4)), '2026-01-02 03:04');
    expect(formatCardDetailTime(''), '');
    expect(formatCardDetailTime('not a date'), '');
  });

  test('a fully filled card shows the origin, context and review rows', () {
    final rows = cardDetailRows(
      _card(srs: _schedule(stability: 12.345, difficulty: 6.5)),
      ankiOn: true,
    );
    expect(_value(rows, '类型'), '短语');
    expect(_value(rows, '来源'), '划词翻译');
    expect(_value(rows, '来自'), 'Microsoft Edge — Example page');
    expect(_value(rows, '网址'), 'https://example.com/a');
    expect(_value(rows, '原句'), 'They never gave up.');
    expect(_value(rows, '复习次数'), '4');
    expect(_value(rows, '遗忘次数'), '1');
    expect(_value(rows, '稳定性'), '12.3 天');
    expect(_value(rows, '难度'), '6.5 / 10');
    expect(_value(rows, '熟悉度'), cardFamiliarity(_card(srs: _schedule())).labelZh);
    expect(_value(rows, '标签'), 'LingoX · phrasal');
    expect(_value(rows, 'Anki 状态'), '未同步');
  });

  test('empty rows are hidden and a new card has no review rows', () {
    final card = StudyCard(
      id: 2,
      source: 'manual',
      sourceLabel: '手动创建',
      category: WritingIssueCategory.vocabulary,
      front: 'abandon',
      back: 'to leave',
      createdAt: '2026-01-02T03:04:00Z',
      updatedAt: '2026-01-02T03:04:00Z',
    );
    final rows = cardDetailRows(card, ankiOn: false);
    final labels = rows.map((r) => r.label).toList();
    expect(labels, containsAll(['类型', '来源', '创建时间', '修改时间', '熟悉度']));
    expect(labels, isNot(contains('来自')));
    expect(labels, isNot(contains('网址')));
    expect(labels, isNot(contains('原句')));
    expect(labels, isNot(contains('标签')));
    expect(labels, isNot(contains('复习次数')));
    expect(labels, isNot(contains('Anki 状态')));
    expect(rows.every((r) => r.value.trim().isNotEmpty), isTrue);
  });

  test('the URL row is a link; the Anki row follows the Anki setting', () {
    final rows = cardDetailRows(_card(), ankiOn: false);
    expect(rows.firstWhere((r) => r.label == '网址').link, isTrue);
    expect(rows.any((r) => r.label == 'Anki 状态'), isFalse);
  });
}
