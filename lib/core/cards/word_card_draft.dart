import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/dictionary/word_resources.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';

/// One bilingual example attached to a word card.
class WordCardExample {
  const WordCardExample({required this.en, this.zh = ''});

  final String en;
  final String zh;
}

/// A bilingual example as a Markdown blockquote (`> en` then `> zh`).
/// This is the one example format every word-card builder emits;
/// `markedCardExamples` (card_kind.dart) reads it back.
String wordCardExampleQuote(String en, String zh) {
  final lines = [
    if (en.trim().isNotEmpty) '> ${en.trim()}',
    if (zh.trim().isNotEmpty) '> ${zh.trim()}',
  ];
  return lines.join('\n');
}

/// Everything needed to save one study card, assembled by
/// [buildWordCardDraft] (term cards) or directly (Q&A / sentence cards).
/// This is the single draft type every card creator goes through;
/// [CaptureCardDraft] (capture popup/inbox transport) converts to it.
class WordCardDraft {
  const WordCardDraft({
    required this.front,
    required this.back,
    required this.source,
    required this.sourceLabel,
    this.typingAnswer,
    this.category = WritingIssueCategory.vocabulary,
    this.kind,
    this.tags = const [],
    this.originApp = '',
    this.originTitle = '',
    this.originUrl = '',
    this.originContext = '',
    this.originalText = '',
    this.suggestionText = '',
  });

  /// Markdown (rendered by LxMarkdown).
  final String front;

  /// Markdown (rendered by LxMarkdown).
  final String back;
  final String? typingAnswer;
  final WritingIssueCategory category;

  /// Card kind (see `kCardKinds`); null = inferred when saved.
  final String? kind;
  final List<String> tags;

  /// Saved as `StudyCard.source` / `sourceLabel` (e.g. 'capture' /
  /// '划词翻译', 'maimemo' / '墨墨错词', 'manual' / '练习模块名').
  final String source;
  final String sourceLabel;

  final String originApp;
  final String originTitle;
  final String originUrl;
  final String originContext;
  final String originalText;
  final String suggestionText;

  WordCardDraft copyWith({
    String? sourceLabel,
    String? originApp,
    String? originTitle,
    String? originUrl,
    String? originContext,
  }) => WordCardDraft(
    front: front,
    back: back,
    source: source,
    sourceLabel: sourceLabel ?? this.sourceLabel,
    typingAnswer: typingAnswer,
    category: category,
    kind: kind,
    tags: tags,
    originApp: originApp ?? this.originApp,
    originTitle: originTitle ?? this.originTitle,
    originUrl: originUrl ?? this.originUrl,
    originContext: originContext ?? this.originContext,
    originalText: originalText,
    suggestionText: suggestionText,
  );
}

enum WordCardAddResult { added, exists }

/// The single save path for built cards: duplicate front → [WordCardAddResult.exists].
Future<WordCardAddResult> addWordCard(
  LingoRepository repo,
  WordCardDraft draft,
) async {
  try {
    await repo.addStudyCard(
      source: draft.source,
      sourceLabel: draft.sourceLabel,
      category: draft.category,
      front: draft.front,
      back: draft.back,
      typingAnswer: draft.typingAnswer,
      originalText: draft.originalText,
      suggestionText: draft.suggestionText,
      tags: draft.tags,
      kind: draft.kind,
      originApp: draft.originApp,
      originTitle: draft.originTitle,
      originUrl: draft.originUrl,
      originContext: draft.originContext,
    );
    return WordCardAddResult.added;
  } on DuplicateStudyCardException {
    return WordCardAddResult.exists;
  }
}

/// Builds a term (word/phrase) card the one way every creator shares.
///
/// Back layout, top to bottom:
/// phonetic (+ inflection note, + countability for nouns) → senses
/// (dictionary bullets preferred, then AI senses, then [fallbackMeaning]
/// unless [preferFallbackMeaning] puts the caller's meaning first) →
/// confusables line (+ the 易混词 group's tip/note, irregular forms and an
/// exact-phrase meaning from the word's practice resources) →
/// [headerBackLines] → examples (context, then AI,
/// then caller [examples], then dictionary examples incl. the phrasal
/// fallback; de-duplicated by English text, at most [maxExamples]) →
/// mnemonics → note → [extraBackLines].
///
/// [frontQuestion] appends a quiz prompt under the bare term (practice
/// modules); [meaningFirst] puts [fallbackMeaning] ahead of the senses
/// (Chinese-term capture cards, where the English translation leads).
WordCardDraft buildWordCardDraft({
  required String front,
  DictLookup? dict,
  CaptureTranslation? ai,
  String? fallbackMeaning,
  bool preferFallbackMeaning = false,
  bool meaningFirst = false,
  bool includePhonetic = true,
  WordCardExample? contextExample,
  List<WordCardExample> examples = const [],
  List<String> mnemonics = const [],
  String? note,
  List<String> headerBackLines = const [],
  List<String> extraBackLines = const [],
  String? frontQuestion,
  String? typingAnswer,
  String? kind,
  int maxExamples = 2,
  WritingIssueCategory category = WritingIssueCategory.vocabulary,
  List<String> tags = const [],
  required String source,
  required String sourceLabel,
  String originApp = '',
  String originTitle = '',
  String originUrl = '',
  String originContext = '',
  String originalText = '',
  String suggestionText = '',
}) {
  final entry = dict?.entry;
  final extras = entry?.extras;
  final isNoun =
      entry?.senses.any((s) => s.pos == 'n.' || s.pos.startsWith('n.')) ??
      false;
  final countabilityLine = extras == null || !isNoun
      ? null
      : (extras.countability == 'U'
            ? 'n. 不可数 [U]'
            : (extras.countability == 'CU' ? 'n. 可数/不可数 [C/U]' : null));
  final confusablesLine = extras == null || extras.confusables.isEmpty
      ? null
      : '易混淆：${extras.confusables.take(3).map((c) => c.displayHint.isEmpty ? c.word : '${c.word} (${c.displayHint})').join(' · ')}';
  // Practice resources attached to the entry (see WordResourcesIndex).
  final resources = entry?.resources;
  final confusableGroup =
      (resources == null || resources.confusableGroups.isEmpty)
      ? null
      : resources.confusableGroups.first;
  final confusableGroupLine = confusableGroup == null
      ? null
      : confusableGroup.tip.isNotEmpty
      ? '易混辨析（${confusableGroup.title}）：${confusableGroup.tip}'
      : confusableGroup.note.isEmpty
      ? null
      : '易混辨析（${confusableGroup.title}）：${confusableGroup.note.first}';
  final irregular = resources?.irregular;
  final irregularLine =
      irregular == null ||
          (irregular.pastForms.isEmpty && irregular.participleForms.isEmpty)
      ? null
      : '过去式 ${irregular.pastForms.join('/')}；过去分词 ${irregular.participleForms.join('/')}';
  String? phraseLine;
  if (resources != null && entry != null) {
    for (final p in resources.phrases) {
      if (wordResourceKey(p.phrase) == wordResourceKey(entry.word)) {
        final meaning = p.meaningZh.isNotEmpty ? p.meaningZh : p.meaningEn;
        if (meaning.isNotEmpty) phraseLine = '短语义：${p.phrase} = $meaning';
        break;
      }
    }
  }

  final meaning = fallbackMeaning?.trim();
  final meaningBlock = (meaning == null || meaning.isEmpty) ? null : meaning;
  final dictSenses = entry == null ? null : _dictSensesList(entry.senses);
  final aiSenses = ai == null ? null : _aiSensesList(ai.senses);
  final structuredSenses = dictSenses ?? aiSenses;
  final sensesBlock = preferFallbackMeaning
      ? (meaningBlock ?? structuredSenses)
      : (structuredSenses ?? meaningBlock);

  // Examples in priority order, de-duplicated by English text.
  final exampleCandidates = <WordCardExample>[
    if (contextExample != null) contextExample,
    if (ai != null && ai.exampleEn.trim().isNotEmpty)
      WordCardExample(en: ai.exampleEn, zh: ai.exampleZh),
    ...examples,
    if (extras != null) ...[
      for (final ex in extras.examples) WordCardExample(en: ex.en, zh: ex.zh),
      // Phrase entries have no examples of their own; their phrasal
      // example still lands on the card.
      if (extras.examples.isEmpty && extras.phrasalExample.isNotEmpty)
        WordCardExample(en: extras.phrasalExample),
    ],
  ];
  final exampleBlocks = <String>[];
  final seenEn = <String>{};
  for (final ex in exampleCandidates) {
    if (exampleBlocks.length >= maxExamples) break;
    final en = ex.en.trim();
    if (en.isEmpty) continue;
    if (!seenEn.add(en.toLowerCase())) continue;
    exampleBlocks.add(wordCardExampleQuote(en, ex.zh));
  }

  final mnemonicsBlock = mnemonics.isEmpty
      ? null
      : ['助记：', for (final m in mnemonics) if (m.trim().isNotEmpty) '- ${m.trim()}']
            .join('\n');
  final noteText = (note ?? ai?.note ?? '').trim();

  final headerBlock = headerBackLines.isEmpty
      ? null
      : headerBackLines.join('\n');
  final extraBlock = extraBackLines.isEmpty
      ? null
      : extraBackLines.join('\n');

  final back = _joinBlocks([
    if (includePhonetic) _phoneticLine(entry?.phonetic ?? ai?.phonetic ?? ''),
    dict?.inflectionNote,
    countabilityLine,
    if (meaningFirst) meaningBlock,
    // In the meaning-first (Chinese term) layout the fallback meaning
    // already went in above; only the structured senses follow it.
    meaningFirst ? structuredSenses : sensesBlock,
    confusablesLine,
    confusableGroupLine,
    irregularLine,
    phraseLine,
    headerBlock,
    ...exampleBlocks,
    mnemonicsBlock,
    noteText.isEmpty ? null : noteText,
    extraBlock,
  ]);

  return WordCardDraft(
    front: frontQuestion == null || frontQuestion.trim().isEmpty
        ? front
        : '$front\n\n${frontQuestion.trim()}',
    back: back,
    source: source,
    sourceLabel: sourceLabel,
    typingAnswer: typingAnswer,
    category: category,
    kind: kind ?? textCardKind(front),
    tags: tags,
    originApp: originApp,
    originTitle: originTitle,
    originUrl: originUrl,
    originContext: originContext,
    originalText: originalText,
    suggestionText: suggestionText,
  );
}

String _joinBlocks(List<String?> blocks) =>
    blocks.where((b) => b != null && b.trim().isNotEmpty).join('\n\n');

String? _phoneticLine(String raw) {
  final p = raw.trim();
  if (p.isEmpty) return null;
  return p.startsWith('/') ? p : '/$p/';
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

/// Bullet list of AI senses, e.g. `- *v.* 起飞`.
String? _aiSensesList(List<CaptureSense> senses) {
  final lines = <String>[];
  for (final s in senses) {
    final meaning = s.meaning.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
    if (meaning.isEmpty) continue;
    final pos = s.pos.trim();
    lines.add(pos.isEmpty ? '- $meaning' : '- *$pos* $meaning');
  }
  return lines.isEmpty ? null : lines.join('\n');
}
