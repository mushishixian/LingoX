import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/platform/capture_channel.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_service.dart';

Future<AppController> _controller() async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  return controller;
}

/// Fakes the `lingox/capture` channel on Windows and records every call.
class _FakeCapture {
  String text = '';
  String method = 'uia';

  /// Paragraph around the selection for `captureSelection`. Null omits the
  /// `context` key entirely, like an older native build.
  String? selectionContext;
  String cursorText = '';
  String cursorContext = '';
  String cursorMethod = 'uia';
  final calls = <MethodCall>[];

  List<MethodCall> named(String name) =>
      calls.where((c) => c.method == name).toList();

  void install() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('lingox/capture'), (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'captureSelection') {
            return {
              'text': text,
              'x': 100,
              'y': 200,
              'method': method,
              if (selectionContext != null) 'context': selectionContext,
            };
          }
          if (call.method == 'captureAtCursor') {
            return {
              'text': cursorText,
              'context': cursorContext,
              'x': 100,
              'y': 200,
              'method': cursorMethod,
              'error': '',
              'app': 'chrome',
              'title': 'Reddit',
            };
          }
          return null;
        });
  }

  void uninstall() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('lingox/capture'), null);
  }
}

/// Lets the streams and the mocked channel calls run to completion.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void _doubleClickTests() {
  group('double-click capture (Windows channel fake)', () {
    late _FakeCapture fake;

    setUp(() {
      fake = _FakeCapture();
      fake.install();
    });

    tearDown(() => fake.uninstall());

    Future<AppController> start() async {
      final controller = await _controller();
      await controller.capture.start();
      await _settle();
      return controller;
    }

    Future<void> doubleClick() async {
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', {'x': 100, 'y': 200}),
      );
      await _settle();
    }

    test('captures the word and opens the popup with it', () async {
      fake.text = 'abandon';
      final controller = await start();
      final capture = controller.capture;

      await doubleClick();

      final captures = fake.named('captureSelection');
      expect(captures, hasLength(1));
      expect((captures.single.arguments as Map)['source'], 'doubleClick');
      expect(
        (captures.single.arguments as Map)['restoreClipboard'],
        controller.settings.captureRestoreClipboard,
      );
      final shows = fake.named('showPopup');
      expect(shows, hasLength(1));
      expect((shows.single.arguments as Map)['text'], 'abandon');
      expect(capture.isOpen, isTrue);
      controller.dispose();
    });

    test('saveCard keeps the sentence the double-clicked word came from', () async {
      fake.text = 'engaging';
      fake.selectionContext =
          'Some text. The game is becoming more engaging. More text.';
      final controller = await start();

      await doubleClick();

      expect(fake.named('showPopup'), hasLength(1));
      await controller.capture.saveCard(
        const CaptureCardDraft(
          front: 'engaging',
          back: '吸引人的',
          category: WritingIssueCategory.vocabulary,
        ),
      );

      final cards = await controller.repository.listStudyCards();
      expect(cards.single.originContext, 'The game is becoming more engaging.');
      controller.dispose();
    });

    test('empty capture does not open the popup or input mode', () async {
      fake.text = '   ';
      final controller = await start();

      await doubleClick();

      expect(fake.named('captureSelection'), hasLength(1));
      expect(fake.named('showPopup'), isEmpty);
      expect(controller.capture.isOpen, isFalse);
      controller.dispose();
    });

    test('more than 60 characters does not open the popup', () async {
      fake.text = 'a' * 61;
      final controller = await start();

      await doubleClick();

      expect(fake.named('showPopup'), isEmpty);
      expect(controller.capture.isOpen, isFalse);
      controller.dispose();
    });

    test('exactly 60 characters still opens the popup', () async {
      fake.text = 'a' * 60;
      final controller = await start();

      await doubleClick();

      expect(fake.named('showPopup'), hasLength(1));
      controller.dispose();
    });

    test(
      'while the popup is open, a double-click shows the new word',
      () async {
        fake.text = 'abandon';
        final controller = await start();
        final capture = controller.capture;
        await capture.open(text: 'hello');
        fake.calls.clear();

        await doubleClick();

        final shows = fake.named('showPopup');
        expect(shows, hasLength(1));
        expect((shows.single.arguments as Map)['text'], 'abandon');
        expect(capture.isOpen, isTrue);
        controller.dispose();
      },
    );

    test('a double-click during a running capture is ignored', () async {
      fake.text = 'abandon';
      final controller = await start();
      fake.calls.clear();

      // Two events before the first capture finishes.
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', {'x': 1, 'y': 2}),
      );
      await CaptureChannel.handleNativeCall(
        const MethodCall('onDoubleClick', {'x': 1, 'y': 2}),
      );
      await _settle();

      expect(fake.named('captureSelection'), hasLength(1));
      expect(fake.named('showPopup'), hasLength(1));
      controller.dispose();
    });

    test('start sends setDoubleClick from the settings', () async {
      final controller = await start();

      final calls = fake.named('setDoubleClick');
      expect(calls, isNotEmpty);
      expect(calls.last.arguments, {'enabled': true, 'modifier': 'none'});
      controller.dispose();
    });

    test(
      'changing the double-click settings re-sends setDoubleClick',
      () async {
        final controller = await start();
        fake.calls.clear();

        await controller.updateSettings(
          controller.settings.copyWith(captureDoubleClickModifier: 'ctrl'),
        );
        await _settle();

        expect(fake.named('setDoubleClick').last.arguments, {
          'enabled': true,
          'modifier': 'ctrl',
        });
        controller.dispose();
      },
    );

    test('captureEnabled false sends setDoubleClick(enabled: false)', () async {
      final controller = await start();
      fake.calls.clear();

      await controller.updateSettings(
        controller.settings.copyWith(captureEnabled: false),
      );
      await _settle();

      expect(fake.named('setDoubleClick').last.arguments, {
        'enabled': false,
        'modifier': 'none',
      });
      controller.dispose();
    });

    test('suspend disables the hook and resume restores it', () async {
      final controller = await start();
      fake.calls.clear();

      await controller.capture.suspendHotkeys();
      expect(fake.named('setDoubleClick').last.arguments, {
        'enabled': false,
        'modifier': 'none',
      });

      await controller.capture.resumeHotkeys();
      await _settle();
      expect(fake.named('setDoubleClick').last.arguments, {
        'enabled': true,
        'modifier': 'none',
      });
      controller.dispose();
    });
  });
}

void _selectionHotkeyTests() {
  group('selection hotkey (Windows channel fake)', () {
    late _FakeCapture fake;

    setUp(() {
      fake = _FakeCapture();
      fake.install();
    });

    tearDown(() => fake.uninstall());

    Future<AppController> start() async {
      final controller = await _controller();
      addTearDown(controller.dispose);
      await _settle();
      return controller;
    }

    Future<void> triggerSelection() async {
      await CaptureChannel.handleNativeCall(
        const MethodCall('onHotkey', 'selection'),
      );
      await _settle();
    }

    test('empty or whitespace selection does not open the popup', () async {
      fake.text = '';
      final controller = await start();

      await triggerSelection();
      expect(fake.named('captureSelection'), hasLength(1));
      expect(fake.named('showPopup'), isEmpty);
      expect(controller.capture.isOpen, isFalse);

      fake.text = '   \n\t  ';
      await triggerSelection();
      expect(fake.named('captureSelection'), hasLength(2));
      expect(fake.named('showPopup'), isEmpty);
      expect(controller.capture.isOpen, isFalse);
    });

    test('non-empty selection opens the popup with trimmed text', () async {
      fake.text = '  abandon  ';
      final controller = await start();

      await triggerSelection();
      final shows = fake.named('showPopup');
      expect(shows, hasLength(1));
      expect((shows.single.arguments as Map)['text'], 'abandon');
      expect(controller.capture.isOpen, isTrue);
    });

    test('saveCard keeps the sentence the selection came from', () async {
      fake.text = 'engaging';
      fake.selectionContext =
          'Some text. The game is becoming more engaging. More text.';
      final controller = await start();

      await triggerSelection();
      expect(fake.named('showPopup'), hasLength(1));

      await controller.capture.saveCard(
        const CaptureCardDraft(
          front: 'engaging',
          back: '吸引人的',
          category: WritingIssueCategory.vocabulary,
        ),
      );

      final cards = await controller.repository.listStudyCards();
      expect(cards.single.front, 'engaging');
      expect(cards.single.originContext, 'The game is becoming more engaging.');
    });

    test(
      'a reply without a context key still opens and saves with empty originContext',
      () async {
        fake.text = 'engaging';
        // selectionContext stays null: the fake omits the 'context' key.
        final controller = await start();

        await triggerSelection();
        expect(fake.named('showPopup'), hasLength(1));
        expect(controller.capture.isOpen, isTrue);

        await controller.capture.saveCard(
          const CaptureCardDraft(
            front: 'engaging',
            back: '吸引人的',
            category: WritingIssueCategory.vocabulary,
          ),
        );

        final cards = await controller.repository.listStudyCards();
        expect(cards.single.originContext, '');
      },
    );

    test('a whole-sentence selection passes no context to the popup', () async {
      fake.text = 'The game is fun.';
      fake.selectionContext = 'Some intro text. The game is fun. Really.';
      final controller = await start();

      await triggerSelection();

      final shows = fake.named('showPopup');
      expect(shows, hasLength(1));
      expect((shows.single.arguments as Map)['text'], 'The game is fun.');
      expect((shows.single.arguments as Map)['context'], '');
      expect(controller.capture.isOpen, isTrue);
    });
  });
}

void _cursorHotkeyTests() {
  group('cursor hotkey (Windows channel fake)', () {
    late _FakeCapture fake;

    setUp(() {
      fake = _FakeCapture();
      fake.install();
    });

    tearDown(() => fake.uninstall());

    Future<AppController> start() async {
      final controller = await _controller();
      addTearDown(controller.dispose);
      await _settle();
      return controller;
    }

    /// The entries of the last registerHotkeys call.
    List<Map<Object?, Object?>> lastRegistered() {
      final calls = fake.named('registerHotkeys');
      return [
        for (final entry in calls.last.arguments as List)
          entry as Map<Object?, Object?>,
      ];
    }

    Future<void> triggerCursor() async {
      await CaptureChannel.handleNativeCall(
        const MethodCall('onHotkey', 'cursor'),
      );
      await _settle();
    }

    test('registerHotkeys includes cursor with Alt+X when enabled', () async {
      final controller = await start();

      expect(controller.settings.captureCursorHotkey, 'Alt+X');
      expect(
        lastRegistered().any(
          (e) => e['id'] == 'cursor' && e['modifiers'] == 1 && e['vk'] == 0x58,
        ),
        isTrue,
      );
    });

    test('cursor hotkey opens the popup with the cleaned word', () async {
      fake.cursorText = 'era?';
      fake.cursorContext =
          'Japan’s trance boom gave us gems. '
          'What are your favourite tracks from that era?';
      final controller = await start();
      fake.calls.clear();

      await triggerCursor();

      expect(fake.named('captureAtCursor'), hasLength(1));
      final shows = fake.named('showPopup');
      expect(shows, hasLength(1));
      expect((shows.single.arguments as Map)['text'], 'era');
      expect(
        (shows.single.arguments as Map)['context'],
        'What are your favourite tracks from that era?',
      );
      expect(controller.capture.isOpen, isTrue);
    });

    test('empty cursor capture does not open the popup', () async {
      fake.cursorText = '';
      fake.cursorContext = 'What are your favourite tracks from that era?';
      final controller = await start();

      await triggerCursor();

      expect(fake.named('captureAtCursor'), hasLength(1));
      expect(fake.named('showPopup'), isEmpty);
      expect(controller.capture.isOpen, isFalse);
    });

    test('saveCard keeps the sentence the cursor word came from', () async {
      fake.cursorText = 'era?';
      fake.cursorContext =
          'Japan’s trance boom gave us gems. '
          'What are your favourite tracks from that era?';
      final controller = await start();

      await triggerCursor();
      expect(fake.named('showPopup'), hasLength(1));

      await controller.capture.saveCard(
        const CaptureCardDraft(
          front: 'era',
          back: '时代',
          category: WritingIssueCategory.vocabulary,
        ),
      );

      final cards = await controller.repository.listStudyCards();
      expect(cards.single.front, 'era');
      expect(
        cards.single.originContext,
        'What are your favourite tracks from that era?',
      );
    });

    test('saveCard with another front does not take the popup context', () async {
      fake.cursorText = 'era?';
      fake.cursorContext = 'What are your favourite tracks from that era?';
      final controller = await start();

      await triggerCursor();

      await controller.capture.saveCard(
        const CaptureCardDraft(
          front: 'other',
          back: '其他',
          category: WritingIssueCategory.vocabulary,
        ),
      );

      final cards = await controller.repository.listStudyCards();
      expect(cards.single.originContext, '');
    });
  });
}

void _queryPopupTests() {
  group('AI查询 popup (Windows channel fake)', () {
    late _FakeCapture fake;

    setUp(() {
      fake = _FakeCapture();
      fake.install();
    });

    tearDown(() => fake.uninstall());

    Future<AppController> start() async {
      final controller = await _controller();
      // Disposed after each test: the hotkey stream is static.
      addTearDown(controller.dispose);
      await _settle();
      return controller;
    }

    /// The entries of the last registerHotkeys call.
    List<Map<Object?, Object?>> lastRegistered() {
      final calls = fake.named('registerHotkeys');
      return [
        for (final entry in calls.last.arguments as List)
          entry as Map<Object?, Object?>,
      ];
    }

    Future<void> hotkey(String id) async {
      await CaptureChannel.handleNativeCall(MethodCall('onHotkey', id));
      await _settle();
    }

    test('a synced hotkey change re-registers the new accelerator', () async {
      final controller = await start();

      final remote = const AppSettings().copyWith(queryPopupHotkey: 'Ctrl+Q');
      await controller.updateSettings(
        controller.settings.mergeFromSyncJson(remote.toSyncJson()),
      );
      await _settle();

      final query = lastRegistered().singleWhere((e) => e['id'] == 'query');
      expect(query['modifiers'], 0x2);
      expect(query['vk'], 0x51);
    });

    test('registers query with Alt+A by default', () async {
      final controller = await start();

      expect(
        lastRegistered().any(
          (e) => e['id'] == 'query' && e['modifiers'] == 1 && e['vk'] == 0x41,
        ),
        isTrue,
      );
      expect(controller.capture.hotkeyStatus.containsKey('query'), isTrue);
    });

    test('query is registered while captureEnabled is false', () async {
      final controller = await start();

      await controller.updateSettings(
        controller.settings.copyWith(captureEnabled: false),
      );
      await _settle();

      final registered = lastRegistered();
      expect(registered, hasLength(1));
      expect(registered.single['id'], 'query');
    });

    test('a cleared query hotkey is not registered', () async {
      final controller = await start();

      await controller.updateSettings(
        controller.settings.copyWith(queryPopupHotkey: ''),
      );
      await _settle();

      final ids = [for (final e in lastRegistered()) e['id']];
      expect(ids, isNot(contains('query')));
    });

    test('suspend unregisters query too', () async {
      final controller = await start();

      await controller.capture.suspendHotkeys();

      expect(lastRegistered(), isEmpty);
    });

    test('hotkey query opens the query popup at the centre', () async {
      final controller = await start();
      fake.calls.clear();

      await hotkey('query');

      final shows = fake.named('showPopup');
      expect(shows, hasLength(1));
      final args = shows.single.arguments as Map;
      expect(args['mode'], 'query');
      expect(args['width'], captureQueryPopupWidth);
      expect(args['height'], captureQueryPopupHeight);
      expect(args['position'], 'center');
      expect(args['text'], '');
      expect(args['closeOnBlur'], controller.settings.captureCloseOnBlur);
      expect(controller.capture.isOpen, isTrue);
      expect(controller.capture.openMode, 'query');
    });

    test('hotkey query again while open hides the popup', () async {
      final controller = await start();
      await hotkey('query');
      fake.calls.clear();

      await hotkey('query');

      expect(fake.named('showPopup'), isEmpty);
      expect(fake.named('hidePopup'), hasLength(1));
      expect(controller.capture.isOpen, isFalse);
      expect(controller.capture.openMode, isNull);
    });

    test(
      'a translate popup is switched to query by the query hotkey',
      () async {
        final controller = await start();
        await controller.capture.open(text: 'hello');
        fake.calls.clear();

        await hotkey('query');

        final shows = fake.named('showPopup');
        expect(shows, hasLength(1));
        expect((shows.single.arguments as Map)['mode'], 'query');
        expect(controller.capture.openMode, 'query');
      },
    );

    test('a translate hotkey opens translate mode at the 划词翻译 size', () async {
      await start();
      fake.calls.clear();

      await hotkey('input');

      final args = fake.named('showPopup').single.arguments as Map;
      expect(args['mode'], 'translate');
      expect(args['width'], captureTranslatePopupWidth);
      expect(args['height'], captureTranslatePopupHeight);
    });

    test(
      'onPopupSaveQuery saves the record and bumps queriesRevision',
      () async {
        final controller = await start();
        final before = controller.queriesRevision;
        final record = AiQueryRecord(
          id: 1700000000000007,
          modeId: 'word',
          modeName: '查词',
          question: 'take off',
          answer: '起飞',
          createdAt: DateTime(2026).toIso8601String(),
        );

        final reply = await CaptureChannel.handleNativeCall(
          MethodCall('onPopupSaveQuery', jsonEncode(record.toJson())),
        );

        expect(reply, 1700000000000007);
        expect(controller.queriesRevision, before + 1);
        final saved = await controller.repository.listAiQueries();
        expect(saved.single.id, 1700000000000007);
        expect(saved.single.question, 'take off');
      },
    );

    test('onPopupOpenInQuery with a recordId selects that record', () async {
      final controller = await start();
      controller.setQueryDraft('stale');

      await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupOpenInQuery', {
          'text': 'take off',
          'recordId': 1700000000000007,
        }),
      );

      expect(controller.currentTab, LxTabs.query);
      expect(controller.pendingQueryRecordId, 1700000000000007);
      expect(controller.queryDraft, 'stale');
    });

    test('onPopupOpenInQuery with plain text sets the draft', () async {
      final controller = await start();

      await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupOpenInQuery', {'text': 'take off'}),
      );

      expect(controller.currentTab, LxTabs.query);
      expect(controller.pendingQueryRecordId, isNull);
      expect(controller.queryDraft, 'take off');
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _doubleClickTests();
  _selectionHotkeyTests();
  _cursorHotkeyTests();
  _queryPopupTests();

  test('open/close is plain state off Windows', () async {
    final controller = await _controller();
    final capture = controller.capture;
    expect(capture.isOpen, isFalse);
    expect(capture.hotkeyStatus, isEmpty);

    await capture.open(text: 'take off');
    expect(capture.isOpen, isTrue);

    await capture.open(text: 'hello');
    expect(capture.isOpen, isTrue);

    await capture.close();
    expect(capture.isOpen, isFalse);
    controller.dispose();
  });

  test('onPopupClosed from native clears isOpen', () async {
    final controller = await _controller();
    final capture = controller.capture;
    await capture.open(text: 'take off');
    expect(capture.isOpen, isTrue);

    await CaptureChannel.handleNativeCall(const MethodCall('onPopupClosed'));
    expect(capture.isOpen, isFalse);
    controller.dispose();
  });

  test('onPopupOpenInQuery opens the AI查询 tab with the draft', () async {
    final controller = await _controller();
    final capture = controller.capture;
    await capture.open(text: 'take off');

    await CaptureChannel.handleNativeCall(
      const MethodCall('onPopupOpenInQuery', 'take off'),
    );
    expect(capture.isOpen, isFalse);
    expect(controller.currentTab, LxTabs.query);
    expect(controller.queryDraft, 'take off');
    controller.dispose();
  });

  test('onPopupSaveCard decodes the draft and saves a capture card', () async {
    final controller = await _controller();
    final before = controller.cardsVersion;
    final draft = jsonEncode(
      const CaptureCardDraft(
        front: 'take off',
        back: '起飞',
        category: WritingIssueCategory.vocabulary,
      ).toJson(),
    );
    await CaptureChannel.handleNativeCall(MethodCall('onPopupSaveCard', draft));
    expect(controller.cardsVersion, before + 1);
    final cards = await controller.repository.listStudyCards();
    expect(cards.single.source, 'capture');
    expect(cards.single.sourceLabel, '划词翻译');
    expect(cards.single.front, 'take off');
    controller.dispose();
  });

  test(
    'onPopupFindCard returns the card with the same front, or null',
    () async {
      final controller = await _controller();
      final card = await controller.repository.addStudyCard(
        source: 'capture',
        sourceLabel: '划词翻译',
        category: WritingIssueCategory.vocabulary,
        front: 'take off',
        back: '起飞',
      );

      final found =
          await CaptureChannel.handleNativeCall(
                const MethodCall('onPopupFindCard', '  Take   OFF '),
              )
              as Map<Object?, Object?>?;
      expect(found, isNotNull);
      expect(found!['id'], card.id);
      expect(found['front'], 'take off');
      expect(found['createdAt'], card.createdAt);

      final missing = await CaptureChannel.handleNativeCall(
        const MethodCall('onPopupFindCard', 'abandon'),
      );
      expect(missing, isNull);
      controller.dispose();
    },
  );

  test(
    'a failed card save is returned to native as a PlatformException',
    () async {
      final controller = await _controller();
      controller.dispose();
      // The controller disposed the service, so no handler is left.
      expect(
        () => CaptureChannel.handleNativeCall(
          const MethodCall('onPopupSaveCard', '{}'),
        ),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test('saveCard adds a capture card and bumps cardsVersion', () async {
    final controller = await _controller();
    final before = controller.cardsVersion;
    await controller.capture.saveCard(
      const CaptureCardDraft(
        front: 'take off',
        back: '起飞',
        category: WritingIssueCategory.vocabulary,
      ),
    );
    expect(controller.cardsVersion, before + 1);
    final cards = await controller.repository.listStudyCards();
    expect(cards.single.source, 'capture');
    expect(cards.single.sourceLabel, '划词翻译');
    controller.dispose();
  });
}
