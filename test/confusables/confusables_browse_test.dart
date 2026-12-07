// The 易混词 browse list (level chips, search, debounce) and the group detail
// page (study status, 加入卡片 state). Groups come from fromJson, not assets.

// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/practice/confusables/confusables_browse.dart';
import 'package:lingox/features/practice/confusables/confusables_shared.dart';

const _phone = Size(390, 844);

ConfusableGroup _group(String id, String word1, String word2, String meaning) =>
    ConfusableGroup.fromJson({
      'id': id,
      'words': [
        {
          'word': word1,
          'pos': 'v.',
          'meaningZh': meaning,
          'example': 'Example with $word1.',
          'exampleZh': '例句 $word1',
        },
        {
          'word': word2,
          'pos': 'n.',
          'meaningZh': '区别词$word2',
          'example': 'Example with $word2.',
          'exampleZh': '例句 $word2',
        },
      ],
      'note': ['$word1 与 $word2 的区别'],
      'tip': '口诀 $id',
      'quizzes': <Map<String, dynamic>>[],
      'tags': ['测试'],
    });

final _groups = [
  _group('affect-effect', 'affect', 'effect', '影响'),
  _group('lose-loose', 'lose', 'loose', '失去'),
  _group('apple-pear', 'Apple', 'pear', '苹果'),
];

/// Progress with the schedule's stability set (derived level: mastered at 25,
/// with a right typed answer in the history).
ConfusableProgress _masteredByStability(String id) => ConfusableProgress(
  groupId: id,
  schedule: CardSchedule(
    state: CardSrsState.review,
    step: null,
    stability: 25,
    difficulty: 4.5,
    due: DateTime.utc(2027, 1, 2, 3),
    lastReview: DateTime.utc(2026, 12, 7),
    reps: 3,
    lapses: 1,
  ),
  correct: 3,
  lastResult: 'right',
  history: const [
    PracticeAnswer(at: '2026-12-07T12:00:00.000Z', right: true, type: 'sentence', ms: 2000, kind: 'input'),
  ],
);

final _progress = <String, ConfusableProgress>{
  'affect-effect': const ConfusableProgress(
    groupId: 'affect-effect',
    manualLevel: 'unfamiliar',
  ),
  'apple-pear': _masteredByStability('apple-pear'),
};

Future<AppController> _controller() async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller,
  Widget Function(AppController) home,
) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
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
        child: MediaQuery(
          data: const MediaQueryData(size: _phone),
          child: FTheme(
            data: buildLingoTheme(
              controller.settings,
              Brightness.light,
              touch: true,
            ),
            child: LxScope(
              glass: false,
              compact: true,
              accent: controller.settings.themeColor,
              child: FToaster(child: home(controller)),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

/// Lets the real asynchronous repository calls finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// The Text widget with [text] exactly.
Finder _label(String text) =>
    find.byWidgetPredicate((w) => w is Text && w.data == text);

List<String> _ids(List<ConfusableGroup> groups) => [
  for (final g in groups) g.id,
];

/// A filter chip with [label] showing [count].
Finder _chip(String label, int count) => find.byWidgetPredicate(
  (w) => w is LxChip && w.label == label && w.count == count,
);

void main() {
  group('filterConfusableGroups', () {
    test('filters by familiarity level, derived and manual', () {
      expect(
        _ids(
          filterConfusableGroups(
            _groups,
            '',
            progress: _progress,
            level: ConfusableLevel.unfamiliar,
          ),
        ),
        ['affect-effect'],
      );
      // No progress at all: unseen.
      expect(
        _ids(
          filterConfusableGroups(
            _groups,
            '',
            progress: _progress,
            level: ConfusableLevel.unseen,
          ),
        ),
        ['lose-loose'],
      );
      // Stability 25 days with a typed answer and no override: mastered.
      expect(
        _ids(
          filterConfusableGroups(
            _groups,
            '',
            progress: _progress,
            level: ConfusableLevel.mastered,
          ),
        ),
        ['apple-pear'],
      );
      // Null level keeps everything.
      expect(filterConfusableGroups(_groups, '', progress: _progress), _groups);
    });

    test('starredOnly keeps only starred groups', () {
      final progress = {
        'lose-loose': const ConfusableProgress(
          groupId: 'lose-loose',
          starred: true,
        ),
      };
      expect(
        _ids(
          filterConfusableGroups(
            _groups,
            '',
            progress: progress,
            starredOnly: true,
          ),
        ),
        ['lose-loose'],
      );
    });

    test('query matches meaning and word, case-insensitively', () {
      expect(_ids(filterConfusableGroups(_groups, '苹果')), ['apple-pear']);
      expect(_ids(filterConfusableGroups(_groups, 'APPLE')), ['apple-pear']);
      expect(_ids(filterConfusableGroups(_groups, ' Lose ')), ['lose-loose']);
      expect(_ids(filterConfusableGroups(_groups, '口诀 lose-loose')), [
        'lose-loose',
      ]);
      expect(_ids(filterConfusableGroups(_groups, '口诀')), hasLength(3));
    });

    test('query and level combine', () {
      expect(
        _ids(
          filterConfusableGroups(
            _groups,
            'effect',
            progress: _progress,
            level: ConfusableLevel.unseen,
          ),
        ),
        isEmpty,
      );
      expect(
        _ids(
          filterConfusableGroups(
            _groups,
            'effect',
            progress: _progress,
            level: ConfusableLevel.unfamiliar,
          ),
        ),
        ['affect-effect'],
      );
    });
  });

  testWidgets('browse: chips with counts, level filter narrows the list', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      (c) => ConfusableBrowseView(
        controller: c,
        groups: _groups,
        progress: _progress,
        onProgress: (_) {},
      ),
    );

    expect(tester.takeException(), isNull);
    expect(_chip('全部', 3), findsOneWidget);
    expect(_chip('陌生', 1), findsOneWidget);
    expect(_chip('未学', 1), findsOneWidget);
    expect(_chip('掌握', 1), findsOneWidget);
    expect(_chip('已收藏', 0), findsOneWidget);
    expect(find.byType(ConfusableLevelBadge), findsNWidgets(3));

    await tester.tap(_chip('陌生', 1));
    await tester.pump(const Duration(milliseconds: 200));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(ConfusableLevelBadge), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ConfusableLevelBadge),
        matching: find.text('陌生'),
      ),
      findsOneWidget,
    );

    // Batch action is offered: the one filtered group is not in the set yet.
    expect(_label('全部加入卡片（1）'), findsOneWidget);

    await tester.tap(_chip('全部', 3));
    await tester.pump(const Duration(milliseconds: 200));
    await _settle(tester);
    expect(find.byType(ConfusableLevelBadge), findsNWidgets(3));
    expect(_label('全部加入卡片（1）'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search is debounced and matches a meaning', (tester) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      (c) => ConfusableBrowseView(
        controller: c,
        groups: _groups,
        progress: _progress,
        onProgress: (_) {},
      ),
    );

    await tester.enterText(find.byType(EditableText), '苹果');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ConfusableLevelBadge), findsNWidgets(3));

    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(find.byType(ConfusableLevelBadge), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail: study status, accuracy and review times (phone)', (
    tester,
  ) async {
    final c = await _controller();
    final progress = ConfusableProgress(
      groupId: 'affect-effect',
      schedule: CardSchedule(
        state: CardSrsState.review,
        step: null,
        stability: 3,
        difficulty: 4.5,
        due: DateTime.utc(2027, 1, 2, 3),
        lastReview: DateTime.utc(2026, 12, 7),
        reps: 4,
        lapses: 1,
      ),
      correct: 3,
      wrong: 1,
      lastResult: 'right',
      lastReviewedAt: '2026-12-07T03:00:00.000Z',
      history: [
        for (var i = 0; i < 4; i++)
          ConfusableAnswer(
            at: '2026-12-07T03:00:00.000Z',
            right: i != 1,
            type: 'sentence',
            ms: 1000,
          ),
      ],
    );
    await _pump(
      tester,
      c,
      (c) => ConfusableDetailPage(
        controller: c,
        group: _groups.first,
        progress: progress,
        onProgress: (_) {},
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('正确率 75%'), findsOneWidget);
    expect(find.textContaining('上次复习：'), findsOneWidget);
    expect(find.textContaining('下次复习：'), findsOneWidget);
    expect(find.text('最近 20 次'), findsOneWidget);
    expect(find.byType(ConfusableHistoryDots), findsOneWidget);
    expect(_label('加入卡片'), findsOneWidget);
  });

  testWidgets('detail: no progress shows dashes and no overflow (phone)', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      (c) => ConfusableDetailPage(
        controller: c,
        group: _groups[1],
        progress: null,
        onProgress: (_) {},
        cardAdded: true,
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('正确率 —'), findsOneWidget);
    expect(find.text('上次复习：—'), findsOneWidget);
    expect(find.text('下次复习：—'), findsOneWidget);
    expect(_label('已加入卡片'), findsOneWidget);
    expect(_label('加入卡片'), findsNothing);
  });
}
