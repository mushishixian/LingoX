import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';

/// A 划词翻译 result turned into a study card, before it is saved. The caller
/// saves it with `source: 'capture'`, `sourceLabel: '划词翻译'`.
class CaptureCardDraft {
  const CaptureCardDraft({
    required this.front,
    required this.back,
    this.typingAnswer,
    required this.category,
    this.kind,
    this.source = 'capture',
    this.originContext = '',
  });

  /// Markdown (rendered by LxMarkdown).
  final String front;

  /// Markdown (rendered by LxMarkdown).
  final String back;
  final String? typingAnswer;
  final WritingIssueCategory category;

  /// Card kind (see `kCardKinds`); null = inferred when saved.
  final String? kind;

  /// Saved as `source`: 'capture' (划词翻译) or 'query' (AI查询 popup).
  final String source;

  /// The text the card came from (the AI query), when known.
  final String originContext;

  Map<String, dynamic> toJson() => {
    'front': front,
    'back': back,
    'typingAnswer': typingAnswer,
    'category': category.name,
    'kind': kind,
    'source': source,
    'originContext': originContext,
  };

  factory CaptureCardDraft.fromJson(Map<String, dynamic> m) {
    final typing = m['typingAnswer'] as String?;
    return CaptureCardDraft(
      front: m['front'] as String? ?? '',
      back: m['back'] as String? ?? '',
      typingAnswer: (typing == null || typing.isEmpty) ? null : typing,
      category: WritingIssueCategory.fromString(m['category'] as String?),
      kind: m['kind'] is String && kCardKinds.contains(m['kind'])
          ? m['kind'] as String
          : null,
      source: m['source'] as String? ?? 'capture',
      originContext: m['originContext'] as String? ?? '',
    );
  }
}

/// Display name of a source app from its exe name (without .exe). Unknown
/// names are shown as they are.
String captureOriginAppLabel(String exe) {
  const names = {
    'msedge': 'Microsoft Edge',
    'chrome': 'Google Chrome',
    'firefox': 'Firefox',
    'WeChat': '微信',
    'Weixin': '微信',
    'QQ': 'QQ',
    'WINWORD': 'Microsoft Word',
    'POWERPNT': 'Microsoft PowerPoint',
    'AcroRd32': 'Adobe Acrobat',
    'Code': 'VS Code',
    'Notepad': '记事本',
  };
  return names[exe] ?? exe;
}

/// Builds the card for a translation result.
///
/// - Term from English: front is the word; back is phonetic, senses, example,
///   note; vocabulary card.
/// - Term from Chinese: front is the Chinese term; back is the English
///   translation, senses, example, note; the translation is the typing answer
///   when it is short; vocabulary card.
/// - Sentence or paragraph: front is the source, back the translation; other.
CaptureCardDraft captureCardDraft(CaptureTranslation t) {
  final translation = t.translation.trim();
  if (!t.isTerm) {
    return CaptureCardDraft(
      front: t.source,
      back: translation,
      category: WritingIssueCategory.other,
      kind: 'sentence',
    );
  }

  final senses = _sensesList(t.senses);
  final example = _exampleQuote(t);
  final note = t.note.trim().isEmpty ? null : t.note.trim();

  if (t.sourceLang == 'zh') {
    final typing = translation.isNotEmpty && translation.length <= 40
        ? translation
        : null;
    return CaptureCardDraft(
      front: t.source,
      back: _joinBlocks([translation, senses, example, note]),
      typingAnswer: typing,
      category: WritingIssueCategory.vocabulary,
      kind: textCardKind(t.source),
    );
  }

  final phonetic = _phoneticLine(t.phonetic);
  return CaptureCardDraft(
    front: t.source,
    back: _joinBlocks([
      phonetic,
      // Without senses the translation is the only meaning we have.
      senses ?? (translation.isEmpty ? null : translation),
      example,
      note,
    ]),
    category: WritingIssueCategory.vocabulary,
    kind: textCardKind(t.source),
  );
}

/// Builds the card for a dictionary hit: front is the word; back is phonetic,
/// senses (one bullet per sense), then examples (max 2, AI 详解 example first
/// when [ai] is given, then dictionary examples) and note. An entry with no
/// dictionary examples falls back to its phrasal example, so phrase entries
/// (which have no [DictExample]s) still carry a marked example on the card.
/// Vocabulary card, no typing answer.
CaptureCardDraft captureCardDraftFromDict(
  DictLookup d, {
  CaptureTranslation? ai,
}) {
  final entry = d.entry;
  final extras = entry.extras;
  final isNoun = entry.senses.any(
    (s) => s.pos == 'n.' || s.pos.startsWith('n.'),
  );
  final countabilityLine = extras == null || !isNoun
      ? null
      : (extras.countability == 'U'
            ? 'n. 不可数 [U]'
            : (extras.countability == 'CU' ? 'n. 可数/不可数 [C/U]' : null));
  final confusablesLine = extras == null || extras.confusables.isEmpty
      ? null
      : '易混淆：${extras.confusables.take(3).map((c) => c.displayHint.isEmpty ? c.word : '${c.word} (${c.displayHint})').join(' · ')}';
  final aiExample = ai == null ? null : _exampleQuote(ai);
  final exampleBlocks = <String>[];
  final seenEn = <String>{};
  if (aiExample != null) {
    exampleBlocks.add(aiExample);
    final aiEn = ai?.exampleEn.trim().toLowerCase() ?? '';
    if (aiEn.isNotEmpty) seenEn.add(aiEn);
  }
  // Phrase entries have no examples of their own; their phrasal example
  // (shown in the popup when there are none) is written into the card too.
  final dictExamples = <DictExample>[
    ...(extras?.examples ?? const <DictExample>[]),
    if ((extras?.examples.isEmpty ?? true) &&
        (extras?.phrasalExample.isNotEmpty ?? false))
      DictExample(en: extras!.phrasalExample, zh: ''),
  ];
  for (final ex in dictExamples) {
    if (exampleBlocks.length >= 2) break;
    final en = ex.en.trim();
    if (en.isEmpty) continue;
    final key = en.toLowerCase();
    if (!seenEn.add(key)) continue;
    exampleBlocks.add(
      ex.zh.trim().isEmpty ? '> ${ex.en}' : '> ${ex.en}\n> ${ex.zh}',
    );
  }
  final note = ai == null || ai.note.trim().isEmpty ? null : ai.note.trim();
  return CaptureCardDraft(
    front: entry.word,
    back: _joinBlocks([
      _phoneticLine(entry.phonetic),
      countabilityLine,
      _dictSensesList(entry.senses),
      confusablesLine,
      ...exampleBlocks,
      note,
    ]),
    category: WritingIssueCategory.vocabulary,
    kind: textCardKind(entry.word),
  );
}

/// Bullet list of dictionary senses, e.g. `- *vt.* 放弃, 抛弃`.
String? _dictSensesList(List<DictSense> senses) {
  final lines = <String>[];
  for (final s in senses) {
    final meaning = s.meaning.trim();
    if (meaning.isEmpty) continue;
    final pos = s.pos.trim();
    lines.add(pos.isEmpty ? '- $meaning' : '- *$pos* $meaning');
  }
  return lines.isEmpty ? null : lines.join('\n');
}

String _joinBlocks(List<String?> blocks) =>
    blocks.where((b) => b != null && b.trim().isNotEmpty).join('\n\n');

String? _phoneticLine(String raw) {
  final p = raw.trim();
  if (p.isEmpty) return null;
  return p.startsWith('/') ? p : '/$p/';
}

/// Bullet list of senses, e.g. `- *v.* 起飞`. Null when there are none.
String? _sensesList(List<CaptureSense> senses) {
  final lines = <String>[];
  for (final s in senses) {
    final meaning = s.meaning.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
    if (meaning.isEmpty) continue;
    final pos = s.pos.trim();
    lines.add(pos.isEmpty ? '- $meaning' : '- *$pos* $meaning');
  }
  return lines.isEmpty ? null : lines.join('\n');
}

/// `> example` and `> 译文` on consecutive lines. Null when there is no example.
String? _exampleQuote(CaptureTranslation t) {
  final en = t.exampleEn.trim();
  final zh = t.exampleZh.trim();
  final lines = [if (en.isNotEmpty) '> $en', if (zh.isNotEmpty) '> $zh'];
  return lines.isEmpty ? null : lines.join('\n');
}
