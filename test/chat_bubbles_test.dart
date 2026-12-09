import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/ai_stream.dart';
import 'package:lingox/core/state/app_controller.dart';

const _settings = AppSettings(
  aiApiKey: 'test-key',
  aiBaseUrl: 'https://ai.example.test/v1',
  aiModel: 'test-model',
);

const _typingKey = ValueKey('chat-typing-dots');
const _reply = 'What?|||Wait, you did what?';

/// Replies with [reply] after emitting [updates] (delay, reply text so far).
/// With no [updates] the page gets no live text at all (non-stream path).
class _ScriptedAi extends AiClient {
  _ScriptedAi({required this.reply, this.updates = const []});

  final String reply;
  final List<(Duration, String)> updates;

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
    for (final (delay, text) in updates) {
      await Future<void>.delayed(delay);
      onUpdate?.call(AiStreamUpdate(text: text, raw: text));
    }
    return AiChatReply(reply: reply);
  }
}

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<AppController> _openChat(
  WidgetTester tester, {
  required LingoRepository repo,
  required AiClient ai,
}) async {
  final controller = AppController(repository: repo, aiClient: ai);
  await controller.initialize();
  await controller.updateSettings(_settings);
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  controller.setTab(LxTabs.chat);
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText).last, text);
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
}

void main() {
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('a saved reply with ||| renders one bubble per part at $size', (
      tester,
    ) async {
      _useViewport(tester, size);
      final repo = LocalFallbackRepository.inMemory();
      final session = await repo.createChatSession('测试对话', '日常');
      await repo.addChatMessage(
        sessionId: session.id,
        role: 'user',
        content: 'I did it.',
      );
      await repo.addChatMessage(
        sessionId: session.id,
        role: 'assistant',
        content: _reply,
      );
      await _openChat(
        tester,
        repo: repo,
        ai: _ScriptedAi(reply: _reply),
      );

      // History shows every bubble at once: no typing pause.
      expect(find.textContaining('What?'), findsOneWidget);
      expect(find.textContaining('Wait, you did what?'), findsOneWidget);
      expect(find.byKey(_typingKey), findsNothing);
      expect(find.textContaining('|||'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('live reply reveals parts with a typing pause between them', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    final repo = LocalFallbackRepository.inMemory();
    final session = await repo.createChatSession('测试对话', '日常');
    await _openChat(
      tester,
      repo: repo,
      ai: _ScriptedAi(
        reply: _reply,
        updates: const [
          (Duration(milliseconds: 10), 'What?'),
          (Duration(milliseconds: 10), 'What?|||Wait, you did what?'),
        ],
      ),
    );

    // The live bubble is rich text (it carries the caret), so match by part.
    await _send(tester, 'I did it');
    await tester.pump(const Duration(milliseconds: 12));
    expect(find.textContaining('What?'), findsOneWidget);
    expect(find.textContaining('Wait, you did'), findsNothing);

    // The second part has started: dots show while it is typed.
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.byKey(_typingKey), findsOneWidget);
    expect(find.textContaining('Wait, you did'), findsNothing);

    // The whole reply is saved even though the reveal is still pausing.
    final saved = await repo.getChatMessages(session.id);
    expect(saved.last.content, _reply);

    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(_typingKey), findsNothing);
    expect(find.textContaining('Wait, you did what?'), findsOneWidget);
    expect(find.textContaining('|||'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('non-stream reply is revealed part by part after it arrives', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 844));
    final repo = LocalFallbackRepository.inMemory();
    await repo.createChatSession('测试对话', '日常');
    await _openChat(
      tester,
      repo: repo,
      ai: _ScriptedAi(reply: _reply),
    );

    await _send(tester, 'I did it');
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.textContaining('What?'), findsOneWidget);
    expect(find.byKey(_typingKey), findsOneWidget);
    expect(find.textContaining('Wait, you did what?'), findsNothing);

    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(_typingKey), findsNothing);
    expect(find.textContaining('Wait, you did what?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
