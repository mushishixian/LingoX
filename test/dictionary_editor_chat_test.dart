import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/cards/card_editor_page.dart';

/// Editor fields in build order, counted from the end (the cards page under
/// the editor has its own search field).
const _editorFieldCount = 6;

Finder _editorField(WidgetTester tester, int index) {
  final total = tester.widgetList(find.byType(EditableText)).length;
  return find.byType(EditableText).at(total - _editorFieldCount + index);
}

String _text(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(field).controller.text;

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  group('card editor 查词典', () {
    testWidgets('fills the back from the dictionary for an English front', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(preloadDictionary);

      final controller = AppController(
        repository: LocalFallbackRepository.inMemory(),
      );
      await controller.initialize();
      controller.setTab(LxTabs.cards);
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      final context = tester.element(find.text('卡片整理').first);

      openCardEditor(context, controller: controller);
      await tester.pumpAndSettle();
      expect(find.text('查词典'), findsNothing);

      await tester.enterText(_editorField(tester, 0), 'abandon');
      await tester.pump();
      expect(find.text('查词典'), findsOneWidget);

      await tester.tap(find.text('查词典'));
      await tester.pumpAndSettle();

      expect(_text(tester, _editorField(tester, 1)), contains('放弃'));
      expect(find.text('已填入词典释义'), findsOneWidget);

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('appends to a back that already has text', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(preloadDictionary);

      final controller = AppController(
        repository: LocalFallbackRepository.inMemory(),
      );
      await controller.initialize();
      controller.setTab(LxTabs.cards);
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      final context = tester.element(find.text('卡片整理').first);

      openCardEditor(context, controller: controller);
      await tester.pumpAndSettle();

      await tester.enterText(_editorField(tester, 0), 'abandon');
      await tester.enterText(_editorField(tester, 1), 'my note');
      await tester.pump();
      await tester.tap(find.text('查词典'));
      await tester.pumpAndSettle();

      final back = _text(tester, _editorField(tester, 1));
      expect(back, startsWith('my note\n\n'));
      expect(back, contains('放弃'));

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('chat 收藏生词 dictionary fill', () {
    Future<void> openQuickAdd(WidgetTester tester) async {
      final repository = LocalFallbackRepository.inMemory();
      final session = await repository.createChatSession('测试对话', '日常');
      await repository.addChatMessage(
        sessionId: session.id,
        role: 'assistant',
        content: 'The plane took off on time.',
      );
      final controller = AppController(repository: repository);
      await controller.initialize();
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.chat);
      await tester.pumpAndSettle();
      await tester.tap(find.text('收词').first);
      await tester.pumpAndSettle();
    }

    Finder dialogFields(WidgetTester tester) => find.descendant(
      of: find.byType(FDialog),
      matching: find.byType(EditableText),
    );

    testWidgets('typing a word fills the meaning from the dictionary', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(preloadDictionary);
      await openQuickAdd(tester);

      await tester.enterText(dialogFields(tester).at(0), 'abandon');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(_text(tester, dialogFields(tester).at(1)), contains('放弃'));

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a meaning the user typed is never overwritten', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(preloadDictionary);
      await openQuickAdd(tester);

      await tester.enterText(dialogFields(tester).at(1), '我的释义');
      await tester.enterText(dialogFields(tester).at(0), 'abandon');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(_text(tester, dialogFields(tester).at(1)), '我的释义');

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
