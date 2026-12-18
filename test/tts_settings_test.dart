import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';

class _VoiceTts extends TtsService {
  @override
  Future<List<String>> systemEngines() async =>
      defaultTargetPlatform == TargetPlatform.android
      ? const ['com.google.android.tts', 'org.nobody.multitts']
      : const [];

  @override
  Future<List<TtsVoice>> voices({String? languagePrefix}) async => const [
    TtsVoice(name: 'Samantha', locale: 'en-US'),
    TtsVoice(name: 'Daniel', locale: 'en-GB'),
  ];

  @override
  Future<TtsAvailability> availability() async => TtsAvailability.ok;
}

Future<AppController> _pump(WidgetTester tester, {required Size size}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  controller.setTab(LxTabs.settings);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _openLocalData(
  WidgetTester tester, {
  required bool desktop,
}) async {
  final finder = find.text('语音与本地数据');
  await tester.ensureVisible(desktop ? finder.last : finder.first);
  await tester.pumpAndSettle();
  await tester.tap(desktop ? finder.last : finder.first);
  await tester.pumpAndSettle();
}

void main() {
  late TtsService original;

  setUp(() {
    original = TtsService.instance;
    TtsService.instance = _VoiceTts();
  });

  tearDown(() {
    TtsService.instance = original;
  });

  for (final phone in [true, false]) {
    testWidgets('朗读 card renders (${phone ? 'phone 390x844' : 'desktop'})',
        (tester) async {
      debugDefaultTargetPlatformOverride =
          phone ? TargetPlatform.android : TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await _pump(
        tester,
        size: phone ? const Size(390, 844) : const Size(1280, 800),
      );
      await _openLocalData(tester, desktop: !phone);

      expect(find.text('全局朗读'), findsOneWidget);
      expect(
        find.text('控制整个软件（AI 对话、卡片、复习、查词、练习）的朗读语音与语速'),
        findsOneWidget,
      );
      expect(find.text('美式'), findsOneWidget);
      expect(find.text('英式'), findsOneWidget);
      expect(find.text('语速'), findsOneWidget);
      expect(find.text('1.0×'), findsOneWidget);
      expect(find.text('试听'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('saving the accent updates the settings', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = await _pump(tester, size: const Size(1280, 800));
    await _openLocalData(tester, desktop: true);

    expect(controller.settings.ttsAccent, 'en-US');
    await tester.ensureVisible(find.text('英式').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('英式').first);
    await tester.pumpAndSettle();
    expect(controller.settings.ttsAccent, 'en-GB');
  });

  testWidgets('speed slider end saves a 0.1-step speed', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = await _pump(tester, size: const Size(1280, 800));
    await _openLocalData(tester, desktop: true);

    // Pointer drags do not reach forui's slider in widget tests, so call the
    // slider's onEnd (what a release fires) directly. 0.7 of the track is
    // 0.5 + 0.7 = 1.2x.
    await tester.ensureVisible(find.byType(FSlider).first);
    await tester.pumpAndSettle();
    final slider = tester.widget<FSlider>(find.byType(FSlider).first);
    slider.onEnd!(FSliderValue(max: 0.7));
    await tester.pumpAndSettle();
    expect(controller.settings.ttsSpeed, closeTo(1.2, 1e-9));
    expect(find.text('1.2×'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自动播放音频 in 卡片设置 toggles ttsAutoPlayReview', (tester) async {
    final controller = await _pump(tester, size: const Size(390, 844));
    expect(controller.settings.ttsAutoPlayReview, isFalse);

    final tab = find.text('卡片设置');
    await tester.ensureVisible(tab.first);
    await tester.pumpAndSettle();
    await tester.tap(tab.first);
    await tester.pumpAndSettle();

    final row = find.text('自动播放音频');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(
      find.text('显示卡片和答案时自动朗读英文（卡片复习与墨墨单词，仅纯英文单词/词组）'),
      findsOneWidget,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(controller.settings.ttsAutoPlayReview, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android system TTS engine picker saves selection and resets voice', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = await _pump(tester, size: const Size(390, 844));
    await controller.updateSettings(
      controller.settings.copyWith(ttsVoice: 'Samantha'),
    );
    await _openLocalData(tester, desktop: false);

    expect(find.text('系统引擎'), findsOneWidget);
    final engineRow = find.text('系统默认').first;
    await tester.ensureVisible(engineRow);
    await tester.pumpAndSettle();
    await tester.tap(engineRow);
    await tester.pumpAndSettle();

    expect(find.text('选择系统引擎'), findsOneWidget);
    final multiTts = find.text('MultiTTS (org.nobody.multitts)');
    await tester.ensureVisible(multiTts);
    await tester.tap(multiTts);
    await tester.pumpAndSettle();

    expect(controller.settings.ttsSystemEngine, 'org.nobody.multitts');
    expect(controller.settings.ttsVoice, '');
    expect(tester.takeException(), isNull);
  });
}
