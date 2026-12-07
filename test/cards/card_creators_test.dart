// Each card creator sets the card kind and origin: the phrase, irregular and
// manual cards, the 划词翻译 capture (native app and window title through a
// fake `lingox/capture` channel, with and without the new reply fields), and
// the AI查询 popup's save path.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/irregular/irregular_card.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/phrases/phrase_card.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/platform/capture_channel.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/capture/capture_card.dart';

import '../irregular/irregular_fixtures.dart';

const _giveUp = PhraseItem(
  id: 'give-up',
  phrase: 'give up',
  kind: PhraseKind.phrasal,
  level: 'B1',
  meaningZh: '放弃',
  forms: ['gives up', 'gave up', 'given up', 'giving up'],
  source: 'phrasal_verbs',
  quizzes: [
    PhraseQuiz(
      type: PhraseQuizType.particle,
      sentence: 'He gave ___ smoking last year.',
      answer: 'up',
      options: ['up', 'in', 'out', 'away'],
      explanationZh: 'give up 放弃。',
    ),
  ],
);

Future<AppController> _controller() async {
  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  await controller.initialize();
  return controller;
}

/// Fakes the `lingox/capture` channel on Windows. [app] and [title] are sent
/// only when [withOrigin] is true, like a native build without the new fields.
class _FakeCapture {
  _FakeCapture({this.withOrigin = true});

  final bool withOrigin;
  String text = 'abandon';
  String app = 'msedge';
  String title = 'Example page - Microsoft Edge';

  void install() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('lingox/capture'), (
          call,
        ) async {
          if (call.method == 'captureSelection') {
            return {
              'text': text,
              'x': 100,
              'y': 200,
              'method': 'uia',
              if (withOrigin) 'app': app,
              if (withOrigin) 'title': title,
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

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('phrase practice draft is a phrase card with the phrase as origin', () async {
    final draft = phraseCardDraft(_giveUp);
    expect(draft.kind, 'phrase');
    expect(draft.originContext, 'give up');

    final controller = await _controller();
    final repo = controller.repository;
    expect(await addPhraseCard(repo, _giveUp), PracticeCardResult.added);

    final card = (await repo.listStudyCards()).single;
    expect(card.kind, 'phrase');
    expect(card.effectiveKind, 'phrase');
    expect(card.source, 'manual');
    expect(card.originApp, 'LingoX');
    expect(card.originTitle, '短语');
    expect(card.originContext, 'give up');
    controller.dispose();
  });

  test('irregular verb draft is an irregular card', () async {
    final verb = fixtureVerbs().firstWhere((v) => v.id == 'go');
    final draft = irregularCardDraft(verb);
    expect(draft.kind, 'irregular');
    expect(draft.originContext, verb.base);

    final controller = await _controller();
    await addIrregularCard(controller.repository, verb);
    final card = (await controller.repository.listStudyCards()).single;
    expect(card.kind, 'irregular');
    expect(card.originTitle, '不规则动词');
    controller.dispose();
  });

  test('manual card without a chosen kind infers it, origin stays empty', () async {
    final controller = await _controller();
    final repo = controller.repository;
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: '手动创建',
      category: WritingIssueCategory.vocabulary,
      front: 'abandon',
      back: 'to leave',
    );
    final card = (await repo.listStudyCards()).single;
    expect(card.kind, isNull);
    expect(card.effectiveKind, 'word');
    expect(card.originApp, '');
    expect(card.originTitle, '');
    expect(card.originContext, '');
    expect(card.originUrl, '');
    controller.dispose();
  });

  group('capture origin (Windows channel fake)', () {
    late _FakeCapture fake;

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

    tearDown(() => fake.uninstall());

    test('the source app and window title go onto the saved card', () async {
      fake = _FakeCapture()..install();
      final controller = await start();
      await doubleClick();

      final draft = CaptureCardDraft(
        front: 'abandon',
        back: 'to leave',
        category: WritingIssueCategory.vocabulary,
        kind: 'word',
      );
      await CaptureChannel.onPopupSaveCard!(jsonEncode(draft.toJson()));

      final card = (await controller.repository.listStudyCards()).single;
      expect(card.source, 'capture');
      expect(card.sourceLabel, '划词翻译');
      expect(card.kind, 'word');
      expect(card.originApp, 'Microsoft Edge');
      expect(card.originTitle, 'Example page - Microsoft Edge');
      controller.dispose();
    });

    test('an older native reply without app and title gives empty origin', () async {
      fake = _FakeCapture(withOrigin: false)..install();
      final controller = await start();
      await doubleClick();

      await CaptureChannel.onPopupSaveCard!(
        jsonEncode(
          CaptureCardDraft(
            front: 'abandon',
            back: 'to leave',
            category: WritingIssueCategory.vocabulary,
          ).toJson(),
        ),
      );

      final card = (await controller.repository.listStudyCards()).single;
      expect(card.originApp, '');
      expect(card.originTitle, '');
      expect(card.effectiveKind, 'word');
      controller.dispose();
    });
  });

  test('AI查询 popup card keeps its query source and origin', () async {
    final controller = await _controller();
    final draft = CaptureCardDraft(
      front: '【查词】abandon',
      back: 'to leave',
      category: WritingIssueCategory.vocabulary,
      kind: inferCardKindFrom(
        source: 'query',
        category: WritingIssueCategory.vocabulary,
        front: '【查词】abandon',
      ),
      source: 'query',
      originContext: 'what does abandon mean',
    );
    // Without a capture start the popup channel handler is not set up, so
    // save through the capture service path used by the query popup.
    await controller.capture.saveCard(draft);

    final card = (await controller.repository.listStudyCards()).single;
    expect(card.source, 'query');
    expect(card.sourceLabel, 'AI查询');
    expect(card.originApp, 'LingoX');
    expect(card.originTitle, 'AI查询');
    expect(card.originContext, 'what does abandon mean');
    expect(card.kind, 'word');
    controller.dispose();
  });
}
