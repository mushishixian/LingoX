import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';

/// A 划词翻译 result turned into a study card, before it is saved. The caller
/// saves it with `source: 'capture'`, `sourceLabel: '划词翻译'` (unless the
/// draft carries its own, as query-popup cards do). Front/back assembly is
/// the shared `buildWordCardDraft` template; this type is the popup/inbox
/// transport shape and converts to [WordCardDraft] at save time.
class CaptureCardDraft {
  const CaptureCardDraft({
    required this.front,
    required this.back,
    this.typingAnswer,
    required this.category,
    this.kind,
    this.source = 'capture',
    this.originContext = '',
    this.tags = const [],
    this.sourceLabel = '',
    this.originApp = '',
    this.originTitle = '',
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

  /// Card tags; carried so popup-saved cards (AI查询) keep the same tags
  /// the main-engine save path sets.
  final List<String> tags;

  /// Saved source label; '' = the save path derives it from [source].
  final String sourceLabel;

  /// Origin app/title when the creator knows them (AI查询 popup);
  /// '' = the save path's capture-origin logic applies.
  final String originApp;
  final String originTitle;

  Map<String, dynamic> toJson() => {
    'front': front,
    'back': back,
    'typingAnswer': typingAnswer,
    'category': category.name,
    'kind': kind,
    'source': source,
    'originContext': originContext,
    'tags': tags,
    'sourceLabel': sourceLabel,
    'originApp': originApp,
    'originTitle': originTitle,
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
      tags: (m['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      sourceLabel: m['sourceLabel'] as String? ?? '',
      originApp: m['originApp'] as String? ?? '',
      originTitle: m['originTitle'] as String? ?? '',
    );
  }

  /// The unified draft saved through `addWordCard`.
  WordCardDraft toWordCardDraft() => WordCardDraft(
    front: front,
    back: back,
    source: source,
    sourceLabel: sourceLabel,
    typingAnswer: typingAnswer,
    category: category,
    kind: kind,
    tags: tags,
    originApp: originApp,
    originTitle: originTitle,
    originContext: originContext,
  );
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

  final zh = t.sourceLang == 'zh';
  final draft = buildWordCardDraft(
    front: t.source,
    ai: t,
    // Without senses the translation is the only meaning we have; for a
    // Chinese term it leads the back, ahead of the English senses.
    fallbackMeaning: translation,
    meaningFirst: zh,
    includePhonetic: !zh,
    typingAnswer: zh && translation.isNotEmpty && translation.length <= 40
        ? translation
        : null,
    kind: textCardKind(t.source),
    source: 'capture',
    sourceLabel: '划词翻译',
  );
  return CaptureCardDraft(
    front: draft.front,
    back: draft.back,
    typingAnswer: draft.typingAnswer,
    category: draft.category,
    kind: draft.kind,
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
  final draft = buildWordCardDraft(
    front: d.entry.word,
    dict: d,
    ai: ai,
    kind: textCardKind(d.entry.word),
    source: 'capture',
    sourceLabel: '划词翻译',
  );
  return CaptureCardDraft(
    front: draft.front,
    back: draft.back,
    typingAnswer: draft.typingAnswer,
    category: draft.category,
    kind: draft.kind,
    source: draft.source,
    sourceLabel: draft.sourceLabel,
  );
}

