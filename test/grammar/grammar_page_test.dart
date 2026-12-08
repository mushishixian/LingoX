// The 语法 page and the 英语练习 hub: the hub lists 语法, the review flow
// (answer, feedback, next; keyboard on desktop), 语法点 search and detail (a
// long sentence wraps), and no overflow on phone and desktop sizes. The
// bundled asset is read from the project folder.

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
import 'package:lingox/features/practice/grammar/grammar_detail.dart';
import 'package:lingox/features/practice/grammar/grammar_page.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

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
  bool hub = false,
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
                      pageBuilder: (_, _, _) => hub
                          ? EnglishPracticePage(controller: controller)
                          : GrammarPage(controller: controller),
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
    // The bundled asset and the repository load asynchronously: wait for the
    // first question to be drawn.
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

/// The Text widget with [text] (not the search field's own text).
Finder _label(String text) =>
    find.byWidgetPredicate((w) => w is Text && w.data == text);

/// The Text widget whose text starts with [prefix].
Finder _startsWith(String prefix) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').startsWith(prefix),
);

void main() {
  testWidgets('the 英语练习 hub lists 语法', (tester) async {
    final c = await _controller();
    await _pump(tester, c, hub: true);
    await _settle(tester);
    expect(find.byKey(const ValueKey('practice-module-grammar')), findsOneWidget);
    expect(_label('语法'), findsOneWidget);
    // The summary parses the bundled set first: wait for its line.
    await _waitUntil(
      tester,
      () => find.textContaining('题 · 已掌握 0 · 今日待复习').evaluate().isNotEmpty,
    );
    expect(
      find.textContaining('题 · 已掌握 0 · 今日待复习'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('quiz: answer, feedback, next question (phone)', (tester) async {
    final c = await _controller();
    await _pump(tester, c);

    await tester.tap(find.byType(PracticeOptionTile).first);
    await _settle(tester);
    expect(find.textContaining('回答'), findsOneWidget);
    expect(find.text('下一题'), findsOneWidget);

    await tester.ensureVisible(_label('下一题'));
    await tester.tap(_label('下一题'));
    await tester.pump(const Duration(milliseconds: 200));
    await _settle(tester);
    expect(find.text('1 / 10'), findsOneWidget);

    final saved = await tester.runAsync(c.repository.listGrammarProgress);
    expect(saved, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('quiz: answer by key 1, Enter goes on (desktop)', (tester) async {
    final c = await _controller();
    await _pump(tester, c, size: _desktop);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await _settle(tester);
    expect(find.textContaining('回答'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(find.text('1 / 10'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [_phone, _desktop]) {
    testWidgets(
      'no overflow on every view at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        final c = await _controller();
        await _pump(tester, c, size: size);
        expect(tester.takeException(), isNull);
        await tester.tap(_label('语法点'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await tester.tap(_label('统计'));
        await _settle(tester);
        expect(find.text('总语法题数'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('语法点: search filters the list; a long sentence opens its detail', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);

    await tester.tap(_label('语法点'));
    await _settle(tester);
    expect(_startsWith('He goes to school.'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'Engineering');
    // The search waits out its 250 ms debounce before filtering.
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(_startsWith('He goes to school.'), findsNothing);
    final long = _startsWith('Engineering academic college:');
    expect(long, findsOneWidget);

    // The 25-word sentence wraps on the phone, and its note shows on the
    // detail page.
    await tester.tap(long);
    await _settle(tester);
    expect(find.byType(GrammarDetailPanel), findsOneWidget);
    expect(find.textContaining('possessive pronoun'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('语法点: a search with no match shows the empty message', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c);

    await tester.tap(_label('语法点'));
    await _settle(tester);
    await tester.enterText(find.byType(EditableText), 'zzz-nothing');
    // The search waits out its 250 ms debounce before filtering.
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(find.text('没有匹配的语法题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
