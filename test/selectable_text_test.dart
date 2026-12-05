import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show SelectionArea;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

const _front = 'What does "take off" mean?';
const _back = '起飞；脱下（衣服）；突然成功';

Future<AppController> _pumpCards(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final repo = LocalFallbackRepository.inMemory();
  await repo.addStudyCard(
    source: 'manual',
    sourceLabel: 'test',
    category: WritingIssueCategory.vocabulary,
    front: _front,
    back: _back,
  );
  final controller = AppController(repository: repo);
  await controller.initialize();
  controller.setTab(LxTabs.cards);
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

Finder _inSelection(Finder text) =>
    find.ancestor(of: text, matching: find.byType(SelectionArea));

void main() {
  testWidgets('card text is selectable, the action buttons are not', (
    tester,
  ) async {
    await _pumpCards(tester);
    expect(_inSelection(find.text(_front)), findsOneWidget);
    expect(_inSelection(find.text(_back)), findsOneWidget);
    // Nav, toolbar and the card's edit/delete row stay outside selections.
    expect(_inSelection(find.text('卡片整理').first), findsNothing);
  });

  testWidgets('dragging over card text and pressing Ctrl+C copies it', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pumpCards(tester);
    final rect = tester.getRect(find.text(_front));
    final gesture = await tester.startGesture(
      rect.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(rect.centerRight - const Offset(1, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(copied, isNotNull);
    expect(_front, contains(copied!.trim()));
    expect(copied!.trim().length, greaterThan(10));
    debugDefaultTargetPlatformOverride = null;
  });
}
