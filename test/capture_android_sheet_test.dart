import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/features/capture/capture_android_app.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_popup.dart';

const _configured = AppSettings(
  aiBaseUrl: 'https://ai.example.com/v1',
  aiApiKey: 'test-key',
  aiModel: 'test-model',
);

const _termReply = {
  'sourceLang': 'en',
  'translation': '起飞',
  'isTerm': true,
  'phonetic': '',
  'senses': <Object>[],
  'exampleEn': '',
  'exampleZh': '',
  'note': '',
};

http.Response _chatResponse(String content) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'role': 'assistant', 'content': content},
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  Future<void> pumpSheet(
    WidgetTester tester, {
    required VoidCallback onFinish,
    AppSettings settings = const AppSettings(),
    AiClient? aiClient,
    String text = '',
    ValueChanged<CaptureCardDraft>? onSave,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      CaptureSheetApp(
        settings: settings,
        aiClient: aiClient ?? AiClient(),
        text: text,
        onFinish: onFinish,
        onSaveCard: (draft) async => onSave?.call(draft),
      ),
    );
    await tester.pump();
  }

  testWidgets('popup sits at the bottom of a 390x844 screen', (tester) async {
    var finished = 0;
    await pumpSheet(tester, onFinish: () => finished++);

    expect(tester.takeException(), isNull);
    expect(find.byType(CapturePopup), findsOneWidget);

    final popupRect = tester.getRect(find.byType(CapturePopup));
    expect(popupRect.bottom, closeTo(844, 0.5));
    expect(popupRect.width, closeTo(390, 0.5));
    expect(popupRect.height, closeTo(844 * 0.68, 1));
    expect(finished, 0);
  });

  testWidgets('tapping the scrim calls onFinish', (tester) async {
    var finished = 0;
    await pumpSheet(tester, onFinish: () => finished++);

    await tester.tapAt(const Offset(195, 40));
    await tester.pump();

    expect(finished, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long press in the source field and on the translation on android',
    (tester) async {
      // The selection toolbar is the Android adaptive one, which needs the
      // Material localizations the sheet sets up.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await http.runWithClient(
        () => pumpSheet(
          tester,
          onFinish: () {},
          settings: _configured,
          aiClient: AiClient(),
          text: 'take off',
        ),
        () => MockClient(
          (req) async => _chatResponse(jsonEncode(_termReply)),
        ),
      );
      // Let the translation arrive. Settling is not possible: the loading
      // indicator animates forever.
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('起飞'), findsWidgets);

      await tester.longPress(find.byType(EditableText).first);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      await tester.longPress(find.textContaining('起飞').first);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );
}
