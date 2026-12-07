import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

/// Android's back gesture/button reaches Flutter as a pop-route request.
Future<void> systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Android back steps out of a settings section, then the tab, then the app', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var appExits = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') appExits++;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final controller = AppController(repository: LocalFallbackRepository());
    await controller.initialize();

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    controller.setTab(LxTabs.settings);
    await tester.pumpAndSettle();
    await tester.tap(find.text('通用外观'));
    await tester.pumpAndSettle();
    expect(find.text('字体缩放'), findsOneWidget);

    // Back from a section returns to the settings menu, still on the settings tab.
    await systemBack(tester);
    expect(find.byKey(const ValueKey('mobile-menu')), findsOneWidget);
    expect(controller.currentTab, LxTabs.settings);
    expect(appExits, 0);

    // Back from the menu returns to the tab visited before.
    await systemBack(tester);
    expect(controller.currentTab, LxTabs.chat);
    expect(appExits, 0);

    // Nothing left to go back to: only now does the app leave.
    await systemBack(tester);
    expect(appExits, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab history keeps each tab once and returns in visit order', (
    WidgetTester tester,
  ) async {
    final controller = AppController(repository: LocalFallbackRepository());
    await controller.initialize();

    controller.setTab(LxTabs.cards);
    controller.setTab(LxTabs.settings);
    controller.setTab(LxTabs.cards);

    expect(controller.handleBack(), isTrue);
    expect(controller.currentTab, LxTabs.settings);
    expect(controller.handleBack(), isTrue);
    expect(controller.currentTab, LxTabs.chat);
    expect(controller.handleBack(), isFalse);
  });
}
