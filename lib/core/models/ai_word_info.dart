/// AI-generated word information, persisted per word and cloud-synced
/// (PocketBase entity `word_ai_info`, local collection `word_ai_info`).
///
/// [enrich] is the structured result of the AI完善 request (the same
/// categories as the dictionary detail: phonetic, senses, examples,
/// collocations, synonyms, antonyms, family, confusables, phrases,
/// irregular), kept as a JSON map so the shape can evolve without a schema
/// migration. [mnemonics] are generated separately by the AI助记 action.
/// Everything here is AI-sourced and is labelled as such in the UI.
class AiWordInfo {
  const AiWordInfo({
    required this.word,
    this.enrich = const {},
    this.mnemonics = const [],
    this.mnemonicsManual = false,
    this.updatedAt = '',
  });

  /// Storage/sync key: the word trimmed, lower-cased, spaces collapsed.
  final String word;

  /// Structured AI完善 categories. Empty until AI完善 runs.
  final Map<String, dynamic> enrich;

  /// Memory hooks. AI助记 replaces this list with its single new hook;
  /// manual edits (see [mnemonicsManual]) also write here.
  final List<String> mnemonics;

  /// True when [mnemonics] carries manual edits. Generating a new AI
  /// mnemonic (which overwrites) must confirm with the user first.
  final bool mnemonicsManual;

  /// ISO timestamp of the last save (also the sync version).
  final String updatedAt;

  String get id => word;

  bool get isEmpty => enrich.isEmpty && mnemonics.isEmpty;

  AiWordInfo copyWith({
    Map<String, dynamic>? enrich,
    List<String>? mnemonics,
    bool? mnemonicsManual,
    String? updatedAt,
  }) => AiWordInfo(
    word: word,
    enrich: enrich ?? this.enrich,
    mnemonics: mnemonics ?? this.mnemonics,
    mnemonicsManual: mnemonicsManual ?? this.mnemonicsManual,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': word,
    'word': word,
    'enrich': enrich,
    'mnemonics': mnemonics,
    'mnemonicsManual': mnemonicsManual,
    'updatedAt': updatedAt,
  };

  factory AiWordInfo.fromJson(Map<String, dynamic> m) {
    final rawWord = (m['word'] ?? m['id'] ?? '').toString();
    final rawEnrich = m['enrich'];
    final rawMnemonics = m['mnemonics'];
    return AiWordInfo(
      word: normalizeAiWordKey(rawWord),
      enrich: rawEnrich is Map
          ? Map<String, dynamic>.from(rawEnrich)
          : const {},
      mnemonics: rawMnemonics is List
          ? [
              for (final e in rawMnemonics)
                if (e.toString().trim().isNotEmpty) e.toString().trim(),
            ]
          : const [],
      mnemonicsManual: m['mnemonicsManual'] as bool? ?? false,
      updatedAt: m['updatedAt']?.toString() ?? '',
    );
  }
}

/// The storage/sync key for a word's [AiWordInfo].
String normalizeAiWordKey(String word) =>
    word.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Overlays in-flight streaming AI完善/AI助记 output onto [base] for display
/// only. Keeps [base] untouched when nothing is streaming.
AiWordInfo? mergeStreamingAiWordInfo({
  required String key,
  AiWordInfo? base,
  Map<String, dynamic>? streamingEnrich,
  String? streamingMnemonic,
}) {
  final hasEnrich = streamingEnrich != null && streamingEnrich.isNotEmpty;
  final trimmedMnemonic = streamingMnemonic?.trim() ?? '';
  final hasMnemonic = trimmedMnemonic.isNotEmpty;
  if (!hasEnrich && !hasMnemonic) return base;
  return AiWordInfo(
    word: base?.word ?? key,
    enrich: hasEnrich ? streamingEnrich : (base?.enrich ?? const {}),
    mnemonics: hasMnemonic
        ? [trimmedMnemonic]
        : (base?.mnemonics ?? const []),
    mnemonicsManual: hasMnemonic ? false : (base?.mnemonicsManual ?? false),
    updatedAt: base?.updatedAt ?? '',
  );
}
