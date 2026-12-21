// The 墨墨单词 page's review tab: a recognition （认记） round first
// (four-grade rating with spaced requeueing of weak words); only after it
// finishes can the spelling modes （听写 / 中到英 consolidation: a blanked
// example clues the word, type the spelling, check, then rate; a word
// without an example gets one from silent AI完善 before the question is
// posed) be chosen. Keyboard: Enter reveals/checks, 1–4 rates. The
// dictionary asset bundle is missing on purpose: reveal and rating work
// without a dictionary hit (it just shows the loading state), and the fake
// AI below stands in for AI完善 responses.

// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/maimemo_session_record.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/haptics.dart';
import 'package:lingox/core/services/maimemo_client.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/rating_button.dart';
import 'package:lingox/features/practice/maimemo/maimemo_session.dart';
import 'package:lingox/features/practice/maimemo/maimemo_words_page.dart';

/// In-memory repository whose [reloadFromStorage] keeps state, so a test can
/// bump `AppController.dataVersion` like a sync pull without a SQLite file.
class _ReloadableRepository extends LocalFallbackRepository {
  _ReloadableRepository() : super.inMemory();

  @override
  Future<void> reloadFromStorage() async {}
}

/// Records what the page asks the engine to say.
class _SpeechTts extends TtsService {
  final List<String> spoken = [];
  final List<String?> ids = [];

  @override
  Future<TtsResult> speak(String text, {String? id, String? language}) async {
    spoken.add(text);
    ids.add(id);
    return TtsResult.started;
  }

  @override
  Future<List<TtsVoice>> voices({String? languagePrefix}) async => const [];
}

/// Serves no assets: the offline dictionary never loads.
class _MissingBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) => throw Exception('missing: $key');

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      throw Exception('missing: $key');
}

/// Canned AI replies for the AI完善/AI助记 actions.
class _FakeAiClient extends AiClient {
  int enrichCalls = 0;
  int mnemonicCalls = 0;
  int supplementCalls = 0;

  @override
  Future<String?> askCardSupplement({
    required AppSettings settings,
    required StudyCard card,
    required String question,
    List<({String role, String content})> history = const [],
    void Function(String partial)? onChunk,
    AiCancelToken? cancel,
  }) async {
    supplementCalls++;
    onChunk?.call('词根与助记补充说明');
    return '词根与助记补充说明';
  }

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
    return {
      'phonetic': 'tʃɒŋˈsɑːm',
      'senses': [
        {'pos': 'n.', 'meaning': '旗袍'},
      ],
      'examples': [
        {'en': 'She wore a cheongsam.', 'zh': '她穿着旗袍。'},
      ],
    };
  }

  @override
  Future<AiMnemonicResult> generateMnemonic({
    required AppSettings settings,
    required String word,
    required String meaningZh,
    List<String> confusables = const [],
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    mnemonicCalls++;
    return const AiMnemonicResult(
      mnemonic: '【场景故事】穿着旗袍的女士走过老街，记住 cheongsam。',
      exampleEn: 'She wore a cheongsam.',
      exampleZh: '她穿着旗袍。',
    );
  }
}

/// AI client whose replies wait for [release], so a test can hold AI完善
/// and AI助记 in flight at the same time.
class _GatedAiClient extends AiClient {
  final Completer<void> release = Completer<void>();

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
    await release.future;
    return {
      'senses': [
        {'pos': 'n.', 'meaning': '旗袍'},
      ],
    };
  }

  @override
  Future<AiMnemonicResult> generateMnemonic({
    required AppSettings settings,
    required String word,
    required String meaningZh,
    List<String> confusables = const [],
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    await release.future;
    return const AiMnemonicResult(
      mnemonic: '【场景故事】穿着旗袍的女士走过老街，记住 cheongsam。',
      exampleEn: 'She wore a cheongsam.',
      exampleZh: '她穿着旗袍。',
    );
  }
}

class _FakeMaiMemoClient extends MaiMemoClient {
  _FakeMaiMemoClient(this._items, {this.planTotal = 1 << 30});

  final List<MaiMemoTodayItem> _items;

  /// Today's planned quota; defaults to "no cap" (whole due pool).
  int planTotal;
  Completer<List<MaiMemoTodayItem>>? pending;

  @override
  Future<MaiMemoStudyProgress> getStudyProgress(AppSettings settings) async =>
      MaiMemoStudyProgress(finished: 0, total: planTotal, studyTimeMs: 0);

  @override
  Future<List<MaiMemoTodayItem>> getTodayItems(
    AppSettings settings, {
    int limit = 20,
    bool onlyUnfinished = true,
  }) async {
    if (pending != null) return pending!.future;
    return _items;
  }
}

MaiMemoTodayItem _item(
  String spelling,
  String? response,
  int order, {
  bool isNew = false,
  bool isFinished = true,
}) => MaiMemoTodayItem(
  vocId: 'voc-$spelling',
  spelling: spelling,
  order: order,
  isNew: isNew,
  isFinished: isFinished,
  firstResponse: response,
);

MaiMemoStudyRecord _record(
  String vocId,
  String spelling, {
  required int studyCount,
  required String lastResponse,
  required String nextStudyDate,
}) => MaiMemoStudyRecord(
  vocId: vocId,
  spelling: spelling,
  studyCount: studyCount,
  lastResponse: lastResponse,
  nextStudyDate: nextStudyDate,
  tags: 'STICKING',
);

Future<_FakeMaiMemoClient> _pumpPage(
  WidgetTester tester, {
  required List<MaiMemoTodayItem> items,
  LocalFallbackRepository? repository,
  MaiMemoWordSource source = MaiMemoWordSource.today,
  int? todayPlanTotal,
  bool compact = true,
  AiClient? aiClient,
  bool autoAiEnrich = false,
  bool reviewShowExamples = false,
  bool ttsAutoPlayReview = false,
  List<AiMnemonicPromptPreset>? aiMnemonicCustomPrompts,
  String? aiMnemonicActivePromptId,
  void Function(AppController controller)? onController,
}) async {
  final size = compact ? const Size(390, 844) : const Size(1280, 800);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final client = _FakeMaiMemoClient(
    items,
    planTotal: todayPlanTotal ?? (1 << 30),
  );
  final controller = AppController(
    repository: repository ?? LocalFallbackRepository.inMemory(),
    aiClient: aiClient ?? _FakeAiClient(),
    maimemoClient: client,
  );
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(
      aiApiKey: 'test-key',
      autoAiEnrich: autoAiEnrich,
      reviewShowExamples: reviewShowExamples,
      ttsAutoPlayReview: ttsAutoPlayReview,
      aiMnemonicCustomPrompts: aiMnemonicCustomPrompts,
      aiMnemonicActivePromptId: aiMnemonicActivePromptId,
    ),
  );
  onController?.call(controller);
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
          bundle: _MissingBundle(),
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
                      pageBuilder: (_, _, _) => MaiMemoWordsPage(
                        controller: controller,
                        onBack: () {},
                        source: source,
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
  // Wait for the fake load to land on the first card.
  for (var i = 0; i < 50; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (find.textContaining('显示释义').evaluate().isNotEmpty) break;
  }
  return client;
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

/// Taps an FButton by its label (sheet buttons sit at the very bottom).
Future<void> _tapButton(WidgetTester tester, String label) async {
  final button = find.ancestor(
    of: find.text(label),
    matching: find.byType(FButton),
  );
  await tester.ensureVisible(button.first);
  await tester.tap(button.first);
  await tester.pumpAndSettle();
}

/// Finishes the default recognition round as 认识， landing on the summary
/// where 巩固训练 can be chosen.
Future<void> _finishRecallRound(WidgetTester tester) async {
  await _tapText(tester, '显示释义');
  await _tapRating(tester, '认识');
  expect(find.text('本轮完成'), findsOneWidget);
}

/// Taps a rating button by label (the pill can show the same word).
Future<void> _tapRating(WidgetTester tester, String label) async {
  final button = find.ancestor(
    of: find.text(label),
    matching: find.byType(LxRatingButton),
  );
  await tester.ensureVisible(button.first);
  await tester.tap(button.first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('four grades, weak word requeues spaced then finishes', (
    tester,
  ) async {
    await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);

    expect(find.text('abandon'), findsOneWidget);
    // A round starts as recognition only: no spelling-mode switch mid-round.
    expect(find.text('看词想义'), findsNothing);
    expect(find.text('听写'), findsNothing);
    expect(find.text('中到英'), findsNothing);

    // Reveal, then all four grades are offered (the pill may repeat 忘记).
    await _tapText(tester, '显示释义');
    for (final label in ['忘记', '模糊', '认识', '熟知']) {
      expect(find.text(label), findsWidgets, reason: label);
    }

    // Forgotten once: the word comes back (only word in the round).
    await _tapRating(tester, '忘记');
    expect(find.text('abandon'), findsOneWidget);
    expect(find.textContaining('第 2 次出现'), findsOneWidget);

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '忘记');
    expect(find.textContaining('第 3 次出现'), findsOneWidget);

    // Third 忘记 exhausts the repeats: summary by latest rating.
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '忘记');
    expect(find.text('本轮完成'), findsOneWidget);
    expect(find.textContaining('忘记 1'), findsOneWidget);
    expect(find.text('听写巩固（1）'), findsOneWidget);
    expect(find.text('中到英巩固（1）'), findsOneWidget);

    // Consolidation starts a spelling round on that word.
    await _tapText(tester, '听写巩固（1）');
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(find.text('abandon'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('vague then passed on requeue still counts as ever-weak', (
    tester,
  ) async {
    await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '模糊');
    // The vague word requeues and comes back in the same round.
    expect(find.textContaining('第 2 次出现'), findsOneWidget);

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '熟知');
    // By latest rating the word is 熟知 (模糊 count is 0)…
    expect(find.text('本轮完成'), findsOneWidget);
    expect(find.textContaining('熟知 1'), findsOneWidget);
    // …but it was struggled with this round, so the result says so and
    // the retry button still offers it.
    expect(find.textContaining('曾评为忘记/模糊的词共 1 个'), findsOneWidget);
    await _tapText(tester, '听写巩固（1）');
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(find.text('abandon'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rebuilt from card logs: ever-weak today still retries', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await repository.init();
    final created = await repository.addStudyCard(
      source: 'maimemo',
      sourceLabel: '墨墨背词',
      category: WritingIssueCategory.vocabulary,
      front: 'alpha',
      back: 'back of alpha',
    );
    final now = DateTime.now();
    CardSchedule schedule() => CardSchedule(
      state: CardSrsState.review,
      step: null,
      stability: 2.3065,
      difficulty: 5,
      due: now.toUtc().add(const Duration(days: 1)),
      lastReview: now.toUtc(),
      reps: 1,
    );
    await repository.saveCardReview(
      created.id,
      schedule: schedule(),
      log: CardReviewLog(
        id: 'rl_everweak_hard',
        rating: CardRating.hard,
        stateBefore: CardSrsState.newCard,
        reviewedAt: now.toUtc().subtract(const Duration(minutes: 10)),
      ),
    );
    await repository.saveCardReview(
      created.id,
      schedule: schedule(),
      log: CardReviewLog(
        id: 'rl_everweak_easy',
        rating: CardRating.easy,
        stateBefore: CardSrsState.review,
        reviewedAt: now.toUtc(),
      ),
    );

    // No session snapshot: the round rebuilds from today's card logs,
    // where alpha's first rating today was 困难 (hard) and its last was
    // 简单 (easy) — it must still surface as ever-weak in the summary.
    await _pumpPage(
      tester,
      items: [_item('alpha', null, 0)],
      repository: repository,
    );
    expect(find.text('本轮完成'), findsOneWidget);
    expect(find.textContaining('熟知 1'), findsOneWidget);
    expect(find.textContaining('曾评为忘记/模糊的词共 1 个'), findsOneWidget);
    expect(find.text('听写巩固（1）'), findsOneWidget);
    expect(find.text('中到英巩固（1）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfinished round resumes after leaving and re-entering', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    final items = [
      _item('alpha', null, 0, isFinished: false),
      _item('beta', null, 1, isFinished: false),
      _item('gamma', null, 2, isFinished: false),
    ];
    await _pumpPage(tester, items: items, repository: repository);

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    expect(find.textContaining('已完成 1 / 3'), findsOneWidget);

    // Leave the page entirely (back to the hub), then re-enter it: the
    // persisted snapshot should resume at 1/3, not restart from zero.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpPage(tester, items: items, repository: repository);

    expect(find.textContaining('已完成 1 / 3'), findsOneWidget);

    // Even with the snapshot gone, today's card review log (written by the
    // rating above) rebuilds the round at 1/3 on the next entry.
    await repository.deleteMaiMemoSession('today');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpPage(tester, items: items, repository: repository);
    expect(find.textContaining('已完成 1 / 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('synced snapshot applied while mounted restores progress', (
    tester,
  ) async {
    final repository = _ReloadableRepository();
    final items = [
      _item('alpha', null, 0, isFinished: false),
      _item('beta', null, 1, isFinished: false),
    ];
    late AppController controller;
    await _pumpPage(
      tester,
      items: items,
      repository: repository,
      onController: (c) => controller = c,
    );
    expect(find.textContaining('已完成 0 / 2'), findsOneWidget);

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    expect(find.textContaining('已完成 1 / 2'), findsOneWidget);
    final local = await repository.getMaiMemoSession('today');
    expect(local, isNotNull);

    // Another device finished both words: a newer snapshot for the same
    // day/list arrives via cloud sync.
    await repository.saveMaiMemoSession(
      MaiMemoSessionSnapshot(
        source: 'today',
        dayKey: local!.dayKey,
        queueKeys: const [],
        latestRatings: const {
          'voc-alpha': 'FAMILIAR',
          'voc-beta': 'FAMILIAR',
        },
        finishedKeys: const ['voc-alpha', 'voc-beta'],
        total: 2,
        practiceMode: 'recall',
        updatedAt: DateTime.now()
            .toUtc()
            .add(const Duration(seconds: 5))
            .toIso8601String(),
      ),
    );
    // Simulate sync applying remote data and bumping dataVersion.
    await controller.reloadFromStorage();
    await tester.pumpAndSettle();

    expect(find.text('本轮完成'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dictation consolidation resumes after leaving and re-entering', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    final items = [
      _item('alpha', null, 0, isFinished: false),
      _item('beta', null, 1, isFinished: false),
    ];
    await _pumpPage(tester, items: items, repository: repository);

    // Finish the recall round generically (order is shuffled): alpha gets
    // 忘记 on its first appearance only (ever-weak), everything else 认识.
    var alphaWeakGiven = false;
    for (var i = 0; i < 12; i++) {
      if (find.text('本轮完成').evaluate().isNotEmpty) break;
      await _tapText(tester, '显示释义');
      final isAlpha = find.text('alpha').evaluate().isNotEmpty;
      if (isAlpha && !alphaWeakGiven) {
        alphaWeakGiven = true;
        await _tapRating(tester, '忘记');
      } else {
        await _tapRating(tester, '认识');
      }
    }
    expect(find.text('本轮完成'), findsOneWidget);
    expect(find.text('听写巩固（1）'), findsOneWidget);

    // Start dictation consolidation on the weak subset [alpha] only.
    await _tapText(tester, '听写巩固（1）');
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(find.textContaining('已完成 0 / 1'), findsOneWidget);

    // Leave and re-enter: the spelling snapshot (subset queue) must
    // resume in dictation on alpha — not restart as a fresh recall round.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpPage(tester, items: items, repository: repository);
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(find.textContaining('已完成 0 / 1'), findsOneWidget);
    expect(find.text('alpha'), findsNothing);

    // Spell it and finish: the resumed round completes normally.
    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, 'alpha');
    await tester.pump();
    await _tapText(tester, '核对拼写');
    expect(find.text('拼写正确'), findsOneWidget);
    await _tapRating(tester, '认识');
    expect(find.text('本轮完成'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('familiar rating graduates the card, due days later', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('alpha', null, 0)],
      repository: repository,
    );

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final card = await repository.findStudyCardByFront('alpha');
    expect(card, isNotNull);
    expect(card!.srs, isNotNull);
    expect(card.srs!.state, CardSrsState.review, reason: 'no 10m step');
    expect(
      card.srs!.due.isAfter(
        DateTime.now().toUtc().add(const Duration(days: 1)),
      ),
      isTrue,
    );
    expect(card.reviewLogs.single.source, kCardReviewLogSourceMaiMemo);
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy learning card from today graduates on load', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await repository.init();
    final created = await repository.addStudyCard(
      source: 'maimemo',
      sourceLabel: '墨墨背词',
      category: WritingIssueCategory.vocabulary,
      front: 'alpha',
      back: 'back of alpha',
    );
    final now = DateTime.now();
    await repository.saveCardReview(
      created.id,
      schedule: CardSchedule(
        state: CardSrsState.learning,
        step: 1,
        stability: 2.3065,
        difficulty: 5,
        due: now.toUtc().add(const Duration(minutes: 10)),
        lastReview: now.toUtc(),
      ),
      log: CardReviewLog(
        id: 'rl_legacy',
        rating: CardRating.good,
        stateBefore: CardSrsState.newCard,
        reviewedAt: now.toUtc(),
      ),
    );

    await _pumpPage(
      tester,
      items: [_item('alpha', null, 0)],
      repository: repository,
    );

    final card = await repository.findStudyCardByFront('alpha');
    expect(card!.srs!.state, CardSrsState.review);
    expect(
      card.srs!.due.isAfter(now.toUtc().add(const Duration(days: 1))),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('refresh after finishing adds only the expanded daily plan', (
    tester,
  ) async {
    final repo = LocalFallbackRepository.inMemory();
    final items = [
      _item('alpha', null, 0),
      _item('beta', null, 1, isNew: true, isFinished: false),
      _item('gamma', null, 2),
    ];
    final client = await _pumpPage(
      tester,
      items: items,
      todayPlanTotal: 1,
      repository: repo,
    );
    await _finishRecallRound(tester);
    client.planTotal = 2;
    await _tapText(tester, '刷新词表');
    expect(find.text('beta'), findsOneWidget);
    expect(find.textContaining('已完成 1 / 2 · 还剩 1 次'), findsOneWidget);
    expect(find.textContaining('新增 1 个'), findsOneWidget);
    final saved = await repo.getMaiMemoSession('today');
    expect(saved?.finishedKeys, ['voc-alpha']);
    expect(saved?.queueKeys, ['voc-beta']);
    final card = await repo.findStudyCardByFront('alpha');
    expect(card!.reviewLogs, hasLength(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpPage(tester, items: items, todayPlanTotal: 2, repository: repo);
    expect(find.text('beta'), findsOneWidget);
    await _finishRecallRound(tester);
    expect(find.textContaining('认识 2'), findsOneWidget);
  });

  testWidgets('refresh keeps ratings made in flight and the revealed repeat', (
    tester,
  ) async {
    final items = [_item('alpha', null, 0)];
    final client = await _pumpPage(tester, items: items);
    client.pending = Completer<List<MaiMemoTodayItem>>();
    await tester.tap(find.text('刷新词表'));
    await tester.pump();
    expect(find.text('拉取中…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    client.pending!.complete([_item('beta', null, 0), _item('alpha', null, 1)]);
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsWidgets);
    expect(find.textContaining('第 2 次出现'), findsOneWidget);
    expect(find.byType(LxRatingButton), findsNWidgets(4));
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.pumpAndSettle();
    expect(find.text('beta'), findsOneWidget);
    expect(find.textContaining('已完成 1 / 2'), findsOneWidget);
  });

  testWidgets('refresh during dictation keeps input and defers new words', (
    tester,
  ) async {
    final items = [_item('alpha', null, 0)];
    await _pumpPage(tester, items: items);
    await _finishRecallRound(tester);
    await _tapText(tester, '听写巩固（1）');
    final field = find.byType(EditableText);
    await tester.enterText(field, 'alpha');
    items.add(_item('beta', null, 1, isNew: true, isFinished: false));
    await _tapText(tester, '刷新词表');
    expect(tester.widget<EditableText>(field).controller.text, 'alpha');
    await _tapText(tester, '核对拼写');
    await _tapRating(tester, '认识');
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('显示释义'), findsOneWidget);
    expect(find.textContaining('已完成 1 / 2'), findsOneWidget);
  });

  testWidgets('desktop list refresh keeps the round on failure and retries', (
    tester,
  ) async {
    final items = [_item('alpha', null, 0)];
    final client = await _pumpPage(tester, items: items, compact: false);
    await _tapText(tester, '列表');
    client.pending = Completer<List<MaiMemoTodayItem>>();
    await tester.tap(find.text('刷新词表'));
    await tester.pump();
    client.pending!.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('刷新失败，已保留当前词表'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    client.pending = null;
    items.add(_item('beta', null, 1));
    await _tapText(tester, '刷新词表');
    expect(find.text('共 2 个'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
  });

  testWidgets('empty today list offers a re-pull that picks up new items', (
    tester,
  ) async {
    final items = <MaiMemoTodayItem>[];
    await _pumpPage(tester, items: items);

    expect(find.text('今天没有要复习的词'), findsOneWidget);
    expect(find.text('重新拉取'), findsOneWidget);

    items.add(_item('alpha', null, 0));
    await _tapText(tester, '重新拉取');
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty today list auto re-pulls until items appear', (
    tester,
  ) async {
    final items = <MaiMemoTodayItem>[];
    await _pumpPage(tester, items: items);
    expect(find.text('今天没有要复习的词'), findsOneWidget);

    items.add(_item('alpha', null, 0));
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dictation: wrong spelling is flagged, then rating applies', (
    tester,
  ) async {
    await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);

    await _finishRecallRound(tester);
    await _tapText(tester, '听写巩固（1）');
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(find.text('abandon'), findsNothing);

    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, 'abandn');
    await tester.pump();

    await _tapText(tester, '核对拼写');
    // Heading plus the dictionary entry headword both show the spelling.
    expect(find.text('abandon'), findsWidgets);
    expect(find.textContaining('拼写不对'), findsOneWidget);

    await _tapRating(tester, '认识');
    expect(find.text('本轮完成'), findsOneWidget);
    expect(find.textContaining('认识 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dictation: correct spelling is confirmed', (tester) async {
    await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);

    await _finishRecallRound(tester);
    await _tapText(tester, '听写巩固（1）');
    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    // The spelling field takes focus on its own (ready to type).
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    await tester.enterText(field, ' Abandon ');
    await tester.pump();

    // Enter in the field checks the spelling.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('拼写正确'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('consolidation rating lands in the same card FSRS', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('abandon', 'FORGET', 0)],
      repository: repository,
    );

    // Recognition round: 认识 creates the 墨墨背词 card and graduates it.
    await _finishRecallRound(tester);
    StudyCard? card;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      card = await repository.findStudyCardByFront('abandon');
      if (card != null && card.reviewLogs.isNotEmpty) break;
    }
    expect(card, isNotNull);
    expect(card!.srs!.state, CardSrsState.review);
    expect(card.reviewLogs.single.rating, CardRating.good);
    expect(card.reviewLogs.single.source, kCardReviewLogSourceMaiMemo);
    final cardId = card.id;

    // 听写 consolidation: spell it right, rate 熟知.
    await _tapText(tester, '听写巩固（1）');
    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'abandon');
    await tester.pump();
    await _tapText(tester, '核对拼写');
    expect(find.text('拼写正确'), findsOneWidget);
    await _tapRating(tester, '熟知');
    expect(find.text('本轮完成'), findsOneWidget);

    // The same card (default-added 复习卡） gained the consolidation log
    // and its shared FSRS schedule advanced again.
    StudyCard? after;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      after = await repository.findStudyCardByFront('abandon');
      if (after != null && after.reviewLogs.length >= 2) break;
    }
    expect(after, isNotNull);
    expect(after!.id, cardId);
    expect(after.srs, isNotNull);
    expect(after.srs!.state, CardSrsState.review);
    expect(after.reviewLogs, hasLength(2));
    expect(after.reviewLogs.first.rating, CardRating.good);
    expect(after.reviewLogs.last.rating, CardRating.easy);
    expect(after.reviewLogs.last.source, kCardReviewLogSourceMaiMemo);
    expect(tester.takeException(), isNull);
  });

  testWidgets('second appearance still records the full grade', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('abandon', 'FORGET', 0)],
      repository: repository,
    );

    Future<List<CardRating>> ratings() async {
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        final card = await repository.findStudyCardByFront('abandon');
        if (card != null && card.reviewLogs.length >= 2) {
          return [for (final l in card.reviewLogs) l.rating];
        }
      }
      return const [];
    }

    // 1st appearance: 忘记 → again. 2nd (one repeat): 熟知 recorded as-is
    // (the downgrade kicks in only per two repeats).
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '忘记');
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '熟知');
    // 熟知 on the 2nd appearance finished the round at full grade.
    expect(await ratings(), [CardRating.again, CardRating.easy]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('third appearance downgrades by one grade', (tester) async {
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('abandon', 'FORGET', 0)],
      repository: repository,
    );

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '忘记');
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '忘记');
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '熟知');

    StudyCard? card;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      card = await repository.findStudyCardByFront('abandon');
      if (card != null && card.reviewLogs.length >= 3) break;
    }
    expect(card, isNotNull);
    // 熟知 (easy) on the 3rd appearance records as good (easy − 1 grade
    // for two repeats).
    expect(
      [for (final l in card!.reviewLogs) l.rating],
      [CardRating.again, CardRating.again, CardRating.good],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard: Enter reveals; digit rates after focus leaves', (
    tester,
  ) async {
    await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('显示释义'), findsNothing);
    expect(find.text('认识'), findsWidgets);

    // Move primary focus outside the review subtree (the top 列表/复习
    // segments), then rate with a digit key — the global handler applies.
    await _tapText(tester, '列表');
    await _tapText(tester, '复习');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.pumpAndSettle();
    expect(find.text('本轮完成'), findsOneWidget);
    expect(find.textContaining('认识 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('spelling field refocuses on the next card', (tester) async {
    await _pumpPage(
      tester,
      items: [_item('abandon', 'FORGET', 0), _item('banana', null, 1)],
    );
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    expect(find.text('本轮完成'), findsOneWidget);

    await _tapText(tester, '听写巩固（2）');
    Finder fieldFinder() => find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(
      tester.widget<EditableText>(fieldFinder()).focusNode.hasFocus,
      isTrue,
    );

    await tester.enterText(fieldFinder(), 'x');
    await tester.pump();
    await _tapText(tester, '核对拼写');
    await _tapRating(tester, '忘记');
    // Next card: the field is focused again, ready to type.
    await tester.pumpAndSettle();
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(
      tester.widget<EditableText>(fieldFinder()).focusNode.hasFocus,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('sticking triage: weak filter, study-count sort, parking', (
    tester,
  ) async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await repo.replaceMaiMemoStickingWords([
      _record(
        'v1',
        'abandon',
        studyCount: 30,
        lastResponse: 'FORGET',
        nextStudyDate: '2026-12-11T04:00:00+08:00',
      ),
      _record(
        'v2',
        'banana',
        studyCount: 5,
        lastResponse: 'FAMILIAR',
        nextStudyDate: '2026-12-10T04:00:00+08:00',
      ),
      _record(
        'v3',
        'cherry',
        studyCount: 40,
        lastResponse: 'VAGUE',
        nextStudyDate: '2026-12-12T04:00:00+08:00',
      ),
    ], fetchedAt: DateTime.utc(2026, 12, 9));

    await _pumpPage(
      tester,
      items: const [],
      repository: repo,
      source: MaiMemoWordSource.sticking,
    );

    // Triage chips show on the review tab too.
    expect(find.text('只练弱词'), findsOneWidget);
    expect(find.text('停车场'), findsOneWidget);

    await _tapText(tester, '列表');
    expect(find.text('abandon'), findsOneWidget);
    expect(find.text('banana'), findsOneWidget);
    expect(find.text('cherry'), findsOneWidget);

    // Weak-only hides the familiar word.
    await _tapText(tester, '只练弱词');
    expect(find.text('banana'), findsNothing);
    expect(find.text('abandon'), findsOneWidget);

    // Sort by study count: cherry (40) above abandon (30).
    await _tapText(tester, '学习次数');
    expect(
      tester.getTopLeft(find.text('cherry')).dy,
      lessThan(tester.getTopLeft(find.text('abandon')).dy),
    );

    // Park abandon from its detail sheet.
    await _tapText(tester, 'abandon');
    await _tapButton(tester, '停放这个词');
    expect(find.text('abandon'), findsNothing);
    expect(await repo.listMaiMemoParkedVocIds(), {'v1'});

    // Parked view shows only abandon; unparking empties it again.
    await _tapText(tester, '停车场');
    expect(find.text('abandon'), findsOneWidget);
    expect(find.text('cherry'), findsNothing);
    // Let the park toast fade so it no longer covers the sheet button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tapText(tester, 'abandon');
    await _tapButton(tester, '取消停放');
    expect(find.text('停车场是空的。在列表里打开单词可以停放。'), findsOneWidget);
    expect(await repo.listMaiMemoParkedVocIds(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('today source: all daily words, filters narrow the round', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      items: [
        _item('banana', 'FAMILIAR', 0),
        _item('apple', null, 1, isNew: true, isFinished: false),
        _item('cherry', 'FORGET', 2),
      ],
    );

    // Default 全部今日： the unfinished due word leads the round even
    // though a finished forgotten word is also in the queue.
    expect(find.text('apple'), findsOneWidget);
    expect(find.text('全部今日'), findsOneWidget);
    expect(find.text('待复习'), findsOneWidget);
    expect(find.text('今日错词'), findsOneWidget);

    await _tapText(tester, '列表');
    expect(find.text('apple'), findsOneWidget);
    expect(find.text('banana'), findsOneWidget);
    expect(find.text('cherry'), findsOneWidget);
    expect(find.textContaining('新词 · 未完成'), findsOneWidget);

    // 待复习 keeps only the unfinished word.
    await _tapText(tester, '待复习');
    expect(find.text('apple'), findsOneWidget);
    expect(find.text('banana'), findsNothing);
    expect(find.text('cherry'), findsNothing);

    // 今日错词 keeps only today's forgotten word.
    await _tapText(tester, '今日错词');
    expect(find.text('cherry'), findsOneWidget);
    expect(find.text('apple'), findsNothing);
    expect(find.text('banana'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('today source slices the due pool to the daily plan total', (
    tester,
  ) async {
    // 墨墨 reports a 2-word plan today; the due pool has a third word
    // (cherry) that rolls to a later day and must not show up.
    await _pumpPage(
      tester,
      items: [
        _item('abandon', 'FAMILIAR', 0),
        _item('banana', null, 1, isFinished: false),
        _item('cherry', 'FORGET', 2),
      ],
      todayPlanTotal: 2,
    );

    expect(find.text('banana'), findsOneWidget);

    await _tapText(tester, '列表');
    expect(find.text('abandon'), findsOneWidget);
    expect(find.text('banana'), findsOneWidget);
    expect(find.text('cherry'), findsNothing);
    expect(find.textContaining('共 2 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI 补充解释 saved elsewhere appears after controller notify', (
    tester,
  ) async {
    late AppController controller;
    await _pumpPage(
      tester,
      items: [_item('constable', null, 0)],
      onController: (c) => controller = c,
    );
    await _tapText(tester, '显示释义');
    expect(find.text('AI 补充解释'), findsNothing);

    // Simulate card review saving a supplement while this page is mounted.
    await controller.repository.saveAiWordInfo(
      AiWordInfo(
        word: 'constable',
        supplements: const ['词源补充说明'],
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    controller.notifyCardsChanged();
    await tester.pumpAndSettle();

    expect(find.text('AI 补充解释'), findsOneWidget);
    expect(find.textContaining('词源补充说明'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'word sheet sparkles: adds AI 补充, shows it and syncs to the existing card',
    (tester) async {
      final repository = LocalFallbackRepository.inMemory();
      await repository.init();
      final seeded = await repository.addStudyCard(
        source: 'maimemo',
        sourceLabel: '墨墨背词',
        category: WritingIssueCategory.vocabulary,
        front: 'constable',
        back: 'n. 治安官',
      );
      expect(seeded.tags, isNot(contains('AI补充')));
      await _pumpPage(
        tester,
        items: [_item('constable', null, 0)],
        repository: repository,
      );

      // Open the word detail from the list tab, then tap the sparkles
      // header action (AI 补充）.
      await _tapText(tester, '列表');
      await _tapText(tester, 'constable');
      expect(find.byIcon(FIcons.sparkles), findsOneWidget);
      await tester.tap(find.byIcon(FIcons.sparkles));
      await tester.pumpAndSettle();

      await _tapText(tester, '词根与助记');
      expect(find.text('全部加入卡片'), findsOneWidget);
      await _tapText(tester, '全部加入卡片');

      // Stored as its own supplement entry and shown in the open sheet.
      final info = await repository.getAiWordInfo('constable');
      expect(info?.supplements, ['词根与助记补充说明']);
      expect(find.text('AI 补充解释'), findsOneWidget);
      expect(find.textContaining('词根与助记补充说明'), findsWidgets);

      // The existing study card gained the synced block and the tag.
      final card = await repository.findStudyCardByFront('constable');
      expect(card, isNotNull);
      expect(
        card!.back,
        'n. 治安官\n\nAI 补充解释：\n- 词根与助记补充说明',
      );
      expect(card.tags, contains('AI补充'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'review card sparkles: appears after reveal, adds AI 补充 and syncs',
    (tester) async {
      final repository = LocalFallbackRepository.inMemory();
      await repository.init();
      await repository.addStudyCard(
        source: 'maimemo',
        sourceLabel: '墨墨背词',
        category: WritingIssueCategory.vocabulary,
        front: 'constable',
        back: 'n. 治安官',
      );
      await _pumpPage(
        tester,
        items: [_item('constable', null, 0)],
        repository: repository,
      );

      // No sparkles on the question side; it joins the revealed answer.
      expect(find.byIcon(FIcons.sparkles), findsNothing);
      await _tapText(tester, '显示释义');
      expect(find.byIcon(FIcons.sparkles), findsOneWidget);

      await tester.tap(find.byIcon(FIcons.sparkles));
      await tester.pumpAndSettle();
      await _tapText(tester, '词根与助记');
      expect(find.text('全部加入卡片'), findsOneWidget);
      await _tapText(tester, '全部加入卡片');

      final info = await repository.getAiWordInfo('constable');
      expect(info?.supplements, ['词根与助记补充说明']);
      expect(find.text('AI 补充解释'), findsOneWidget);
      expect(find.textContaining('词根与助记补充说明'), findsWidgets);

      final card = await repository.findStudyCardByFront('constable');
      expect(card, isNotNull);
      expect(card!.back, 'n. 治安官\n\nAI 补充解释：\n- 词根与助记补充说明');
      expect(card.tags, contains('AI补充'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('practice-created card carries stored supplements on its back', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await repository.init();
    await repository.saveAiWordInfo(
      AiWordInfo(
        word: 'abandon',
        supplements: const ['词根联想：a 离开 + band 绑定'],
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    await _pumpPage(
      tester,
      items: [_item('abandon', null, 0)],
      repository: repository,
    );

    // Reveal + rating creates the 墨墨背词 card (dictionary missing in this
    // harness, and no AI senses stored, so the back is the supplement block).
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    StudyCard? card;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      card = await repository.findStudyCardByFront('abandon');
      if (card != null && card.reviewLogs.isNotEmpty) break;
    }
    expect(card, isNotNull);
    expect(card!.tags, contains('AI补充'));
    expect(card.back, contains('AI 补充解释：'));
    expect(card.back, contains('- 词根联想：a 离开 + band 绑定'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('dictionary miss: AI enrich and mnemonic fill in the word', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
    );

    await _tapText(tester, '显示释义');
    // Wait for the offline dictionary load to settle on a miss.
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('词典未收录').evaluate().isNotEmpty) break;
    }
    expect(find.text('词典未收录'), findsOneWidget);
    expect(find.text('AI 完善'), findsOneWidget);
    expect(find.text('AI 助记'), findsWidgets);

    // AI完善 generates the categories, badged as AI-sourced.
    await _tapText(tester, 'AI 完善');
    expect(find.text('AI 生成'), findsNothing);
    expect(find.text('n. 旗袍'), findsOneWidget);
    // Example sentences render token-by-token (hover words), so the whole
    // sentence is not a single Text widget anymore.
    expect(find.textContaining('wore'), findsOneWidget);

    // AI助记 is a separate action with its own stored list.
    await _tapText(tester, 'AI 助记');
    expect(find.textContaining('穿着旗袍的女士走过老街'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('front examples show en before reveal and zh after', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await repository.saveAiWordInfo(
      const AiWordInfo(
        word: 'cheongsam',
        enrich: {
          'examples': [
            {'en': 'She wore a cheongsam.', 'zh': '她穿着旗袍。'},
          ],
        },
        updatedAt: '2026-01-01T00:00:00.000Z',
      ),
    );
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      repository: repository,
      reviewShowExamples: true,
    );

    // Looking at the question (not yet revealed): example already visible,
    // English only, no translation, headword token highlighted.
    expect(find.text('例句'), findsOneWidget);
    expect(find.textContaining('wore'), findsOneWidget);
    expect(find.textContaining('她穿着旗袍'), findsNothing);
    final highlighted = tester
        .widgetList<Text>(find.text('cheongsam'))
        .where((w) => w.style?.fontWeight == FontWeight.w700)
        .toList();
    expect(highlighted, isNotEmpty);

    // After the answer appears the Chinese translation joins the same line.
    await _tapText(tester, '显示释义');
    expect(find.textContaining('她穿着旗袍'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('practice settings sheet toggles show-examples', (tester) async {
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      repository: repository,
      compact: false,
    );
    expect(find.text('She wore a cheongsam.'), findsNothing);

    await tester.tap(find.byIcon(FIcons.slidersHorizontal));
    await tester.pumpAndSettle();
    expect(find.text('练习设置'), findsOneWidget);
    expect(find.text('单词/词组显示例句'), findsOneWidget);

    await tester.tap(find.byType(FSwitch));
    await tester.pumpAndSettle();
    expect((await repository.getSettings()).reviewShowExamples, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop R refreshes the mnemonic after reveal', (
    tester,
  ) async {
    final ai = _FakeAiClient();
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      compact: false,
      aiClient: ai,
    );

    await _tapText(tester, '显示释义 (回车)');
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('词典未收录').evaluate().isNotEmpty) break;
    }
    expect(find.text('AI 助记'), findsWidgets);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pumpAndSettle();
    expect(ai.mnemonicCalls, 1);
    expect(find.textContaining('穿着旗袍的女士走过老街'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pumpAndSettle();
    expect(ai.mnemonicCalls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI enrich and mnemonic run side by side and merge', (
    tester,
  ) async {
    final ai = _GatedAiClient();
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      repository: repository,
      aiClient: ai,
    );

    await _tapText(tester, '显示释义');
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('词典未收录').evaluate().isNotEmpty) break;
    }
    expect(find.text('词典未收录'), findsOneWidget);

    // Start AI完善 and hold it in flight (no pumpAndSettle: the spinner
    // animates forever); AI助记 must still be tappable.
    await tester.ensureVisible(find.text('AI 完善').first);
    await tester.tap(find.text('AI 完善').first);
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.text('AI 助记').first);
    await tester.tap(find.text('AI 助记').first);
    await tester.pump();
    await tester.pump();

    ai.release.complete();
    await tester.pumpAndSettle();

    // Both results landed in the one synced record, neither overwriting
    // the other.
    final infos = await repository.listAiWordInfos();
    expect(infos.single.word, 'cheongsam');
    expect(infos.single.enrich['senses'], isNotEmpty);
    expect(infos.single.mnemonics.single, contains('穿着旗袍的女士走过老街'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reveal and rating play review haptics', (tester) async {
    final played = <String>[];
    Haptics.onPlay = played.add;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('lingox/haptics'),
      (_) async => null,
    );
    addTearDown(() {
      Haptics.onPlay = null;
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(
        const MethodChannel('lingox/haptics'),
        null,
      );
    });

    await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '忘记');

    expect(played, ['tick', 'buzz']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dictation without an example: AI enriches first, then asks', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      repository: repository,
      autoAiEnrich: true,
    );

    // No dictionary, no stored example: choosing 听写 consolidation must
    // silently run AI完善 first, then pose the question with the blanked
    // example.
    await _finishRecallRound(tester);
    await _tapText(tester, '听写巩固（1）');
    expect(find.text('听发音，拼出这个词'), findsOneWidget);
    expect(find.text('She wore a ______.'), findsOneWidget);
    expect(find.text('她穿着旗袍。'), findsOneWidget);
    expect(find.text('cheongsam'), findsNothing);

    final infos = await repository.listAiWordInfos();
    expect(infos.single.word, 'cheongsam');
    expect(infos.single.enrich['examples'], isNotEmpty);

    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, 'cheongsam');
    await tester.pump();
    await _tapText(tester, '核对拼写');
    expect(find.text('拼写正确'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zhToEn: Chinese meaning prompts, blanked example clues', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      repository: repository,
      autoAiEnrich: true,
    );

    // Dict miss + no stored AI info: 中到英 consolidation also enriches
    // first (meaning and example), then poses the question.
    await _finishRecallRound(tester);
    await _tapText(tester, '中到英巩固（1）');
    expect(find.text('n. 旗袍'), findsOneWidget);
    expect(find.text('She wore a ______.'), findsOneWidget);
    expect(find.text('她穿着旗袍。'), findsOneWidget);
    expect(find.text('cheongsam'), findsNothing);

    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, 'cheongsan');
    await tester.pump();
    await _tapText(tester, '核对拼写');
    expect(find.textContaining('拼写不对'), findsOneWidget);

    await _tapRating(tester, '认识');
    expect(find.text('本轮完成'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('spelling with a stored example does not regenerate AI', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    await repository.init();
    // cheongsam misses the dictionary, so the stored AI example is the
    // only usable one (a dictionary example would correctly win instead).
    await repository.saveAiWordInfo(
      AiWordInfo(
        word: 'cheongsam',
        enrich: {
          'senses': [
            {'pos': 'n.', 'meaning': '旗袍'},
          ],
          'examples': [
            {'en': 'She wore a long cheongsam.', 'zh': '她穿着一件长旗袍。'},
          ],
        },
        updatedAt: '2026-12-11T00:00:00.000Z',
      ),
    );
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      repository: repository,
    );

    // The stored example is usable, so no silent AI完善 may overwrite it.
    await _finishRecallRound(tester);
    await _tapText(tester, '听写巩固（1）');
    expect(find.text('She wore a long ______.'), findsOneWidget);
    expect(find.text('她穿着一件长旗袍。'), findsOneWidget);
    final infos = await repository.listAiWordInfos();
    expect(infos.single.enrich['examples'], [
      {'en': 'She wore a long cheongsam.', 'zh': '她穿着一件长旗袍。'},
    ]);

    // Finish the dictation consolidation, then choose 中到英 consolidation
    // from the new summary — it reuses the same stored info for its prompt.
    final dictField = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.enterText(dictField, 'cheongsam');
    await tester.pump();
    await _tapText(tester, '核对拼写');
    expect(find.text('拼写正确'), findsOneWidget);
    await _tapRating(tester, '熟知');
    expect(find.text('本轮完成'), findsOneWidget);

    await _tapText(tester, '中到英巩固（1）');
    expect(find.text('n. 旗袍'), findsOneWidget);
    expect(find.text('She wore a long ______.'), findsOneWidget);
    expect(find.text('cheongsam'), findsNothing);

    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, ' Cheongsam ');
    await tester.pump();
    await _tapText(tester, '核对拼写');
    expect(find.text('拼写正确'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'stored enrich without a usable example is force-regenerated',
    (tester) async {
      final repository = LocalFallbackRepository.inMemory();
      await repository.init();
      // AI完善 already completed in an earlier review (enrich non-empty),
      // but its only example cannot be blanked for "hive" (and the bundled
      // dictionary has no example for hive either): recall auto-enrich
      // would never re-run, and the missing-only request would never ask
      // for a new example.
      await repository.saveAiWordInfo(
        AiWordInfo(
          word: 'hive',
          enrich: {
            'senses': [
              {'pos': 'n.', 'meaning': '蜂巢'},
            ],
            'examples': [
              {'en': 'Bees live there in swarms.', 'zh': '蜜蜂成群地住在那里。'},
            ],
          },
          updatedAt: '2026-12-11T00:00:00.000Z',
        ),
      );
      final ai = _FakeAiClient();
      await _pumpPage(
        tester,
        items: [_item('hive', null, 0, isFinished: false)],
        repository: repository,
        aiClient: ai,
        autoAiEnrich: true,
      );

      // The recall reveal forces one regeneration (no usable example).
      await _finishRecallRound(tester);
      expect(ai.enrichCalls, greaterThanOrEqualTo(1));

      // The fake reply only has a cheongsam example, still unusable for
      // "hive", so the 中到英 question proceeds without a clue — but the
      // pre-generation must have run and saved its reply.
      await _tapText(tester, '中到英巩固（1）');
      expect(find.text('暂无例句'), findsOneWidget);
      final infos = await repository.listAiWordInfos();
      expect(infos.single.word, 'hive');
      expect(infos.single.enrich['examples'], [
        {'en': 'She wore a cheongsam.', 'zh': '她穿着旗袍。'},
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('long-press AI助记 picks a mnemonic prompt preset', (
    tester,
  ) async {
    final repository = LocalFallbackRepository.inMemory();
    final ai = _FakeAiClient();
    await _pumpPage(
      tester,
      items: [_item('cheongsam', null, 0, isFinished: false)],
      repository: repository,
      aiClient: ai,
      aiMnemonicCustomPrompts: const [
        AiMnemonicPromptPreset(
          id: 'custom_1',
          name: '谐音优先',
          prompt: '只用中文谐音编口诀。',
        ),
      ],
    );

    // Reveal the word so the pinned AI action row shows.
    await _tapText(tester, '显示释义');
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('AI 助记').evaluate().isNotEmpty) break;
    }
    expect(find.text('AI 助记'), findsWidgets);

    // Long-press opens the preset picker instead of generating.
    await tester.longPress(find.text('AI 助记').first);
    await tester.pumpAndSettle();
    expect(find.text('选择 AI 助记提示'), findsOneWidget);
    expect(find.text('谐音优先'), findsOneWidget);
    expect(ai.mnemonicCalls, 0);

    await _tapText(tester, '谐音优先');
    final saved = await repository.getSettings();
    expect(saved.aiMnemonicActivePromptId, 'custom_1');
    expect(saved.activeAiMnemonicPrompt.name, '谐音优先');
    // Picking a preset must not itself generate a mnemonic.
    expect(ai.mnemonicCalls, 0);
    expect(await repository.listAiWordInfos(), isEmpty);

    // A plain tap still generates with the selected preset active.
    await _tapText(tester, 'AI 助记');
    expect(ai.mnemonicCalls, 1);
    expect(await repository.listAiWordInfos(), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('undo button returns to previous word and reverts FSRS + snapshot', (
    tester,
  ) async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await repo.addStudyCard(
      source: 'maimemo',
      sourceLabel: '墨墨背词',
      category: WritingIssueCategory.vocabulary,
      front: 'abandon',
      back: '放弃',
    );
    await _pumpPage(
      tester,
      repository: repo,
      items: [_item('abandon', 'FORGET', 0), _item('brisk', 'VAGUE', 1)],
    );
    expect(find.text('abandon'), findsOneWidget);

    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    expect(find.text('brisk'), findsOneWidget);

    await tester.tap(find.byIcon(FIcons.undo2));
    await tester.pumpAndSettle();

    expect(find.text('abandon'), findsOneWidget);
    expect(find.textContaining('显示释义'), findsOneWidget);
    final card = await repo.findStudyCardByFront('abandon');
    expect(card?.srs, isNull);
    expect(card?.reviewLogs, isEmpty);
    final snap = await repo.getMaiMemoSession('today');
    expect(snap?.finishedKeys, isEmpty);
    expect(snap?.queueKeys.first, contains('abandon'));
  });

  testWidgets('summary screen 返回上一个 restores the last word', (
    tester,
  ) async {
    await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);
    await _finishRecallRound(tester);
    expect(find.text('本轮完成'), findsOneWidget);

    await _tapButton(tester, '返回上一个');
    expect(find.text('abandon'), findsOneWidget);
    expect(find.textContaining('显示释义'), findsOneWidget);
  });

  testWidgets('Ctrl+Z shortcut returns to previous word', (tester) async {
    await _pumpPage(
      tester,
      items: [_item('abandon', 'FORGET', 0), _item('brisk', 'VAGUE', 1)],
    );
    await _tapText(tester, '显示释义');
    await _tapRating(tester, '认识');
    expect(find.text('brisk'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.text('abandon'), findsOneWidget);
    expect(find.textContaining('显示释义'), findsOneWidget);
  });

  group('自动播放音频', () {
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

    testWidgets('off speaks nothing on show or reveal', (tester) async {
      await _pumpPage(tester, items: [_item('abandon', 'FORGET', 0)]);
      await _tapText(tester, '显示释义');
      expect(tts.spoken, isEmpty);
    });

    testWidgets('recall speaks the word on show and on reveal', (tester) async {
      await _pumpPage(
        tester,
        items: [_item('abandon', 'FORGET', 0)],
        ttsAutoPlayReview: true,
      );
      expect(tts.spoken, ['abandon']);
      expect(tts.ids, ['maimemo:voc-abandon:question']);
      await _tapText(tester, '显示释义');
      expect(tts.spoken, ['abandon', 'abandon']);
      expect(tts.ids, [
        'maimemo:voc-abandon:question',
        'maimemo:voc-abandon:answer',
      ]);
    });

    testWidgets('dictation speaks on show and after checking', (tester) async {
      await _pumpPage(
        tester,
        items: [_item('abandon', 'FORGET', 0)],
        ttsAutoPlayReview: true,
      );
      await _finishRecallRound(tester);
      tts.spoken.clear();
      tts.ids.clear();
      await _tapText(tester, '听写巩固（1）');
      expect(tts.spoken, ['abandon']);
      final field = find.descendant(
        of: find.byType(FTextField),
        matching: find.byType(EditableText),
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, 'abandon');
      await tester.pump();
      await _tapText(tester, '核对拼写');
      expect(tts.spoken, ['abandon', 'abandon']);
    });

    testWidgets('zh-to-en waits until the spelling is checked', (
      tester,
    ) async {
      await _pumpPage(
        tester,
        items: [_item('abandon', 'FORGET', 0)],
        ttsAutoPlayReview: true,
      );
      await _finishRecallRound(tester);
      tts.spoken.clear();
      tts.ids.clear();
      await _tapText(tester, '中到英巩固（1）');
      expect(tts.spoken, isEmpty);
      final field = find.descendant(
        of: find.byType(FTextField),
        matching: find.byType(EditableText),
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, 'abandon');
      await tester.pump();
      await _tapText(tester, '核对拼写');
      expect(tts.spoken, ['abandon']);
    });
  });

  group('spelling helpers', () {
    test('blankedSpellingExample blanks exact and inflected forms', () {
      expect(
        blankedSpellingExample('She wore a Cheongsam.', 'cheongsam'),
        'She wore a ______.',
      );
      expect(
        blankedSpellingExample('He abandoned the plan.', 'abandon'),
        'He ______ the plan.',
      );
      expect(
        blankedSpellingExample('She wore a cheongsam.', 'abandon'),
        isNull,
      );
      expect(blankedSpellingExample('', 'abandon'), isNull);
      expect(blankedSpellingExample('Anything.', ''), isNull);
    });

    test('blankedSpellingExample blanks stem-changing inflections', () {
      // e-drop before -ing.
      expect(
        blankedSpellingExample(
          'The police arrested him for smuggling.',
          'smuggle',
        ),
        'The police arrested him for ______.',
      );
      // consonant + y -> i before -es/-ed.
      expect(
        blankedSpellingExample(
          'Her career exemplifies the American dream.',
          'exemplify',
        ),
        'Her career ______ the American dream.',
      );
      expect(
        blankedSpellingExample('He tried his best.', 'try'),
        'He ______ his best.',
      );
      // The pronoun "us" must not be mistaken for an e-drop form of "use".
      expect(blankedSpellingExample('Tell us a story.', 'use'), isNull);
      // A vowel + y keeps its stem (play -> played, already prefix-matched).
      expect(
        blankedSpellingExample('She played the piano.', 'play'),
        'She ______ the piano.',
      );
    });

    test('blankedSpellingExample blanks alternate dictionary forms', () {
      // Irregular past via the entry's forms map.
      expect(
        blankedSpellingExample(
          'He went home early.',
          'go',
          alternateForms: ['went', 'gone', 'going', 'goes'],
        ),
        'He ______ home early.',
      );
      // Lemma alternate for an inflected target.
      expect(
        blankedSpellingExample(
          'Debt can cripple an economy.',
          'crippled',
          alternateForms: ['cripple'],
        ),
        'Debt can ______ an economy.',
      );
      // Without the alternate, the same sentence stays unblankable.
      expect(blankedSpellingExample('He went home early.', 'go'), isNull);
    });

    test('spellingMatches ignores case and surrounding whitespace', () {
      expect(spellingMatches(' Abandon ', 'abandon'), isTrue);
      expect(spellingMatches('abandn', 'abandon'), isFalse);
    });

    test('practice mode codes round-trip with legacy dictation fallback', () {
      for (final mode in MaiMemoPracticeMode.values) {
        expect(MaiMemoPracticeMode.fromCode(mode.code), mode);
      }
      expect(
        MaiMemoPracticeMode.fromCode('', dictation: true),
        MaiMemoPracticeMode.dictation,
      );
      expect(MaiMemoPracticeMode.fromCode(null), MaiMemoPracticeMode.recall);
      expect(MaiMemoPracticeMode.zhToEn.isSpelling, isTrue);
      expect(MaiMemoPracticeMode.recall.isSpelling, isFalse);
    });

    test('session snapshot persists the practice mode', () {
      final snapshot = MaiMemoSessionSnapshot(
        source: 'today',
        queueKeys: const ['voc-abandon'],
        practiceMode: MaiMemoPracticeMode.zhToEn.code,
        dictation: true,
      );
      final restored = MaiMemoSessionSnapshot.fromJson(
        Map<String, dynamic>.from(snapshot.toJson()),
      );
      expect(restored.practiceMode, 'zh2en');
      expect(restored.dictation, isTrue);
      // Legacy snapshots without the field still decode.
      final legacy = MaiMemoSessionSnapshot.fromJson({
        'source': 'today',
        'queueKeys': ['voc-abandon'],
        'dictation': true,
      });
      expect(legacy.practiceMode, '');
      expect(
        MaiMemoPracticeMode.fromCode(
          legacy.practiceMode,
          dictation: legacy.dictation,
        ),
        MaiMemoPracticeMode.dictation,
      );
    });
  });
}
