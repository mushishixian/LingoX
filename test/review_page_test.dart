// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

Future<AppController> _pumpReview(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  await controller.repository.addStudyCard(
    source: 'manual',
    sourceLabel: 't',
    category: WritingIssueCategory.vocabulary,
    front: 'take off',
    back: '起飞',
  );
  controller.setTab(LxTabs.review);
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  for (final entry in {'phone': _phone, 'desktop': _desktop}.entries) {
    testWidgets('review tab shows the FSRS session at ${entry.key} size', (
      tester,
    ) async {
      await _pumpReview(tester, entry.value);

      expect(find.text('卡片复习'), findsWidgets);
      expect(find.text('take off'), findsOneWidget);
      expect(find.textContaining('今日待学'), findsOneWidget);

      await tester.tap(find.textContaining('显示答案'));
      await tester.pumpAndSettle();

      expect(find.text('重来'), findsOneWidget);
      expect(find.text('困难'), findsOneWidget);
      expect(find.text('良好'), findsOneWidget);
      expect(find.text('简单'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text('墨墨背词'), findsNothing);
    });
  }
}
