import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

/// Flips the 启用 Anki 功能 switch by tapping its row.
Future<void> _toggleAnkiSwitch(WidgetTester tester) async {
  await tester.ensureVisible(find.text('启用 Anki 功能'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('启用 Anki 功能'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Anki UI is hidden by default and follows the switch', (
    tester,
  ) async {
    // Desktop, so AnkiConnect counts as supported and the Anki UI would
    // normally be visible.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    expect(controller.settings.ankiEnabled, isFalse);

    await controller.repository.addStudyCard(
      source: 'chat',
      sourceLabel: 'AI对话',
      category: WritingIssueCategory.spelling,
      front: 'Front',
      back: 'Back',
      tags: const ['LingoX'],
    );

    controller.setTab(LxTabs.cards);
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    // Off: no Anki button, label or sync badge on the cards page.
    expect(find.textContaining('Anki'), findsNothing);
    expect(find.text('未同步'), findsNothing);

    // Settings → Anki 同步: only the switch card, status pill says 已关闭.
    controller.setTab(LxTabs.settings);
    await tester.pumpAndSettle();
    await _tapText(tester, 'Anki 同步');
    expect(find.text('启用 Anki 功能'), findsOneWidget);
    expect(find.text('AnkiConnect 连接'), findsNothing);
    expect(find.text('牌组与笔记模板'), findsNothing);

    // Turn on: configuration appears.
    await _toggleAnkiSwitch(tester);
    expect(controller.settings.ankiEnabled, isTrue);
    expect(find.text('AnkiConnect 连接'), findsOneWidget);

    // Cards page shows the sync button and the sync badge again.
    controller.setTab(LxTabs.cards);
    await tester.pumpAndSettle();
    expect(find.text('同步到 Anki'), findsOneWidget);
    expect(find.text('复制 Anki TSV'), findsOneWidget);
    expect(find.text('未同步'), findsWidgets);

    // Turn off again: everything goes away.
    controller.setTab(LxTabs.settings);
    await tester.pumpAndSettle();
    await _toggleAnkiSwitch(tester);
    expect(controller.settings.ankiEnabled, isFalse);
    expect(find.text('AnkiConnect 连接'), findsNothing);

    controller.setTab(LxTabs.cards);
    await tester.pumpAndSettle();
    expect(find.textContaining('Anki'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings row shows 已关闭 while Anki is off (phone)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    controller.setTab(LxTabs.settings);
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('已关闭'), findsOneWidget);
  });
}
