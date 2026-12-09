// Widget flows of the shared review (through 易混词): a click, a number key or
// a typed answer, then Enter goes to the next question; true/false and input
// questions; and the phone layout with the answer bar at the bottom.

// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_question.dart';
import 'package:lingox/features/practice/confusables/confusables_review.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

import 'practice_test_support.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

/// A group with no quizzes: only meaning questions.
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

/// A group with one sentence quiz.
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
  AppController controller,
  List<ConfusableGroup> groups, {
  Size size = _phone,
  Map<String, PracticeProgress> progress = const {},
  double keyboard = 0,
  ValueChanged<PracticeProgress>? onProgress,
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
                  child: ConfusableReviewView(
                    controller: controller,
                    groups: groups,
                    progress: progress,
                    onProgress: onProgress ?? (_) {},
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

/// Lets real asynchronous work (repository reads) finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// A group whose progress is due and at [stability].
PracticeProgress _due(String id, {required double stability, int correct = 1}) =>
    practiceProgressAt(id, stability: stability, correct: correct);

/// The options or 对/错 tiles: the tile's text, in order.
Finder get _tiles => find.byType(PracticeOptionTile);

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

void main() {
  testWidgets('desktop: a click on an option, then Enter, shows the next question', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup, _sentenceGroup], size: _desktop);
    await _settle(tester);

    expect(find.text('这个意思对应哪个词？'), findsOneWidget);
    await tester.tap(find.text('lend'));
    await _settle(tester);
    expect(find.textContaining('回答'), findsOneWidget);

    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.textContaining('回答'), findsNothing);
    expect(find.text('这个意思对应哪个词？'), findsNothing);
    expect(find.text('Enter'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: a number key answers, then numpad Enter goes on', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup, _sentenceGroup], size: _desktop);
    await _settle(tester);

    await _press(tester, LogicalKeyboardKey.digit1);
    expect(find.textContaining('回答'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.numpadEnter);
    expect(find.textContaining('回答'), findsNothing);
    expect(find.text('这个意思对应哪个词？'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: the next-question button is fixed with an inline Enter hint', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup], size: _desktop);
    await _settle(tester);
    expect(find.text('Enter'), findsNothing);
    await tester.tap(find.text('lend'));
    await _settle(tester);
    final nextFinder = find.text('下一题');
    expect(nextFinder, findsOneWidget);
    expect(find.text('Enter'), findsOneWidget);
    expect(
      find.ancestor(of: nextFinder, matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );
  });

  testWidgets('true/false: tap 错, feedback, Enter goes to the next question', (
    tester,
  ) async {
    final c = await _controller();
    final saved = <PracticeProgress>[];
    await _pump(
      tester,
      c,
      [_sentenceGroup, _noQuizGroup],
      size: _desktop,
      progress: {'affect-effect-test': _due('affect-effect-test', stability: 3)},
      onProgress: saved.add,
    );
    await _settle(tester);

    // A learning group asks a true/false statement on an odd attempt.
    expect(find.text(kTrueLabel), findsOneWidget);
    expect(find.text(kFalseLabel), findsOneWidget);
    await tester.tap(find.text(kFalseLabel));
    await _settle(tester);
    expect(find.textContaining('回答'), findsOneWidget);
    expect(_tiles, findsNWidgets(2));
    // The answer is recorded with its kind: a true/false question.
    expect(saved.single.history.single.kind, 'trueFalse');

    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.textContaining('回答'), findsNothing);
    expect(find.text('这个意思对应哪个词？'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('true/false: the N key answers 错 and Y answers 对', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      [_sentenceGroup],
      size: _desktop,
      progress: {'affect-effect-test': _due('affect-effect-test', stability: 3)},
    );
    await _settle(tester);
    await _press(tester, LogicalKeyboardKey.keyN);
    expect(find.textContaining('回答'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.textContaining('回答'), findsNothing);
  });

  testWidgets('input: type the word, Enter submits, Enter again goes on', (
    tester,
  ) async {
    final c = await _controller();
    final saved = <PracticeProgress>[];
    await _pump(
      tester,
      c,
      [_sentenceGroup, _noQuizGroup],
      size: _desktop,
      progress: {
        'affect-effect-test': _due('affect-effect-test', stability: 10, correct: 0),
      },
      onProgress: saved.add,
    );
    await _settle(tester);

    final field = find.descendant(
      of: find.byKey(const ValueKey('practice-typed-0')),
      matching: find.byType(EditableText),
    );
    expect(field, findsOneWidget);
    expect(find.text('（影响）'), findsOneWidget);
    await tester.enterText(field, 'Affect');
    // Enter in a field is the field's done action (the platform sends it).
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    expect(find.text('回答正确'), findsOneWidget);
    expect(find.text('下一题'), findsOneWidget);
    // The typed answer is recorded with kind 'input'.
    expect(saved.single.history.single.kind, 'input');
    expect(saved.single.history.single.right, isTrue);

    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.text('回答正确'), findsNothing);
    expect(find.text('这个意思对应哪个词？'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('input: the other word is refused', (tester) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      [_sentenceGroup],
      size: _desktop,
      progress: {
        'affect-effect-test': _due('affect-effect-test', stability: 10, correct: 0),
      },
    );
    await _settle(tester);
    final field = find.descendant(
      of: find.byKey(const ValueKey('practice-typed-0')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'effect');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    expect(find.text('回答错误，正确答案是 affect'), findsOneWidget);
  });

  testWidgets('phone: options sit in the bottom half, the card at the top', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup]);
    await _settle(tester);

    expect(find.text('这个意思对应哪个词？'), findsOneWidget);
    final top = tester.getTopLeft(_tiles.first).dy;
    expect(top, greaterThan(844 * 0.5));
    expect(tester.getBottomLeft(_tiles.last).dy, lessThanOrEqualTo(844));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: after an answer the next button sits at the bottom', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup, _sentenceGroup]);
    await _settle(tester);
    await tester.tap(find.text('lend'));
    await _settle(tester);
    final next = tester.getTopLeft(find.text('下一题')).dy;
    expect(next, greaterThan(844 * 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: an input question does not take the focus on show', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      [_sentenceGroup],
      progress: {
        'affect-effect-test': _due('affect-effect-test', stability: 10, correct: 0),
      },
    );
    await _settle(tester);
    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('practice-typed-0')),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.focusNode.hasFocus, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: an input question takes the focus on show', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      [_sentenceGroup],
      size: _desktop,
      progress: {
        'affect-effect-test': _due('affect-effect-test', stability: 10, correct: 0),
      },
    );
    await _settle(tester);
    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('practice-typed-0')),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('phone: tapping the input question focuses it', (tester) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      [_sentenceGroup],
      progress: {
        'affect-effect-test': _due('affect-effect-test', stability: 10, correct: 0),
      },
    );
    await _settle(tester);
    final field = find.descendant(
      of: find.byKey(const ValueKey('practice-typed-0')),
      matching: find.byType(EditableText),
    );
    await tester.tap(field);
    await _settle(tester);
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
  });

  testWidgets('phone with the keyboard open: the input and its button stay above it', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(
      tester,
      c,
      [_sentenceGroup],
      keyboard: 300,
      progress: {
        'affect-effect-test': _due('affect-effect-test', stability: 10, correct: 0),
      },
    );
    await _settle(tester);

    final field = tester.getRect(find.byKey(const ValueKey('practice-typed-0')));
    expect(field.bottom, lessThanOrEqualTo(844 - 300));
    expect(tester.getBottomLeft(find.text('提交')).dy, lessThanOrEqualTo(844 - 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: 2-option choice renders side-by-side with compact height', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup]);
    await _settle(tester);

    expect(_tiles, findsNWidgets(2));
    final r0 = tester.getRect(_tiles.at(0));
    final r1 = tester.getRect(_tiles.at(1));
    expect((r0.top - r1.top).abs(), lessThan(1));
    expect(r0.right, lessThan(r1.left));
    expect(r0.height, lessThanOrEqualTo(46));
    expect(tester.takeException(), isNull);
  });
}
