import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

void main() {
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('收词 in AI对话 saves a study card at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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

      final fields = find.descendant(
        of: find.byType(FDialog),
        matching: find.byType(EditableText),
      );
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.at(0), 'take off');
      await tester.enterText(fields.at(1), '起飞');
      await tester.pump();

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final cards = await repository.listStudyCards();
      expect(cards, hasLength(1));
      expect(cards.single.front, 'take off');
      // The shared word-card template: the typed meaning and the dialogue
      // context sentence as the (first) example; dictionary sections are
      // added when the hit was available.
      expect(cards.single.back, contains('起飞'));
      expect(
        cards.single.back,
        contains('> The plane took off on time.'),
      );
      expect(cards.single.source, 'chat');
      expect(find.text('已加入卡片，可在卡片复习中复习'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
