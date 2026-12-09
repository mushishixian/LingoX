// The 不规则动词 page and the 英语练习 hub: the hub's four modules, the
// review flow for choice and typed questions (per-field feedback, Enter moves
// between fields and submits), the phone keyboard inset, the 动词表 filters,
// search and detail, and no overflow on phone and desktop sizes.

// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart' as material;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/card_srs.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/features/practice/english_practice_page.dart';
import 'package:lingox/features/practice/irregular/irregular_page.dart';

import 'irregular_fixtures.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

Future<AppController> _controller() async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _phone,
  bool hub = false,
  double keyboard = 0,
  bool waitForFirst = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final compact = size.width < 600;
  await tester.pumpWidget(
    Localizations(
      locale: const Locale('zh'),
      delegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: DefaultAssetBundle(
          bundle: FixtureIrregularBundle(),
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              viewInsets: EdgeInsets.only(bottom: keyboard),
            ),
            child: FTheme(
              data: buildLingoTheme(
                controller.settings,
                Brightness.light,
                touch: compact,
              ),
              child: LxScope(
                glass: false,
                compact: compact,
                accent: controller.settings.themeColor,
                child: FToaster(
                  child: material.Scaffold(
                    body: Navigator(
                      onGenerateRoute: (_) => PageRouteBuilder<void>(
                        pageBuilder: (_, _, _) => hub
                            ? EnglishPracticePage(controller: controller)
                            : IrregularVerbsPage(controller: controller),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (!hub && waitForFirst) {
    await _waitUntil(tester, () => find.text('0 / 10').evaluate().isNotEmpty);
  }
}

/// Lets real asynchronous work (asset reads, repository saves) finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _waitUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: 'the page did not finish loading');
}

/// The Text widget with [text].
Finder _label(String text) =>
    find.byWidgetPredicate((w) => w is Text && w.data == text);

/// The tab of the segmented control. The page title is also 不规则动词 and
/// comes first in the tree, so the tab is the last match.
Finder _tab(String text) => _label(text).last;

/// The typed input number [i] (0 past, 1 participle) of the review.
Finder _field(int i) => find.descendant(
  of: find.byKey(ValueKey('practice-typed-$i')),
  matching: find.byType(EditableText),
);

/// A progress row due today, answered right once (so it is typed, not new).
PracticeProgress _due(String id) => PracticeProgress(
  itemId: id,
  schedule: CardSchedule(
    state: CardSrsState.review,
    step: null,
    stability: 10,
    difficulty: 5,
    due: DateTime.now().subtract(const Duration(hours: 1)),
    lastReview: DateTime.now().subtract(const Duration(days: 2)),
    reps: 1,
    lapses: 0,
  ),
  correct: 1,
  lastResult: 'right',
  introducedAt: DateTime.now().subtract(const Duration(days: 2)).toIso8601String(),
  updatedAt: DateTime.now().toUtc().toIso8601String(),
);

void main() {
  testWidgets('the 英语练习 hub shows four modules, 不规则动词 among them', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, hub: true);
    await _settle(tester);
    for (final id in ['translation', 'confusables', 'phrases', 'irregular']) {
      expect(
        find.byKey(ValueKey('practice-module-$id')),
        findsOneWidget,
        reason: id,
      );
    }
    expect(find.text('过去式与过去分词：拼写、选择、例句填空'), findsOneWidget);
    expect(find.text('10 个动词 · 已掌握 0 · 今日待复习 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review: a new verb is a choice; answer, feedback, next', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);

    expect(find.text('选择正确的形式'), findsOneWidget);
    expect(find.text('go 的过去式是？'), findsOneWidget);
    await tester.tap(find.text('went'));
    await _settle(tester);
    expect(find.text('回答正确'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('熟悉度：未学 →')), findsOneWidget);
    expect(find.text('ABC 型：fly-flew-flown, get-got-got'), findsWidgets);

    await tester.tap(find.text('下一题'));
    await _settle(tester);
    expect(find.text('1 / 10'), findsOneWidget);

    final saved = await c.repository.listIrregularProgress();
    expect(saved.single.itemId, 'go');
    expect(saved.single.correct, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typing: Enter moves to the next field, then submits', (
    tester,
  ) async {
    final c = await _controller();
    await c.repository.saveIrregularProgress(_due('have'));
    await _pump(tester, c);

    expect(find.text('have（有）'), findsOneWidget);
    expect(find.text('写出过去式和过去分词'), findsOneWidget);
    expect(find.text('过去式'), findsOneWidget);
    expect(find.text('过去分词'), findsOneWidget);

    await tester.enterText(_field(0), 'Had');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    // The first input is done: the second one has the cursor now.
    await tester.enterText(_field(1), 'had');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);

    expect(find.text('回答正确'), findsOneWidget);
    expect(find.text('正确'), findsNWidgets(2), reason: 'a mark per field');
    await tester.tap(find.text('下一题'));
    await _settle(tester);
    expect(find.text('1 / 10'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typing: a wrong field gets its own mark and the right form', (
    tester,
  ) async {
    final c = await _controller();
    await c.repository.saveIrregularProgress(_due('have'));
    await _pump(tester, c);

    await tester.enterText(_field(0), 'had');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    await tester.enterText(_field(1), 'hd');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);

    expect(find.text('回答错误，正确答案是 过去式 had，过去分词 had'), findsOneWidget);
    expect(find.text('正确'), findsOneWidget);
    expect(find.text('正确答案：had'), findsOneWidget);
    // The wrong one is queued again in this session.
    final saved = await c.repository.listIrregularProgress();
    expect(saved.single.wrong, 1);
  });

  testWidgets('the typed inputs keep the answer bar above the keyboard', (
    tester,
  ) async {
    final c = await _controller();
    await c.repository.saveIrregularProgress(_due('have'));
    await _pump(tester, c, keyboard: 300);
    await _settle(tester);

    expect(find.text('提交'), findsOneWidget);
    final bottom = tester.getBottomLeft(find.text('提交')).dy;
    expect(bottom, lessThanOrEqualTo(_phone.height - 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('动词表: pattern chips in one row, a filter, search and detail', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);
    await tester.tap(_tab('动词表'));
    await _settle(tester);

    final aaa = tester.getTopLeft(_label('AAA')).dy;
    expect(tester.getTopLeft(_label('ABB')).dy, aaa, reason: 'one row');
    expect(tester.getTopLeft(_label('AAB')).dy, aaa, reason: 'one row');
    expect(find.text('go'), findsOneWidget);

    await tester.tap(_label('ABB'));
    await _settle(tester);
    expect(find.text('learn'), findsOneWidget);
    expect(find.text('go'), findsNothing);

    await tester.tap(_label('全部').first);
    await _settle(tester);
    await tester.enterText(find.byType(EditableText).first, 'gone');
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(find.text('go'), findsOneWidget);
    expect(find.text('learn'), findsNothing);

    await tester.tap(find.text('go').first);
    await _settle(tester);
    expect(find.text('过去分词'), findsWidgets);
    expect(find.byType(LxSpeakButton), findsWidgets);
    expect(find.text('ABC 型：三个形式各不相同'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('统计 shows the distribution and the stats', (tester) async {
    final c = await _controller();
    await _pump(tester, c);
    await tester.tap(_tab('统计'));
    await _settle(tester);
    expect(find.text('熟悉度分布'), findsOneWidget);
    expect(find.text('总动词数'), findsOneWidget);
    expect(find.text('错误最多的动词'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [_phone, _desktop]) {
    testWidgets('no overflow on every tab at ${size.width.toInt()}', (
      tester,
    ) async {
      final c = await _controller();
      await _pump(tester, c, size: size);
      expect(tester.takeException(), isNull, reason: 'review $size');
      await tester.tap(_tab('动词表'));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'browse $size');
      await tester.tap(_tab('统计'));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'stats $size');
    });
  }
}
