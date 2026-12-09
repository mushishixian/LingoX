// 卡片复习 scope: the session only takes the cards of one kind group, the
// daily limits count within that group, and the due count of each scope.

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/review_queue.dart';

/// Fronts are single pure English words so a stored `word` kind is a real
/// word card under the kind rule (see `card_kind.dart`).
const _fronts = ['alpha', 'bravo', 'charlie', 'delta', 'echo', 'foxtrot', 'golf'];

StudyCard _card(int id, String kind, {List<CardReviewLog> logs = const []}) =>
    StudyCard(
      id: id,
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: _fronts[id - 1],
      back: 'back',
      createdAt: '2026-01-0${id % 9 + 1}T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
      kind: kind,
      reviewLogs: logs,
    );

void main() {
  final now = DateTime.now();
  final cards = [
    _card(1, 'word'),
    _card(2, 'word'),
    _card(3, 'phrase'),
    _card(4, 'phrase'),
    _card(5, 'sentence'),
    _card(6, 'grammar'),
    _card(7, 'irregular'),
  ];

  test('reviewScopeOfKind groups grammar, confusable, irregular and other', () {
    expect(reviewScopeOfKind('word'), 'word');
    expect(reviewScopeOfKind('phrase'), 'phrase');
    expect(reviewScopeOfKind('sentence'), 'sentence');
    expect(reviewScopeOfKind('grammar'), 'other');
    expect(reviewScopeOfKind('confusable'), 'other');
    expect(reviewScopeOfKind('irregular'), 'other');
    expect(reviewScopeOfKind('other'), 'other');
  });

  test('scope keeps only its cards in the session', () {
    final settings = const AppSettings().copyWith(srsNewPerDay: 10);
    final word = ReviewQueue.build(cards, settings, now, scope: 'word');
    expect(word.order.map((c) => c.id).toSet(), {1, 2});

    final other = ReviewQueue.build(cards, settings, now, scope: 'other');
    expect(other.order.map((c) => c.id).toSet(), {6, 7});

    final all = ReviewQueue.build(cards, settings, now);
    expect(all.order, hasLength(7));
    expect(
      ReviewQueue.build(cards, settings, now, scope: 'all').order,
      hasLength(7),
    );
  });

  test('daily new limit applies within the scope', () {
    final settings = const AppSettings().copyWith(srsNewPerDay: 2);
    // Two phrases and two words: each scope gets its own budget of 2.
    expect(ReviewQueue.build(cards, settings, now, scope: 'phrase').remaining, 2);
    expect(ReviewQueue.build(cards, settings, now, scope: 'word').remaining, 2);
    expect(ReviewQueue.build(cards, settings, now, scope: 'all').remaining, 2);
  });

  test('answers today count only inside the scope', () {
    final settings = const AppSettings().copyWith(srsNewPerDay: 2);
    final answered = [
      _card(
        1,
        'word',
        logs: [
          CardReviewLog(
            id: 'log-1',
            rating: CardRating.good,
            stateBefore: CardSrsState.newCard,
            reviewedAt: now,
          ),
        ],
      ),
      _card(2, 'word'),
      _card(3, 'phrase'),
      _card(4, 'phrase'),
    ];
    // One word new card was done today: the word budget has 1 left.
    final word = ReviewQueue.build(answered, settings, now, scope: 'word');
    expect(word.newDoneToday, 1);
    expect(word.remaining, 1);
    // The phrase scope has not used its budget.
    expect(ReviewQueue.build(answered, settings, now, scope: 'phrase').remaining, 2);
  });

  test('reviewScopeDueCounts gives the session size of every scope', () {
    final settings = const AppSettings().copyWith(srsNewPerDay: 10);
    final counts = reviewScopeDueCounts(cards, settings, now);
    expect(counts, {
      'all': 7,
      'word': 2,
      'phrase': 2,
      'sentence': 1,
      'other': 2,
    });
  });

  test('scope labels and default setting', () {
    expect(reviewScopeLabel('all'), '全部');
    expect(reviewScopeLabel('word'), '单词');
    expect(reviewScopeLabel('phrase'), '短语');
    expect(reviewScopeLabel('sentence'), '句子');
    expect(reviewScopeLabel('other'), '其他');
    expect(const AppSettings().reviewScope, 'all');
  });

  test('reviewScope is device-local: kept out of the sync payload', () {
    final settings = const AppSettings().copyWith(reviewScope: 'phrase');
    expect(settings.toJson()['reviewScope'], 'phrase');
    expect(settings.toSyncJson().containsKey('reviewScope'), isFalse);
  });
}
