import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/cards/card_editor_page.dart';

/// Editor fields in build order (front, back first). The '更多选项' fields
/// are collapsed for a new card, so fields cannot be counted from the end.
/// `_CardEditorPage` is private to its library, so match it by type name.
Finder _editorField(int index) {
  return find
      .descendant(
        of: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_CardEditorPage',
        ),
        matching: find.byType(EditableText),
      )
      .at(index);
}

Future<StudyCard> _addCard(LingoRepository repo, String front) {
  return repo.addStudyCard(
    source: 'manual',
    sourceLabel: '手动创建',
    category: WritingIssueCategory.vocabulary,
    front: front,
    back: 'back of $front',
  );
}

Future<({AppController controller, BuildContext context})> _pump(
  WidgetTester tester,
  LocalFallbackRepository repo,
) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = AppController(repository: repo);
  await controller.initialize();
  controller.setTab(LxTabs.cards);
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  final context = tester.element(find.text('卡片整理').first);
  return (controller: controller, context: context);
}

void main() {
  group('duplicate fronts', () {
    test('addStudyCard throws for a front that differs only in case and spacing',
        () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final first = await _addCard(repo, 'Take off');
      await expectLater(
        _addCard(repo, '  take   OFF '),
        throwsA(
          isA<DuplicateStudyCardException>().having(
            (e) => e.existing.id,
            'existing id',
            first.id,
          ),
        ),
      );
      expect(await repo.listStudyCards(), hasLength(1));
    });

    test('findStudyCardByFront normalizes and returns null when absent',
        () async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      final card = await _addCard(repo, 'Hello  there.');
      expect((await repo.findStudyCardByFront(' hello there. '))?.id, card.id);
      expect(await repo.findStudyCardByFront('goodbye'), isNull);
      expect(await repo.findStudyCardByFront('   '), isNull);
    });

    testWidgets('new card editor shows the duplicate and does not save',
        (tester) async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      await _addCard(repo, 'Take off');
      final env = await _pump(tester, repo);
      openCardEditor(env.context, controller: env.controller);
      await tester.pumpAndSettle();

      await tester.enterText(_editorField(0), 'take  off');
      await tester.enterText(_editorField(1), 'back');
      await tester.pump();
      await tester.tap(find.text('保存').last);
      await tester.pumpAndSettle();

      expect(find.text('已有正面相同的卡片：Take off'), findsOneWidget);
      expect(find.text('新建卡片'), findsOneWidget);
      expect(await repo.listStudyCards(), hasLength(1));
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('card delete confirmation', () {
    testWidgets('cancel keeps the card, delete removes it', (tester) async {
      final repo = LocalFallbackRepository.inMemory();
      await repo.init();
      await _addCard(repo, 'Keep me');
      final env = await _pump(tester, repo);

      await tester.tap(find.byIcon(FIcons.trash2).first);
      await tester.pumpAndSettle();
      expect(find.text('删除卡片？'), findsOneWidget);
      expect(find.text('删除后无法恢复（复习记录也会删除）。'), findsOneWidget);

      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(await repo.listStudyCards(), hasLength(1));

      await tester.tap(find.byIcon(FIcons.trash2).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(await repo.listStudyCards(), isEmpty);
      expect(env.controller, isNotNull);
    });
  });
}
