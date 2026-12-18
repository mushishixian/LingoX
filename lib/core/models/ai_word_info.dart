/// AI-generated word information, aggregated for display from three
/// separately stored and separately synced AI data kinds:
///
/// * AI完善 (`enrich`): the structured dictionary-detail categories;
/// * AI助记 (`mnemonics` / `mnemonicsManual`): the memory hook;
/// * AI补充 (`supplements`): free-form explanations joined from the sheet.
///
/// Each kind lives in its own local collection and cloud-sync entity
/// (`word_ai_enrich`, `word_ai_mnemonic`, `word_ai_supplement`), so saving
/// one kind never overwrites another. Within a kind, the newest save replaces
/// the old data. This class is the read-only aggregate used by the UI and the
/// legacy JSON bridge; repository writes go through the per-kind methods.
class AiWordInfo {
  const AiWordInfo({
    required this.word,
    this.enrich = const {},
    this.mnemonics = const [],
    this.mnemonicsManual = false,
    this.supplements = const [],
    this.updatedAt = '',
    this.enrichAttemptedAt = '',
    this.mnemonicAttemptedAt = '',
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

  /// Free-form AI补充 explanations joined onto this word. New supplements
  /// replace the old entry; normally this holds at most one item.
  final List<String> supplements;

  /// ISO timestamp of the latest save (also the sync version).
  final String updatedAt;

  /// ISO timestamp of the last automatic AI完善 attempt (success or failure),
  /// used for the auto-generation cooldown.
  final String enrichAttemptedAt;

  /// ISO timestamp of the last automatic AI助记 attempt (success or failure).
  final String mnemonicAttemptedAt;

  String get id => word;

  bool get isEmpty =>
      enrich.isEmpty && mnemonics.isEmpty && supplements.isEmpty;

  bool _within(String iso, Duration d) {
    if (iso.isEmpty) return false;
    final t = DateTime.tryParse(iso)?.toUtc();
    if (t == null) return false;
    return DateTime.now().toUtc().difference(t) < d;
  }

  bool enrichAttemptedWithin(Duration d) => _within(enrichAttemptedAt, d);
  bool mnemonicAttemptedWithin(Duration d) => _within(mnemonicAttemptedAt, d);

  /// True when either automatic kind was attempted within [d].
  bool attemptedWithin(Duration d) =>
      enrichAttemptedWithin(d) || mnemonicAttemptedWithin(d);

  AiWordInfo copyWith({
    Map<String, dynamic>? enrich,
    List<String>? mnemonics,
    bool? mnemonicsManual,
    List<String>? supplements,
    String? updatedAt,
    String? enrichAttemptedAt,
    String? mnemonicAttemptedAt,
  }) => AiWordInfo(
    word: word,
    enrich: enrich ?? this.enrich,
    mnemonics: mnemonics ?? this.mnemonics,
    mnemonicsManual: mnemonicsManual ?? this.mnemonicsManual,
    supplements: supplements ?? this.supplements,
    updatedAt: updatedAt ?? this.updatedAt,
    enrichAttemptedAt: enrichAttemptedAt ?? this.enrichAttemptedAt,
    mnemonicAttemptedAt: mnemonicAttemptedAt ?? this.mnemonicAttemptedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': word,
    'word': word,
    'enrich': enrich,
    'mnemonics': mnemonics,
    'mnemonicsManual': mnemonicsManual,
    'supplements': supplements,
    'updatedAt': updatedAt,
    if (enrichAttemptedAt.isNotEmpty) 'enrichAttemptedAt': enrichAttemptedAt,
    if (mnemonicAttemptedAt.isNotEmpty)
      'mnemonicAttemptedAt': mnemonicAttemptedAt,
  };

  /// Payload of the separate AI完善 record/entity.
  Map<String, dynamic> toEnrichJson() => {
    'id': word,
    'word': word,
    'enrich': enrich,
    'updatedAt': updatedAt,
    if (enrichAttemptedAt.isNotEmpty) 'attemptedAt': enrichAttemptedAt,
  };

  /// Payload of the separate AI助记 record/entity.
  Map<String, dynamic> toMnemonicJson() => {
    'id': word,
    'word': word,
    'mnemonics': mnemonics,
    'mnemonicsManual': mnemonicsManual,
    'updatedAt': updatedAt,
    if (mnemonicAttemptedAt.isNotEmpty) 'attemptedAt': mnemonicAttemptedAt,
  };

  /// Payload of the separate AI补充 record/entity.
  Map<String, dynamic> toSupplementJson() => {
    'id': word,
    'word': word,
    'supplements': supplements,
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
      supplements: m['supplements'] is List
          ? [
              for (final e in m['supplements'] as List)
                if (e.toString().trim().isNotEmpty) e.toString().trim(),
            ]
          : const [],
      updatedAt: m['updatedAt']?.toString() ?? '',
      enrichAttemptedAt:
          (m['enrichAttemptedAt'] ?? m['attemptedAt'])?.toString() ?? '',
      mnemonicAttemptedAt:
          (m['mnemonicAttemptedAt'] ?? m['attemptedAt'])?.toString() ?? '',
    );
  }
}

/// The three separately stored AI data kinds.
enum AiInfoKind {
  enrich,
  mnemonic,
  supplement;

  static AiInfoKind? fromName(String? raw) {
    for (final k in values) {
      if (k.name == raw) return k;
    }
    return null;
  }
}

/// Cooldown between automatic generation attempts for the same word.
const Duration kAiAutoAttemptCooldown = Duration(hours: 24);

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
    mnemonics: hasMnemonic ? [trimmedMnemonic] : (base?.mnemonics ?? const []),
    mnemonicsManual: hasMnemonic ? false : (base?.mnemonicsManual ?? false),
    supplements: base?.supplements ?? const [],
    updatedAt: base?.updatedAt ?? '',
    enrichAttemptedAt: base?.enrichAttemptedAt ?? '',
    mnemonicAttemptedAt: base?.mnemonicAttemptedAt ?? '',
  );
}
