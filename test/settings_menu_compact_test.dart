// Phone settings menu is a compact single-line list: every row is 48 px tall,
// each title shares its line with its value, and long values ellipsize instead
// of overflowing at narrow widths and a larger UI scale.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

const _rowTitles = [
  'AI 配置',
  '学习目标',
  '卡片复习',
  '通用外观',
  '语音与本地数据',
  '墨墨 API',
  '云同步',
  '关于软件',
];

Future<AppController> _pump(
  WidgetTester tester, {
  required Size size,
  double? uiScale,
  String? aiModel,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  if (uiScale != null || aiModel != null) {
    await controller.updateSettings(
      controller.settings.copyWith(
        uiScale: uiScale ?? controller.settings.uiScale,
        aiModel: aiModel ?? controller.settings.aiModel,
      ),
    );
  }
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  controller.setTab(LxTabs.settings);
  await tester.pumpAndSettle();
  return controller;
}

/// The 48 px row wrapper nearest to [title].
Finder _rowOf(String title) => find
    .ancestor(
      of: find.text(title),
      matching: find.byWidgetPredicate((w) => w is SizedBox && w.height == 48),
    )
    .first;

void main() {
  testWidgets('phone menu rows are 48 px with title and value on one line', (
    tester,
  ) async {
    await _pump(tester, size: const Size(390, 844));

    expect(tester.takeException(), isNull);
    for (final title in _rowTitles) {
      expect(find.text(title), findsOneWidget, reason: title);
      final row = _rowOf(title);
      expect(tester.getSize(row).height, 48, reason: '$title row height');

      final titleCentre = tester.getCenter(find.text(title)).dy;
      final texts = find.descendant(of: row, matching: find.byType(Text));
      for (final element in texts.evaluate()) {
        final centre = tester.getCenter(find.byWidget(element.widget)).dy;
        expect(
          (centre - titleCentre).abs() <= 2,
          isTrue,
          reason: '$title: text on another line (${element.widget})',
        );
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone menu does not overflow at 320 px with UI scale 1.3', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(320, 700),
      uiScale: 1.3,
      aiModel: 'deepseek-flash-extra-long-model-name-for-overflow-check',
    );

    expect(tester.takeException(), isNull);
    for (final title in _rowTitles) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
  });
}
