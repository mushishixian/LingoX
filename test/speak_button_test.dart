import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';

/// Records speak calls and returns canned results instead of using the engine.
class _FakeTts extends TtsService {
  final List<(String, String?, String?)> calls = [];
  TtsResult result = TtsResult.started;
  TtsAvailability availabilityResult = TtsAvailability.ok;

  @override
  Future<TtsResult> speak(String text, {String? id, String? language}) async {
    calls.add((text, id, language));
    return result;
  }

  @override
  Future<TtsAvailability> availability() async => availabilityResult;

  @override
  Future<List<TtsVoice>> voices({String? languagePrefix}) async => const [];
}

Widget _host(Widget child, {bool compact = false, bool toaster = true}) {
  final body = Center(child: child);
  // Keyed so a second pumpWidget with another compact value rebuilds the
  // Overlay entry (Overlay only reads initialEntries once).
  return Directionality(
    key: ValueKey('host-$compact-$toaster'),
    textDirection: TextDirection.ltr,
    child: Overlay(
      initialEntries: [
        OverlayEntry(
          builder: (_) => MediaQuery(
            data: const MediaQueryData(size: Size(800, 600)),
            child: FTheme(
              data: buildLingoTheme(
                const AppSettings(),
                Brightness.light,
                touch: compact,
              ),
              child: LxScope(
                glass: false,
                compact: compact,
                accent: 'indigo',
                child: toaster ? FToaster(child: body) : body,
              ),
            ),
          ),
        ),
      ],
    ),
  );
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

  testWidgets('renders a speaker icon', (tester) async {
    await tester.pumpWidget(
      _host(const LxSpeakButton(text: 'hello', tooltip: '朗读')),
    );
    expect(find.byIcon(FIcons.volume2), findsOneWidget);
    expect(find.bySemanticsLabel('朗读'), findsOneWidget);
  });

  testWidgets('tap speaks with text, id and language', (tester) async {
    await tester.pumpWidget(
      _host(
        const LxSpeakButton(text: 'hello world', id: 'w1', language: 'en-GB'),
      ),
    );
    await tester.tap(find.byType(LxSpeakButton));
    await tester.pump();
    expect(fake.calls, [('hello world', 'w1', 'en-GB')]);
    await tester.pumpAndSettle();
  });

  testWidgets('tap without id passes null and the text is the id',
      (tester) async {
    await tester.pumpWidget(_host(const LxSpeakButton(text: 'cat')));
    await tester.tap(find.byType(LxSpeakButton));
    await tester.pump();
    expect(fake.calls, [('cat', null, null)]);
    await tester.pumpAndSettle();
  });

  testWidgets('empty text renders nothing', (tester) async {
    await tester.pumpWidget(_host(const LxSpeakButton(text: '   ')));
    expect(find.byIcon(FIcons.volume2), findsNothing);
    expect(find.byType(AnimatedContainer), findsNothing);
  });

  testWidgets('phone uses a 40 pt hit area, desktop 28', (tester) async {
    await tester.pumpWidget(
      _host(const LxSpeakButton(text: 'a'), compact: true),
    );
    expect(tester.getSize(find.byType(AnimatedContainer)), const Size(40, 40));

    await tester.pumpWidget(
      _host(const LxSpeakButton(text: 'a'), compact: false),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(AnimatedContainer)), const Size(28, 28));
  });

  testWidgets('unavailable shows a toast with the missing-data hint',
      (tester) async {
    fake
      ..result = TtsResult.unavailable
      ..availabilityResult = TtsAvailability.missingLanguageData;
    await tester.pumpWidget(_host(const LxSpeakButton(text: 'hello')));

    await tester.tap(find.byType(LxSpeakButton));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('无法朗读'), findsOneWidget);
    expect(find.text('请在系统设置 → 文字转语音 中安装英语语音数据'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
  });

  testWidgets('unavailable with no engine shows the engine hint',
      (tester) async {
    fake
      ..result = TtsResult.unavailable
      ..availabilityResult = TtsAvailability.noEngine;
    await tester.pumpWidget(_host(const LxSpeakButton(text: 'hello')));

    await tester.tap(find.byType(LxSpeakButton));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('设备上没有可用的语音引擎'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('without a FToaster unavailable fails silently', (tester) async {
    fake.result = TtsResult.unavailable;
    await tester.pumpWidget(
      _host(const LxSpeakButton(text: 'hello'), toaster: false),
    );

    await tester.tap(find.byType(LxSpeakButton));
    await tester.pump();
    await tester.pump();
    expect(find.text('无法朗读'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
  });

  testWidgets('hides speak icon for Chinese or mixed Chinese+English text',
      (tester) async {
    await tester.pumpWidget(
      _host(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LxSpeakButton(key: ValueKey('zh'), text: '你好世界'),
            LxSpeakButton(key: ValueKey('mix1'), text: '苹果 apple 是 fruit'),
            LxSpeakInline(
              key: ValueKey('mix2'),
              text: '这是 Hello 世界',
              lineHeight: 24,
            ),
            LxSpeakButton(key: ValueKey('en'), text: 'Hello world!'),
          ],
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('zh')),
        matching: find.byIcon(FIcons.volume2),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mix1')),
        matching: find.byIcon(FIcons.volume2),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mix2')),
        matching: find.byIcon(FIcons.volume2),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('en')),
        matching: find.byIcon(FIcons.volume2),
      ),
      findsOneWidget,
    );
  });
}
