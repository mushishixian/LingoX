import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/speak_button.dart';

/// Records what the chat asks the engine to say.
class _SpeechTts extends TtsService {
  final List<(String, String?)> spoken = [];

  @override
  Future<TtsResult> speak(String text, {String? id, String? language}) async {
    spoken.add((text, id));
    return TtsResult.started;
  }

  @override
  Future<List<TtsVoice>> voices({String? languagePrefix}) async => const [];
}

void main() {
  late TtsService original;
  late _SpeechTts tts;

  setUp(() {
    original = TtsService.instance;
    tts = _SpeechTts();
    TtsService.instance = tts;
  });

  tearDown(() {
    TtsService.instance = original;
  });

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('English messages get a speaker, Chinese-only ones do not '
        'at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repository = LocalFallbackRepository.inMemory();
      final session = await repository.createChatSession('测试对话', '日常');
      await repository.addChatMessage(
        sessionId: session.id,
        role: 'user',
        content: 'I like cats.',
      );
      await repository.addChatMessage(
        sessionId: session.id,
        role: 'assistant',
        content: 'The plane took off on time.',
      );
      await repository.addChatMessage(
        sessionId: session.id,
        role: 'assistant',
        content: '这是中文回复。',
      );

      final controller = AppController(repository: repository);
      await controller.initialize();

      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.chat);
      await tester.pumpAndSettle();

      // One speaker for the user's English, one for the assistant's English;
      // the Chinese-only reply gets none.
      final speakers = find.byType(LxSpeakButton);
      expect(speakers, findsNWidgets(2));
      expect(tester.takeException(), isNull);

      // The list is reversed (newest at the bottom), so the first speaker
      // in tree order is the assistant's English reply.
      await tester.tap(speakers.first);
      await tester.pumpAndSettle();
      expect(tts.spoken.map((e) => e.$1), ['The plane took off on time.']);
      expect(tts.spoken.single.$2, startsWith('chat:'));

      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('multi-bubble reply: part speakers sit at each sentence end '
        'at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repository = LocalFallbackRepository.inMemory();
      final session = await repository.createChatSession('测试对话', '日常');
      await repository.addChatMessage(
        sessionId: session.id,
        role: 'assistant',
        content: 'First bubble sentence.|||Second bubble sentence.',
      );

      final controller = AppController(repository: repository);
      await controller.initialize();

      await tester.pumpWidget(LingoXApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setTab(LxTabs.chat);
      await tester.pumpAndSettle();

      final speakers = find.byType(LxSpeakButton);
      expect(speakers, findsNWidgets(2), reason: 'one per bubble part');
      expect(tester.takeException(), isNull);

      // The first part's speaker rides at the end of its sentence, inside
      // the bubble text (its centre is within the text's vertical range),
      // not beside or below the bubble.
      final firstText = tester.getRect(
        find.textContaining('First bubble sentence.'),
      );
      final firstSpeakerCentre = tester.getCenter(speakers.first);
      expect(firstSpeakerCentre.dy, greaterThanOrEqualTo(firstText.top));
      expect(firstSpeakerCentre.dy, lessThanOrEqualTo(firstText.bottom));

      await tester.tap(speakers.first);
      await tester.pumpAndSettle();
      expect(tts.spoken.map((e) => e.$1), ['First bubble sentence.']);
      expect(tts.spoken.single.$2, endsWith(':0'));

      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
