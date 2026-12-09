// The 短语 page and the 英语练习 hub: the hub's three modules, the review flow
// (answer → feedback → next), the browse filters and search, chips in one
// row, and no overflow on phone and desktop sizes.

// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/practice/english_practice_page.dart';
import 'package:lingox/features/practice/phrases/phrases_page.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

Future<AppController> _controller() async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  return controller;
}

/// Serves the phrase fixtures under their asset keys.
class _FixtureBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(await File(_path(key)).readAsBytes());

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      File(_path(key)).readAsString();

  static String _path(String key) =>
      'test/phrases/fixtures/${key.split('/').last}';
}

/// Serves no assets at all: every phrase set is missing.
class _MissingBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) => throw Exception('missing: $key');

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      throw Exception('missing: $key');
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _phone,
  bool hub = false,
  AssetBundle? bundle,
  String waitFor = '0 / 9',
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
          bundle: bundle ?? _FixtureBundle(),
          child: MediaQuery(
            data: MediaQueryData(size: size),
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
                  child: Navigator(
                    onGenerateRoute: (_) => PageRouteBuilder<void>(
                      pageBuilder: (_, _, _) => hub
                          ? EnglishPracticePage(controller: controller)
                          : PhrasesPage(controller: controller),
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
  if (!hub) {
    // Assets and the repository load asynchronously: wait for the first
    // question to be drawn (9 phrases in the fixtures, all new).
    await _waitUntil(tester, () => find.text(waitFor).evaluate().isNotEmpty);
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
  // Past the 100 ms press timeout of the last tap.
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

/// The Text widget with [text] (not the search field's own text).
Finder _label(String text) =>
    find.byWidgetPredicate((w) => w is Text && w.data == text);

/// The tab of the segmented control. The page title is also 短语 and comes
/// first in the tree, so the tab is the last match.
Finder _tab(String text) => _label(text).last;

void main() {
  testWidgets('the 英语练习 hub shows three modules, 短语 among them', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, hub: true);
    await _settle(tester);
    expect(
      find.byKey(const ValueKey('practice-module-translation')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('practice-module-confusables')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('practice-module-phrases')),
      findsOneWidget,
    );
    expect(find.text('短语'), findsOneWidget);
    expect(find.text('短语动词与牛津核心短语：小品词填空、释义选择'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review: answer, feedback, next; the answer is saved', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);

    // The first question is the particle quiz of the first phrasal verb.
    expect(find.textContaining('He gave'), findsOneWidget);
    await tester.tap(find.text('up'));
    await _settle(tester);
    expect(find.text('回答正确'), findsOneWidget);
    expect(find.text('放弃'), findsWidgets, reason: 'the detail panel and the similar list');
    expect(find.bySemanticsLabel(RegExp('熟悉度：未学 →')), findsOneWidget);

    await tester.tap(find.text('下一题'));
    await _settle(tester);
    expect(find.text('1 / 9'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final saved = await c.repository.listPhraseProgress();
    expect(saved.single.itemId, 'give-up');
    expect(saved.single.correct, 1);
  });

  testWidgets('browse: a set filter, search, and the detail page', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);
    await tester.tap(_tab('短语'));
    await _settle(tester);

    expect(_label('give up'), findsOneWidget);
    await tester.tap(_label('牛津短语'));
    await _settle(tester);
    expect(_label('a lot of'), findsOneWidget);
    expect(_label('give up'), findsNothing);

    // 全部 is in all three rows: the first one is the set row.
    await tester.tap(_label('全部').first);
    await _settle(tester);
    await tester.enterText(find.byType(EditableText), 'look');
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(_label('look after'), findsOneWidget);
    expect(_label('look for'), findsOneWidget);
    expect(_label('give up'), findsNothing);

    await tester.tap(_label('look after'));
    await _settle(tester);
    expect(find.text('照顾'), findsWidgets);
    expect(find.text('加入卡片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'with no phrase set the review shows the empty state, not an error',
    (tester) async {
      final c = await _controller();
      await _pump(tester, c, bundle: _MissingBundle(), waitFor: '还没有短语');
      expect(find.text('还没有短语'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [_phone, _desktop]) {
    testWidgets(
      'filter chips sit in one row (${size.width.toInt()}x${size.height.toInt()})',
      (tester) async {
        final c = await _controller();
        await _pump(tester, c, size: size);
        await tester.tap(_tab('短语'));
        await _settle(tester);

        // The set row, then the level row and the familiarity row.
        final set = find.widgetWithText(LxChip, '全部');
        expect(set, findsWidgets);
        final first = tester.getRect(find.byType(LxChip).first);
        final second = tester.getRect(find.byType(LxChip).at(1));
        expect(second.top, first.top, reason: 'chips are in one row');
        expect(first.width, lessThan(160));
        expect(find.widgetWithText(LxChip, 'A1'), findsOneWidget);
        expect(find.widgetWithText(LxChip, 'C1'), findsOneWidget);
        expect(find.widgetWithText(LxChip, '已收藏'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [_phone, _desktop]) {
    testWidgets(
      'no overflow on every view at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        final c = await _controller();
        await _pump(tester, c, size: size);
        expect(tester.takeException(), isNull);
        await tester.tap(_tab('短语'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await tester.tap(_tab('统计'));
        await _settle(tester);
        expect(find.text('总短语数'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('similar phrases: listed with meanings only after an answer', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);

    // Before the answer the feedback (and so the list) is not shown.
    expect(find.text('相似短语'), findsNothing);

    // The first question is give ___ up/in/out/away: 'in' is wrong.
    await tester.tap(find.text('in'));
    await _settle(tester);
    expect(find.text('相似短语'), findsOneWidget);
    expect(find.text('你的选择'), findsOneWidget);
    expect(find.text('正确'), findsOneWidget);
    expect(_label('give up'), findsWidgets);
    expect(_label('give in'), findsWidgets);
    expect(find.text('屈服，让步'), findsWidgets);
    expect(tester.takeException(), isNull);

    // The row adds a card, and then shows it is added.
    final row = find.byKey(const ValueKey('similar-give-up'));
    await tester.ensureVisible(row);
    await _settle(tester);
    await tester.tap(
      find.descendant(of: row, matching: find.byType(LxIconAction)),
    );
    await _settle(tester);
    expect(
      find.descendant(of: row, matching: find.byIcon(FIcons.check)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail page: 相似短语 opens the similar phrase', (tester) async {
    final c = await _controller();
    await _pump(tester, c);
    await tester.tap(_tab('短语'));
    await _settle(tester);
    await tester.tap(_label('look after'));
    await _settle(tester);

    expect(find.text('相似短语'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('similar-open-look-for')));
    await _settle(tester);
    expect(find.text('寻找'), findsWidgets);
    expect(find.text('加入卡片'), findsWidgets, reason: 'the page is pushed over the browse list');
    expect(tester.takeException(), isNull);
  });
}
