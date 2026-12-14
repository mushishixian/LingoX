// The 题型 setting of the review: the chips change the kind of the next
// question only (the current one stays), a fixed kind a question does not
// support shows the fallback note, and a phone keeps the settings in a sheet
// with the chips on one row.

// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/practice/confusables/confusables_review.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

/// A group with no quizzes: only meaning questions (no input form).
final _noQuizGroup = ConfusableGroup.fromJson({
  'id': 'lend-borrow-test',
  'words': [
    {
      'word': 'lend',
      'pos': 'verb',
      'meaningZh': '借出，把东西给别人用',
      'example': 'Can you lend me a pen?',
      'exampleZh': '你能借我一支笔吗？',
    },
    {
      'word': 'borrow',
      'pos': 'verb',
      'meaningZh': '借入，向别人借',
      'example': 'May I borrow your bike?',
      'exampleZh': '我能借你的自行车吗？',
    },
  ],
  'note': <String>[],
  'quizzes': <Map<String, dynamic>>[],
});

/// A group with one sentence quiz (input and true/false both possible).
final _sentenceGroup = ConfusableGroup.fromJson({
  'id': 'affect-effect-test',
  'words': [
    {
      'word': 'affect',
      'pos': 'verb',
      'meaningZh': '影响',
      'example': 'Rain will affect the game.',
      'exampleZh': '雨会影响比赛。',
    },
    {
      'word': 'effect',
      'pos': 'noun',
      'meaningZh': '效果，结果',
      'example': 'The effect was clear.',
      'exampleZh': '效果很明显。',
    },
  ],
  'note': <String>['affect 多作动词，effect 多作名词。'],
  'quizzes': [
    {
      'sentence': 'Rain will ___ the game.',
      'answer': 'affect',
      'explanationZh': '动词：影响。',
    },
  ],
});

/// Reads the bundled assets from the project folder.
class _FileBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(await File(key).readAsBytes());

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      File(key).readAsString();
}

Future<AppController> _controller({String confusableQuizKind = 'auto'}) async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  if (confusableQuizKind != 'auto') {
    await controller.updateSettings(
      controller.settings.copyWith(confusableQuizKind: confusableQuizKind),
    );
  }
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller,
  List<ConfusableGroup> groups, {
  Size size = _desktop,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final compact = size.width < 600;
  final review = ConfusableReviewView(
    controller: controller,
    groups: groups,
    progress: const {},
    onProgress: (_) {},
  );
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
            // A navigator, so that the phone sheet has a route to open on.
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
                      pageBuilder: (_, __, ___) => review,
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
  await tester.pump(const Duration(milliseconds: 10));
}

/// Lets real asynchronous work (repository reads and saves) finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// Lets a route or sheet finish its animation.
Future<void> _animate(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder get _meaningPrompt => find.text('这个意思对应哪个词？');

Finder get _typedField => find.descendant(
  of: find.byKey(const ValueKey('practice-typed-0')),
  matching: find.byType(EditableText),
);

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

/// Answers the meaning question wrong-or-right by a click, then Enter.
Future<void> _answerLendAndNext(WidgetTester tester) async {
  await tester.tap(find.text('lend'));
  await _settle(tester);
  expect(find.textContaining('回答'), findsOneWidget);
  await _press(tester, LogicalKeyboardKey.enter);
}

void main() {
  testWidgets('desktop: 判断 keeps the current question and the next one is true/false', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup, _sentenceGroup]);
    await _settle(tester);
    expect(_meaningPrompt, findsOneWidget);

    await tester.tap(find.text('判断'));
    await _settle(tester);
    expect(c.settings.confusableQuizKind, 'trueFalse');
    // The current question did not change.
    expect(_meaningPrompt, findsOneWidget);
    expect(find.text(kTrueLabel), findsNothing);
    expect(tester.takeException(), isNull);

    await _answerLendAndNext(tester);
    expect(_meaningPrompt, findsNothing);
    expect(find.text(kTrueLabel), findsOneWidget);
    expect(find.text(kFalseLabel), findsOneWidget);
    expect(find.textContaining('不支持'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: 填写 keeps the current question and the next one has an input', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup, _sentenceGroup]);
    await _settle(tester);

    await tester.tap(find.text('填写'));
    await _settle(tester);
    expect(c.settings.confusableQuizKind, 'input');
    expect(_meaningPrompt, findsOneWidget);
    expect(_typedField, findsNothing);
    expect(tester.takeException(), isNull);

    await _answerLendAndNext(tester);
    expect(_meaningPrompt, findsNothing);
    expect(_typedField, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: a fixed 填写 on a question without a form shows the fallback note', (
    tester,
  ) async {
    final c = await _controller(confusableQuizKind: 'input');
    await _pump(tester, c, [_noQuizGroup]);
    await _settle(tester);

    expect(_meaningPrompt, findsOneWidget);
    expect(find.text('此题不支持填写，已改为选择题'), findsOneWidget);
    expect(_tilesOf(tester), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: a fixed 判断 on a question with two words is a true/false question, no note', (
    tester,
  ) async {
    final c = await _controller(confusableQuizKind: 'trueFalse');
    await _pump(tester, c, [_noQuizGroup]);
    await _settle(tester);

    expect(find.text(kTrueLabel), findsOneWidget);
    expect(find.text(kFalseLabel), findsOneWidget);
    expect(find.textContaining('不支持'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone 390x844: no overflow, the settings sit behind one button', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup, _sentenceGroup], size: _phone);
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('题型'), findsNothing);
    expect(find.byIcon(FIcons.slidersHorizontal), findsOneWidget);
  });

  testWidgets('phone 390x844: the sheet shows the four 题型 chips on one row', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup, _sentenceGroup], size: _phone);
    await _settle(tester);

    await tester.tap(find.byIcon(FIcons.slidersHorizontal));
    await _animate(tester);
    expect(tester.takeException(), isNull);

    final tops = [
      for (final label in ['自动', '选择', '判断', '填写'])
        tester.getTopLeft(find.text(label)).dy,
    ];
    expect(tops.toSet().length, 1, reason: 'the four chips share one row');
    expect(find.text('题型'), findsOneWidget);
    expect(find.text('每日新词组'), findsOneWidget);

    await tester.tap(find.text('判断'));
    await _settle(tester);
    expect(c.settings.confusableQuizKind, 'trueFalse');
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: the show-examples switch toggles the shared setting', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup]);
    await _settle(tester);

    expect(find.text('单词/词组显示例句'), findsOneWidget);
    expect(c.settings.reviewShowExamples, isFalse);

    await tester.tap(find.byType(FSwitch));
    await _settle(tester);
    expect(c.settings.reviewShowExamples, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: the settings sheet carries the show-examples switch', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup], size: _phone);
    await _settle(tester);

    await tester.tap(find.byIcon(FIcons.slidersHorizontal));
    await _animate(tester);
    expect(find.text('单词/词组显示例句'), findsOneWidget);

    await tester.tap(find.byType(FSwitch));
    await _settle(tester);
    expect(c.settings.reviewShowExamples, isTrue);
    expect(tester.takeException(), isNull);
  });
}

/// The option tiles on the screen (choice questions have 2 here).
int _tilesOf(WidgetTester tester) =>
    find.byType(PracticeOptionTile).evaluate().length;
