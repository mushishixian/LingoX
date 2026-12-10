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
    this.updatedAt = '',
  });

  /// Storage/sync key: the word trimmed, lower-cased, spaces collapsed.
  final String word;

  /// Structured AI完善 categories. Empty until AI完善 runs.
  final Map<String, dynamic> enrich;

  /// AI-generated memory hooks. Empty until AI助记 runs.
  final List<String> mnemonics;

  /// ISO timestamp of the last save (also the sync version).
  final String updatedAt;

  String get id => word;

  bool get isEmpty => enrich.isEmpty && mnemonics.isEmpty;

  AiWordInfo copyWith({
    Map<String, dynamic>? enrich,
    List<String>? mnemonics,
    String? updatedAt,
  }) => AiWordInfo(
    word: word,
    enrich: enrich ?? this.enrich,
    mnemonics: mnemonics ?? this.mnemonics,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': word,
    'word': word,
    'enrich': enrich,
    'mnemonics': mnemonics,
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
      updatedAt: m['updatedAt']?.toString() ?? '',
    );
  }
}

/// The storage/sync key for a word's [AiWordInfo].
String normalizeAiWordKey(String word) =>
    word.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
