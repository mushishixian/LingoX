import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/audio/subtitle_aligner.dart';

void main() {
  test('mergeBpeTokens merges subwords into whole normalized words', () {
    final words = mergeBpeTokens(
      ['▁we', '▁have', '▁opt', 'ed', '▁to', '▁wait'],
      [1.0, 1.2, 1.5, 1.7, 2.0, 2.2],
      3.0,
    );
    expect(words.map((w) => w.word).toList(), ['we', 'have', 'opted', 'to', 'wait']);
    expect(words[2].startSec, closeTo(1.5, 0.01));
    expect(words[2].endSec, closeTo(2.0, 0.01));
  });

  test('alignSubtitleToWords locates target sentence with surrounding bleed and typo', () {
    final asr = <TimedWord>[
      const TimedWord(word: 'previous', startSec: 0.1, endSec: 0.4),
      const TimedWord(word: 'sentence', startSec: 0.4, endSec: 0.8),
      const TimedWord(word: 'we', startSec: 1.1, endSec: 1.3),
      const TimedWord(word: 'have', startSec: 1.3, endSec: 1.5),
      const TimedWord(word: 'optd', startSec: 1.5, endSec: 1.9), // 1-char ASR typo
      const TimedWord(word: 'to', startSec: 1.9, endSec: 2.1),
      const TimedWord(word: 'wait', startSec: 2.1, endSec: 2.5),
      const TimedWord(word: 'next', startSec: 2.9, endSec: 3.2),
      const TimedWord(word: 'topic', startSec: 3.2, endSec: 3.6),
    ];

    final span = alignSubtitleToWords('We have opted to wait.', asr, 4.0);
    expect(span, isNotNull);
    expect(span!.matchedWords, 5);
    expect(span.startSec, closeTo(1.1 - 0.12, 0.01));
    expect(span.endSec, closeTo(2.5 + 0.18, 0.01));
  });

  test('alignSubtitleToWords returns null on unrelated transcript', () {
    final asr = <TimedWord>[
      const TimedWord(word: 'completely', startSec: 0.2, endSec: 0.6),
      const TimedWord(word: 'different', startSec: 0.6, endSec: 1.0),
      const TimedWord(word: 'audio', startSec: 1.0, endSec: 1.4),
    ];

    final span = alignSubtitleToWords('We have opted to wait.', asr, 2.0);
    expect(span, isNull);
  });
}
