// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/dict_example_store.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_popup.dart';

const _window = Size(420, 460);
const _android = Size(390, 600);

AppSettings _configured({bool details = true}) => AppSettings(
  aiBaseUrl: 'https://ai.example.com/v1',
  aiApiKey: 'test-key',
  aiModel: 'test-model',
  captureShowDetails: details,
);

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

const _termReply = {
  'sourceLang': 'en',
  'translation': '起飞',
  'isTerm': true,
  'phonetic': '/teɪk ɒf/',
  'senses': [
    {'pos': 'v.', 'meaning': '起飞；脱下'},
    {'pos': 'n.', 'meaning': '起飞（名词）'},
  ],
  'exampleEn': 'The plane took off on time.',
  'exampleZh': '飞机准时起飞了。',
  'note': '',
};

const _sentenceReply = {
  'sourceLang': 'en',
  'translation': '你好吗？\n我很好，谢谢。',
  'isTerm': false,
  'phonetic': '',
  'senses': <Object>[],
  'exampleEn': '',
  'exampleZh': '',
  'note': '',
};

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required AppSettings settings,
  required AiClient aiClient,
  required List<http.Request> requests,
  String initialText = 'take off',
  String initialContext = '',
  Future<void> Function(CaptureCardDraft)? onSaveCard,
  Future<CaptureSavedCard?> Function(String front)? onFindCard,
  VoidCallback? onClose,
  void Function(String)? onOpenInQuery,
  ValueChanged<bool>? onPinChanged,
  Future<OfflineDictionary>? dictionary,
  DictExampleStore? exampleStore,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final compact = size.width < 600;
  final popup = SizedBox(
    width: size.width,
    height: size.height,
    child: CapturePopup(
      settings: settings,
      aiClient: aiClient,
      initialText: initialText,
      initialContext: initialContext,
      onClose: onClose ?? () {},
      onSaveCard: onSaveCard ?? (_) async {},
      onFindCard: onFindCard,
      onOpenInQuery: onOpenInQuery,
      onPinChanged: onPinChanged,
      exampleStore: exampleStore,
      // Empty by default so the AI-only tests never see a dictionary hit.
      dictionary:
          dictionary ?? Future.value(OfflineDictionary.fromStrings('', '')),
    ),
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
                    settings,
                    Brightness.light,
                    touch: compact,
                  ),
                  child: LxScope(
                    glass: false,
                    compact: compact,
                    accent: settings.themeColor,
                    child: popup,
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

/// Runs [body] with a MockClient answering every request with [reply].
Future<T> _withAi<T>(
  List<http.Request> requests,
  Map<String, dynamic> reply,
  Future<T> Function() body,
) {
  return http.runWithClient(body, () {
    return MockClient((req) async {
      requests.add(req);
      return _chatResponse(jsonEncode(reply));
    });
  });
}

void main() {
  _dictTests();

  testWidgets('shows translation and term details at 420x460', (tester) async {
    final requests = <http.Request>[];
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
      );
    });
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(requests, hasLength(1));
    expect(find.text('起飞'), findsOneWidget);
    expect(find.text('/teɪk ɒf/'), findsOneWidget);
    expect(find.text('v.'), findsOneWidget);
    expect(find.text('起飞；脱下'), findsOneWidget);
    expect(find.text('The plane took off on time.'), findsOneWidget);
    expect(find.text('飞机准时起飞了。'), findsOneWidget);
  });

  testWidgets('hides term details when captureShowDetails is off', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(details: false),
        aiClient: AiClient(),
        requests: requests,
      );
    });
    await tester.pumpAndSettle();

    expect(find.text('起飞'), findsOneWidget);
    expect(find.text('/teɪk ɒf/'), findsNothing);
    expect(find.text('起飞；脱下'), findsNothing);
  });

  testWidgets('sentence result at 390x600 renders without overflow', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _withAi(requests, _sentenceReply, () {
      return _pump(
        tester,
        size: _android,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'How are you? I am fine, thank you very much for asking.',
      );
    });
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('你好吗'), findsOneWidget);
    expect(find.text('/teɪk ɒf/'), findsNothing);
  });

  testWidgets('term result at 390x600 renders without exceptions', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _android,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
      );
    });
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('起飞'), findsOneWidget);
    expect(find.text('起飞；脱下'), findsOneWidget);
  });

  testWidgets('加入卡片 saves the draft and then shows 已加入', (tester) async {
    final requests = <http.Request>[];
    CaptureCardDraft? saved;
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        onSaveCard: (draft) async => saved = draft,
      );
    });
    await tester.pumpAndSettle();

    await tester.tap(find.text('加入卡片'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.front, 'take off');
    expect(saved!.typingAnswer, isNull);
    expect(saved!.category, WritingIssueCategory.vocabulary);
    expect(saved!.back, contains('- *v.* 起飞；脱下'));
    expect(saved!.back, contains('> The plane took off on time.'));
    expect(find.text('已加入'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty initial text makes no request and focuses the field', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: '',
      );
    });
    await tester.pumpAndSettle();

    expect(requests, isEmpty);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);
    expect(find.text('输入文本后按 Enter 或点击「翻译」'), findsOneWidget);
  });

  testWidgets('Esc calls onClose', (tester) async {
    final requests = <http.Request>[];
    var closed = 0;
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        onClose: () => closed++,
      );
    });
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(closed, 1);
  });

  testWidgets('unconfigured AI shows the setup hint', (tester) async {
    final requests = <http.Request>[];
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: const AppSettings(aiBaseUrl: 'https://ai.example.com/v1'),
        aiClient: AiClient(),
        requests: requests,
      );
    });
    await tester.pumpAndSettle();

    expect(requests, isEmpty);
    expect(find.text('请先在 设置 → AI 中配置模型'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('context sentence shows 原句 block with the in-context meaning', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _runAi(
      requests,
      (req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final messages = body['messages'] as List;
        final system = messages.first['content'].toString();
        if (system.contains('原句')) {
          return _chatResponse(
            jsonEncode({'meaning': '吸引人的', 'translation': '这个游戏变得越来越吸引人了。'}),
          );
        }
        return _chatResponse(jsonEncode(_termReply));
      },
      () {
        return _pump(
          tester,
          size: _window,
          settings: _configured(),
          aiClient: AiClient(),
          requests: requests,
          initialText: 'engaging',
          initialContext: 'The game is becoming more engaging.',
        );
      },
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('原句'), findsOneWidget);
    expect(
      find.textContaining('The game is becoming more engaging.'),
      findsOneWidget,
    );
    expect(find.text('这里的意思：吸引人的'), findsOneWidget);
    expect(find.text('这个游戏变得越来越吸引人了。'), findsOneWidget);
    expect(find.text('正在分析语境…'), findsNothing);
    // The context-aware call ran alongside the term translation.
    expect(requests, hasLength(2));
    expect(
      requests.any(
        (r) => r.body.contains('The game is becoming more engaging.'),
      ),
      isTrue,
    );
  });

  testWidgets('no context sentence hides the 原句 block', (tester) async {
    final requests = <http.Request>[];
    await _runAi(
      requests,
      (req) async => _chatResponse(jsonEncode(_termReply)),
      () {
        return _pump(
          tester,
          size: _window,
          settings: _configured(),
          aiClient: AiClient(),
          requests: requests,
          initialText: 'engaging',
          initialContext: '',
        );
      },
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('原句'), findsNothing);
    expect(find.textContaining('becoming more engaging'), findsNothing);
    expect(find.textContaining('这里的意思'), findsNothing);
    expect(requests, hasLength(1));
  });
}

const _dictEntries =
    'abandon\tabandon\tə\'bændən\tvt. 放弃, 抛弃\\nn. 放任\tgk cet4 ky\t'
    'd:abandoned/p:abandoned/i:abandoning/3:abandons\t1\t1\t2057\n'
    'go\tgo\tgou\tvi. 去, 走\\nvt. 对付\\nn. 去\tzk gk ielts\ti:going/p:went/d:gone/3:goes\t5\t1\t35\n';
const _dictForms =
    'abandoned\tabandon\td\n'
    'abandoned\tabandon\tp\n'
    'abandoning\tabandon\ti\n'
    'abandons\tabandon\t3\n'
    'gone\tgo\td\n'
    'went\tgo\tp\n';

Future<OfflineDictionary> _dict() =>
    Future.value(OfflineDictionary.fromStrings(_dictEntries, _dictForms));

const _abandonReply = {
  'sourceLang': 'en',
  'translation': '放弃',
  'isTerm': true,
  'phonetic': '',
  'senses': [
    {'pos': 'vt.', 'meaning': 'AI的释义'},
  ],
  'exampleEn': 'He abandoned the plan.',
  'exampleZh': '他放弃了计划。',
  'note': '常用于放弃计划或希望',
};

/// Like [_withAi], but each request is answered by [handle].
Future<T> _runAi<T>(
  List<http.Request> requests,
  Future<http.Response> Function(http.Request) handle,
  Future<T> Function() body,
) {
  return http.runWithClient(body, () {
    return MockClient((req) async {
      requests.add(req);
      return handle(req);
    });
  });
}

/// Matches a Text widget with exactly [text]; the source field also shows it.
Finder _plain(String text) =>
    find.byWidgetPredicate((w) => w is Text && w.data == text);

/// Captures what the popup copies to the clipboard.
List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

void _dictTests() {
  testWidgets('unconfigured AI: dictionary block, copy and save work', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final copied = _captureClipboard(tester);
    CaptureCardDraft? saved;
    await _withAi(requests, _abandonReply, () {
      return _pump(
        tester,
        size: _window,
        settings: const AppSettings(aiBaseUrl: 'https://ai.example.com/v1'),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'abandon',
        dictionary: _dict(),
        onSaveCard: (draft) async => saved = draft,
      );
    });
    await tester.pumpAndSettle();

    expect(requests, isEmpty);
    expect(_plain('abandon'), findsOneWidget);
    expect(find.text("/ə'bændən/"), findsOneWidget);
    expect(find.text('高考'), findsOneWidget);
    expect(find.text('vt.'), findsOneWidget);
    expect(find.text('放弃, 抛弃'), findsOneWidget);
    expect(find.text('配置 AI 后可显示例句和讲解'), findsOneWidget);
    expect(find.text('AI 详解'), findsNothing);
    expect(find.text('请先在 设置 → AI 中配置模型'), findsNothing);

    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, ['vt. 放弃, 抛弃；n. 放任']);

    await tester.tap(find.text('加入卡片'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.front, 'abandon');
    expect(saved!.back, contains('- *vt.* 放弃, 抛弃'));
    expect(saved!.typingAnswer, isNull);
    expect(saved!.category, WritingIssueCategory.vocabulary);
    expect(find.text('已加入'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'configured AI: a dictionary hit only asks AI for missing examples until AI 详解',
    (tester) async {
      final gate = Completer<void>();
      final requests = <http.Request>[];
      await _runAi(
        requests,
        (req) async {
          await gate.future;
          return _chatResponse(jsonEncode(_abandonReply));
        },
        () async {
          await _pump(
            tester,
            size: _window,
            settings: _configured(),
            aiClient: AiClient(),
            requests: requests,
            initialText: 'abandon',
            dictionary: _dict(),
          );
          await tester.pumpAndSettle();

          // One pending examples request (gated) for the missing examples.
          expect(requests, hasLength(1));
          expect(_plain('abandon'), findsOneWidget);
          expect(find.text('vt.'), findsOneWidget);
          expect(find.text('AI 详解'), findsOneWidget);
          expect(find.text('AI 补充中…'), findsNothing);

          // The dictionary panel can push the button below the fold.

          await tester.ensureVisible(find.text('AI 详解'));

          await tester.pump();

          await tester.tap(find.text('AI 详解'));
          await tester.pump();

          expect(requests, hasLength(2));
          expect(find.text('AI 补充中…'), findsOneWidget);
          expect(find.text('AI 详解'), findsNothing);

          gate.complete();
          await tester.pumpAndSettle();
        },
      );

      expect(requests, hasLength(2));
      expect(find.text('AI 补充中…'), findsNothing);
      expect(find.text('He abandoned the plan.'), findsOneWidget);
      expect(find.text('他放弃了计划。'), findsOneWidget);
      expect(find.text('常用于放弃计划或希望'), findsOneWidget);
      // The AI senses are not repeated under the dictionary's.
      expect(find.text('AI的释义'), findsNothing);
      expect(find.text('放弃, 抛弃'), findsOneWidget);
      // The button is gone after success: no second call for the same text.
      expect(find.text('AI 详解'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('加入卡片 after AI 详解 includes the AI example', (tester) async {
    final requests = <http.Request>[];
    CaptureCardDraft? saved;
    await _withAi(requests, _abandonReply, () async {
      await _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'abandon',
        dictionary: _dict(),
        onSaveCard: (draft) async => saved = draft,
      );
      await tester.pumpAndSettle();
      // The dictionary panel can push the button below the fold.

      await tester.ensureVisible(find.text('AI 详解'));

      await tester.pump();

      await tester.tap(find.text('AI 详解'));
      await tester.pumpAndSettle();
    });

    await tester.tap(find.text('加入卡片'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.back, contains('- *vt.* 放弃, 抛弃'));
    expect(saved!.back, contains('> He abandoned the plan.'));
    expect(find.text('已加入'), findsOneWidget);
  });

  testWidgets('AI 详解 failure: retry makes another request', (tester) async {
    final requests = <http.Request>[];
    await _runAi(
      requests,
      (req) async => http.Response('server error', 500),
      () async {
        await _pump(
          tester,
          size: _window,
          settings: _configured(),
          aiClient: AiClient(),
          requests: requests,
          initialText: 'abandon',
          dictionary: _dict(),
        );
        await tester.pumpAndSettle();
        // The auto-fill examples request (which also fails with 500).
        expect(requests, hasLength(1));

        // The dictionary panel can push the button below the fold.

        await tester.ensureVisible(find.text('AI 详解'));

        await tester.pump();

        await tester.tap(find.text('AI 详解'));
        await tester.pumpAndSettle();

        expect(requests, hasLength(2));
        expect(_plain('abandon'), findsOneWidget);
        expect(find.text('放弃, 抛弃'), findsOneWidget);
        expect(find.text('AI 补充失败'), findsOneWidget);
        expect(find.text('AI 详解'), findsNothing);
        expect(find.text('翻译失败，请检查网络或 AI 设置后重试。'), findsNothing);

        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
      },
    );

    expect(requests, hasLength(3));
    expect(find.text('AI 补充失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing the target language on a hit makes no AI call', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _withAi(requests, _abandonReply, () async {
      await _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'abandon',
        dictionary: _dict(),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('译中'));
      await tester.pumpAndSettle();
    });

    // Two examples auto-fill requests (initial + after re-translate); no
    // AI 详解 call.
    expect(requests, hasLength(2));
    for (final req in requests) {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final messages = body['messages'] as List;
      expect(messages[0]['content'], contains('example sentences'));
    }
    expect(_plain('abandon'), findsOneWidget);
    expect(find.text('放弃, 抛弃'), findsOneWidget);
    expect(find.text('AI 详解'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dictionary miss calls the AI at once', (tester) async {
    final requests = <http.Request>[];
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'xyzzyqq',
        dictionary: _dict(),
      );
    });
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(find.text('起飞'), findsOneWidget);
    expect(find.text('起飞；脱下'), findsOneWidget);
    expect(find.text('AI 详解'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('inflected form shows the inflection note', (tester) async {
    final requests = <http.Request>[];
    await _withAi(requests, _abandonReply, () {
      return _pump(
        tester,
        size: _window,
        settings: const AppSettings(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'went',
        dictionary: _dict(),
      );
    });
    await tester.pumpAndSettle();

    // The source field still shows the typed form; the detail headword is
    // the lemma, so check the note/tags instead of a bare 'went' text.
    expect(_plain('go'), findsOneWidget);
    expect(find.text('went 是 go 的过去式'), findsOneWidget);
    expect(find.text('柯林斯 ★★★★★'), findsOneWidget);
    expect(find.text('中考'), findsOneWidget);
    expect(find.text('牛津3000'), findsOneWidget);
  });

  testWidgets('Chinese text keeps the AI path', (tester) async {
    final requests = <http.Request>[];
    await _withAi(requests, _termReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: '放弃',
        dictionary: _dict(),
      );
    });
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(find.text('起飞；脱下'), findsOneWidget);
    expect(find.text('AI 补充中…'), findsNothing);
  });

  testWidgets('long sentence keeps the AI path', (tester) async {
    final requests = <http.Request>[];
    await _withAi(requests, _sentenceReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'How are you? I am fine, thank you very much for asking.',
        dictionary: _dict(),
      );
    });
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(find.textContaining('你好吗'), findsOneWidget);
    expect(find.text('AI 补充中…'), findsNothing);
  });

  testWidgets('captureShowDetails off keeps only the compact dictionary view', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _withAi(requests, _abandonReply, () {
      return _pump(
        tester,
        size: _window,
        settings: _configured(details: false),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'abandon',
        dictionary: _dict(),
      );
    });
    await tester.pumpAndSettle();

    expect(_plain('abandon'), findsOneWidget);
    expect(find.text('vt.'), findsOneWidget);
    expect(find.text('放弃, 抛弃'), findsOneWidget);
    // The word and phonetic line stay; tags and AI extras are dropped.
    expect(find.text("/ə'bændən/"), findsOneWidget);
    expect(find.text('高考'), findsNothing);
    expect(find.text('He abandoned the plan.'), findsNothing);
    expect(find.text('AI 补充中…'), findsNothing);
    // The AI can still be asked from the compact view.
    expect(find.text('AI 详解'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dictionary extras render in CapturePopup when details are on', (
    tester,
  ) async {
    final dict = OfflineDictionary.fromStrings(
      "effect\teffect\ti'fekt\tn. 结果, 影响\tzk gk\t\t5\t1\t300\n",
      '',
      extrasTsv:
          'effect\tCU\tA2\t\taffect:influence\thave an effect|positive effect\tresult|outcome\tcause|origin\t\tThe storm had a serious effect.||这场暴风雪产生了严重影响。\t\n',
    );
    await _pump(
      tester,
      size: _window,
      settings: _configured(details: true),
      aiClient: AiClient(),
      requests: <http.Request>[],
      initialText: 'effect',
      dictionary: Future.value(dict),
    );
    await tester.pumpAndSettle();

    expect(find.text('n. 可数/不可数 [C/U]'), findsOneWidget);
    expect(find.text('CEFR A2'), findsOneWidget);
    // 易混淆行现在是「标签 + 可悬停词块 + 提示」的 Text.rich，不再是整句文本。
    expect(find.textContaining('易混淆：'), findsOneWidget);
    expect(find.text('affect'), findsOneWidget);
    expect(find.textContaining('(influence)'), findsOneWidget);
    // Collocations/examples render token-by-token (hover words) in the
    // shared detail; check the pieces instead of whole strings.
    expect(find.text('搭配'), findsOneWidget);
    expect(find.text('have'), findsOneWidget);
    expect(find.text('positive'), findsOneWidget);
    expect(find.text('storm'), findsOneWidget);
    expect(find.text('这场暴风雪产生了严重影响。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a card with the same front shows 已在卡片中 and its date', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final queried = <String>[];
    await _runAi(requests, (req) async => _chatResponse('{}'), () async {
      await _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'abandon',
        dictionary: _dict(),
        onFindCard: (front) async {
          queried.add(front);
          return (id: 7, front: 'abandon', createdAt: '2020-06-15T12:00:00Z');
        },
      );
      await tester.pumpAndSettle();
    });

    expect(queried, ['abandon']);
    expect(find.text('已在卡片中'), findsOneWidget);
    expect(find.text('加入卡片'), findsNothing);
    expect(find.text('已于 2020年6月15日 加入'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no card with the same front keeps 加入卡片', (tester) async {
    final requests = <http.Request>[];
    await _runAi(requests, (req) async => _chatResponse('{}'), () async {
      await _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'abandon',
        dictionary: _dict(),
        onFindCard: (front) async => null,
      );
      await tester.pumpAndSettle();
    });

    expect(find.text('加入卡片'), findsOneWidget);
    expect(find.text('已在卡片中'), findsNothing);
  });

  testWidgets('a find reply for older text is ignored', (tester) async {
    final requests = <http.Request>[];
    final old = Completer<CaptureSavedCard?>();
    await _runAi(
      requests,
      (req) async => _chatResponse(jsonEncode(_termReply)),
      () async {
        await _pump(
          tester,
          size: _window,
          settings: _configured(),
          aiClient: AiClient(),
          requests: requests,
          initialText: 'abandon',
          dictionary: _dict(),
          onFindCard: (front) => front == 'abandon'
              ? old.future
              : Future<CaptureSavedCard?>.value(null),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(EditableText), 'take off');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        old.complete((
          id: 7,
          front: 'abandon',
          createdAt: '2020-06-15T12:00:00Z',
        ));
        await tester.pumpAndSettle();
      },
    );

    expect(find.text('已在卡片中'), findsNothing);
    expect(find.text('加入卡片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a DUPLICATE save error shows 已在卡片中, not a failure', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _runAi(requests, (req) async => _chatResponse('{}'), () async {
      await _pump(
        tester,
        size: _window,
        settings: _configured(),
        aiClient: AiClient(),
        requests: requests,
        initialText: 'abandon',
        dictionary: _dict(),
        onSaveCard: (draft) async =>
            throw PlatformException(code: 'DUPLICATE', message: draft.front),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('加入卡片'));
      await tester.pumpAndSettle();
    });

    expect(find.text('已在卡片中'), findsOneWidget);
    expect(find.text('加入卡片失败'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dict word with no examples: AI fills 2, shows AI label, card back has both',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('lingox_popup_ex');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final store = DictExampleStore.atPath('${dir.path}/dict_examples.json');
      await store.load();
      // The detail view reads examples through the dictionary's store, so
      // the test dictionary must share the temp store the popup writes to.
      final dictWithStore = Future.value(
        OfflineDictionary.fromStrings(
          _dictEntries,
          _dictForms,
          exampleStore: store,
        ),
      );
      final requests = <http.Request>[];
      CaptureCardDraft? saved;
      await _runAi(
        requests,
        (req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final messages = body['messages'] as List;
          if (messages[0]['content'].toString().contains('example sentences')) {
            return _chatResponse(
              jsonEncode({
                'examples': [
                  {
                    'en': 'I will never abandon my plan to learn English.',
                    'zh': '我永远不会放弃学习英语的计划。',
                  },
                  {
                    'en': 'She abandoned the old house and moved to the city.',
                    'zh': '她放弃了那栋老房子，搬到了城里。',
                  },
                ],
              }),
            );
          }
          return _chatResponse(jsonEncode(_abandonReply));
        },
        () async {
          await _pump(
            tester,
            size: _window,
            settings: _configured(),
            aiClient: AiClient(),
            requests: requests,
            initialText: 'abandon',
            dictionary: dictWithStore,
            exampleStore: store,
            onSaveCard: (draft) async => saved = draft,
          );
          await tester.pumpAndSettle();
        },
      );

      // Detail-view examples render token-by-token (hover words), so the
      // English halves are not single Text widgets; the Chinese halves are.
      expect(find.text('never'), findsOneWidget);
      expect(find.text('abandoned'), findsWidgets);
      expect(find.text('我永远不会放弃学习英语的计划。'), findsOneWidget);
      expect(find.text('她放弃了那栋老房子，搬到了城里。'), findsOneWidget);
      // The detail example block has no AI badge (unlike the old compact
      // card); the ai flag lives on the stored examples asserted below.
      expect(find.text('正在生成例句…'), findsNothing);
      final stored = store.examplesFor('abandon');
      expect(stored, hasLength(2));
      expect(stored.every((e) => e.ai), isTrue);

      await tester.tap(find.text('加入卡片'));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(
        saved!.back,
        contains(
          '> I will never abandon my plan to learn English.\n> 我永远不会放弃学习英语的计划。',
        ),
      );
      expect(
        saved!.back,
        contains(
          '> She abandoned the old house and moved to the city.\n> 她放弃了那栋老房子，搬到了城里。',
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
