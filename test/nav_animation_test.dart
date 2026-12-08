import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

/// Scale of every Transform above [icon] in the tree; 1.0 means at rest.
Iterable<double> _ancestorScales(WidgetTester tester, Finder icon) sync* {
  for (final transform in tester.widgetList<Transform>(
    find.ancestor(of: icon, matching: find.byType(Transform)),
  )) {
    yield transform.transform.getMaxScaleOnAxis();
  }
}

Finder _navIcon(IconData icon) =>
    find.byWidgetPredicate((widget) => widget is Icon && widget.icon == icon);

void main() {
  testWidgets('phone nav: pill slides under the tapped tab and the icon pops', (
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

    final cardsLabel = find.text('卡片').last;
    final cardsIcon = _navIcon(FIcons.bookOpen).last;
    final pill = find.byKey(const ValueKey('mobile-nav-pill'));

    // The first frame after the tap rebuilds the nav and starts the pop.
    await tester.tap(cardsLabel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Mid-pop: some ancestor transform of the icon is scaled away from 1.
    expect(
      _ancestorScales(tester, cardsIcon).any((s) => (s - 1).abs() > 0.01),
      isTrue,
    );

    await tester.pumpAndSettle();

    // Pop finished: every transform is back at rest.
    for (final scale in _ancestorScales(tester, cardsIcon)) {
      expect(scale, closeTo(1.0, 0.001));
    }

    // The shared pill sits under the 卡片 item.
    final pillCenter = tester.getCenter(pill);
    final itemCenter = tester.getCenter(cardsLabel);
    expect((pillCenter.dx - itemCenter.dx).abs(), lessThan(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion: the pill lands in place after one pump', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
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

    final cardsLabel = find.text('卡片').last;
    await tester.tap(cardsLabel);
    await tester.pump();

    final pillCenter = tester.getCenter(
      find.byKey(const ValueKey('mobile-nav-pill')),
    );
    final itemCenter = tester.getCenter(cardsLabel);
    expect((pillCenter.dx - itemCenter.dx).abs(), lessThan(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone nav: pill stretches toward the new tab and lands on it', (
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

    final chatLabel = find.text('对话').last;
    final cardsLabel = find.text('卡片').last;
    final pill = find.byKey(const ValueKey('mobile-nav-pill'));
    expect(tester.getSize(pill).width, closeTo(48, 0.5));

    await tester.tap(cardsLabel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // Mid-flight: stretched wider than the pill and lying between the tabs.
    final midRect = tester.getRect(pill);
    expect(midRect.width, greaterThan(48));
    final chatX = tester.getCenter(chatLabel).dx;
    final cardsX = tester.getCenter(cardsLabel).dx;
    expect(midRect.center.dx, greaterThan(chatX));
    expect(midRect.center.dx, lessThan(cardsX));

    await tester.pumpAndSettle();

    final settled = tester.getRect(pill);
    expect(settled.width, closeTo(48, 2));
    expect(settled.height, closeTo(30, 2));
    expect((settled.center.dx - cardsX).abs(), lessThan(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop sidebar: one highlight travels and lands on the tile', (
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

    final highlight = find.byKey(const ValueKey('desktop-nav-highlight'));
    final chatTile = _tileRect(tester, 'AI对话');
    _expectRectNear(tester.getRect(highlight), chatTile);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('desktop-nav-indicator')))
          .height,
      16,
    );

    // Upper tile.
    await tester.tap(find.text('卡片整理').first);
    await tester.pumpAndSettle();
    expect(controller.currentTab, LxTabs.cards);
    _expectRectNear(tester.getRect(highlight), _tileRect(tester, '卡片整理'));

    // Mid-flight from 对话 to 复习: between the two tops and stretched.
    await tester.tap(find.text('AI对话').first);
    await tester.pumpAndSettle();
    final fromTile = _tileRect(tester, 'AI对话');
    final toTile = _tileRect(tester, '卡片复习');
    await tester.tap(find.text('卡片复习').first);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final mid = tester.getRect(highlight);
    expect(mid.top, greaterThan(fromTile.top));
    expect(mid.top, lessThan(toTile.top));
    expect(mid.height, greaterThan(fromTile.height));

    await tester.pumpAndSettle();
    _expectRectNear(tester.getRect(highlight), toTile);

    // 设置 has a narrower tile (theme button beside it).
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    final settingsTile = _tileRect(tester, '设置');
    expect(settingsTile.width, lessThan(toTile.width));
    _expectRectNear(tester.getRect(highlight), settingsTile);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop sidebar: rapid double tap settles on the last tab', (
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

    await tester.tap(find.text('卡片整理').first);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();

    expect(controller.currentTab, LxTabs.settings);
    _expectRectNear(
      tester.getRect(find.byKey(const ValueKey('desktop-nav-highlight'))),
      _tileRect(tester, '设置'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion: desktop highlight lands after one extra pump', (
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

    await tester.tap(find.text('卡片复习').first);
    await tester.pump();
    // One pump for the post-frame tile measurement, one for the snap.
    await tester.pump();
    _expectRectNear(
      tester.getRect(find.byKey(const ValueKey('desktop-nav-highlight'))),
      _tileRect(tester, '卡片复习'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop sidebar: one hover background slides between tiles', (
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

    final hover = find.byKey(const ValueKey('desktop-nav-hover'));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);

    // Hover an inactive tile and let it fade in.
    await gesture.moveTo(tester.getCenter(find.text('英语练习').first));
    await tester.pumpAndSettle();
    _expectRectNear(tester.getRect(hover), _tileRect(tester, '英语练习'));
    expect(_hoverOpacity(tester), 1.0);

    // Move straight to the next inactive tile: the hover slides, never two.
    final fromTile = _tileRect(tester, '英语练习');
    final toTile = _tileRect(tester, 'AI查询');
    await gesture.moveTo(tester.getCenter(find.text('AI查询').first));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(hover, findsOneWidget);
    expect(_hoverOpacity(tester), 1.0);
    final mid = tester.getRect(hover);
    expect(mid.top, greaterThan(fromTile.top));
    expect(mid.top, lessThan(toTile.top));
    // Tiles paint no hover colour of their own.
    for (final label in ['AI对话', '英语练习', 'AI查询', '卡片整理']) {
      final tile = find
          .ancestor(
            of: find.text(label).first,
            matching: find.byType(GestureDetector),
          )
          .first;
      final container = tester.widget<Container>(
        find.descendant(of: tile, matching: find.byType(Container)).first,
      );
      expect(container.decoration, isNull, reason: label);
    }

    await tester.pumpAndSettle();
    _expectRectNear(tester.getRect(hover), toTile);
    expect(_hoverOpacity(tester), 1.0);

    // Leave the sidebar: the hover fades out in place.
    await gesture.moveTo(const Offset(900, 400));
    await tester.pumpAndSettle();
    expect(hover, findsOneWidget);
    expect(_hoverOpacity(tester), 0.0);

    // Hovering the selected tile (AI对话) shows no hover background.
    await gesture.moveTo(tester.getCenter(find.text('AI对话').first));
    await tester.pumpAndSettle();
    expect(_hoverOpacity(tester), 0.0);

    // Moving from the selected tile to a neighbour fades in at the neighbour.
    await gesture.moveTo(tester.getCenter(find.text('英语练习').first));
    await tester.pumpAndSettle();
    _expectRectNear(tester.getRect(hover), _tileRect(tester, '英语练习'));
    expect(_hoverOpacity(tester), 1.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone nav: docked bottom bar extends behind gesture inset', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);

    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
    );
    await controller.initialize();
    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();

    final nav = find.byKey(const ValueKey('mobile-bottom-nav'));
    expect(nav, findsOneWidget);
    final navRect = tester.getRect(nav);
    expect(navRect.left, 0);
    expect(navRect.right, 390);
    expect(navRect.bottom, 844);

    for (final label in ['对话', '练习', '查询', '卡片', '复习', '设置']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone chat composer: 3 assist buttons are icon-only', (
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

    expect(_navIcon(FIcons.sparkles), findsOneWidget);
    expect(_navIcon(FIcons.check), findsOneWidget);
    expect(_navIcon(FIcons.messageSquare), findsOneWidget);

    expect(find.text('润色'), findsNothing);
    expect(find.text('评估'), findsNothing);
    expect(find.text('接话'), findsNothing);
    expect(find.text('纠正润色'), findsNothing);
    expect(find.text('表达评估'), findsNothing);
    expect(find.text('帮我接话'), findsNothing);

    expect(find.bySemanticsLabel('纠正润色'), findsOneWidget);
    expect(find.bySemanticsLabel('表达评估'), findsOneWidget);
    expect(find.bySemanticsLabel('帮我接话'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// Global rect of the nav tile whose label is [label] (its tap target).
Rect _tileRect(WidgetTester tester, String label) => tester.getRect(
  find
      .ancestor(
        of: find.text(label).first,
        matching: find.byType(GestureDetector),
      )
      .first,
);

double _hoverOpacity(WidgetTester tester) => tester
    .widget<Opacity>(find.byKey(const ValueKey('desktop-nav-hover')))
    .opacity;

void _expectRectNear(Rect actual, Rect expected) {
  expect(actual.left, closeTo(expected.left, 1));
  expect(actual.top, closeTo(expected.top, 1));
  expect(actual.width, closeTo(expected.width, 1));
  expect(actual.height, closeTo(expected.height, 1));
}
