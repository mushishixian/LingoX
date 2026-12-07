// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_popup.dart';
import 'package:lingox/features/translation/translation_diff.dart';

/// Records speak calls instead of using the engine.
class _FakeTts extends TtsService {
  final List<(String, String?)> calls = [];

  @override
  Future<TtsResult> speak(String text, {String? id, String? language}) async {
    calls.add((text, id));
    return TtsResult.started;
  }
}

/// Canned AI answers for the capture popup and the translation grading.
class _FakeAi extends AiClient {
  CaptureTranslation? capture;
  WritingCorrectionResult? correction;

  @override
  Future<CaptureTranslation?> captureTranslate({
    required AppSettings settings,
    required String text,
    String target = 'auto',
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async => capture;

  @override
  Future<WritingCorrectionResult> correctTranslation({
    required AppSettings settings,
    required String direction,
    required String sourceText,
    required String userTranslation,
    String? referenceTranslation,
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async => correction!;
}

const _entriesTsv =
    'abandon\tabandon\tə\'bændən\tvt. 放弃, 抛弃\\n n. 放任\tcet4 cet6 ky'
    '\tp:abandoned/d:abandoned/i:abandoning/3:abandons\t2\t1\t3000\n';

const _formsTsv = 'abandoned\tabandon\tp\n';

const _planeSentence = 'The plane took off on time.';

bool _isSpeaker(Widget w, String id) => w is LxSpeakButton && w.id == id;

Finder _speaker(String id) => find.byWidgetPredicate((w) => _isSpeaker(w, id));

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _pumpCapture(
  WidgetTester tester, {
  required Size size,
  required AppSettings settings,
  required AiClient aiClient,
  required String initialText,
}) async {
  _useViewport(tester, size);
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
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (_) => MediaQuery(
                data: MediaQueryData(size: size),
                child: FTheme(
                  data: buildLingoTheme(
                    settings,
                    Brightness.light,
                    touch: compact,
                  ),
                  child: LxScope(
                    glass: false,
                    compact: compact,
                    accent: settings.themeColor,
                    child: SizedBox(
                      width: size.width,
                      height: size.height,
                      child: CapturePopup(
                        key: ValueKey(initialText),
                        settings: settings,
                        aiClient: aiClient,
                        initialText: initialText,
                        onClose: () {},
                        onSaveCard: (CaptureCardDraft _) async {},
                        dictionary: Future.value(
                          OfflineDictionary.fromStrings('', ''),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  late _FakeTts fake;
  late TtsService original;

  setUp(() {
    original = TtsService.instance;
    fake = _FakeTts();
    TtsService.instance = fake;
  });

  tearDown(() {
    TtsService.instance = original;
  });

  testWidgets('DictEntryView speaker reads the headword', (tester) async {
    _useViewport(tester, const Size(390, 844));
    final dict = OfflineDictionary.fromStrings(_entriesTsv, _formsTsv);
    final lookup = dict.lookup('abandon')!;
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
                  data: const MediaQueryData(size: Size(390, 844)),
                  child: FTheme(
                    data: buildLingoTheme(
                      const AppSettings(),
                      Brightness.light,
                      touch: true,
                    ),
                    child: LxScope(
                      glass: false,
                      compact: true,
                      accent: 'indigo',
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: DictEntryView(lookup),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    final speaker = _speaker('dict:abandon');
    expect(speaker, findsOneWidget);
    await tester.tap(speaker);
    await tester.pump();

    expect(fake.calls, [('abandon', 'dict:abandon')]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture popup: source speaker reads English, not Chinese', (
    tester,
  ) async {
    await _pumpCapture(
      tester,
      size: const Size(420, 460),
      settings: const AppSettings(),
      aiClient: _FakeAi(),
      initialText: _planeSentence,
    );

    final speaker = _speaker('capture-src');
    expect(speaker, findsOneWidget);
    await tester.tap(speaker);
    await tester.pump();
    expect(fake.calls, [(_planeSentence, 'capture-src')]);

    // Overlay reads its initial entries once, so unmount before re-pumping.
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpCapture(
      tester,
      size: const Size(420, 460),
      settings: const AppSettings(),
      aiClient: _FakeAi(),
      initialText: '你好世界',
    );
    expect(_speaker('capture-src'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture popup: AI example sentence has its own speaker', (
    tester,
  ) async {
    final ai = _FakeAi()
      ..capture = const CaptureTranslation(
        source: 'take off',
        sourceLang: 'en',
        translation: '起飞',
        isTerm: true,
        exampleEn: _planeSentence,
        exampleZh: '飞机准时起飞了。',
      );
    await _pumpCapture(
      tester,
      size: const Size(420, 460),
      settings: const AppSettings(
        aiBaseUrl: 'https://ai.example.com/v1',
        aiApiKey: 'test-key',
        aiModel: 'test-model',
        captureShowDetails: true,
      ),
      aiClient: ai,
      initialText: 'take off',
    );
    await tester.pump();

    final example = _speaker('capture-ex');
    expect(example, findsOneWidget);
    await tester.tap(example);
    await tester.pump();
    expect(fake.calls.last, (_planeSentence, 'capture-ex'));
  });

  testWidgets('capture popup source speaker stays on screen at 390x844', (
    tester,
  ) async {
    await _pumpCapture(
      tester,
      size: const Size(390, 844),
      settings: const AppSettings(),
      aiClient: _FakeAi(),
      initialText:
          'Although the committee had discussed the proposal for several '
          'months, it still could not agree on a single budget for the '
          'coming year.',
    );

    final speaker = _speaker('capture-src');
    expect(speaker, findsOneWidget);
    final rect = tester.getRect(speaker);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(844));
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI查询 dictionary-only record for abandon speaks abandon', (
    tester,
  ) async {
    _useViewport(tester, const Size(1280, 800));
    await tester.runAsync(preloadDictionary);
    final dict = dictionaryIfReady()!.lookup('abandon')!;
    final repository = LocalFallbackRepository.inMemory();
    await repository.saveAiQuery(
      AiQueryRecord(
        id: 1700000000000002,
        modeId: 'word',
        modeName: '查词',
        question: 'abandon',
        answer: dictCardBack(dict),
        cards: const [],
        addedCardIndexes: const [],
        createdAt: DateTime.now().toIso8601String(),
      ),
    );
    final controller = AppController(
      repository: repository,
      aiClient: _FakeAi(),
    );
    await controller.initialize();

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.query);
    await tester.pumpAndSettle();
    await tester.tap(find.text('abandon').first);
    await tester.pumpAndSettle();

    final questionSpeaker = _speaker('query-q:1700000000000002');
    expect(questionSpeaker, findsOneWidget);
    expect(_speaker('dict:abandon'), findsOneWidget);

    await tester.tap(questionSpeaker);
    await tester.pump();
    expect(fake.calls.last, ('abandon', 'query-q:1700000000000002'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('translation grading: reference and correction have speakers', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    const reference =
        'Committing to fifteen minutes of immersive practice every day is '
        'more effective than cramming for three hours on the weekend.';
    const corrected =
        'Committing to fifteen minutes of immersive practice daily beats '
        'cramming for three hours.';
    final ai = _FakeAi()
      ..correction = const WritingCorrectionResult(
        corrected: corrected,
        comment: '',
        issues: [],
      );
    final controller = AppController(
      repository: LocalFallbackRepository.inMemory(),
      aiClient: ai,
    );
    await controller.initialize();

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.translation);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practice-module-translation')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText).last, 'my answer');
    await tester.pump();
    await tester.tap(find.text('AI 批改'));
    await tester.pumpAndSettle();

    final refSpeaker = _speaker('tr-ref:single');
    expect(refSpeaker, findsOneWidget);
    await tester.tap(refSpeaker);
    await tester.pump();
    expect(fake.calls.last.$2, 'tr-ref:single');
    expect(fake.calls.last.$1, TtsService.englishForSpeech(reference));

    final corrSpeaker = _speaker('tr-corr:single');
    expect(corrSpeaker, findsOneWidget);
    await tester.ensureVisible(corrSpeaker);
    await tester.pump();
    await tester.tap(corrSpeaker);
    await tester.pump();
    expect(fake.calls.last, (corrected, 'tr-corr:single'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
