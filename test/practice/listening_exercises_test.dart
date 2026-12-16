import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/features/practice/listening/listening_exercises.dart';

StudyCard _card(int id, String front, String back) => StudyCard(
  id: id,
  source: 'listening',
  sourceLabel: 'YouTube',
  category: WritingIssueCategory.other,
  front: front,
  back: back,
  createdAt: '2026-01-01T00:00:00.000Z',
  updatedAt: '2026-01-01T00:00:00.000Z',
);

void main() {
  group('buildListeningCloze', () {
    test('preserves punctuation and spacing verbatim', () {
      const sentence = "We've opted to not change this, currently!";
      final prompt = buildListeningCloze(sentence, seed: 42);
      expect(prompt.tokens.join(), sentence);
      expect(prompt.blanks.length, 2);
      for (final blank in prompt.blanks) {
        expect(prompt.tokens[blank.tokenIndex], blank.answer);
      }
    });

    test('picks 1 blank for short sentences and 3 for long sentences', () {
      final shortPrompt = buildListeningCloze('Hello world.', seed: 1);
      expect(shortPrompt.blanks.length, 1);

      final longPrompt = buildListeningCloze(
        'Extended strategic development requires careful planning across every engineering team worldwide today.',
        seed: 7,
      );
      expect(longPrompt.blanks.length, 3);
    });
  });

  group('checkClozeAnswer', () {
    test('tolerates case, whitespace, and curly apostrophes', () {
      expect(checkClozeAnswer("  We've ", 'we’ve'), isTrue);
      expect(checkClozeAnswer('strategic.', 'Strategic'), isTrue);
      expect(checkClozeAnswer('wrong', 'strategic'), isFalse);
      expect(checkClozeAnswer('', 'strategic'), isFalse);
    });
  });

  group('buildListeningChoices', () {
    test('deduplicates distractors and locates correct answer', () {
      final target = _card(1, 'First sentence', '第一句中文');
      final pool = [
        target,
        _card(2, 'Dup', '第一句中文'),
        _card(3, 'Second', '第二句中文'),
        _card(4, 'Third', '第二句中文'),
        _card(5, 'Fourth', '第三句中文'),
        _card(6, 'Fifth', '第四句中文'),
      ];

      final q = buildListeningChoices(target, pool, seed: 9);
      expect(q, isNotNull);
      expect(q!.options.length, 4);
      expect(q.options.toSet().length, 4);
      expect(q.options[q.correctIndex], '第一句中文');
    });

    test('returns null when fewer than 2 unique backs exist', () {
      final target = _card(1, 'Only', '唯一意思');
      expect(buildListeningChoices(target, [target]), isNull);
      expect(
        buildListeningChoices(target, [target, _card(2, 'Empty', '  ')]),
        isNull,
      );
    });
  });
}
