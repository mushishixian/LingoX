// ignore_for_file: deprecated_member_use

// The 统计 view: pure counts (levels, learned, mastered, due, most wrong) and
// the 熟悉度分布 card laid out on a phone without overflow.

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/practice/confusables/confusables_stats.dart';

const _phone = Size(390, 844);

final _now = DateTime(2026, 12, 7, 12);

ConfusableGroup _group(String id) => ConfusableGroup.fromJson({
  'id': id,
  'words': [
    {
      'word': '${id}a',
      'pos': 'n.',
      'meaningZh': '甲',
      'example': '',
      'exampleZh': '',
    },
    {
      'word': '${id}b',
      'pos': 'n.',
      'meaningZh': '乙',
      'example': '',
      'exampleZh': '',
    },
  ],
  'quizzes': <Object>[],
});

void main() {
  group('ConfusableStats.compute', () {
    final groups = [
      _group('g0'), // no progress: unseen
      _group('g1'), // manual unfamiliar, no schedule: due
      _group('g2'), // manual mastered: mastered, never due
      _group('g3'), // answered wrong often
      _group('g4'), // answered wrong most
    ];
    final progress = {
      'g1': const ConfusableProgress(groupId: 'g1', manualLevel: 'unfamiliar'),
      'g2': const ConfusableProgress(groupId: 'g2', manualLevel: 'mastered'),
      'g3': const ConfusableProgress(groupId: 'g3', wrong: 2, correct: 1),
      'g4': const ConfusableProgress(groupId: 'g4', wrong: 5, correct: 1),
    };

    final stats = ConfusableStats.compute(
      groups,
      progress,
      now: _now,
      dayStartHour: 4,
      newPerDay: 10,
    );

    test('a group without progress is unseen', () {
      // g0 has no progress; g3 and g4 have wrong answers but no schedule, and
      // the derived level needs a schedule, so all three count as unseen.
      expect(stats.levelCounts[ConfusableLevel.unseen], 3);
    });

    test('a manual unfamiliar group is counted as unfamiliar', () {
      expect(stats.levelCounts[ConfusableLevel.unfamiliar], 1);
    });

    test('a manual mastered group is mastered and not due today', () {
      expect(stats.levelCounts[ConfusableLevel.mastered], 1);
      expect(stats.mastered, 1);
      expect(stats.dueToday, 1);
    });

    test('level counts cover all levels and sum to the total', () {
      expect(stats.levelCounts.keys, ConfusableLevel.values);
      expect(stats.levelCounts.values.reduce((a, b) => a + b), stats.total);
      expect(stats.total, groups.length);
    });

    test('learned counts groups with a schedule or a manual level', () {
      expect(stats.learned, 2);
    });

    test('most wrong lists groups by wrong count, highest first', () {
      expect(stats.mostWrong.map((e) => e.$1.id), ['g4', 'g3']);
    });
  });

  testWidgets('ConfusableStatsView shows the distribution on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();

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
                child: FToaster(
                  child: ConfusableStatsView(
                    controller: controller,
                    groups: [_group('g0'), _group('g1'), _group('g2')],
                    progress: const {
                      'g1': ConfusableProgress(
                        groupId: 'g1',
                        manualLevel: 'mastered',
                      ),
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('熟悉度分布'), findsOneWidget);
    expect(find.textContaining('未学 2'), findsOneWidget);
    expect(find.textContaining('掌握 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
