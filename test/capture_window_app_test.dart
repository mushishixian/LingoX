// The popup test helpers use the same deprecated material delegates as the app.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/platform/capture_popup_channel.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_popup.dart';
import 'package:lingox/features/capture/capture_window_app.dart';

const _window = Size(420, 460);

final String _settingsJson = jsonEncode(
  const AppSettings(
    aiBaseUrl: 'https://ai.example.com/v1',
    aiApiKey: 'test-key',
    aiModel: 'test-model',
  ).toJson(),
);

http.Response _chatResponse() => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {
          'role': 'assistant',
          'content': jsonEncode({
            'sourceLang': 'en',
            'translation': '起飞',
            'isTerm': true,
            'phonetic': '',
            'senses': <Object>[],
            'exampleEn': '',
            'exampleZh': '',
            'note': '',
          }),
        },
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  testWidgets('show, ready, hidden, fresh show and Esc', (tester) async {
    tester.view.physicalSize = _window;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final shows = StreamController<CapturePopupShow>();
    final hidden = StreamController<void>();
    addTearDown(shows.close);
    addTearDown(hidden.close);
    var readyCount = 0;
    var closeCount = 0;
    final saved = <CaptureCardDraft>[];

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          CaptureWindowApp(
            shows: shows.stream,
            hidden: hidden.stream,
            aiClient: AiClient(),
            onReady: () => readyCount++,
            onClose: () => closeCount++,
            onSaveCard: (draft) async => saved.add(draft),
          ),
        );
        await tester.pump();
        expect(find.byType(CapturePopup), findsNothing);
        expect(readyCount, 0);

        // First show: the popup renders the text and ready follows the frame.
        shows.add((
          text: 'take off',
          context: '',
          settingsJson: _settingsJson,
          mode: 'translate',
        ));
        await tester.pump();
        await tester.pump();
        expect(find.byType(CapturePopup), findsOneWidget);
        expect(readyCount, 1);
        final firstKey = tester.widget<CapturePopup>(find.byType(CapturePopup)).key;
        final source = find.descendant(
          of: find.byType(CapturePopup),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(source).controller.text,
          'take off',
        );
        expect(tester.takeException(), isNull);

        // Nothing in the popup may animate in.
        expect(
          find.descendant(
            of: find.byType(CapturePopup),
            matching: find.byType(AnimatedSwitcher),
          ),
          findsNothing,
        );
        // Material's TextField (inside FTextField) keeps its affix/hint
        // AnimatedOpacity, but it must be settled at its final value already:
        // nothing fades in.
        final fades = tester.widgetList<FadeTransition>(
          find.descendant(
            of: find.byType(CapturePopup),
            matching: find.byType(FadeTransition),
          ),
        );
        for (final fade in fades) {
          expect(fade.opacity.isAnimating, isFalse);
          expect(fade.opacity.value == 0 || fade.opacity.value == 1, isTrue);
        }

        // Hidden: the popup is gone, an empty box remains.
        hidden.add(null);
        await tester.pump();
        expect(find.byType(CapturePopup), findsNothing);

        // Second show: a fresh popup with the new text, ready once more.
        shows.add((
          text: 'hello',
          context: '',
          settingsJson: _settingsJson,
          mode: 'translate',
        ));
        await tester.pump();
        await tester.pump();
        expect(find.byType(CapturePopup), findsOneWidget);
        expect(readyCount, 2);
        expect(
          tester.widget<CapturePopup>(find.byType(CapturePopup)).key,
          isNot(firstKey),
        );
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: find.byType(CapturePopup),
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          'hello',
        );

        // Esc inside the popup closes it.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(closeCount, 1);
        expect(tester.takeException(), isNull);
      },
      () => MockClient((request) async => _chatResponse()),
    );
  });

  testWidgets('a show event with context reaches CapturePopup', (
    tester,
  ) async {
    tester.view.physicalSize = _window;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final shows = StreamController<CapturePopupShow>();
    final hidden = StreamController<void>();
    addTearDown(shows.close);
    addTearDown(hidden.close);

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          CaptureWindowApp(
            shows: shows.stream,
            hidden: hidden.stream,
            aiClient: AiClient(),
            onReady: () {},
            onClose: () {},
            onSaveCard: (_) async {},
          ),
        );
        await tester.pump();
        shows.add((
          text: 'take off',
          context: 'The plane took off on time.',
          settingsJson: _settingsJson,
          mode: 'translate',
        ));
        await tester.pump();
        await tester.pump();

        expect(find.byType(CapturePopup), findsOneWidget);
        expect(
          tester.widget<CapturePopup>(find.byType(CapturePopup)).initialContext,
          'The plane took off on time.',
        );
        expect(find.text('原句'), findsOneWidget);
        expect(
          find.textContaining('The plane took off on time.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      () => MockClient((request) async => _chatResponse()),
    );
  });

  testWidgets('input mode (empty text) shows the popup with no exception', (
    tester,
  ) async {
    tester.view.physicalSize = _window;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final shows = StreamController<CapturePopupShow>();
    final hidden = StreamController<void>();
    addTearDown(shows.close);
    addTearDown(hidden.close);
    var readyCount = 0;

    await tester.pumpWidget(
      CaptureWindowApp(
        shows: shows.stream,
        hidden: hidden.stream,
        aiClient: AiClient(),
        onReady: () => readyCount++,
        onClose: () {},
        onSaveCard: (_) async {},
      ),
    );
    shows.add((
      text: '',
      context: '',
      settingsJson: _settingsJson,
      mode: 'translate',
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CapturePopup), findsOneWidget);
    expect(readyCount, 1);
    expect(tester.takeException(), isNull);
  });
}
