// 卡片整理 page: the 类型 filter (only kinds that exist), kind and familiarity
// badges on rows, stat tile tones (陌生 danger, 学习中 accent, 掌握 success,
// 总卡片 neutral) with a tinted selected state, no overflow at phone and
// desktop sizes, and the 详情 section of the card editor.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/cards/card_editor_page.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

Future<AppController> _controllerWith(
  Map<String, String> fronts, {
  Map<String, CardSchedule>? schedules,
}) async {
  final repo = LocalFallbackRepository.inMemory();
  for (final e in fronts.entries) {
    final card = await repo.addStudyCard(
      source: 'manual',
      sourceLabel: '手动创建',
      category: WritingIssueCategory.vocabulary,
      front: e.key,
      back: 'back of ${e.key}',
      kind: e.value,
      originApp: e.key == 'give up' ? 'Microsoft Edge' : '',
      originTitle: e.key == 'give up' ? 'Example page' : '',
      originContext: e.key == 'give up' ? 'They never gave up.' : '',
    );
    final schedule = schedules?[e.key];
    if (schedule != null) {
      await repo.saveCardReview(
        card.id,
        schedule: schedule,
        log: CardReviewLog(
          id: 'rl_${card.id}',
          rating: CardRating.good,
          stateBefore: CardSrsState.newCard,
          reviewedAt: DateTime.utc(2026, 1, 1),
          elapsedDays: 0,
        ),
      );
    }
  }
  final controller = AppController(repository: repo);
  await controller.initialize();
  return controller;
}

Future<BuildContext> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _desktop,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  controller.setTab(LxTabs.cards);
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  return tester.element(find.text('卡片整理').first);
}

Finder _kindChip(String label) =>
    find.widgetWithText(LxChip, label);

Finder _tile(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(LxStatTile));

void main() {
  const fronts = {
    'abandon': 'word',
    'give up': 'phrase',
    'Which is correct?': 'grammar',
  };

  testWidgets('the 类型 filter only shows kinds that exist', (tester) async {
    final controller = await _controllerWith(fronts);
    await _pump(tester, controller);

    expect(_kindChip('单词'), findsOneWidget);
    expect(_kindChip('短语'), findsOneWidget);
    expect(_kindChip('语法'), findsOneWidget);
    expect(_kindChip('句子'), findsNothing);
    expect(_kindChip('易混词'), findsNothing);
    expect(_kindChip('全部类型'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a kind chip keeps only that kind', (tester) async {
    final controller = await _controllerWith(fronts);
    await _pump(tester, controller);

    expect(find.text('abandon'), findsOneWidget);
    await tester.tap(_kindChip('短语'));
    await tester.pumpAndSettle();
    expect(find.text('give up'), findsOneWidget);
    expect(find.text('abandon'), findsNothing);
    expect(find.text('Which is correct?'), findsNothing);

    await tester.tap(_kindChip('全部类型'));
    await tester.pumpAndSettle();
    expect(find.text('abandon'), findsOneWidget);
  });

  testWidgets('stat tiles use their tones and a tinted selected state', (
    tester,
  ) async {
    final controller = await _controllerWith(fronts);
    final context = await _pump(tester, controller);
    final lx = LxColors.of(context);

    expect(tester.widget<LxStatTile>(_tile('总卡片')).tone, isNull);
    expect(tester.widget<LxStatTile>(_tile('陌生')).tone, lx.danger);
    expect(tester.widget<LxStatTile>(_tile('学习中')).tone, lx.accent);
    expect(tester.widget<LxStatTile>(_tile('掌握')).tone, lx.success);

    Color tintOf(String label) => tester
        .widget<ColoredBox>(
          find.descendant(
            of: _tile(label),
            matching: find.byType(ColoredBox),
          ).first,
        )
        .color;

    await tester.tap(_tile('陌生'));
    await tester.pumpAndSettle();
    expect(tintOf('陌生'), lx.dangerSoft);

    await tester.tap(_tile('掌握'));
    await tester.pumpAndSettle();
    expect(tintOf('掌握'), lx.successSoft);
    expect(tintOf('陌生'), isNot(lx.dangerSoft));
  });

  testWidgets('rows show the kind and familiarity badges', (tester) async {
    final controller = await _controllerWith(fronts);
    await _pump(tester, controller);
    expect(find.text('陌生'), findsWidgets);
    expect(find.text('单词'), findsWidgets);
  });

  for (final size in [_phone, _desktop]) {
    testWidgets('no overflow at ${size.width.toInt()}x${size.height.toInt()}', (
      tester,
    ) async {
      final controller = await _controllerWith(fronts);
      await _pump(tester, controller, size: size);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the editor shows the 详情 section with origin and review rows', (
    tester,
  ) async {
    final controller = await _controllerWith(
      fronts,
      schedules: {
        'give up': CardSchedule(
          state: CardSrsState.review,
          step: null,
          stability: 4,
          difficulty: 5,
          due: DateTime.utc(2026, 2, 1),
          lastReview: DateTime.utc(2026, 1, 1),
          reps: 2,
        ),
      },
    );
    final context = await _pump(tester, controller, size: _phone);
    final card = (await controller.repository.listStudyCards()).firstWhere(
      (c) => c.front == 'give up',
    );

    openCardEditor(context, controller: controller, existing: card);
    await tester.pumpAndSettle();

    expect(find.text('详情'), findsOneWidget);
    expect(find.text('来自'), findsOneWidget);
    expect(find.text('Microsoft Edge — Example page'), findsOneWidget);
    expect(find.text('原句'), findsOneWidget);
    // Also shown by the 复习进度 panel below it.
    expect(find.text('复习次数'), findsWidgets);
    // Empty rows are hidden: this card has no tags, no URL, no Anki status.
    expect(find.text('网址'), findsNothing);
    expect(find.text('Anki 状态'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
