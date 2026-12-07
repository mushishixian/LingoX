import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

void main() {
  testWidgets('LingoXApp renders navigation shell', (WidgetTester tester) async {
    final controller = AppController(repository: LocalFallbackRepository.inMemory());
    await controller.initialize();

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pump();

    expect(find.text('AI对话'), findsWidgets);
    expect(find.text('英语练习'), findsWidgets);
    expect(find.text('翻译练习'), findsNothing);
    expect(find.text('AI查询'), findsWidgets);
  });

  testWidgets('Cycling all themes and tabs produces no framework errors', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(repository: LocalFallbackRepository.inMemory());
    await controller.initialize();

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    for (final mode in ['light', 'dark', 'glass', 'light']) {
      await controller.updateSettings(
        controller.settings.copyWith(themeMode: mode),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);

      for (final tab in [for (var i = 1; i < LxTabs.count; i++) i, 0]) {
        controller.setTab(tab);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('SettingsPage renders mobile grouped menu and detail view', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(repository: LocalFallbackRepository.inMemory());
    await controller.initialize();
    controller.setTab(LxTabs.settings);

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mobile-menu')), findsOneWidget);
    expect(find.text('通用外观'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('通用外观'));
    await tester.pumpAndSettle();

    expect(find.text('字体缩放'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(FIcons.chevronLeft));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mobile-menu')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('All 6 pages render cleanly at mobile 390x844 viewport', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(repository: LocalFallbackRepository.inMemory());
    await controller.initialize();

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    for (final tab in [for (var i = 1; i < LxTabs.count; i++) i, 0]) {
      controller.setTab(tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('SettingsPage options update state immediately on tap', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(repository: LocalFallbackRepository.inMemory());
    await controller.initialize();
    controller.setTab(LxTabs.settings);

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('严格挑刺'));
    await tester.pumpAndSettle();
    expect(controller.settings.correctionStyle, 'strict');

    await tester.tap(find.text('通用外观'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('85%'));
    await tester.pumpAndSettle();
    expect(controller.settings.uiScale, 0.85);

    await tester.ensureVisible(find.text('Blue 学院蓝'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blue 学院蓝'));
    await tester.pumpAndSettle();
    expect(controller.settings.themeColor, 'blue');
    expect(tester.takeException(), isNull);
  });
}
