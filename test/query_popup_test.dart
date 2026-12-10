// The popup test helpers use the same deprecated material delegates as the app.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/platform/capture_popup_channel.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/features/ai_query/query_popup.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_popup.dart';
import 'package:lingox/features/capture/capture_window_app.dart';

const _window = Size(560, 640);

final String _settingsJson = jsonEncode(
  const AppSettings(
    aiBaseUrl: 'https://ai.example.com/v1',
    aiApiKey: 'test-key',
    aiModel: 'test-model',
  ).toJson(),
);

/// AI not set up: no key and not a local endpoint.
final String _unconfiguredJson = jsonEncode(
  const AppSettings(aiBaseUrl: 'https://ai.example.com/v1').toJson(),
);

const _dictEntries =
    'abandon\tabandon\tə\'bændən\tvt. 放弃, 抛弃\\nn. 放任\tgk cet4 ky\t'
    'd:abandoned/p:abandoned/i:abandoning/3:abandons\t1\t1\t2057\n';
const _dictForms =
    'abandoned\tabandon\td\n'
    'abandoned\tabandon\tp\n'
    'abandoning\tabandon\ti\n'
    'abandons\tabandon\t3\n';

Future<OfflineDictionary> _dict() =>
    Future.value(OfflineDictionary.fromStrings(_dictEntries, _dictForms));

const _mnemonics = [
  '阿班顿：把班都扔掉，放弃',
  '放弃的班：班车都不坐了',
  '按班吞：一口吞下放弃',
  '啊，班到头了：放弃',
  '阿邦登：邦邦两下放弃',
];

http.Response _wordReply({List<Map<String, Object>>? cards}) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {
          'role': 'assistant',
          'content': jsonEncode({
            'type': 'word',
            'headword': 'abandon',
            'answer': 'Abandon means to give up completely.',
            'mnemonics': _mnemonics,
            'cards':
                cards ??
                [
                  {
                    'question': 'abandon 和 give up 有什么区别？',
                    'answer': 'abandon 强调彻底放弃。',
                    'typingAnswer': 'abandon',
                    'category': 'vocabulary',
                  },
                ],
          }),
        },
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response _failure() => http.Response('boom', 500);

/// What the window reports back during one test.
class _Calls {
  final List<http.Request> requests = [];
  final List<String> savedRecords = [];
  final List<CaptureCardDraft> savedCards = [];
  final List<(String, int?)> opened = [];
  int closes = 0;
  int nextId = 42;
}

/// Pumps the window at 560x640 and shows it in [mode] with [text].
Future<void> _pumpWindow(
  WidgetTester tester,
  _Calls calls, {
  required String settingsJson,
  String mode = 'query',
  String text = '',
  bool saveQueries = true,
}) async {
  tester.view.physicalSize = _window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final shows = StreamController<CapturePopupShow>();
  final hidden = StreamController<void>();
  addTearDown(shows.close);
  addTearDown(hidden.close);

  await tester.pumpWidget(
    CaptureWindowApp(
      shows: shows.stream,
      hidden: hidden.stream,
      aiClient: AiClient(),
      dictionary: _dict(),
      onReady: () {},
      onClose: () => calls.closes++,
      onSaveCard: (draft) async => calls.savedCards.add(draft),
      onSaveQuery: saveQueries
          ? (json) async {
              calls.savedRecords.add(json);
              return calls.nextId;
            }
          : null,
      onOpenInQuery: (text, recordId) => calls.opened.add((text, recordId)),
    ),
  );
  shows.add((
    text: text,
    context: '',
    settingsJson: settingsJson,
    mode: mode,
  ));
  await _settle(tester);
}

/// Lets the dictionary future, the mocked HTTP call and the frames finish.
/// Not pumpAndSettle: the focused input's cursor blinks forever.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  // Fires the 100 ms press timers that taps start.
  await tester.pump(const Duration(milliseconds: 300));
}

Finder get _input => find.descendant(
  of: find.byType(QueryPopup),
  matching: find.byType(EditableText),
);

/// Types [text] into the question field (replacing what is there).
Future<void> _type(WidgetTester tester, String text) async {
  await tester.tap(_input);
  await tester.pump();
  await tester.enterText(_input, text);
  await tester.pump();
}

/// Runs [body] with every HTTP call answered by [reply], recorded in [calls].
Future<void> _withAi(
  _Calls calls,
  http.Response Function() reply,
  Future<void> Function() body,
) {
  return http.runWithClient(body, () {
    return MockClient((request) async {
      calls.requests.add(request);
      return reply();
    });
  });
}

void main() {
  testWidgets('query mode renders the query popup with the input focused', (
    tester,
  ) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(tester, calls, settingsJson: _settingsJson);
    });

    expect(find.byType(QueryPopup), findsOneWidget);
    expect(find.byType(CapturePopup), findsNothing);
    expect(find.text('AI 查询'), findsOneWidget);
    expect(tester.widget<EditableText>(_input).focusNode.hasFocus, isTrue);
    expect(calls.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('translate mode still renders the 划词翻译 popup', (tester) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(
        tester,
        calls,
        settingsJson: _settingsJson,
        mode: 'translate',
        text: 'abandon',
      );
    });

    expect(find.byType(CapturePopup), findsOneWidget);
    expect(find.byType(QueryPopup), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ask abandon: dictionary, answer, 助记 and saved record', (
    tester,
  ) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(tester, calls, settingsJson: _settingsJson);
      await _type(tester, 'abandon');
      await tester.tap(find.text('查询'));
      await _settle(tester);

      expect(find.text('词典'), findsOneWidget);
      expect(find.textContaining('give up completely'), findsOneWidget);
      for (var i = 1; i <= _mnemonics.length; i++) {
        expect(find.text('$i.'), findsOneWidget);
      }
      expect(find.text('助记'), findsOneWidget);
      expect(calls.requests, hasLength(1));
      expect(calls.savedRecords, hasLength(1));

      final record = AiQueryRecord.fromJson(
        jsonDecode(calls.savedRecords.single) as Map<String, dynamic>,
      );
      expect(record.question, 'abandon');
      expect(record.modeId, 'word');
      expect(record.modeName, '查词');
      expect(record.mnemonics.map((m) => m.source), everyElement('ai'));
      expect(record.mnemonics, hasLength(5));
      expect(record.cards, hasLength(1));

      await tester.tap(find.text('在主窗口查看'));
      await _settle(tester);
    });

    expect(calls.opened, [('abandon', 42)]);
    expect(calls.closes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('suggested card 加入卡片 saves the draft', (tester) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(tester, calls, settingsJson: _settingsJson);
      await _type(tester, 'abandon');
      await tester.tap(find.text('查询'));
      await _settle(tester);

      await tester.ensureVisible(find.text('加入卡片'));
      await tester.pump();
      await tester.tap(find.text('加入卡片'));
      await _settle(tester);
    });

    expect(calls.savedCards, hasLength(1));
    final draft = calls.savedCards.single;
    expect(draft.front, 'abandon 和 give up 有什么区别？');
    expect(draft.back, 'abandon 强调彻底放弃。');
    expect(draft.typingAnswer, 'abandon');
    expect(draft.category, WritingIssueCategory.vocabulary);
    expect(find.text('已加入'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'AI unconfigured + abandon: dictionary card and dictionary record',
    (tester) async {
      final calls = _Calls();
      await _withAi(calls, _wordReply, () async {
        await _pumpWindow(tester, calls, settingsJson: _unconfiguredJson);
        await _type(tester, 'abandon');
        await tester.tap(find.text('查询'));
        await _settle(tester);

        expect(calls.requests, isEmpty);
        expect(find.text('词典'), findsOneWidget);
        expect(find.text('请先在 设置 → AI 中配置模型'), findsNothing);
        expect(find.textContaining('配置 AI 后可获得讲解'), findsOneWidget);
        expect(calls.savedRecords, hasLength(1));
        final record = AiQueryRecord.fromJson(
          jsonDecode(calls.savedRecords.single) as Map<String, dynamic>,
        );
        expect(record.modeName, '查词');
        expect(record.answer, contains('放弃'));
        expect(record.cards, isEmpty);
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('AI unconfigured + a sentence: config message, nothing saved', (
    tester,
  ) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(tester, calls, settingsJson: _unconfiguredJson);
      await _type(tester, '怎么用现在完成时');
      await tester.tap(find.text('查询'));
      await _settle(tester);

      expect(find.text('请先在 设置 → AI 中配置模型'), findsOneWidget);
      expect(find.text('词典'), findsNothing);
      expect(calls.requests, isEmpty);
      expect(calls.savedRecords, isEmpty);
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI failure: 查询失败 with 重试, which asks again', (tester) async {
    final calls = _Calls();
    var fail = true;
    await http.runWithClient(
      () async {
        await _pumpWindow(tester, calls, settingsJson: _settingsJson);
        await _type(tester, '怎么用现在完成时');
        await tester.tap(find.text('查询'));
        await _settle(tester);

        expect(find.text('查询失败'), findsOneWidget);
        expect(calls.savedRecords, isEmpty);

        fail = false;
        await tester.tap(find.text('重试'));
        await _settle(tester);
      },
      () => MockClient((request) async {
        calls.requests.add(request);
        return fail ? _failure() : _wordReply();
      }),
    );

    expect(calls.requests, hasLength(2));
    expect(find.text('查询失败'), findsNothing);
    expect(calls.savedRecords, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Enter asks, Shift+Enter does not, Ctrl+Enter asks', (
    tester,
  ) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(tester, calls, settingsJson: _settingsJson);
      await _type(tester, 'abandon');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await _settle(tester);
      expect(calls.requests, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(calls.requests, hasLength(1));
      expect(calls.savedRecords, hasLength(1));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _settle(tester);
      expect(calls.requests, hasLength(2));
      // The second ask replaces the first record with a new one.
      expect(calls.savedRecords, hasLength(2));
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('Esc closes the popup', (tester) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(tester, calls, settingsJson: _settingsJson);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
    });
    expect(calls.closes, 1);
  });

  testWidgets('a long answer scrolls without overflow at 560x640', (
    tester,
  ) async {
    final calls = _Calls();
    final longAnswer = List.generate(
      80,
      (i) => '第 $i 行：这是一段很长的讲解文字，用来检查滚动区域是否会溢出。',
    ).join('\n\n');
    http.Response longReply() => http.Response(
      jsonEncode({
        'choices': [
          {
            'message': {
              'role': 'assistant',
              'content': jsonEncode({
                'type': 'grammar',
                'answer': longAnswer,
                'cards': <Object>[],
              }),
            },
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

    await _withAi(calls, longReply, () async {
      await _pumpWindow(tester, calls, settingsJson: _settingsJson);
      await _type(tester, '怎么用现在完成时');
      await tester.tap(find.text('查询'));
      await _settle(tester);
    });

    expect(tester.takeException(), isNull);
    expect(find.byType(SingleChildScrollView), findsWidgets);
    expect(find.text('在主窗口查看'), findsOneWidget);
  });

  testWidgets('without a saver, 在主窗口查看 passes only the text', (tester) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(
        tester,
        calls,
        settingsJson: _settingsJson,
        saveQueries: false,
      );
      await _type(tester, 'abandon');
      await tester.tap(find.text('查询'));
      await _settle(tester);
      await tester.tap(find.text('在主窗口查看'));
      await _settle(tester);
    });
    expect(calls.savedRecords, isEmpty);
    expect(calls.opened, [('abandon', null)]);
  });

  testWidgets('translate popup still offers 深入查询 with no record id', (
    tester,
  ) async {
    final calls = _Calls();
    await _withAi(calls, _wordReply, () async {
      await _pumpWindow(
        tester,
        calls,
        settingsJson: _settingsJson,
        mode: 'translate',
        text: 'abandon',
      );
      await _settle(tester);
      await tester.tap(find.text('深入查询'));
      await _settle(tester);
    });
    expect(calls.opened, [('abandon', null)]);
  });
}
