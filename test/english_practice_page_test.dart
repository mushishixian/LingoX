import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/translation/translation_page.dart';

Future<AppController> _pumpApp(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  controller.setTab(LxTabs.translation);
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('hub shows both modules ($label)', (tester) async {
      await _pumpApp(tester, size);

      expect(find.text('英语练习'), findsWidgets);
      expect(find.text('选择一个练习模块'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('practice-module-translation')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('practice-module-confusables')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('translation opens with back, back returns to hub ($label)', (
      tester,
    ) async {
      final controller = await _pumpApp(tester, size);

      await tester.tap(find.byKey(const ValueKey('practice-module-translation')));
      await tester.pumpAndSettle();
      expect(find.byType(TranslationPage), findsOneWidget);
      expect(find.bySemanticsLabel('返回英语练习'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.bySemanticsLabel('返回英语练习'));
      await tester.pumpAndSettle();
      expect(find.byType(TranslationPage), findsNothing);
      expect(find.text('选择一个练习模块'), findsOneWidget);

      // Esc on desktop and system back do the same.
      await tester.tap(find.byKey(const ValueKey('practice-module-translation')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(TranslationPage), findsNothing);

      await tester.tap(find.byKey(const ValueKey('practice-module-translation')));
      await tester.pumpAndSettle();
      expect(controller.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(TranslationPage), findsNothing);
      expect(find.text('选择一个练习模块'), findsOneWidget);
      expect(controller.currentTab, LxTabs.translation);
    });

    testWidgets('open module survives switching tabs and back ($label)', (
      tester,
    ) async {
      final controller = await _pumpApp(tester, size);

      await tester.tap(find.byKey(const ValueKey('practice-module-translation')));
      await tester.pumpAndSettle();

      controller.setTab(LxTabs.chat);
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.translation);
      await tester.pumpAndSettle();

      expect(find.byType(TranslationPage), findsOneWidget);
      expect(find.text('选择一个练习模块'), findsNothing);
    });
  }
}
