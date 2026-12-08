import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

Finder _themeButtonFinder() => find.byWidgetPredicate(
  (w) =>
      w is Icon && (w.icon == FIcons.sun || w.icon == FIcons.moon),
);

const _snapshotKey = ValueKey('theme-reveal-snapshot');

void main() {
  testWidgets('theme lerp is disabled on MaterialApp and all FThemes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.themeAnimationDuration, Duration.zero);

    final fThemes = tester.widgetList<FTheme>(find.byType(FTheme)).toList();
    expect(fThemes, isNotEmpty);
    for (final fTheme in fThemes) {
      expect(fTheme.motion.duration, Duration.zero);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop sidebar theme button toggles light/dark with reveal', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    expect(controller.settings.themeMode, 'light');

    await tester.tap(_themeButtonFinder().first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(_snapshotKey), findsOneWidget);
    await tester.pumpAndSettle();
    expect(controller.settings.themeMode, 'dark');
    expect(find.byKey(_snapshotKey), findsNothing);

    await tester.tap(_themeButtonFinder().first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(_snapshotKey), findsOneWidget);
    await tester.pumpAndSettle();
    expect(controller.settings.themeMode, 'light');
    expect(find.byKey(_snapshotKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion switches theme immediately without snapshot', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(_themeButtonFinder().first);
    await tester.pump();

    expect(controller.settings.themeMode, 'dark');
    expect(find.byKey(_snapshotKey), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('rapid double tap on theme button settles cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(_themeButtonFinder().first);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(_themeButtonFinder().first);
    await tester.pumpAndSettle();

    expect(find.byKey(_snapshotKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone settings theme cards switch light and dark cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('通用外观'));
    await tester.pumpAndSettle();

    final darkCard = find.text('深色模式');
    await tester.ensureVisible(darkCard);
    await tester.tap(darkCard);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(controller.settings.themeMode, 'dark');
    expect(find.byKey(_snapshotKey), findsNothing);

    final lightCard = find.text('干净浅色');
    await tester.ensureVisible(lightCard);
    await tester.tap(lightCard);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(controller.settings.themeMode, 'light');
    expect(find.byKey(_snapshotKey), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
