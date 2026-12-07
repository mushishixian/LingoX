import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/ai_query/ai_query_page.dart';

const _answer =
    '【要点】take off 有起飞、脱下、成功等含义。\n'
    '1) 起飞：The plane took off on time.\n'
    '2) 脱下：Please take off your shoes.';

AiQueryRecord _sampleRecord() => AiQueryRecord(
  id: 1700000000000001,
  modeId: 'word',
  modeName: '查词',
  question: 'take off',
  answer: _answer,
  cards: const [
    AiQueryCard(
      question: 'take off 的常见义项有哪些？',
      answer: '起飞、脱下、成功。',
      typingAnswer: 'take off',
      category: WritingIssueCategory.vocabulary,
    ),
    AiQueryCard(
      question: '“脱下”用英文怎么说？',
      answer: 'take off（后接宾语时可放中间）。',
      category: WritingIssueCategory.grammar,
    ),
  ],
  createdAt: DateTime.now().toIso8601String(),
);

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<AppController> _controllerWith(
  LingoRepository repository, {
  bool withRecord = false,
}) async {
  if (withRecord) await repository.saveAiQuery(_sampleRecord());
  final controller = AppController(repository: repository);
  await controller.initialize();
  return controller;
}

void main() {
  testWidgets('AI查询 renders on phone and desktop viewports', (tester) async {
    for (final size in const [Size(390, 844), Size(1280, 800)]) {
      _useViewport(tester, size);
      final controller = await _controllerWith(
        LocalFallbackRepository.inMemory(),
      );

      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.query);
      await tester.pumpAndSettle();

      expect(find.text('AI查询'), findsWidgets, reason: '$size');
      expect(find.text('有什么想问的？'), findsOneWidget, reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');

      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('no mode chips: the input asks the question directly', (
    tester,
  ) async {
    for (final size in const [Size(390, 844), Size(1280, 800)]) {
      _useViewport(tester, size);
      final controller = await _controllerWith(
        LocalFallbackRepository.inMemory(),
      );

      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.query);
      await tester.pumpAndSettle();

      final page = find.byType(AiQueryPage);
      expect(
        find.descendant(of: page, matching: find.byType(LxChip)),
        findsNothing,
        reason: '$size',
      );
      expect(
        find.text('直接提问：查单词、问语法、贴句子纠错……'),
        findsOneWidget,
        reason: '$size',
      );
      expect(find.textContaining('输入单词或短语'), findsNothing, reason: '$size');
      if (size.width < 768) {
        expect(find.text('AI 会自动判断问题类型'), findsOneWidget);
      } else {
        expect(find.textContaining('AI 自动判断类型 · '), findsOneWidget);
      }
      expect(tester.takeException(), isNull, reason: '$size');

      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('opening a saved record shows the answer and suggested cards', (
    tester,
  ) async {
    _useViewport(tester, const Size(1280, 800));
    final repository = LocalFallbackRepository.inMemory();
    final controller = await _controllerWith(repository, withRecord: true);

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.query);
    await tester.pumpAndSettle();

    // Desktop history pane lists the saved record; tapping it opens it.
    await tester.tap(find.text('take off').first);
    await tester.pumpAndSettle();

    expect(find.text(_answer), findsOneWidget);
    expect(find.text('推荐卡片'), findsOneWidget);
    expect(find.text('加入卡片'), findsNWidgets(2));

    // The dictionary entry above can push the button below the fold.
    await tester.ensureVisible(find.text('加入卡片').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入卡片').first);
    await tester.pump();
    await tester.pumpAndSettle();

    final cards = await repository.listStudyCards();
    expect(cards, hasLength(1));
    expect(cards.single.source, 'query');
    expect(cards.single.front, 'take off 的常见义项有哪些？');
    expect(find.text('已加入'), findsOneWidget);
    expect(find.text('加入卡片'), findsOneWidget);

    // Let the toast timers finish before the test ends.
    await tester.pump(const Duration(seconds: 6));
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending record from the popup is selected after reload', (
    tester,
  ) async {
    _useViewport(tester, const Size(1280, 800));
    final repository = LocalFallbackRepository.inMemory();
    final older = _sampleRecord();
    final newer = AiQueryRecord(
      id: older.id + 1,
      modeId: 'word',
      modeName: '查词',
      question: 'run out',
      answer: '耗尽；用完。',
      createdAt: DateTime.now()
          .add(const Duration(minutes: 1))
          .toIso8601String(),
    );
    await repository.saveAiQuery(older);
    await repository.saveAiQuery(newer);
    final controller = await _controllerWith(repository);

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.query);
    await tester.pumpAndSettle();

    controller.showQueryRecord(older.id);
    await tester.pumpAndSettle();

    expect(find.text(_answer), findsOneWidget);
    expect(controller.pendingQueryRecordId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a record saved by the popup shows up in the history', (
    tester,
  ) async {
    _useViewport(tester, const Size(1280, 800));
    final repository = LocalFallbackRepository.inMemory();
    final controller = await _controllerWith(repository);

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.query);
    await tester.pumpAndSettle();
    expect(find.text('take off'), findsNothing);

    await repository.saveAiQuery(_sampleRecord());
    controller.notifyQueriesChanged();
    await tester.pumpAndSettle();

    expect(find.text('take off'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('template manager saves and restores a built-in prompt', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    final controller = await _controllerWith(
      LocalFallbackRepository.inMemory(),
    );

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.query);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(FIcons.slidersHorizontal));
    await tester.pumpAndSettle();

    // The sheet lists the modes; the last 查词 is the one in the sheet.
    await tester.tap(find.text('查词').last);
    await tester.pumpAndSettle();

    final promptField = find.byKey(const ValueKey('ai-query-template-prompt'));
    await tester.enterText(
      find.descendant(of: promptField, matching: find.byType(EditableText)),
      '请用一句话解释这个单词。',
    );
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(controller.settings.aiQueryPromptOverrides['word'], '请用一句话解释这个单词。');

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    await tester.tap(find.text('查词').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();

    expect(
      controller.settings.aiQueryPromptOverrides.containsKey('word'),
      isFalse,
    );
    await tester.pump(const Duration(seconds: 6));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a custom template cannot be saved without 适用场景', (tester) async {
    _useViewport(tester, const Size(390, 844));
    final controller = await _controllerWith(
      LocalFallbackRepository.inMemory(),
    );

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.query);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(FIcons.slidersHorizontal));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建模板'));
    await tester.pumpAndSettle();

    // The page's own query input is still in the tree under the sheet, so the
    // editor fields are found through their hint text instead.
    Finder editableOf(Finder field) =>
        find.descendant(of: field, matching: find.byType(EditableText));
    Finder fieldWithHint(String hint) =>
        find.ancestor(of: find.text(hint), matching: find.byType(FTextField));

    await tester.enterText(editableOf(fieldWithHint('例如 同义词辨析')), '商务邮件');
    await tester.enterText(
      editableOf(find.byKey(const ValueKey('ai-query-template-prompt'))),
      '检查邮件语气是否得体。',
    );
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('请填写适用场景'), findsOneWidget);
    expect(controller.settings.aiQueryCustomModes, isEmpty);

    await tester.pump(const Duration(seconds: 6));
    expect(tester.takeException(), isNull);
  });
}
