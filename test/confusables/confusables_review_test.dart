// The 易混词 review view on its own: a group without quizzes shows a meaning
// question, and both phone and desktop sizes lay out without overflow.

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
import 'package:lingox/features/practice/confusables/confusables_review.dart';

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
                  child: ConfusableReviewView(
                    controller: controller,
                    groups: groups,
                    progress: const {},
                    onProgress: (_) {},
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

void main() {
  testWidgets('a group without quizzes shows a meaning question (phone)', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_noQuizGroup]);
    await _settle(tester);

    expect(find.text('这个意思对应哪个词？'), findsOneWidget);
    expect(find.text('借出，把东西给别人用'), findsOneWidget);
    expect(find.text('verb'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a sentence group shows the blank sentence (desktop)', (
    tester,
  ) async {
    final c = await _controller();
    await _pump(tester, c, [_sentenceGroup], size: _desktop);
    await _settle(tester);

    expect(find.text('这个意思对应哪个词？'), findsNothing);
    expect(find.text('affect / effect'), findsOneWidget);
    expect(find.text('affect'), findsOneWidget);
    expect(find.text('effect'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
