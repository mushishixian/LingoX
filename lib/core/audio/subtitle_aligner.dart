import 'dart:math' as math;

/// A single recognized word with start/end timestamps in seconds.
class TimedWord {
  const TimedWord({
    required this.word,
    required this.startSec,
    required this.endSec,
  });

  final String word;
  final double startSec;
  final double endSec;
}

/// Matched audio interval for a target subtitle inside a longer clip.
class AlignedSpan {
  const AlignedSpan({
    required this.startSec,
    required this.endSec,
    required this.matchedWords,
    required this.totalTargetWords,
  });

  final double startSec;
  final double endSec;
  final int matchedWords;
  final int totalTargetWords;
}

String normalizeAlignWord(String raw) =>
    raw.toLowerCase().replaceAll(RegExp(r"[^a-z0-9']"), '');

/// Merges SentencePiece/BPE subword [tokens] with their [timestamps] into
/// normalized whole words with `[startSec, endSec]` spans.
List<TimedWord> mergeBpeTokens(
  List<String> tokens,
  List<double> timestamps,
  double durationSec,
) {
  final count = math.min(tokens.length, timestamps.length);
  if (count == 0) return const [];

  final words = <TimedWord>[];
  final buf = StringBuffer();
  var wordStart = 0.0;

  void flush(double endSec) {
    final norm = normalizeAlignWord(buf.toString());
    buf.clear();
    if (norm.isEmpty) return;
    final safeStart = wordStart.clamp(0.0, durationSec).toDouble();
    final safeEnd = endSec
        .clamp(math.min(durationSec, safeStart + 0.08), durationSec)
        .toDouble();
    words.add(TimedWord(word: norm, startSec: safeStart, endSec: safeEnd));
  }

  for (var i = 0; i < count; i++) {
    final tok = tokens[i];
    final t = timestamps[i];
    if (tok.isEmpty) continue;
    final startsNew = tok.startsWith(' ') || tok.startsWith('\u2581');
    if (startsNew && buf.isNotEmpty) {
      final capEnd = math.min(t, wordStart + 0.65);
      flush(capEnd);
    }
    if (buf.isEmpty) {
      wordStart = t;
    }
    buf.write(tok.replaceAll('\u2581', ' ').trim());
  }

  if (buf.isNotEmpty) {
    flush(math.min(durationSec, wordStart + 0.45));
  }
  return words;
}

/// Uses Smith-Waterman local alignment to locate [subtitle] inside [asrWords],
/// returning the trimmed `[startSec, endSec]` interval or null on low match.
AlignedSpan? alignSubtitleToWords(
  String subtitle,
  List<TimedWord> asrWords,
  double durationSec,
) {
  if (asrWords.isEmpty || durationSec <= 0) return null;
  final targetWords = <String>[
    for (final w in subtitle.split(RegExp(r'\s+')))
      if (normalizeAlignWord(w).isNotEmpty) normalizeAlignWord(w),
  ];
  if (targetWords.isEmpty) return null;

  final m = targetWords.length;
  final n = asrWords.length;
  final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
  // 1 = diag, 2 = up (skip target), 3 = left (skip asr)
  final dir = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));

  var bestScore = 0;
  var bestI = 0;
  var bestJ = 0;

  for (var i = 1; i <= m; i++) {
    for (var j = 1; j <= n; j++) {
      final matchScore = _wordScore(targetWords[i - 1], asrWords[j - 1].word);
      final diag = dp[i - 1][j - 1] + matchScore;
      final up = dp[i - 1][j] - 1;
      final left = dp[i][j - 1] - 1;
      var best = 0;
      var move = 0;
      if (diag > best) {
        best = diag;
        move = 1;
      }
      if (up > best) {
        best = up;
        move = 2;
      }
      if (left > best) {
        best = left;
        move = 3;
      }
      dp[i][j] = best;
      dir[i][j] = move;
      if (best > bestScore) {
        bestScore = best;
        bestI = i;
        bestJ = j;
      }
    }
  }

  if (bestScore <= 0 || bestJ == 0) return null;

  var i = bestI;
  var j = bestJ;
  var startJ = bestJ - 1;
  final endJ = bestJ - 1;
  var matched = 0;

  while (i > 0 && j > 0 && dp[i][j] > 0) {
    final move = dir[i][j];
    if (move == 1) {
      if (_wordScore(targetWords[i - 1], asrWords[j - 1].word) > 0) {
        matched++;
      }
      startJ = j - 1;
      i--;
      j--;
    } else if (move == 2) {
      i--;
    } else if (move == 3) {
      j--;
    } else {
      break;
    }
  }

  final minMatched = math.max(1, (m * 0.4).ceil());
  if (matched < minMatched) return null;

  final startSec = math.max(0.0, asrWords[startJ].startSec - 0.12);
  final endSec = math.min(durationSec, asrWords[endJ].endSec + 0.18);
  if (endSec <= startSec) return null;

  return AlignedSpan(
    startSec: startSec,
    endSec: endSec,
    matchedWords: matched,
    totalTargetWords: m,
  );
}

int _wordScore(String a, String b) {
  if (a == b) return 3;
  if (a.length >= 4 && b.length >= 4) {
    if (a.startsWith(b) || b.startsWith(a)) return 2;
    if (_levenshteinAtMostOne(a, b)) return 2;
  }
  return -1;
}

bool _levenshteinAtMostOne(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0;
  var j = 0;
  var diffs = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      i++;
      j++;
    } else {
      diffs++;
      if (diffs > 1) return false;
      if (a.length > b.length) {
        i++;
      } else if (b.length > a.length) {
        j++;
      } else {
        i++;
        j++;
      }
    }
  }
  if (i < a.length || j < b.length) diffs++;
  return diffs <= 1;
}
