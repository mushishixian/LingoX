// The 墨墨单词 page's review tab: four-grade rating with spaced requeueing
// of weak words, and the 听音默写 dictation mode (type the spelling, check,
// then rate). The dictionary asset bundle is missing on purpose: reveal and
// rating work without a dictionary hit (it just shows the loading state).

// ignore_for_file: deprecated_member_use

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/maimemo_client.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/rating_button.dart';
import 'package:lingox/features/practice/maimemo/maimemo_words_page.dart';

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
  @override
  Future<Map<String, dynamic>?> enrichWord({
    required AppSettings settings,
    required String word,
    String? meaningZhHint,
    Map<String, dynamic> existingContext = const {},
    List<String> missingCategories = const [],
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
  Future<AiMnemonicResult> generateMnemonic({
    required AppSettings settings,
    required String word,
    required String meaningZh,
    List<String> confusables = const [],
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async => const AiMnemonicResult(
    mnemonic: '【场景故事】穿着旗袍的女士走过老街，记住 cheongsam。',
    exampleEn: 'She wore a cheongsam.',
    exampleZh: '她穿着旗袍。',
  );
}

class _FakeMaiMemoClient extends MaiMemoClient {
  _FakeMaiMemoClient(this._items, {this.planTotal = 1 << 30});

  final List<MaiMemoTodayItem> _items;

  /// Today's planned quota; defaults to "no cap" (whole due pool).
  final int planTotal;

  @override
  Future<MaiMemoStudyProgress> getStudyProgress(AppSettings settings) async =>
      MaiMemoStudyProgress(finished: 0, total: planTotal, studyTimeMs: 0);

  @override
  Future<List<MaiMemoTodayItem>> getTodayItems(
    AppSettings settings, {
    int limit = 20,
    bool onlyUnfinished = true,
  }) async => _items;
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

Future<void> _pumpPage(
  WidgetTester tester, {
  required List<MaiMemoTodayItem> items,
  LocalFallbackRepository? repository,
  MaiMemoWordSource source = MaiMemoWordSource.today,
  int? todayPlanTotal,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: repository ?? LocalFallbackRepository.inMemory(),
    aiClient: _FakeAiClient(),
    maimemoClient: _FakeMaiMemoClient(
      items,
      planTotal: todayPlanTotal ?? (1 << 30),
    ),
  );
  await controller.initialize();
  await controller.updateSettings(
    controller.settings.copyWith(aiApiKey: 'test-key'),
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
          bundle: _MissingBundle(),
          child: MediaQuery(
            data: const MediaQueryData(size: Size(390, 844)),
            child: FTheme(
              data: buildLingoTheme(
                controller.settings,
                Brightness.light,
                touch: true,
              ),
              child: LxScope(
                glass: false,
                compact: true,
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
    if (find.text('显示释义').evaluate().isNotEmpty) break;
  }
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
    expect(find.text('看词想义'), findsOneWidget);
    expect(find.text('听音默写'), findsOneWidget);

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
    expect(find.text('重练没掌握的（1）'), findsOneWidget);

    // Retry-weak restarts the round on that word.
    await _tapText(tester, '重练没掌握的（1）');
    expect(find.text('abandon'), findsOneWidget);
    expect(find.text('显示释义'), findsOneWidget);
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

    await _tapText(tester, '听音默写');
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

    await _tapText(tester, '听音默写');
    final field = find.descendant(
      of: find.byType(FTextField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, ' Abandon ');
    await tester.pump();

    await _tapText(tester, '核对拼写');
    expect(find.text('拼写正确'), findsOneWidget);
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
    expect(find.text('AI 生成'), findsWidgets);
    expect(find.text('n. 旗袍'), findsOneWidget);
    // Example sentences render token-by-token (hover words), so the whole
    // sentence is not a single Text widget anymore.
    expect(find.textContaining('wore'), findsOneWidget);

    // AI助记 is a separate action with its own stored list.
    await _tapText(tester, 'AI 助记');
    expect(find.textContaining('穿着旗袍的女士走过老街'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
