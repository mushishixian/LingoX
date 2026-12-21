import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/features/cards/card_editor_page.dart';

/// Editable fields of the editor page only (the cards page underneath has
/// its own search field), in build order: front and back now come first,
/// followed by whatever is shown (tag input, and the collapsed '更多选项'
/// fields only when expanded).

Future<({AppController controller, BuildContext context})> _pump(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final repo = LocalFallbackRepository.inMemory();
  final controller = AppController(repository: repo);
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(ankiEnabled: true),
  );
  controller.setTab(LxTabs.cards);
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  final context = tester.element(find.text('卡片整理').first);
  return (controller: controller, context: context);
}

/// Opens the editor without waiting for it to close; pump afterwards.
Future<StudyCard?> _open(
  BuildContext context,
  AppController controller, {
  StudyCard? existing,
}) => openCardEditor(context, controller: controller, existing: existing);

Finder _field(int index) {
  // `_CardEditorPage` is private to its library, so match it by type name.
  // Its descendant EditableTexts are in build order: 0 = front, 1 = back.
  final editorFields = find.descendant(
    of: find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_CardEditorPage',
    ),
    matching: find.byType(EditableText),
  );
  return editorFields.at(index);
}

const _front = 0;
const _back = 1;

Future<void> _tapSave(WidgetTester tester) async {
  await tester.tap(find.text('保存').last);
  await tester.pumpAndSettle();
  // Let toast timers finish so the test does not end with pending timers.
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  testWidgets('creating a card saves a manual card with the LingoX tag', (
    tester,
  ) async {
    final env = await _pump(tester);
    final result = _open(env.context, env.controller);
    await tester.pumpAndSettle();

    expect(find.text('新建卡片'), findsOneWidget);
    await tester.enterText(_field(_front), 'What is **this**?');
    await tester.enterText(_field(_back), '  It is a test.\nSecond line.  ');
    await tester.pump();
    await _tapSave(tester);

    final cards = await env.controller.repository.listStudyCards();
    expect(cards, hasLength(1));
    final card = cards.single;
    expect(card.source, 'manual');
    expect(card.sourceLabel, '手动创建');
    expect(card.front, 'What is **this**?');
    expect(card.back, 'It is a test.\nSecond line.');
    expect(card.tags, ['LingoX']);
    expect(card.typingAnswer, isNull);
    expect(card.srs, isNull);
    expect(await result, isNotNull);
  });

  testWidgets('bold wraps the selected text', (tester) async {
    final env = await _pump(tester);
    _open(env.context, env.controller);
    await tester.pumpAndSettle();

    await tester.enterText(_field(_front), 'hello world');
    await tester.pump();
    final editable = tester.widget<EditableText>(_field(_front));
    editable.controller.selection = const TextSelection(
      baseOffset: 6,
      extentOffset: 11,
    );
    await tester.pump();

    await tester.tap(find.byIcon(FIcons.bold).first);
    await tester.pumpAndSettle();

    expect(editable.controller.text, 'hello **world**');
    expect(
      editable.controller.selection,
      const TextSelection(baseOffset: 8, extentOffset: 13),
    );
  });

  testWidgets('bold without a selection leaves the cursor between markers', (
    tester,
  ) async {
    final env = await _pump(tester);
    _open(env.context, env.controller);
    await tester.pumpAndSettle();

    final editable = tester.widget<EditableText>(_field(_front));
    await tester.tap(find.byIcon(FIcons.bold).first);
    await tester.pumpAndSettle();

    expect(editable.controller.text, '****');
    expect(
      editable.controller.selection,
      const TextSelection.collapsed(offset: 2),
    );
  });

  testWidgets('editing keeps the review schedule of an existing card', (
    tester,
  ) async {
    final env = await _pump(tester);
    final repo = env.controller.repository;
    final created = await repo.addStudyCard(
      source: 'chat',
      sourceLabel: 'AI对话',
      category: WritingIssueCategory.tense,
      front: 'Old front',
      back: 'Old back',
    );
    final now = DateTime.now().toUtc();
    final schedule = CardSchedule(
      state: CardSrsState.review,
      step: null,
      stability: 5,
      difficulty: 4,
      due: now.add(const Duration(days: 3)),
      lastReview: now,
      reps: 2,
      lapses: 1,
    );
    await repo.saveCardReview(
      created.id,
      schedule: schedule,
      log: CardReviewLog(
        id: 'log-1',
        rating: CardRating.good,
        stateBefore: CardSrsState.newCard,
        reviewedAt: now,
      ),
    );
    final stored = (await repo.listStudyCards()).single;

    _open(env.context, env.controller, existing: stored);
    await tester.pumpAndSettle();
    expect(find.text('编辑卡片'), findsOneWidget);
    expect(find.text('复习进度'), findsOneWidget);
    expect(find.text('3 天后'), findsWidgets);
    expect(find.text('2'), findsWidgets);

    await tester.enterText(_field(_front), 'New front');
    await tester.pump();
    await _tapSave(tester);

    final saved = (await repo.listStudyCards()).single;
    expect(saved.front, 'New front');
    expect(saved.srs, isNotNull);
    expect(saved.srs!.reps, 2);
    expect(saved.srs!.lapses, 1);
    expect(saved.srs!.stability, 5);
    expect(saved.srs!.due, schedule.due);
  });

  testWidgets('editing the AI 补充解释 block syncs the stored supplement', (
    tester,
  ) async {
    final env = await _pump(tester);
    final repo = env.controller.repository;
    await repo.saveAiWordInfo(
      AiWordInfo(
        word: 'abandon',
        supplements: const ['旧补充'],
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: '手动创建',
      category: WritingIssueCategory.vocabulary,
      front: 'abandon',
      back: 'vt. 放弃\n\nAI 补充解释：\n- 旧补充',
      tags: const ['LingoX', 'AI补充'],
    );
    final stored = (await repo.listStudyCards()).single;

    _open(env.context, env.controller, existing: stored);
    await tester.pumpAndSettle();
    await tester.enterText(
      _field(_back),
      'vt. 放弃\n\nAI 补充解释：\n- **新补充**\n第二行',
    );
    await tester.pump();
    await _tapSave(tester);

    final info = await repo.getAiWordInfo('abandon');
    expect(info?.supplements, ['**新补充**\n第二行']);
    final card = (await repo.listStudyCards()).single;
    expect(card.back, 'vt. 放弃\n\nAI 补充解释：\n- **新补充**\n第二行');
    expect(tester.takeException(), isNull);
  });

  testWidgets('advanced section is collapsed until expanded', (tester) async {
    final env = await _pump(tester, size: const Size(390, 844));
    final repo = env.controller.repository;
    await repo.addStudyCard(
      source: 'chat',
      sourceLabel: 'AI对话',
      category: WritingIssueCategory.spelling,
      front: 'Front',
      back: 'Back',
      tags: const ['LingoX'],
    );
    final stored = (await repo.listStudyCards()).single;

    _open(env.context, env.controller, existing: stored);
    await tester.pumpAndSettle();
    expect(find.text('Anki Note ID'), findsNothing);
    expect(find.text('新卡片，尚未复习'), findsOneWidget);

    await tester.ensureVisible(find.text('更多选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更多选项'));
    await tester.pumpAndSettle();
    expect(find.text('Anki Note ID'), findsOneWidget);
    expect(find.text('创建时间'), findsOneWidget);
    expect(find.text('修改时间'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty front or back shows the validation toast and does not save', (
    tester,
  ) async {
    final env = await _pump(tester);
    _open(env.context, env.controller);
    await tester.pumpAndSettle();

    await _tapSave(tester);
    expect(find.text('正面和背面不能为空'), findsWidgets);
    expect(await env.controller.repository.listStudyCards(), isEmpty);
    expect(find.text('新建卡片'), findsOneWidget);

    await tester.enterText(_field(_front), 'Only front');
    await tester.pump();
    await _tapSave(tester);
    expect(find.text('正面和背面不能为空'), findsWidgets);
    expect(await env.controller.repository.listStudyCards(), isEmpty);
    expect(find.text('新建卡片'), findsOneWidget);
  });

  testWidgets('leaving with unsaved changes asks before discarding', (
    tester,
  ) async {
    final env = await _pump(tester);
    _open(env.context, env.controller);
    await tester.pumpAndSettle();

    await tester.enterText(_field(_front), 'draft');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);

    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('新建卡片'), findsOneWidget);
  });

  testWidgets('phone shows per-field preview toggles and no overflow', (
    tester,
  ) async {
    final env = await _pump(tester, size: const Size(390, 844));
    _open(env.context, env.controller);
    await tester.pumpAndSettle();

    expect(find.byType(LxMarkdown), findsNothing);
    expect(find.byIcon(FIcons.eye), findsNWidgets(2));
    expect(tester.takeException(), isNull);

    await tester.enterText(_field(_front), '# Title');
    await tester.enterText(_field(_back), 'Body');
    await tester.pump();
    await tester.tap(find.byIcon(FIcons.eye).first);
    await tester.pumpAndSettle();

    expect(find.byType(LxMarkdown), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop shows side-by-side preview and no overflow', (
    tester,
  ) async {
    final env = await _pump(tester, size: const Size(1280, 800));
    _open(env.context, env.controller);
    await tester.pumpAndSettle();

    expect(find.text('预览'), findsNWidgets(2));
    expect(find.text('编辑'), findsNothing);
    await tester.enterText(_field(_front), '**bold**');
    await tester.enterText(_field(_back), 'Body');
    await tester.pump();
    expect(find.byType(LxMarkdown), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  group('朗读', () {
    List<String> editorSpeech(WidgetTester tester) => tester
        .widgetList<LxSpeakButton>(
          find.byWidgetPredicate(
            (w) => w is LxSpeakButton && (w.id ?? '').startsWith('card-editor:'),
          ),
        )
        .map((b) => b.text)
        .toList();

    testWidgets('front and back fields each get a speaker for their English',
        (tester) async {
      final env = await _pump(tester);
      final card = await env.controller.repository.addStudyCard(
        source: 'manual',
        sourceLabel: 'test',
        category: WritingIssueCategory.vocabulary,
        front: 'apple',
        back: 'banana',
      );
      _open(env.context, env.controller, existing: card);
      await tester.pumpAndSettle();
      expect(editorSpeech(tester), ['apple', 'banana']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('list rows get a speaker and fit a 390 wide phone',
        (tester) async {
      final env = await _pump(tester, size: const Size(390, 844));
      await env.controller.repository.addStudyCard(
        source: 'manual',
        sourceLabel: 'test',
        category: WritingIssueCategory.vocabulary,
        front: 'apple',
        back: '苹果',
      );
      env.controller.notifyCardsChanged();
      await tester.pumpAndSettle();
      final rowSpeakers = find.byWidgetPredicate(
        (w) => w is LxSpeakButton && (w.id ?? '').startsWith('card-list:'),
      );
      expect(rowSpeakers, findsOneWidget);
      expect(tester.widget<LxSpeakButton>(rowSpeakers).text, 'apple');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a Chinese-only back shows no speaker for that field',
        (tester) async {
      final env = await _pump(tester, size: const Size(390, 844));
      final card = await env.controller.repository.addStudyCard(
        source: 'manual',
        sourceLabel: 'test',
        category: WritingIssueCategory.vocabulary,
        front: 'apple',
        back: '苹果',
      );
      _open(env.context, env.controller, existing: card);
      await tester.pumpAndSettle();
      expect(editorSpeech(tester), ['apple', '']);
      expect(tester.takeException(), isNull);
    });
  });
}
