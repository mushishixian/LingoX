import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

/// The text field whose label is [label] (labels live inside FTextField).
Finder _fieldNamed(String label) => find.descendant(
  of: find
      .ancestor(of: find.text(label), matching: find.byType(FTextField))
      .first,
  matching: find.byType(EditableText),
);

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

Future<AppController> _pump(
  WidgetTester tester, {
  required Size size,
  Future<void> Function(LingoRepository repo)? seed,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(ankiEnabled: true),
  );
  await seed?.call(controller.repository);
  controller.setTab(LxTabs.settings);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

/// Opens the 卡片复习 settings section (phone: from the settings menu).
Future<void> _openReviewSettings(WidgetTester tester, Size size) async {
  if (size.width < 600) {
    await _tapText(tester, '卡片复习');
  } else {
    await tester.ensureVisible(find.text('卡片复习').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('卡片复习').last);
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('review options: sections lay out without overflow at $size', (
      tester,
    ) async {
      await _pump(tester, size: size);
      await _openReviewSettings(tester, size);

      for (final title in const [
        '每日上限（复习队列）',
        '学习步骤',
        '遗忘',
        '显示顺序',
        'FSRS 算法',
        '高级',
      ]) {
        expect(find.text(title), findsOneWidget, reason: title);
      }
      expect(find.text('轻松日'), findsNothing, reason: 'advanced is collapsed');

      await _tapText(tester, '展开高级设置');
      for (final title in const ['计时器', '自动前进', '轻松日']) {
        expect(find.text(title), findsOneWidget, reason: title);
      }
      expect(find.text('周一'), findsOneWidget);
      expect(find.text('周日'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('review options: each control saves its setting', (tester) async {
    final controller = await _pump(tester, size: const Size(1280, 800));
    await _openReviewSettings(tester, const Size(1280, 800));

    // Display order and the new-card limit switch save immediately.
    await _tapText(tester, '复习优先');
    expect(controller.settings.srsNewReviewMix, 'reviewsFirst');
    await _tapText(tester, '记忆率低');
    expect(controller.settings.srsReviewSort, 'retrievability');
    await _tapText(tester, '新卡不计入复习上限');
    expect(controller.settings.srsNewIgnoreReviewLimit, isTrue);

    // Learning steps: learn-ahead minutes are validated and saved.
    await tester.enterText(_fieldNamed('学习提前时间（分钟）'), '5');
    await _tapText(tester, '保存学习步骤');
    expect(controller.settings.srsLearnAheadMinutes, 5);

    // Leeches: threshold through its button, action immediately.
    await tester.enterText(_fieldNamed('难记阈值（次）'), '6');
    await _tapText(tester, '保存遗忘设置');
    expect(controller.settings.srsLeechThreshold, 6);
    await _tapText(tester, '暂停');
    expect(controller.settings.srsLeechAction, 'suspend');

    // Advanced: timer, auto advance and easy days.
    await _tapText(tester, '展开高级设置');
    await _tapText(tester, '显示计时');
    expect(controller.settings.srsShowTimer, isTrue);
    await tester.enterText(_fieldNamed('单题最长计时（秒）'), '45');
    await _tapText(tester, '保存计时设置');
    expect(controller.settings.srsMaxAnswerSeconds, 45);

    await tester.enterText(_fieldNamed('自动显示答案（秒）'), '3');
    await tester.enterText(_fieldNamed('自动作答（秒）'), '4.5');
    await _tapText(tester, '困难');
    await _tapText(tester, '保存自动前进');
    expect(controller.settings.srsAutoShowAnswerSeconds, 3);
    expect(controller.settings.srsAutoAnswerSeconds, 4.5);
    expect(controller.settings.srsAutoAnswerAction, 'hard');

    // The first weekday row (周一) goes to 最少; the rest stay normal.
    await _tapText(tester, '最少');
    expect(
      controller.settings.srsEasyDays,
      'minimum,normal,normal,normal,normal,normal,normal',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reschedule on change asks first and then recomputes due dates', (
    tester,
  ) async {
    final controller = await _pump(
      tester,
      size: const Size(1280, 800),
      seed: (repo) async {
        final card = await repo.addStudyCard(
          source: 'manual',
          sourceLabel: 'test',
          category: WritingIssueCategory.vocabulary,
          front: 'resched front',
          back: 'resched back',
        );
        final now = DateTime.now().toUtc();
        await repo.saveCardReview(
          card.id,
          schedule: CardSchedule(
            state: CardSrsState.review,
            step: null,
            stability: 10,
            difficulty: 5,
            due: now.add(const Duration(days: 1)),
            lastReview: now.subtract(const Duration(days: 9)),
          ),
          log: CardReviewLog(
            id: 'seed_resched',
            rating: CardRating.good,
            stateBefore: CardSrsState.review,
            reviewedAt: now.subtract(const Duration(days: 9)),
          ),
        );
      },
    );
    await _openReviewSettings(tester, const Size(1280, 800));
    await _tapText(tester, '修改设置时重新计算到期时间');
    expect(controller.settings.srsRescheduleOnChange, isTrue);

    await _tapText(tester, '0.85');
    expect(find.text('将按新设置重新计算 1 张卡片的到期时间'), findsOneWidget);
    expect(controller.settings.srsDesiredRetention, 0.9, reason: 'not yet');

    await _tapText(tester, '重新计算');
    expect(controller.settings.srsDesiredRetention, 0.85);
    final card = (await controller.repository.listStudyCards()).single;
    // Stability 10 at retention 0.85: the new due is about 9 days from the
    // last review (not the old due day).
    final days = card.srs!.due.difference(card.srs!.lastReview!).inDays;
    expect(days, greaterThan(7));
    expect(card.srs!.stability, 10);
    expect(tester.takeException(), isNull);
  });
}
