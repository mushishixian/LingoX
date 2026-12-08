// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/ai_stream.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/ai_streaming.dart';
import 'package:lingox/features/capture/capture_popup.dart';

const _settings = AppSettings(
  aiBaseUrl: 'https://ai.example.com/v1',
  aiApiKey: 'test-key',
  aiModel: 'test-model',
);

/// One SSE `data:` event carrying [content] as a delta.
String _sse(String content) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': content},
        },
      ],
    })}\n\n';

/// Streams [pieces] one by one, [gap] apart, then [DONE].
http.StreamedResponse _slowSse(List<String> pieces, Duration gap) {
  Stream<List<int>> body() async* {
    for (final piece in pieces) {
      await Future<void>.delayed(gap);
      yield utf8.encode(_sse(piece));
    }
    await Future<void>.delayed(gap);
    yield utf8.encode('data: [DONE]\n\n');
  }

  return http.StreamedResponse(
    body(),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

/// Splits [text] into pieces of [size] code units.
List<String> _split(String text, int size) => [
  for (var i = 0; i < text.length; i += size)
    text.substring(i, i + size > text.length ? text.length : i + size),
];

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('capture popup shows the translation as it streams in', (
    tester,
  ) async {
    _useViewport(tester, const Size(420, 460));
    const reply =
        '{"sourceLang": "zh", "translation": "Hello, my friend, how are you?", '
        '"isTerm": false, "phonetic": "", "senses": [], "exampleEn": "", '
        '"exampleZh": "", "note": ""}';
    final client = MockClient.streaming(
      (req, body) async =>
          _slowSse(_split(reply, 9), const Duration(milliseconds: 40)),
    );

    await http.runWithClient(() async {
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
                    data: const MediaQueryData(size: Size(420, 460)),
                    child: FTheme(
                      data: buildLingoTheme(
                        _settings,
                        Brightness.light,
                        touch: false,
                      ),
                      child: LxScope(
                        glass: false,
                        compact: false,
                        accent: _settings.themeColor,
                        child: SizedBox(
                          width: 420,
                          height: 460,
                          child: CapturePopup(
                            settings: _settings,
                            aiClient: AiClient(),
                            initialText: '你好，我的朋友，你好吗？',
                            onClose: () {},
                            onSaveCard: (_) async {},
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
      // Let a few chunks in; the stream is still open.
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AiStreamingCaret), findsOneWidget);
      expect(find.textContaining('Hello, my'), findsOneWidget);
      expect(find.text('Hello, my friend, how are you?'), findsNothing);

      // Finish the stream: the caret goes and the final text is shown.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.byType(AiStreamingCaret), findsNothing);
      expect(find.text('Hello, my friend, how are you?'), findsOneWidget);
    }, () => client);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI查询 page shows the answer while it streams in', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    final answer = '【释义】起飞；脱下\n【搭配】take off your coat';
    final reply = jsonEncode({
      'type': 'free',
      'answer': answer,
      'headword': '',
      'mnemonics': <String>[],
      'cards': [
        {
          'question': 'take off 是及物还是不及物？',
          'answer': '不及物',
          'typingAnswer': '',
          'category': 'vocabulary',
        },
      ],
    });
    final client = MockClient.streaming(
      (req, body) async =>
          _slowSse(_split(reply, 11), const Duration(milliseconds: 40)),
    );

    await http.runWithClient(() async {
      final repo = LocalFallbackRepository.inMemory();
      final controller = AppController(repository: repo);
      await controller.initialize();
      await controller.updateSettings(_settings);
      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.query);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(EditableText).first, 'take off');
      await tester.pump();
      await tester.tap(find.widgetWithText(FButton, '查询'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Partial answer with the caret, and no finished result yet.
      expect(find.byType(AiStreamingCaret), findsOneWidget);
      expect(find.textContaining('【释义】'), findsOneWidget);
      expect(find.text('推荐卡片'), findsNothing);
      expect(find.text('停止'), findsOneWidget);

      // Stream completes: the result card replaces the streaming card.
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AiStreamingCaret), findsNothing);
      expect(find.text('停止'), findsNothing);
      expect(find.text('推荐卡片'), findsOneWidget);
    }, () => client);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI对话 bubble fills in before the reply is complete', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    final repo = LocalFallbackRepository.inMemory();
    final session = await repo.createChatSession('测试对话', '日常');
    final controller = AppController(
      repository: repo,
      aiClient: _StreamingChatAi(),
    );
    await controller.initialize();
    await controller.updateSettings(_settings);

    await tester.pumpWidget(LingoXApp(controller: controller));
    await tester.pumpAndSettle();
    controller.setTab(LxTabs.chat);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText).last, 'I went home');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byType(AiStreamingCaret), findsOneWidget);
    expect(find.textContaining('Sure, I'), findsOneWidget);
    expect(find.text('Sure, I can help with that.'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(AiStreamingCaret), findsNothing);
    expect(find.text('Sure, I can help with that.'), findsOneWidget);
    final saved = await repo.getChatMessages(session.id);
    expect(saved.last.role, 'assistant');
    expect(saved.last.content, 'Sure, I can help with that.');
    expect(tester.takeException(), isNull);
  });
}

/// Chat client that streams the reply in pieces through the same parsing the
/// real client uses for its updates.
class _StreamingChatAi extends AiClient {
  @override
  Future<AiChatReply> sendChatMessage({
    required AppSettings settings,
    required String scenario,
    required List<ChatMessage> history,
    required String userInput,
    List<String> targetWords = const [],
    String customSystemPrompt = '',
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
    Random? random,
  }) async {
    const reply = 'Sure, I can help with that.';
    var accumulated = '';
    for (final piece in _split(reply, 6)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      accumulated += piece;
      onUpdate?.call(
        buildAiStreamUpdate(
          '{"reply": "$accumulated',
          textKey: 'reply',
          listKey: 'issues',
        ),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return const AiChatReply(reply: reply, feedback: '', issues: []);
  }
}
