// The 易混词 page: quiz flow (answer, feedback, next), browse search, the
// 加入卡片 duplicate toast, and no overflow on phone and desktop sizes.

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
import 'package:lingox/features/practice/confusables/confusables_page.dart';
import 'package:lingox/features/practice/confusables/confusables_browse.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

Future<AppController> _controller() async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  return controller;
}

/// Reads the bundled assets from the project folder.
class _FileBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(await File(key).readAsBytes());

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      File(key).readAsString();
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _phone,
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
          bundle: _FileBundle(),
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
                      pageBuilder: (_, _, _) =>
                          ConfusablesPage(controller: controller),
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
  // The bundled asset and the repository load asynchronously: wait for the
  // first question to be drawn.
  await _waitUntil(tester, () => find.text('0 / 10').evaluate().isNotEmpty);
}

/// Lets real asynchronous work (asset reads, repository saves) finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// Scrolls [list] to its end after the async work has finished, so the
/// bottom button is on screen.
Future<void> _scrollToEnd(WidgetTester tester, Finder list) async {
  await _settle(tester);
  await tester.drag(list, const Offset(0, -3000));
  await tester.pump(const Duration(seconds: 1));
  await _settle(tester);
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

void main() {
  testWidgets('quiz: answer, feedback, next question (phone)', (tester) async {
    final c = await _controller();
    await _pump(tester, c);

    expect(find.textContaining('might'), findsOneWidget);
    await tester.tap(find.text('affect'));
    await _settle(tester);

    expect(find.text('回答正确'), findsOneWidget);
    expect(find.text('辨析'), findsOneWidget);
    expect(find.text('下一题'), findsOneWidget);

    await tester.ensureVisible(_label('下一题'));
    await tester.tap(_label('下一题'));
    await tester.pump(const Duration(milliseconds: 200));
    await _settle(tester);
    expect(find.text('1 / 10'), findsOneWidget);
    expect(find.textContaining('teach'), findsNothing);
    expect(find.textContaining('expensive'), findsOneWidget);

    final saved = await tester.runAsync(c.repository.listConfusableProgress);
    expect(saved!.single.groupId, 'affect-effect');
    expect(saved.single.lastResult, 'right');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'quiz: a wrong answer shows the right word; Enter goes on (desktop)',
    (tester) async {
      final c = await _controller();
      await _pump(tester, c, size: _desktop);

      await tester.tap(find.text('effect'));
      await _settle(tester);
      expect(find.text('回答错误，正确答案是 affect'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(find.textContaining('expensive'), findsOneWidget);
      expect(find.text('1 / 10'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('browse: search filters the groups', (tester) async {
    final c = await _controller();
    await _pump(tester, c);

    await tester.tap(find.text('词组'));
    await _settle(tester);
    expect(_label('affect'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'borrow');
    // The search waits out its 250 ms debounce before filtering.
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(_label('borrow'), findsOneWidget);
    expect(_label('affect'), findsNothing);

    await tester.enterText(find.byType(EditableText), 'zzz-nothing');
    // The search waits out its 250 ms debounce before filtering.
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(find.text('没有匹配的词组'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('filter and daily-limit chips sit in one row ($size)', (
      tester,
    ) async {
      final c = await _controller();
      await _pump(tester, c, size: size);

      // Review: the 每日新词组 choices share one line. A phone keeps them
      // behind the tune button, in a sheet; the sheet is closed afterwards.
      final compact = size.width < 600;
      if (compact) {
        await tester.tap(find.byIcon(FIcons.slidersHorizontal));
        await _settle(tester);
      }
      final five = tester.getRect(find.widgetWithText(LxChip, '5'));
      final thirty = tester.getRect(find.widgetWithText(LxChip, '30'));
      expect(thirty.top, five.top);
      expect(five.width, lessThan(120));
      if (compact) {
        // Tap the barrier above the bottom sheet to dismiss it.
        await tester.tapAt(const Offset(20, 20));
        await _settle(tester);
      }

      await tester.tap(find.text('词组'));
      await _settle(tester);
      final chips = find.byType(LxChip);
      expect(chips, findsWidgets);
      final first = tester.getRect(chips.first);
      final second = tester.getRect(chips.at(1));
      expect(second.top, first.top, reason: 'chips are in one row');
      expect(first.width, lessThan(160));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('加入卡片 adds a card once, then the button shows it is added', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);

    await tester.tap(find.text('词组'));
    await _settle(tester);
    await tester.enterText(find.byType(EditableText), 'borrow');
    // The search waits out its 250 ms debounce before filtering.
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    await tester.tap(_label('borrow'));
    await _settle(tester);

    final detailList = find.descendant(
      of: find.byType(ConfusableDetailPage),
      matching: find.byType(Scrollable),
    );
    // The detail page loads its study status asynchronously and grows, so
    // scroll to the end once the load has finished, then tap the button.
    await _scrollToEnd(tester, detailList);
    await tester.tap(find.text('加入卡片'));
    await _settle(tester);

    // The button turns into a disabled 已加入卡片, so a second tap cannot add
    // a duplicate. (The .exists toast is covered in confusable_card_test.dart.)
    final added = find.widgetWithText(FButton, '已加入卡片');
    expect(added, findsOneWidget);
    expect(tester.widget<FButton>(added).onPress, isNull);

    final cards = await tester.runAsync(c.repository.listStudyCards);
    final confusableCards = cards!.where((card) => card.tags.contains('易混词'));
    expect(confusableCards, hasLength(1));
    expect(confusableCards.single.front, startsWith('辨析：'));
    expect(confusableCards.single.front, contains('borrow'));
    expect(confusableCards.single.tags, contains('易混词'));
    // Let the toasts time out so no timers are left pending.
    await tester.pump(const Duration(seconds: 10));
  });

  for (final size in [_phone, _desktop]) {
    testWidgets(
      'no overflow on every view at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        final c = await _controller();
        await _pump(tester, c, size: size);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('词组'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('统计'));
        await _settle(tester);
        expect(find.text('总组数'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
