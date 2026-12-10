import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

export 'package:lingox/core/models/models.dart'
    show WritingIssue, WritingIssueCategory, WritingQa;

class WritingCorrectionResult {
  final String corrected;
  final String comment;
  final List<WritingIssue> issues;

  const WritingCorrectionResult({
    required this.corrected,
    required this.comment,
    required this.issues,
  });
}

enum DiffKind { same, removed, added }

class DiffSegment {
  final DiffKind kind;
  final String text;

  const DiffSegment({required this.kind, required this.text});
}

class AnnotatedSegment {
  final String text;
  final int? issueIndex;

  const AnnotatedSegment({required this.text, this.issueIndex});
}

class TranslationTextStats {
  final int words;
  final int characters;
  final int sentences;

  const TranslationTextStats({
    required this.words,
    required this.characters,
    required this.sentences,
  });
}

const _typingCategories = {
  WritingIssueCategory.vocabulary,
  WritingIssueCategory.preposition,
  WritingIssueCategory.tense,
  WritingIssueCategory.spelling,
};

/// Ensures every issue has a structured Q&A item ready for Anki export.
WritingQa ensureIssueQa(WritingIssue issue) {
  final existing = issue.qa;
  if (existing != null &&
      existing.question.trim().isNotEmpty &&
      existing.answer.trim().isNotEmpty) {
    final typing = existing.typingAnswer?.trim();
    final validTyping = typing != null &&
            typing.isNotEmpty &&
            typing.length <= 24 &&
            _typingCategories.contains(issue.category)
        ? typing
        : null;
    return WritingQa(
      question: existing.question.trim(),
      answer: existing.answer.trim(),
      typingAnswer: validTyping,
    );
  }

  final orig = issue.original.trim();
  final sug = issue.suggestion.trim();
  final exp = issue.explanation.trim();
  final question = orig.isNotEmpty
      ? '如何将「$orig」修改为更地道的表达？'
      : '这道翻译题的推荐表达是什么？';
  final answerParts = [
    if (sug.isNotEmpty) sug,
    if (exp.isNotEmpty) exp,
  ];
  final answer = answerParts.isNotEmpty ? answerParts.join(' — ') : '参考批改建议';
  final typing = sug.isNotEmpty &&
          sug.length <= 24 &&
          _typingCategories.contains(issue.category)
      ? sug
      : null;

  return WritingQa(
    question: question,
    answer: answer,
    typingAnswer: typing,
  );
}

/// Saves one correction issue as a card (front/back from [ensureIssueQa]
/// through the shared [addWordCard] saver). Returns false when a card with
/// the same front already existed. Shared by AI对话 and 翻译练习.
Future<bool> addIssueCard(
  LingoRepository repo,
  WritingIssue issue, {
  required String source,
  required String sourceLabel,
  required List<String> tags,
  required String originTitle,
  required String originContext,
}) async {
  final qa = ensureIssueQa(issue);
  final draft = WordCardDraft(
    front: qa.question,
    back: qa.answer,
    source: source,
    sourceLabel: sourceLabel,
    category: issue.category,
    typingAnswer: qa.typingAnswer,
    kind: inferCardKindFrom(
      source: source,
      category: issue.category,
      front: qa.question,
    ),
    tags: tags,
    originalText: issue.original,
    suggestionText: issue.suggestion,
    originApp: 'LingoX',
    originTitle: originTitle,
    originContext: originContext,
  );
  return await addWordCard(repo, draft) == WordCardAddResult.added;
}

TranslationTextStats computeTextStats(String body) {
  final trimmed = body.trim();
  final characters = body.replaceAll(RegExp(r'\s+'), '').length;
  final words = trimmed.isEmpty
      ? 0
      : trimmed
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .length;
  final sentences = body
      .split(RegExp(r'[.!?。！？\n]+'))
      .where((s) => s.trim().isNotEmpty)
      .length;
  return TranslationTextStats(
    words: words,
    characters: characters,
    sentences: sentences,
  );
}

List<String> _tokenize(String text) {
  final matches = RegExp(r"[A-Za-z0-9']+|\s+|.").allMatches(text);
  return [for (final m in matches) m.group(0)!];
}

/// Token-level LCS diff modeled after PolyKoto's `diffSegments` utility.
List<DiffSegment> computeWordDiff(String before, String after) {
  if (before == after) {
    return before.isEmpty
        ? const []
        : [DiffSegment(kind: DiffKind.same, text: before)];
  }
  if (before.isEmpty) {
    return [DiffSegment(kind: DiffKind.added, text: after)];
  }
  if (after.isEmpty) {
    return [DiffSegment(kind: DiffKind.removed, text: before)];
  }

  final a = _tokenize(before);
  final b = _tokenize(after);

  if (a.length * b.length > 250000) {
    return [
      DiffSegment(kind: DiffKind.removed, text: before),
      DiffSegment(kind: DiffKind.added, text: after),
    ];
  }

  final m = a.length;
  final n = b.length;
  final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));

  for (var i = m - 1; i >= 0; i--) {
    for (var j = n - 1; j >= 0; j--) {
      if (a[i] == b[j]) {
        dp[i][j] = dp[i + 1][j + 1] + 1;
      } else {
        dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
      }
    }
  }

  final raw = <DiffSegment>[];
  var i = 0;
  var j = 0;
  while (i < m && j < n) {
    if (a[i] == b[j]) {
      raw.add(DiffSegment(kind: DiffKind.same, text: a[i]));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      raw.add(DiffSegment(kind: DiffKind.removed, text: a[i]));
      i++;
    } else {
      raw.add(DiffSegment(kind: DiffKind.added, text: b[j]));
      j++;
    }
  }
  while (i < m) {
    raw.add(DiffSegment(kind: DiffKind.removed, text: a[i++]));
  }
  while (j < n) {
    raw.add(DiffSegment(kind: DiffKind.added, text: b[j++]));
  }

  final merged = <DiffSegment>[];
  for (final seg in raw) {
    if (merged.isNotEmpty && merged.last.kind == seg.kind) {
      final last = merged.removeLast();
      merged.add(DiffSegment(kind: seg.kind, text: '${last.text}${seg.text}'));
    } else {
      merged.add(seg);
    }
  }
  return merged;
}

/// Annotates `text` with non-overlapping issue indices matching `CorrectionIssues`.
List<AnnotatedSegment> annotateUserText(String text, List<WritingIssue> issues) {
  if (text.isEmpty) return const [];
  if (issues.isEmpty) return [AnnotatedSegment(text: text)];

  final spans = <({int start, int end, int issueIndex})>[];
  var searchFrom = 0;

  for (var idx = 0; idx < issues.length; idx++) {
    final target = issues[idx].original.trim();
    if (target.isEmpty) continue;

    var found = text.indexOf(target, searchFrom);
    if (found == -1) {
      final fallback = text.indexOf(target);
      if (fallback != -1) {
        final end = fallback + target.length;
        final overlaps = spans.any((s) => !(end <= s.start || fallback >= s.end));
        if (!overlaps) {
          spans.add((start: fallback, end: end, issueIndex: idx));
        }
      }
      continue;
    }

    final end = found + target.length;
    spans.add((start: found, end: end, issueIndex: idx));
    searchFrom = end;
  }

  spans.sort((a, b) => a.start.compareTo(b.start));

  final out = <AnnotatedSegment>[];
  var cursor = 0;
  for (final span in spans) {
    if (span.start > cursor) {
      out.add(AnnotatedSegment(text: text.substring(cursor, span.start)));
    }
    out.add(
      AnnotatedSegment(
        text: text.substring(span.start, span.end),
        issueIndex: span.issueIndex,
      ),
    );
    cursor = span.end;
  }
  if (cursor < text.length) {
    out.add(AnnotatedSegment(text: text.substring(cursor)));
  }
  return out;
}
