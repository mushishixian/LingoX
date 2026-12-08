import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/chat_reply.dart';
import 'package:lingox/core/state/app_controller.dart';

Finder _fieldNamed(String label) => find.descendant(
  of: find
      .ancestor(of: find.text(label), matching: find.byType(FTextField))
      .first,
  matching: find.byType(EditableText),
);

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

/// The 恢复默认 button in the same row as the chat prompt's save button (the
/// page has other 恢复默认 buttons in other sections).
Finder _restoreNearChatSave() {
  final candidates = find
      .ancestor(
        of: find.text('保存对话提示词'),
        matching: find.byWidgetPredicate(
          (w) => w is Wrap || w is Column || w is Row,
        ),
      )
      .evaluate();
  for (final c in candidates) {
    final found = find.descendant(
      of: find.byElementPredicate((e) => e == c),
      matching: find.text('恢复默认'),
    );
    if (found.evaluate().isNotEmpty) return found.first;
  }
  throw StateError('no 恢复默认 next to 保存对话提示词');
}

void main() {
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('global chat prompt: edit, save, restore default at $size', (
      tester,
    ) async {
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

      if (size.width < 600) {
        await _tapText(tester, 'AI 配置');
      } else {
        await tester.ensureVisible(find.text('AI 配置').last);
        await tester.tap(find.text('AI 配置').last);
        await tester.pumpAndSettle();
      }

      // Empty stored value: the field shows the built-in default.
      expect(controller.settings.chatGlobalPrompt, '');
      final field = _fieldNamed('全局对话提示词');
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(field).controller.text,
        kDefaultChatGlobalPrompt,
      );

      // Saving the default unchanged keeps it as '' so future defaults apply.
      await tester.tap(find.text('保存对话提示词').first);
      await tester.pumpAndSettle();
      expect(controller.settings.chatGlobalPrompt, '');

      tester.widget<EditableText>(field).controller.text = 'Be brief and dry.';
      await tester.pump();
      await tester.tap(find.text('保存对话提示词').first);
      await tester.pumpAndSettle();
      expect(controller.settings.chatGlobalPrompt, 'Be brief and dry.');

      await tester.ensureVisible(_restoreNearChatSave());
      await tester.pumpAndSettle();
      await tester.tap(_restoreNearChatSave());
      await tester.pumpAndSettle();
      expect(controller.settings.chatGlobalPrompt, '');
      expect(
        tester.widget<EditableText>(_fieldNamed('全局对话提示词')).controller.text,
        kDefaultChatGlobalPrompt,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
