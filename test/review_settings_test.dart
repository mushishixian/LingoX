import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/state/app_controller.dart';

/// The text field whose label is [label] (labels live inside FTextField).
Finder _fieldNamed(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(FTextField)).first,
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
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(repository: LocalFallbackRepository.inMemory());
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(ankiEnabled: true),
  );
  controller.setTab(LxTabs.settings);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('review settings: retention, limits, steps, params, fuzz (desktop)', (
    WidgetTester tester,
  ) async {
    final controller = await _pump(tester, size: const Size(1280, 800));
    // The sidebar now also has a 卡片复习 item; the settings row is the last one.
    await tester.ensureVisible(find.text('卡片复习').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('卡片复习').last);
    await tester.pumpAndSettle();

    // Retention chip saves immediately and refreshes the custom field.
    await _tapText(tester, '0.85');
    expect(controller.settings.srsDesiredRetention, 0.85);
    expect(
      tester.widget<EditableText>(_fieldNamed('自定义保留率')).controller.text,
      '0.85',
    );

    // Daily limits save through the card's save button.
    await tester.enterText(_fieldNamed('每日新卡'), '30');
    await tester.enterText(_fieldNamed('每日复习上限'), '300');
    await _tapText(tester, '保存每日上限');
    expect(controller.settings.srsNewPerDay, 30);
    expect(controller.settings.srsReviewsPerDay, 300);

    // Invalid learning steps are rejected and the old value is kept.
    await tester.enterText(_fieldNamed('学习步长'), '10x');
    await _tapText(tester, '保存学习步骤');
    expect(controller.settings.srsLearningSteps, '1m 10m');
    expect(tester.takeException(), isNull);

    // Valid FSRS params (21 numbers) are stored; 恢复默认 clears them.
    await tester.enterText(_fieldNamed('学习步长'), '1m 10m');
    await tester.enterText(
      _fieldNamed('FSRS 参数'),
      kFsrsDefaultParams.join(' '),
    );
    await _tapText(tester, '保存 FSRS 设置');
    expect(controller.settings.srsParams.split(', '), hasLength(21));
    await _tapText(tester, '恢复默认');
    expect(controller.settings.srsParams, '');

    // Interval fuzz switch toggles immediately.
    expect(controller.settings.srsFuzz, isTrue);
    await _tapText(tester, '间隔随机化');
    expect(controller.settings.srsFuzz, isFalse);

    // Stored values pushed from outside (e.g. cloud sync) refresh the fields.
    await controller.updateSettings(
      controller.settings.copyWith(srsNewPerDay: 42),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(_fieldNamed('每日新卡')).controller.text,
      '42',
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('review settings section is reachable and lays out on phone', (
    WidgetTester tester,
  ) async {
    await _pump(tester, size: const Size(390, 844));

    expect(find.text('卡片复习'), findsOneWidget);
    await _tapText(tester, '卡片复习');
    expect(find.text('每日上限（复习队列）'), findsOneWidget);
    expect(find.text('FSRS 算法'), findsOneWidget);
    expect(find.text('与 Anki 的关系'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
