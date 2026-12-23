// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/cards/card_review_view.dart';

const _phone = Size(390, 844);

/// Records what the review view asks the engine to say.
class _SpeechTts extends TtsService {
  final List<String> spoken = [];

  @override
  Future<TtsResult> speak(String text, {String? id, String? language}) async {
    spoken.add(text);
    return TtsResult.started;
  }

  @override
  Future<List<TtsVoice>> voices({String? languagePrefix}) async => const [];
}

const _desktop = Size(1280, 800);

/// Canned AI replies for the AI完善/AI助记 actions.
class _FakeAiClient extends AiClient {
  @override
  Future<Map<String, dynamic>?> enrichWord({
    required AppSettings settings,
    required String word,
    String? meaningZhHint,
    Map<String, dynamic> existingContext = const {},
    List<String> missingCategories = const [],
    bool exampleMustContainWord = false,
    void Function(Map<String, dynamic> partial)? onUpdate,
    AiCancelToken? cancel,
  }) async => {
    'phonetic': 'tʃɒŋˈsɑːm',
    'senses': [
      {'pos': 'n.', 'meaning': '旗袍'},
    ],
    'examples': [
      {'en': 'She wore a cheongsam.', 'zh': '她穿着旗袍。'},
    ],
  };

  @override
  Future<AiMnemonicResult?> generateMnemonic({
    required AppSettings settings,
    required String word,
    required String meaningZh,
    List<String> confusables = const [],
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async => AiMnemonicResult(
    mnemonic: '【场景故事】联想口诀：记住 $word。',
    exampleEn: '',
    exampleZh: '',
  );
}

/// Fails every AI call (simulates a network/config error) while counting.
class _FailingAiClient extends _FakeAiClient {
  int enrichCalls = 0;
  int mnemonicCalls = 0;

  @override
  Future<Map<String, dynamic>?> enrichWord({
    required AppSettings settings,
    required String word,
    String? meaningZhHint,
    Map<String, dynamic> existingContext = const {},
    List<String> missingCategories = const [],
    bool exampleMustContainWord = false,
    void Function(Map<String, dynamic> partial)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    enrichCalls++;
    return null;
  }

  @override
  Future<AiMnemonicResult?> generateMnemonic({
    required AppSettings settings,
    required String word,
    required String meaningZh,
    List<String> confusables = const [],
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    mnemonicCalls++;
    return null;
  }
}

Future<AppController> _controllerWith(
  List<Map<String, String?>> cards, {
  AppSettings? settings,
  AiClient? aiClient,
}) async {
  final repo = LocalFallbackRepository.inMemory();
  for (final c in cards) {
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: c['front']!,
      back: c['back']!,
      typingAnswer: c['typing'],
    );
  }
  final controller = AppController(repository: repo, aiClient: aiClient);
  await controller.initialize();
  if (settings != null) await controller.updateSettings(settings);
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _desktop,
  int? previewCardId,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final compact = size.width < 600;
  final view = SizedBox(
    width: size.width,
    height: size.height,
    child: CardReviewView(controller: controller, previewCardId: previewCardId),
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
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (_) => MediaQuery(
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
                    child: view,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _revealButton() => find.textContaining('显示答案');

Future<void> _reveal(WidgetTester tester) async {
  await tester.tap(_revealButton());
  await tester.pumpAndSettle();
  // Detail blocks enter after the reveal pause; pump past it, then settle
  // through their fade-in.
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pumpAndSettle();
}

Future<void> _rate(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  // Load the shared dictionary once before any testWidgets fake-async zone:
  // otherwise the first CardReviewView's background _loadDict() leaves a
  // pending future that later tests' runAsync() awaits forever.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await OfflineDictionary.instance();
  });

  testWidgets('answering a new card saves the review and moves on', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'firstfront', 'back': 'firstback'},
      {'front': 'secondfront', 'back': 'secondback'},
    ]);
    await _pump(tester, controller);
    expect(find.text('firstfront'), findsOneWidget);
    expect(find.text('firstback'), findsNothing);

    await _reveal(tester);
    expect(find.text('firstback'), findsOneWidget);
    await _rate(tester, '良好');

    expect(find.text('secondfront'), findsOneWidget);
    final cards = await controller.repository.listStudyCards();
    final first = cards.firstWhere((c) => c.front == 'firstfront');
    expect(first.srs, isNotNull);
    expect(first.srs!.state, CardSrsState.learning);
    expect(first.reviewLogs, hasLength(1));
    expect(first.reviewLogs.single.stateBefore, CardSrsState.newCard);
    expect(first.reviewLogs.single.rating, CardRating.good);
  });

  testWidgets('undo restores the previous state and removes the log', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'firstfront', 'back': 'firstback'},
      {'front': 'secondfront', 'back': 'secondback'},
    ]);
    await _pump(tester, controller);
    await _reveal(tester);
    await _rate(tester, '良好');
    expect(find.text('secondfront'), findsOneWidget);

    await tester.tap(find.byIcon(FIcons.undo2));
    await tester.pumpAndSettle();

    expect(find.text('firstfront'), findsOneWidget);
    expect(_revealButton(), findsOneWidget);
    final cards = await controller.repository.listStudyCards();
    final first = cards.firstWhere((c) => c.front == 'firstfront');
    expect(first.srs, isNull);
    expect(first.reviewLogs, isEmpty);
  });

  testWidgets('done screen 返回上一个 restores the last answered card', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'onlyfront', 'back': 'onlyback'},
    ]);
    await _pump(tester, controller);
    await _reveal(tester);
    await _rate(tester, '简单');
    expect(find.text('今日复习完成'), findsOneWidget);

    await tester.tap(find.text('返回上一个'));
    await tester.pumpAndSettle();

    expect(find.text('onlyfront'), findsOneWidget);
    expect(_revealButton(), findsOneWidget);
    final cards = await controller.repository.listStudyCards();
    final card = cards.single;
    expect(card.srs, isNull);
    expect(card.reviewLogs, isEmpty);
  });

  testWidgets('no cards shows the empty state', (tester) async {
    final controller = await _controllerWith([]);
    await _pump(tester, controller);
    expect(find.text('还没有卡片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing left to review shows the done state', (tester) async {
    final controller = await _controllerWith([
      {'front': 'only front', 'back': 'only back'},
    ]);
    final repo = controller.repository;
    final card = (await repo.listStudyCards()).single;
    final now = DateTime.now().toUtc();
    await repo.saveCardReview(
      card.id,
      schedule: CardSchedule(
        state: CardSrsState.review,
        step: null,
        stability: 10,
        difficulty: 5,
        due: now.add(const Duration(days: 10)),
        lastReview: now,
        reps: 1,
      ),
      log: CardReviewLog(
        id: 'rl_seed',
        rating: CardRating.good,
        stateBefore: CardSrsState.newCard,
        reviewedAt: now,
      ),
    );
    await _pump(tester, controller);
    expect(find.text('今日复习完成'), findsOneWidget);
    expect(find.textContaining('今天已答 1 张'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typed spelling matching ignores case and extra spaces', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'spell me', 'back': 'back', 'typing': 'Hello World'},
    ]);
    await _pump(tester, controller);
    expect(find.text('输入拼写答案（可选）'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), '  hello   world ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('拼写正确'), findsOneWidget);
    expect(find.textContaining('拼写有误'), findsNothing);
  });

  testWidgets('wrong typed spelling shows the expected answer', (tester) async {
    final controller = await _controllerWith([
      {'front': 'spell me', 'back': 'back', 'typing': 'Hello World'},
    ]);
    await _pump(tester, controller);

    await tester.enterText(find.byType(EditableText), 'helo');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('拼写有误'), findsOneWidget);
    expect(find.textContaining('Hello World'), findsOneWidget);
  });

  for (final size in [_phone, _desktop]) {
    testWidgets('renders without overflow at ${size.width}x${size.height}', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': '一段很长的问题 ' * 12, 'back': '这是答案的说明，' * 30},
      ]);
      await _pump(tester, controller, size: size);
      expect(tester.takeException(), isNull);
      await _reveal(tester);
      expect(tester.takeException(), isNull);
      for (final label in ['重来', '困难', '良好', '简单']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('interval labels follow srsShowIntervals', (tester) async {
    final controller = await _controllerWith([
      {'front': 'interval front', 'back': 'interval back'},
    ]);
    final expected = formatSrsInterval(
      FsrsScheduler(
        FsrsConfig.fromSettings(controller.settings),
      ).preview(null, DateTime.now(), fuzz: false)[CardRating.good]!.interval,
    );

    await _pump(tester, controller);
    await _reveal(tester);
    expect(find.text(expected), findsOneWidget);

    await controller.updateSettings(
      controller.settings.copyWith(srsShowIntervals: false),
    );
    await tester.pumpAndSettle();
    expect(find.text(expected), findsNothing);
    expect(find.text('良好'), findsOneWidget);
  });

  testWidgets('a low-stability review card shows three ordered labels', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'bug front', 'back': 'bug back'},
    ]);
    final repo = controller.repository;
    final card = (await repo.listStudyCards()).single;
    final now = DateTime.now().toUtc();
    await repo.updateStudyCard(
      card.copyWith(
        srs: CardSchedule(
          state: CardSrsState.review,
          step: null,
          stability: 0.424,
          difficulty: 6.79,
          due: now.subtract(const Duration(minutes: 1)),
          lastReview: now.subtract(const Duration(days: 1)),
          reps: 4,
          lapses: 1,
        ),
      ),
    );
    final saved = (await repo.listStudyCards()).single.srs;
    final preview = FsrsScheduler(
      FsrsConfig.fromSettings(controller.settings),
    ).preview(saved, now, fuzz: false);
    final labels = [
      for (final r in [CardRating.hard, CardRating.good, CardRating.easy])
        formatSrsInterval(preview[r]!.interval),
    ];
    expect(labels.toSet().length, 3, reason: 'labels $labels');

    await _pump(tester, controller);
    await _reveal(tester);
    for (final label in labels) {
      expect(find.text(label), findsOneWidget);
    }
  });

  group('朗读', () {
    late TtsService original;
    late _SpeechTts tts;

    setUp(() {
      original = TtsService.instance;
      tts = _SpeechTts();
      TtsService.instance = tts;
    });

    tearDown(() {
      TtsService.instance = original;
    });

    testWidgets('speaker reads the front English before reveal', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'apple', 'back': '苹果'},
      ]);
      await _pump(tester, controller);
      await tester.tap(find.byType(LxSpeakButton));
      await tester.pumpAndSettle();
      expect(tts.spoken, ['apple']);
    });

    testWidgets('a front without English shows no speaker', (tester) async {
      final controller = await _controllerWith([
        {'front': '你好', 'back': 'hello there'},
      ]);
      await _pump(tester, controller);
      expect(find.byIcon(FIcons.volume2), findsNothing);
    });

    testWidgets(
      'after reveal hides speaker when neither front nor back is pure English',
      (tester) async {
        final controller = await _controllerWith([
          {
            'front': '你想表达“出去吃”，说成 eat outside 对吗？',
            'back': '推荐表达：Let\'s eat out tonight.',
            'typing': "Let's eat out tonight.",
          },
        ]);
        await _pump(tester, controller);
        await _reveal(tester);
        expect(find.byIcon(FIcons.volume2), findsNothing);
      },
    );

    testWidgets('after reveal without a typed answer reads the back English', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': '你好', 'back': 'hello there'},
      ]);
      await _pump(tester, controller);
      await _reveal(tester);
      expect(find.byIcon(FIcons.volume2), findsOneWidget);
      await tester.tap(find.byType(LxSpeakButton));
      await tester.pumpAndSettle();
      expect(tts.spoken, ['hello there']);
    });

    testWidgets(
      'auto-play on speaks the front on show and the answer on reveal',
      (tester) async {
        final controller = await _controllerWith([
          {'front': 'hello', 'back': 'the answer'},
        ], settings: const AppSettings(ttsAutoPlayReview: true));
        await _pump(tester, controller);
        expect(tts.spoken, ['hello']);
        await _reveal(tester);
        expect(tts.spoken, ['hello', 'the answer']);
      },
    );

    testWidgets('auto-play off speaks nothing on show or reveal', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'hello', 'back': 'the answer'},
      ]);
      await _pump(tester, controller);
      await _reveal(tester);
      expect(tts.spoken, isEmpty);
    });

    testWidgets('auto-play speaks a phrase card front on show', (tester) async {
      final controller = await _controllerWith([
        {'front': 'take off', 'back': '起飞'},
      ], settings: const AppSettings(ttsAutoPlayReview: true));
      await _pump(tester, controller);
      expect(tts.spoken, ['take off']);
    });

    testWidgets('auto-play never speaks a sentence card', (tester) async {
      final controller = await _controllerWith([
        {'front': 'I like apples very much today.', 'back': '我今天很喜欢苹果。'},
      ], settings: const AppSettings(ttsAutoPlayReview: true));
      await _pump(tester, controller);
      await _reveal(tester);
      expect(tts.spoken, isEmpty);
    });

    testWidgets('R speaks the visible side when focus is not in the field', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'hello', 'back': 'the answer'},
      ]);
      await _pump(tester, controller);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(tts.spoken, ['hello']);

      // Revealed word card: the AI助记 row is showing, so on the desktop
      // layout R refreshes the mnemonic instead of speaking the back
      // (unconfigured here, so it is a silent no-op); the speaker button
      // still speaks. A sentence card keeps R-to-speak (next test).
      await _reveal(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(tts.spoken, ['hello']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('R still speaks on a sentence card (no AI助记 row)', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'Hello world, this is a sentence.', 'back': '你好世界，这是一个句子。'},
      ]);
      await _pump(tester, controller);
      await _reveal(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(tts.spoken, ['Hello world, this is a sentence.']);
    });
  });

  group('AI actions on the revealed back', () {
    const aiSettings = AppSettings(aiApiKey: 'test-key');

    testWidgets('pure word: enrich and mnemonic save and show', (tester) async {
      final controller = await _controllerWith(
        [
          {'front': 'cheongsam', 'back': '旗袍'},
        ],
        settings: aiSettings,
        aiClient: _FakeAiClient(),
      );
      await _pump(tester, controller);
      await _reveal(tester);

      expect(find.text('AI 完善'), findsOneWidget);
      expect(find.text('AI 助记'), findsOneWidget);

      await tester.tap(find.text('AI 助记'));
      await tester.pumpAndSettle();
      var infos = await controller.repository.listAiWordInfos();
      expect(infos.single.word, 'cheongsam');
      expect(infos.single.mnemonics.single, contains('联想口诀'));
      expect(find.textContaining('联想口诀'), findsOneWidget);

      await tester.tap(find.text('AI 完善'));
      await tester.pumpAndSettle();
      infos = await controller.repository.listAiWordInfos();
      expect(infos.single.enrich['senses'], isNotEmpty);
      expect(find.textContaining('旗袍'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop R refreshes the mnemonic on the revealed back', (
      tester,
    ) async {
      final controller = await _controllerWith(
        [
          {'front': 'cheongsam', 'back': '旗袍'},
        ],
        settings: aiSettings,
        aiClient: _FakeAiClient(),
      );
      await _pump(tester, controller);
      await _reveal(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      var infos = await controller.repository.listAiWordInfos();
      expect(infos.single.mnemonics.single, contains('联想口诀'));
      expect(find.textContaining('联想口诀'), findsOneWidget);

      // Pressing R again re-rolls (refreshes) instead of doing nothing.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      infos = await controller.repository.listAiWordInfos();
      expect(infos.single.mnemonics.single, contains('记住 cheongsam'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('phrase: mnemonic only, saved under the phrase', (
      tester,
    ) async {
      final controller = await _controllerWith(
        [
          {'front': 'take off', 'back': '起飞；脱下'},
        ],
        settings: aiSettings,
        aiClient: _FakeAiClient(),
      );
      await _pump(tester, controller);
      await _reveal(tester);

      expect(find.text('AI 助记'), findsOneWidget);
      expect(find.text('AI 完善'), findsNothing);

      await tester.tap(find.text('AI 助记'));
      await tester.pumpAndSettle();
      final infos = await controller.repository.listAiWordInfos();
      expect(infos.single.word, 'take off');
      expect(infos.single.mnemonics.single, contains('联想口诀'));
      expect(find.textContaining('联想口诀'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sentence card: no AI actions', (tester) async {
      final controller = await _controllerWith(
        [
          {'front': 'I like apples very much today.', 'back': '我今天很喜欢苹果。'},
        ],
        settings: aiSettings,
        aiClient: _FakeAiClient(),
      );
      await _pump(tester, controller);
      await _reveal(tester);

      expect(find.text('AI 助记'), findsNothing);
      expect(find.text('AI 完善'), findsNothing);
    });

    testWidgets('stored AI info shows on the back without generating', (
      tester,
    ) async {
      final controller = await _controllerWith(
        [
          {'front': 'alpha', 'back': '甲；阿法'},
        ],
        settings: aiSettings,
        aiClient: _FakeAiClient(),
      );
      await controller.repository.saveAiWordInfo(
        AiWordInfo(
          word: 'alpha',
          mnemonics: const ['已有助记口诀'],
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      await _pump(tester, controller);
      await _reveal(tester);

      expect(find.textContaining('已有助记口诀'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('synced mnemonic in card back shows only once', (tester) async {
      final controller = await _controllerWith(
        [
          {'front': 'alpha', 'back': '甲；阿法\n\n助记：\n- 已有助记口诀'},
        ],
        settings: aiSettings,
        aiClient: _FakeAiClient(),
      );
      await controller.repository.saveAiWordInfo(
        AiWordInfo(
          word: 'alpha',
          mnemonics: const ['已有助记口诀'],
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      await _pump(tester, controller);
      await _reveal(tester);

      expect(find.textContaining('已有助记口诀'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('front examples setting', () {
    const examplesBack =
        'vt. 放弃\n\n'
        '> I abandoned the plan.\n> 我放弃了计划。\n\n'
        '> She abandoned him.\n> 她抛弃了他。';

    testWidgets(
      'on: examples show in English before reveal and translation after',
      (tester) async {
        final controller = await _controllerWith([
          {'front': 'abandon', 'back': examplesBack},
        ], settings: const AppSettings(reviewShowExamples: true));
        await _pump(tester, controller);

        // Looking at the question: every example is already visible,
        // English only (no translation given away before reveal).
        expect(find.text('例句'), findsOneWidget);
        expect(find.textContaining('abandoned'), findsWidgets);
        expect(find.textContaining('我放弃了计划'), findsNothing);
        expect(find.textContaining('她抛弃了他'), findsNothing);
        // The headword token inside the examples is highlighted (accent+bold).
        final highlighted = tester
            .widgetList<Text>(find.text('abandoned'))
            .where((w) => w.style?.fontWeight == FontWeight.w700)
            .toList();
        expect(highlighted, isNotEmpty);
        final lx = LxColors.of(tester.element(find.text('abandoned').first));
        expect(highlighted.first.style?.color, lx.accent);

        // After the answer appears the Chinese translations join the same
        // example lines.
        await _reveal(tester);
        expect(find.textContaining('我放弃了计划'), findsWidgets);
        expect(find.textContaining('她抛弃了他'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('off (default): no examples under the front', (tester) async {
      final controller = await _controllerWith([
        {'front': 'abandon', 'back': examplesBack},
      ]);
      await _pump(tester, controller);

      expect(find.text('例句'), findsNothing);
      expect(find.textContaining('abandoned'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('auto AI generation on reveal', () {
    testWidgets('switches on: enrich and mnemonic generate silently', (
      tester,
    ) async {
      final controller = await _controllerWith(
        [
          {'front': 'cheongsam', 'back': '旗袍'},
        ],
        settings: const AppSettings(
          aiApiKey: 'test-key',
          autoAiEnrich: true,
          autoAiMnemonic: true,
        ),
        aiClient: _FakeAiClient(),
      );
      await _pump(tester, controller);
      await _reveal(tester);
      await tester.pumpAndSettle();

      final infos = await controller.repository.listAiWordInfos();
      expect(infos.single.enrich['senses'], isNotEmpty);
      expect(infos.single.mnemonics, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('switches off (default): nothing generates on reveal', (
      tester,
    ) async {
      final controller = await _controllerWith(
        [
          {'front': 'cheongsam', 'back': '旗袍'},
        ],
        settings: const AppSettings(aiApiKey: 'test-key'),
        aiClient: _FakeAiClient(),
      );
      await _pump(tester, controller);
      await _reveal(tester);

      expect(await controller.repository.listAiWordInfos(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'failed auto generation is recorded once and not retried on reveal',
    (tester) async {
      final ai = _FailingAiClient();
      final controller = await _controllerWith(
        [
          {'front': 'cheongsam', 'back': '旗袍'},
        ],
        settings: const AppSettings(
          aiApiKey: 'test-key',
          autoAiEnrich: true,
          autoAiMnemonic: true,
        ),
        aiClient: ai,
      );
      await _pump(tester, controller);
      await tester.pumpAndSettle();
      await _reveal(tester);
      await tester.pumpAndSettle();

      expect(ai.enrichCalls, 1);
      expect(ai.mnemonicCalls, 1);
      final info = await controller.repository.getAiWordInfo('cheongsam');
      expect(info?.enrichAttemptedAt, isNotEmpty);
      expect(info?.mnemonicAttemptedAt, isNotEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  group('word popup on card text', () {
    testWidgets('tapping a back word pops its explanation; plus adds it', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'alpha', 'back': 'A banana is yellow.'},
      ]);
      await _pump(tester, controller);
      await _reveal(tester);

      expect(find.text('banana'), findsOneWidget);
      // Warm the shared dictionary in real async so the popup lookup
      // resolves promptly even under parallel test load.
      await tester.runAsync(() => OfflineDictionary.instance());
      await tester.tap(find.text('banana'));
      await tester.pump();
      for (var i = 0; i < 1000; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byIcon(FIcons.plus).evaluate().isNotEmpty) break;
        // Let the real dictionary asset load progress between pumps.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(find.byIcon(FIcons.plus), findsOneWidget);
      expect(find.textContaining('香蕉'), findsWidgets);

      await tester.tap(find.byIcon(FIcons.plus));
      await tester.pumpAndSettle();
      // The popup flips its plus to a check right after adding.
      expect(find.byIcon(FIcons.check), findsOneWidget);
      expect(find.byIcon(FIcons.plus), findsNothing);
      final cards = await controller.repository.listStudyCards();
      expect(cards.map((c) => c.front), contains('banana'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('word popup shows a check when the word is already a card', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'alpha', 'back': 'A banana is yellow.'},
        {'front': 'banana', 'back': 'n. 香蕉'},
      ]);
      await _pump(tester, controller);
      await _reveal(tester);

      await tester.runAsync(() => OfflineDictionary.instance());
      await tester.tap(find.text('banana'));
      await tester.pump();
      for (var i = 0; i < 1000; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byIcon(FIcons.check).evaluate().isNotEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(find.byIcon(FIcons.check), findsOneWidget);
      expect(find.byIcon(FIcons.plus), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('typing field focus', () {
    bool fieldFocused(WidgetTester tester) => tester
        .widget<EditableText>(find.byType(EditableText))
        .focusNode
        .hasFocus;

    testWidgets('a typing card focuses the field on show', (tester) async {
      final controller = await _controllerWith([
        {'front': 'spell me', 'back': 'back', 'typing': 'Hello World'},
      ]);
      await _pump(tester, controller);
      expect(find.byType(EditableText), findsOneWidget);
      expect(fieldFocused(tester), isTrue);
    });

    testWidgets('space reveals after rating by mouse click', (tester) async {
      final controller = await _controllerWith([
        {'front': 'firstfront', 'back': 'firstback'},
        {'front': 'secondfront', 'back': 'secondback'},
      ]);
      await _pump(tester, controller);

      await _reveal(tester);
      await _rate(tester, '良好');
      expect(find.text('secondfront'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('secondback'), findsOneWidget);
    });

    testWidgets('space reveals after tapping the card text', (tester) async {
      final controller = await _controllerWith([
        {'front': 'firstfront', 'back': 'firstback'},
      ]);
      await _pump(tester, controller);

      await tester.tap(find.text('firstfront'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('firstback'), findsOneWidget);
    });

    testWidgets('space reveals after focus leaves the review subtree', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'firstfront', 'back': 'firstback'},
      ]);
      await _pump(tester, controller);

      // Focus on some chrome outside the review subtree (e.g. a sidebar
      // button left focused after a tab switch): the subtree Focus
      // handler never sees the key, so the global fallback must reveal.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('firstback'), findsOneWidget);
    });

    testWidgets('Enter reveals, then rating keys work without a click', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'spell me', 'back': 'back', 'typing': 'Hello World'},
        {'front': 'secondfront', 'back': 'secondback'},
      ]);
      await _pump(tester, controller);

      await tester.enterText(find.byType(EditableText), 'helo');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_revealButton(), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      expect(find.textContaining('拼写有误'), findsOneWidget);
      expect(find.text('back'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.pumpAndSettle();
      expect(find.text('secondfront'), findsOneWidget);
      final cards = await controller.repository.listStudyCards();
      final first = cards.firstWhere((c) => c.front == 'spell me');
      expect(first.reviewLogs.single.rating, CardRating.good);
    });

    testWidgets('typed R does not speak while the field has focus', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'spell me', 'back': 'back', 'typing': 'Hello World'},
      ]);
      await _pump(tester, controller);
      final tts = _SpeechTts();
      final original = TtsService.instance;
      TtsService.instance = tts;
      addTearDown(() => TtsService.instance = original);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(tts.spoken, isEmpty);
      expect(fieldFocused(tester), isTrue);
    });

    testWidgets('rating moves to the next typing card and focuses it empty', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'firsttyping', 'back': 'b1', 'typing': 'One'},
        {'front': 'secondtyping', 'back': 'b2', 'typing': 'Two'},
      ]);
      await _pump(tester, controller);
      await tester.enterText(find.byType(EditableText), 'One');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.pumpAndSettle();

      expect(find.text('secondtyping'), findsOneWidget);
      expect(fieldFocused(tester), isTrue);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
    });

    testWidgets('undo to a typing card focuses its field', (tester) async {
      final controller = await _controllerWith([
        {'front': 'firsttyping', 'back': 'b1', 'typing': 'One'},
        {'front': 'secondfront', 'back': 'b2'},
      ]);
      await _pump(tester, controller);
      await _reveal(tester);
      await _rate(tester, '良好');
      expect(find.text('secondfront'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);

      await tester.tap(find.byIcon(FIcons.undo2));
      await tester.pumpAndSettle();
      expect(find.text('firsttyping'), findsOneWidget);
      expect(fieldFocused(tester), isTrue);
    });

    testWidgets('phone: a typing card does not take the focus on show', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'spell me', 'back': 'back', 'typing': 'Hello World'},
      ]);
      await _pump(tester, controller, size: _phone);
      expect(find.byType(EditableText), findsOneWidget);
      expect(fieldFocused(tester), isFalse);
    });

    testWidgets('phone: tapping the typing field focuses it', (tester) async {
      final controller = await _controllerWith([
        {'front': 'spell me', 'back': 'back', 'typing': 'Hello World'},
      ]);
      await _pump(tester, controller, size: _phone);
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      expect(fieldFocused(tester), isTrue);
    });

    testWidgets('a card without typing leaves no field focused', (
      tester,
    ) async {
      final controller = await _controllerWith([
        {'front': 'plain front', 'back': 'plain back'},
      ]);
      await _pump(tester, controller);
      expect(find.byType(EditableText), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('preview mode never rates the card', (tester) async {
    final controller = await _controllerWith([
      {'front': 'preview front', 'back': 'preview back'},
    ]);
    final cardId = (await controller.repository.listStudyCards()).single.id;
    await _pump(tester, controller, previewCardId: cardId);

    // FTooltip is not matched by find.byTooltip, so check the undo icon.
    expect(find.byIcon(FIcons.undo2), findsNothing);
    expect(find.textContaining('今日已答'), findsNothing);

    await _reveal(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.pumpAndSettle();

    final cards = await controller.repository.listStudyCards();
    expect(cards.single.srs, isNull);
    expect(cards.single.reviewLogs, isEmpty);
    expect(find.byIcon(FIcons.undo2), findsNothing);
    expect(find.textContaining('今日已答'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
