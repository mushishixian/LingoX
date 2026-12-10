import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

Future<void> _tapText(
  WidgetTester tester,
  String text, {
  bool last = false,
}) async {
  final finder = last ? find.text(text).last : find.text(text).first;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  // Hotkey suspend/resume are real platform calls; let them finish, then
  // pump the sheet or save that follows them.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pumpAndSettle();
}

Future<AppController> _pump(WidgetTester tester, {required Size size}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  controller.setTab(LxTabs.settings);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

/// Opens the 划词翻译 settings tab on desktop (the settings row is the last
/// match; the sidebar has one too) or on phone (menu row, only match).
Future<void> _openCaptureTab(
  WidgetTester tester, {
  required bool desktop,
}) async {
  await _tapText(tester, '划词翻译', last: desktop);
}

void main() {
  testWidgets('capture settings: hidden on phone', (WidgetTester tester) async {
    await _pump(tester, size: const Size(390, 844));

    expect(find.text('划词翻译'), findsNothing);
    // The other 学习 rows still show.
    expect(find.text('卡片复习'), findsOneWidget);
    expect(find.text('学习目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture settings: hidden on desktop off Windows', (
    WidgetTester tester,
  ) async {
    await _pump(tester, size: const Size(1280, 800));

    expect(find.text('划词翻译'), findsNothing);
  });

  group('windows-only capture UI', () {
    void useWindows() {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    }

    testWidgets('双击取词 card: switch and modifier save (desktop)', (
      WidgetTester tester,
    ) async {
      useWindows();
      final controller = await _pump(tester, size: const Size(1280, 800));
      await _openCaptureTab(tester, desktop: true);

      expect(find.text('双击取词'), findsOneWidget);
      expect(find.text('双击单词即翻译'), findsOneWidget);
      expect(find.text('需同时按住'), findsOneWidget);
      expect(
        find.text('在其他程序中双击选中单词后自动弹出翻译。命令行窗口、资源管理器和桌面中不会触发。'),
        findsOneWidget,
      );

      await _tapText(tester, '双击单词即翻译');
      expect(controller.settings.captureDoubleClick, isFalse);

      await _tapText(tester, 'Ctrl');
      expect(controller.settings.captureDoubleClickModifier, 'ctrl');

      await _tapText(tester, '不需要');
      expect(controller.settings.captureDoubleClickModifier, 'none');
      expect(tester.takeException(), isNull);
    });

    testWidgets('双击取词 switch is disabled while capture is off', (
      WidgetTester tester,
    ) async {
      useWindows();
      final controller = await _pump(tester, size: const Size(1280, 800));
      await _openCaptureTab(tester, desktop: true);

      await _tapText(tester, '启用划词翻译');
      expect(controller.settings.captureEnabled, isFalse);

      await _tapText(tester, '双击单词即翻译');
      expect(controller.settings.captureDoubleClick, isTrue);

      await _tapText(tester, 'Shift');
      expect(controller.settings.captureDoubleClickModifier, 'none');
      expect(tester.takeException(), isNull);
    });

    testWidgets('translation options save (desktop)', (
      WidgetTester tester,
    ) async {
      useWindows();
      final controller = await _pump(tester, size: const Size(1280, 800));
      await _openCaptureTab(tester, desktop: true);

      await _tapText(tester, '总是译成英文');
      expect(controller.settings.captureTarget, 'en');

      await _tapText(tester, '总是译成中文');
      expect(controller.settings.captureTarget, 'zh');

      await _tapText(tester, '显示单词详情');
      expect(controller.settings.captureShowDetails, isFalse);

      await _tapText(tester, '自动复制译文');
      expect(controller.settings.captureAutoCopy, isTrue);

      expect(tester.takeException(), isNull);
    });

    testWidgets('hotkey rows, clear and recorder (desktop)', (
      WidgetTester tester,
    ) async {
      useWindows();
      final controller = await _pump(tester, size: const Size(1280, 800));
      await _openCaptureTab(tester, desktop: true);

      expect(find.text('快捷键'), findsOneWidget);
      expect(find.text('取词与弹窗'), findsOneWidget);
      expect(find.text('指针取词（无需选中）'), findsOneWidget);
      expect(find.text('Alt + Q'), findsOneWidget);
      expect(find.text('Alt + Shift + Q'), findsOneWidget);
      expect(find.text('Alt + W'), findsOneWidget);
      expect(find.text('Alt + X'), findsOneWidget);
      expect(find.text('使用方式'), findsNothing);
      expect(tester.takeException(), isNull);

      // 清除 empties the selection hotkey and its row reads 未设置.
      await _tapText(tester, '清除');
      expect(controller.settings.captureHotkey, '');
      expect(find.text('未设置'), findsOneWidget);

      // Restore defaults brings it back.
      await _tapText(tester, '恢复默认快捷键');
      expect(controller.settings.captureHotkey, 'Alt+Q');
      expect(controller.settings.captureCursorHotkey, 'Alt+X');

      // Recorder: Alt+E is accepted and saved.
      await _tapText(tester, '修改');
      expect(find.text('设置快捷键 · 翻译选中文本'), findsOneWidget);
      expect(find.text('请按下新的快捷键'), findsOneWidget);
      await simulateKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await simulateKeyDownEvent(LogicalKeyboardKey.keyE);
      await tester.pumpAndSettle();
      await simulateKeyUpEvent(LogicalKeyboardKey.keyE);
      await simulateKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(find.text('Alt + E'), findsOneWidget);
      await _tapText(tester, '保存');
      expect(controller.settings.captureHotkey, 'Alt+E');
      expect(find.text('设置快捷键 · 翻译选中文本'), findsNothing);

      // A combination used by another row is rejected; Esc cancels.
      await _tapText(tester, '修改');
      await simulateKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await simulateKeyDownEvent(LogicalKeyboardKey.keyW);
      await tester.pumpAndSettle();
      await simulateKeyUpEvent(LogicalKeyboardKey.keyW);
      await simulateKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(find.text('已被另一条快捷键使用'), findsOneWidget);
      final save = tester.widget<FButton>(
        find.ancestor(of: find.text('保存'), matching: find.byType(FButton)),
      );
      expect(save.onPress, isNull);
      await simulateKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('设置快捷键 · 翻译选中文本'), findsNothing);
      expect(controller.settings.captureHotkey, 'Alt+E');

      expect(tester.takeException(), isNull);
    });

    testWidgets('AI查询 popup card: row, clear, restore and recorder (desktop)', (
      WidgetTester tester,
    ) async {
      useWindows();
      final controller = await _pump(tester, size: const Size(1280, 800));
      await _openCaptureTab(tester, desktop: true);

      expect(find.text('AI 查询浮窗'), findsOneWidget);
      expect(find.text('在任意程序中按快捷键打开 AI 查询小窗，随时查词、问语法'), findsOneWidget);
      expect(find.text('打开 / 关闭查询窗口'), findsOneWidget);
      expect(find.text('Alt + A'), findsOneWidget);
      expect(find.text('与划词翻译开关无关，清除快捷键即关闭'), findsOneWidget);

      // The query row is the last one on the tab: its 清除 is the last match.
      await _tapText(tester, '清除', last: true);
      expect(controller.settings.queryPopupHotkey, '');
      expect(find.text('未设置'), findsOneWidget);

      await _tapText(tester, '恢复默认快捷键');
      expect(controller.settings.queryPopupHotkey, 'Alt+A');
      expect(controller.settings.captureHotkey, 'Alt+Q');

      // Recorder: a combination used by another row is rejected.
      await _tapText(tester, '修改', last: true);
      expect(find.text('设置快捷键 · 打开 / 关闭查询窗口'), findsOneWidget);
      await simulateKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await simulateKeyDownEvent(LogicalKeyboardKey.keyQ);
      await tester.pumpAndSettle();
      await simulateKeyUpEvent(LogicalKeyboardKey.keyQ);
      await simulateKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(find.text('已被另一条快捷键使用'), findsOneWidget);
      await simulateKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // A free combination is saved.
      await _tapText(tester, '修改', last: true);
      await simulateKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await simulateKeyDownEvent(LogicalKeyboardKey.keyE);
      await tester.pumpAndSettle();
      await simulateKeyUpEvent(LogicalKeyboardKey.keyE);
      await simulateKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(find.text('Alt + E'), findsOneWidget);
      await _tapText(tester, '保存');
      expect(controller.settings.queryPopupHotkey, 'Alt+E');
      expect(controller.settings.captureHotkey, 'Alt+Q');

      expect(tester.takeException(), isNull);
    });

    testWidgets('hotkey rows and switches lay out on phone', (
      WidgetTester tester,
    ) async {
      useWindows();
      await _pump(tester, size: const Size(390, 844));
      await _openCaptureTab(tester, desktop: false);

      expect(find.text('快捷键'), findsOneWidget);
      expect(find.text('取词与弹窗'), findsOneWidget);
      expect(find.text('Alt + Shift + Q'), findsOneWidget);
      expect(find.text('恢复默认快捷键'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('AI查询 popup hotkey model', () {
    test('default: Alt+A', () {
      expect(const AppSettings().queryPopupHotkey, 'Alt+A');
    });

    test('JSON round trip keeps the value', () {
      final s = const AppSettings().copyWith(queryPopupHotkey: 'Ctrl+Q');
      final back = AppSettings.fromJson(s.toJson());
      expect(back.queryPopupHotkey, 'Ctrl+Q');
    });

    test('an old settings JSON without the key gets Alt+A', () {
      final json = const AppSettings().toJson()..remove('queryPopupHotkey');
      expect(AppSettings.fromJson(json).queryPopupHotkey, 'Alt+A');
    });

    test('mergeFromSyncJson takes the synced value', () {
      final local = const AppSettings().copyWith(queryPopupHotkey: '');
      final remote = const AppSettings().copyWith(queryPopupHotkey: 'Ctrl+Q');
      final merged = local.mergeFromSyncJson(remote.toSyncJson());
      expect(merged.queryPopupHotkey, 'Ctrl+Q');
    });
  });

  group('double-click settings model', () {
    test('defaults: on, no modifier', () {
      const s = AppSettings();
      expect(s.captureDoubleClick, isTrue);
      expect(s.captureDoubleClickModifier, 'none');
    });

    test('JSON round trip keeps the values', () {
      final s = const AppSettings().copyWith(
        captureDoubleClick: false,
        captureDoubleClickModifier: 'shift',
      );
      final back = AppSettings.fromJson(s.toJson());
      expect(back.captureDoubleClick, isFalse);
      expect(back.captureDoubleClickModifier, 'shift');
    });

    test('mergeFromSyncJson keeps this device\'s values', () {
      final local = const AppSettings().copyWith(
        captureDoubleClick: false,
        captureDoubleClickModifier: 'alt',
      );
      final remote = const AppSettings().copyWith(
        captureDoubleClick: true,
        captureDoubleClickModifier: 'ctrl',
      );
      final merged = local.mergeFromSyncJson(remote.toJson());
      expect(merged.captureDoubleClick, isFalse);
      expect(merged.captureDoubleClickModifier, 'alt');
    });
  });

  group('capture hotkeys sync', () {
    test('toSyncJson includes all five hotkeys', () {
      final sync = const AppSettings().toSyncJson();
      expect(sync['captureHotkey'], 'Alt+Q');
      expect(sync['captureClipboardHotkey'], 'Alt+Shift+Q');
      expect(sync['captureInputHotkey'], 'Alt+W');
      expect(sync['captureCursorHotkey'], 'Alt+X');
      expect(sync['queryPopupHotkey'], 'Alt+A');
    });

    test('toJson and fromJson round-trip all five hotkeys', () {
      final s = const AppSettings().copyWith(
        captureHotkey: 'Ctrl+1',
        captureClipboardHotkey: 'Ctrl+2',
        captureInputHotkey: 'Ctrl+3',
        captureCursorHotkey: 'Ctrl+5',
        queryPopupHotkey: '',
      );
      final back = AppSettings.fromJson(s.toJson());
      expect(back.captureHotkey, 'Ctrl+1');
      expect(back.captureClipboardHotkey, 'Ctrl+2');
      expect(back.captureInputHotkey, 'Ctrl+3');
      expect(back.captureCursorHotkey, 'Ctrl+5');
      expect(back.queryPopupHotkey, '');
    });

    test('an old settings JSON without the cursor key gets Alt+X', () {
      final json = const AppSettings().toJson()
        ..remove('captureCursorHotkey');
      expect(AppSettings.fromJson(json).captureCursorHotkey, 'Alt+X');
    });

    test('mergeFromSyncJson takes the remote hotkeys', () {
      final local = const AppSettings();
      final remote = const AppSettings().copyWith(
        captureHotkey: 'Ctrl+1',
        captureClipboardHotkey: 'Ctrl+2',
        captureInputHotkey: 'Ctrl+3',
        captureCursorHotkey: 'Ctrl+5',
        queryPopupHotkey: 'Ctrl+4',
      );
      final merged = local.mergeFromSyncJson(remote.toSyncJson());
      expect(merged.captureHotkey, 'Ctrl+1');
      expect(merged.captureClipboardHotkey, 'Ctrl+2');
      expect(merged.captureInputHotkey, 'Ctrl+3');
      expect(merged.captureCursorHotkey, 'Ctrl+5');
      expect(merged.queryPopupHotkey, 'Ctrl+4');
    });

    test('mergeFromSyncJson still keeps device-local capture fields', () {
      final local = const AppSettings().copyWith(
        captureEnabled: false,
        captureRestoreClipboard: false,
        capturePosition: 'center',
        captureCloseOnBlur: false,
        captureDoubleClick: false,
      );
      final remote = const AppSettings().copyWith(
        captureHotkey: 'Ctrl+1',
        captureEnabled: true,
        captureRestoreClipboard: true,
        capturePosition: 'cursor',
        captureCloseOnBlur: true,
        captureDoubleClick: true,
      );
      final merged = local.mergeFromSyncJson(remote.toSyncJson());
      expect(merged.captureHotkey, 'Ctrl+1');
      expect(merged.captureEnabled, isFalse);
      expect(merged.captureRestoreClipboard, isFalse);
      expect(merged.capturePosition, 'center');
      expect(merged.captureCloseOnBlur, isFalse);
      expect(merged.captureDoubleClick, isFalse);
    });
  });
}
