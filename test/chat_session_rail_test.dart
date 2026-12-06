import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

Future<void> pumpChatAt(
  WidgetTester tester, {
  required Size size,
  String themeMode = 'light',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  if (themeMode != 'light') {
    await controller.updateSettings(
      controller.settings.copyWith(themeMode: themeMode),
    );
  }
  controller.setTab(LxTabs.chat);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
}

void main() {
  // Client areas of a 1280 and a 1200 wide desktop window (the default and
  // the 桌面比例 preset), at the 760 px client height.
  const defaultWindow = Size(1264, 760);
  const presetWindow = Size(1184, 760);
  const narrowDesktop = Size(900, 760);

  for (final themeMode in ['light', 'glass']) {
    for (final entry in {
      'default 1280 window': defaultWindow,
      'preset 1200 window': presetWindow,
    }.entries) {
      testWidgets('session rail is visible at ${entry.key} ($themeMode)', (
        tester,
      ) async {
        await pumpChatAt(tester, size: entry.value, themeMode: themeMode);
        expect(find.byKey(const Key('chat-session-rail')), findsOneWidget);
        expect(find.text('对话列表'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('session rail is hidden in a narrow desktop layout', (
    tester,
  ) async {
    await pumpChatAt(tester, size: narrowDesktop);
    expect(find.byKey(const Key('chat-session-rail')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
