import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/review_queue.dart';
import 'package:lingox/core/storage/local_storage_io.dart';
import 'package:lingox/core/storage/local_store.dart';

Future<StudyCard> _addCard(LingoRepository repo, String front) =>
    repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: front,
      back: 'back of $front',
    );

CardReviewLog _log(
  CardRating r,
  int stateBefore,
  DateTime at, [
  String? id,
  String source = '',
]) => CardReviewLog(
  id: id ?? 'rl_${at.microsecondsSinceEpoch}_${r.name}',
  rating: r,
  stateBefore: stateBefore,
  reviewedAt: at,
  source: source,
);

StudyCard _card(
  int id, {
  CardSchedule? srs,
  String createdAt = '2026-01-01T00:00:00.000Z',
  List<CardReviewLog> logs = const [],
}) => StudyCard(
  id: id,
  source: 'manual',
  sourceLabel: '',
  category: WritingIssueCategory.other,
  front: 'q$id',
  back: 'a$id',
  createdAt: createdAt,
  updatedAt: createdAt,
  srs: srs,
  reviewLogs: logs,
);

CardSchedule _sched(int state, DateTime due) => CardSchedule(
  state: state,
  step: state == CardSrsState.review ? null : 0,
  stability: 3,
  difficulty: 5,
  due: due.toUtc(),
  lastReview: due.toUtc().subtract(const Duration(days: 1)),
);

void main() {
  group('repository', () {
    test('a review keeps the content timestamp and the Anki status', () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final card = await _addCard(repo, 'take off');
      await repo.setStudyCardAnkiState(card.id, noteId: 42, status: 'synced');

      final now = DateTime.now().toUtc();
      final result = FsrsScheduler(
        const FsrsConfig(),
      ).review(null, CardRating.good, now);
      final saved = await repo.saveCardReview(
        card.id,
        schedule: result.schedule,
        log: _log(CardRating.good, CardSrsState.newCard, now, 'rl_1'),
      );

      expect(saved!.srs!.state, CardSrsState.learning);
      expect(saved.reviewLogs.single.id, 'rl_1');
      expect(saved.ankiSyncStatus, 'synced');
      expect(saved.updatedAt, card.updatedAt);
      expect(saved.front, 'take off');

      final undone = await repo.undoCardReview(
        card.id,
        previous: null,
        logId: 'rl_1',
      );
      expect(undone!.srs, isNull);
      expect(undone.reviewLogs, isEmpty);

      await repo.saveCardReview(
        card.id,
        schedule: result.schedule,
        log: _log(CardRating.good, CardSrsState.newCard, now, 'rl_2'),
      );
      final reset = await repo.resetCardSchedule(card.id);
      expect(reset!.srs, isNull);
      expect(reset.reviewLogs.single.id, 'rl_2', reason: 'logs are kept');
    });

    test('legacy maimemo logs are source-tagged on load', () async {
      final tmp = Directory.systemTemp.createTempSync('lingox_logsrc_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final path = '${tmp.path}/local_state.json';
      final at = DateTime.utc(2026, 5, 10, 9);
      final card = _card(
        7,
        srs: _sched(CardSrsState.review, at),
        logs: [
          // Legacy 墨墨 id: decimal suffix, not 4 digits.
          _log(CardRating.good, CardSrsState.newCard, at, 'rl_1760000000_123456789'),
          // Card-review id: exactly 4 hex chars.
          _log(CardRating.good, CardSrsState.review, at, 'rl_1760000000_0a1f'),
          // Ambiguous 4-digit suffix counts as card review.
          _log(CardRating.good, CardSrsState.review, at, 'rl_1760000000_1234'),
        ],
      );
      JsonLocalStore(path).writeSnapshot(
        LocalSnapshot(
          nextId: 100,
          collections: {
            LocalCollection.cards: [card.toJson()],
          },
          entityKeys: {'${SyncEntityType.studyCard}:7': 'sc_legacy7'},
          entityUpdatedAt: {
            '${SyncEntityType.studyCard}|sc_legacy7': '2026-01-01T00:00:00Z',
          },
        ),
      );

      final repo = LocalFallbackRepository(store: JsonLocalStore(path));
      await repo.init();
      final migrated = (await repo.listStudyCards()).single;
      expect(migrated.reviewLogs.map((l) => l.source), [
        kCardReviewLogSourceMaiMemo,
        '',
        '',
      ]);
      expect(migrated.updatedAt, card.updatedAt, reason: 'content untouched');

      // The tag goes out on sync with a newer timestamp, and persists.
      final state = await repo.exportSyncState();
      final item = state.items.firstWhere((i) => i.syncKey == 'sc_legacy7');
      expect(
        DateTime.parse(item.clientUpdatedAt).isAfter(
          DateTime.parse('2026-01-01T00:00:00Z'),
        ),
        isTrue,
      );
      final reopened = LocalFallbackRepository(store: JsonLocalStore(path));
      await reopened.init();
      expect(
        (await reopened.listStudyCards()).single.reviewLogs.first.source,
        kCardReviewLogSourceMaiMemo,
      );
    });

    test('review state survives a JSON round trip', () {
      final t = DateTime.utc(2026, 3, 1, 8);
      final c = _card(
        1,
        srs: _sched(CardSrsState.review, t),
        logs: [_log(CardRating.hard, CardSrsState.review, t, 'x')],
      );
      final back = StudyCard.fromJson(c.toJson());
      expect(back.srs!.due, t);
      expect(back.srs!.stability, 3);
      expect(back.reviewLogs.single.rating, CardRating.hard);
      expect(StudyCard.fromJson(_card(2).toJson()).srs, isNull);
    });

    test('cloud sync carries reviews without re-uploading to Anki', () async {
      final a = LocalFallbackRepository.inMemory();
      final b = LocalFallbackRepository.inMemory();
      await a.init();
      await b.init();
      final card = await _addCard(a, 'resilient');

      Future<void> push() async {
        final items = (await a.exportSyncState()).items
            .where((i) => i.entityType == SyncEntityType.studyCard)
            .toList();
        await b.applyRemoteSyncItems(items, syncSettings: false);
      }

      await push();
      final onB = (await b.listStudyCards()).single;
      await b.setStudyCardAnkiState(onB.id, noteId: 7, status: 'synced');

      await Future<void>.delayed(const Duration(milliseconds: 5));
      final now = DateTime.now().toUtc();
      final r = FsrsScheduler(
        const FsrsConfig(),
      ).review(null, CardRating.easy, now);
      await a.saveCardReview(
        card.id,
        schedule: r.schedule,
        log: _log(CardRating.easy, CardSrsState.newCard, now, 'rl_a'),
      );
      await push();

      var synced = (await b.listStudyCards()).single;
      expect(synced.srs!.state, CardSrsState.review);
      expect(synced.reviewLogs.single.id, 'rl_a');
      expect(synced.ankiSyncStatus, 'synced', reason: 'review only');

      await Future<void>.delayed(const Duration(milliseconds: 5));
      final onA = (await a.listStudyCards()).single;
      await a.updateStudyCard(onA.copyWith(back: 'edited'));
      await push();
      synced = (await b.listStudyCards()).single;
      expect(synced.back, 'edited');
      expect(synced.ankiSyncStatus, 'dirty', reason: 'content changed');
      expect(synced.srs!.state, CardSrsState.review, reason: 'state kept');
    });
  });

  group('ReviewQueue', () {
    // 10:00 local time, so the review day is today 04:00 -> tomorrow 04:00.
    final now = DateTime(2026, 5, 10, 10);

    test('learning first, then reviews by due date, then new cards', () {
      final cards = [
        _card(1),
        _card(2, srs: _sched(CardSrsState.review, now.add(const Duration(hours: 5)))),
        _card(3, srs: _sched(CardSrsState.review, now.subtract(const Duration(days: 2)))),
        _card(4, srs: _sched(CardSrsState.learning, now.subtract(const Duration(minutes: 1)))),
        _card(5, srs: _sched(CardSrsState.review, now.add(const Duration(days: 2)))),
      ];
      final q = ReviewQueue.build(cards, const AppSettings(), now);
      expect(q.learning.map((c) => c.id), [4]);
      expect(q.review.map((c) => c.id), [3, 2]);
      expect(q.fresh.map((c) => c.id), [1]);
      expect(q.next!.id, 4);
      expect(q.remaining, 4);
    });

    test('daily limits subtract what was already done today', () {
      final today = now.subtract(const Duration(hours: 1));
      final yesterday = now.subtract(const Duration(days: 1));
      final cards = [
        for (var i = 1; i <= 5; i++)
          _card(i, createdAt: '2026-01-0${i}T00:00:00.000Z'),
        for (var i = 6; i <= 9; i++)
          _card(i, srs: _sched(CardSrsState.review, now)),
        _card(
          10,
          srs: _sched(CardSrsState.review, now.add(const Duration(days: 3))),
          logs: [
            _log(CardRating.good, CardSrsState.newCard, today, 'a'),
            _log(CardRating.good, CardSrsState.review, today, 'b'),
            _log(CardRating.good, CardSrsState.newCard, yesterday, 'c'),
          ],
        ),
      ];
      final q = ReviewQueue.build(
        cards,
        const AppSettings(
          srsNewPerDay: 3,
          srsReviewsPerDay: 3,
          srsNewIgnoreReviewLimit: true,
        ),
        now,
      );
      expect(q.newDoneToday, 1);
      expect(q.reviewsDoneToday, 1);
      expect(q.fresh.map((c) => c.id), [1, 2], reason: 'oldest first, 3-1');
      expect(q.review.length, 2, reason: '3-1');
      expect(q.reviewDueTotal, 4);
      expect(q.newTotal, 5);
    });

    test('maimemo logs do not eat the daily budgets', () {
      final today = now.subtract(const Duration(hours: 1));
      final cards = [
        for (var i = 1; i <= 5; i++)
          _card(i, createdAt: '2026-01-0${i}T00:00:00.000Z'),
        _card(
          10,
          srs: _sched(CardSrsState.review, now.add(const Duration(days: 3))),
          logs: [
            _log(CardRating.good, CardSrsState.newCard, today, 'a',
                kCardReviewLogSourceMaiMemo),
            _log(CardRating.good, CardSrsState.review, today, 'b',
                kCardReviewLogSourceMaiMemo),
            _log(CardRating.good, CardSrsState.newCard, today, 'c'),
          ],
        ),
      ];
      final q = ReviewQueue.build(
        cards,
        const AppSettings(
          srsNewPerDay: 3,
          srsReviewsPerDay: 3,
          srsNewIgnoreReviewLimit: true,
        ),
        now,
      );
      expect(q.newDoneToday, 1, reason: 'only the card-review log counts');
      expect(q.reviewsDoneToday, 0);
      expect(q.answersToday, 1);
      expect(q.fresh.map((c) => c.id), [1, 2], reason: '3-1');
    });

    test('the review day starts at the configured hour', () {
      final at2am = DateTime(2026, 5, 10, 2);
      final day = SrsDay.of(at2am, 4);
      expect(day.start, DateTime(2026, 5, 9, 4));
      expect(day.end, DateTime(2026, 5, 10, 4));
      expect(SrsDay.of(now, 4).start, DateTime(2026, 5, 10, 4));
    });

    test('learning cards due soon are pulled in when nothing else is left', () {
      final soon = _card(
        1,
        srs: _sched(CardSrsState.learning, now.add(const Duration(minutes: 5))),
      );
      final later = _card(
        2,
        srs: _sched(CardSrsState.learning, now.add(const Duration(hours: 2))),
      );
      var q = ReviewQueue.build([soon, later], const AppSettings(), now);
      expect(q.learning.map((c) => c.id), [1]);

      q = ReviewQueue.build([later], const AppSettings(), now);
      expect(q.isEmpty, isTrue);
      expect(q.nextLearningDue, later.srs!.due);
    });

    test('new order: newest and random are supported', () {
      final cards = [
        for (var i = 1; i <= 4; i++)
          _card(i, createdAt: '2026-01-0${i}T00:00:00.000Z'),
      ];
      final newest = ReviewQueue.build(
        cards,
        const AppSettings(srsNewOrder: 'newest'),
        now,
      );
      expect(newest.fresh.map((c) => c.id), [4, 3, 2, 1]);
      final r1 = ReviewQueue.build(cards, const AppSettings(srsNewOrder: 'random'), now);
      final r2 = ReviewQueue.build(cards, const AppSettings(srsNewOrder: 'random'), now);
      expect(r1.fresh.map((c) => c.id), r2.fresh.map((c) => c.id),
          reason: 'stable within a day');
    });
  });
}
