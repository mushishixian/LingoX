enum ReviewRating { known, fuzzy, forgot }

enum WritingIssueCategory {
  grammar('语法'),
  preposition('介词'),
  tense('时态'),
  vocabulary('词汇'),
  spelling('拼写'),
  style('风格'),
  other('其他');

  final String labelZh;
  const WritingIssueCategory(this.labelZh);

  static WritingIssueCategory fromString(String? raw) {
    final lower = raw?.trim().toLowerCase() ?? '';
    return switch (lower) {
      'grammar' => WritingIssueCategory.grammar,
      'preposition' || 'particle' => WritingIssueCategory.preposition,
      'tense' || 'conjugation' => WritingIssueCategory.tense,
      'vocabulary' || 'word' => WritingIssueCategory.vocabulary,
      'spelling' => WritingIssueCategory.spelling,
      'style' => WritingIssueCategory.style,
      _ => WritingIssueCategory.other,
    };
  }
}

class WritingQa {
  final String question;
  final String answer;
  final String? typingAnswer;

  const WritingQa({
    required this.question,
    required this.answer,
    this.typingAnswer,
  });

  Map<String, dynamic> toJson() => {
    'question': question,
    'answer': answer,
    'typingAnswer': typingAnswer,
  };

  factory WritingQa.fromJson(Map<String, dynamic> m) => WritingQa(
    question: m['question'] as String? ?? '',
    answer: m['answer'] as String? ?? '',
    typingAnswer: m['typingAnswer'] as String?,
  );
}

enum WritingIssueKind {
  correction,
  improvement;

  String get labelZh => this == correction ? '纠正' : '改进';

  static WritingIssueKind fromString(
    String? raw, {
    WritingIssueCategory? fallbackCategory,
  }) {
    final norm = raw?.trim().toLowerCase() ?? '';
    if (norm == 'improvement' ||
        norm == 'improve' ||
        norm == 'style' ||
        norm == 'upgrade') {
      return WritingIssueKind.improvement;
    }
    if (norm == 'correction' || norm == 'fix' || norm == 'error') {
      return WritingIssueKind.correction;
    }
    return fallbackCategory == WritingIssueCategory.style
        ? WritingIssueKind.improvement
        : WritingIssueKind.correction;
  }
}

class WritingIssue {
  final WritingIssueKind kind;
  final WritingIssueCategory category;
  final String original;
  final String suggestion;
  final String explanation;
  final WritingQa? qa;

  const WritingIssue({
    this.kind = WritingIssueKind.correction,
    required this.category,
    required this.original,
    required this.suggestion,
    required this.explanation,
    this.qa,
  });

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'category': category.name,
    'original': original,
    'suggestion': suggestion,
    'explanation': explanation,
    if (qa != null) 'qa': qa!.toJson(),
  };

  factory WritingIssue.fromJson(Map<String, dynamic> m) {
    final category = WritingIssueCategory.fromString(m['category']?.toString());
    return WritingIssue(
      kind: WritingIssueKind.fromString(
        m['kind']?.toString(),
        fallbackCategory: category,
      ),
      category: category,
      original: m['original'] as String? ?? '',
      suggestion: m['suggestion'] as String? ?? '',
      explanation: m['explanation'] as String? ?? '',
      qa: m['qa'] is Map<String, dynamic>
          ? WritingQa.fromJson(m['qa'] as Map<String, dynamic>)
          : null,
    );
  }
}

class ChatSession {
  final int id;
  final String title;
  final String scenario;
  final String groupName;
  final String systemPrompt;
  final String createdAt;
  final String updatedAt;

  const ChatSession({
    required this.id,
    required this.title,
    required this.scenario,
    this.groupName = '默认分组',
    this.systemPrompt = '',
    required this.createdAt,
    required this.updatedAt,
  });

  ChatSession copyWith({
    String? title,
    String? scenario,
    String? groupName,
    String? systemPrompt,
    String? updatedAt,
  }) => ChatSession(
    id: id,
    title: title ?? this.title,
    scenario: scenario ?? this.scenario,
    groupName: groupName ?? this.groupName,
    systemPrompt: systemPrompt ?? this.systemPrompt,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'scenario': scenario,
    'groupName': groupName,
    'systemPrompt': systemPrompt,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  factory ChatSession.fromJson(Map<String, dynamic> m) => ChatSession(
    id: (m['id'] as num).toInt(),
    title: m['title'] as String,
    scenario: m['scenario'] as String,
    groupName: m['groupName'] as String? ?? '默认分组',
    systemPrompt: m['systemPrompt'] as String? ?? '',
    createdAt: m['createdAt'] as String,
    updatedAt: m['updatedAt'] as String,
  );
}

class ChatMessage {
  final int id;
  final int sessionId;
  final String role;
  final String content;
  final String? feedback;
  final List<WritingIssue> issues;
  final String createdAt;

  const ChatMessage({
    required this.id,
    required this.sessionId,
    required this.role,
    required this.content,
    this.feedback,
    this.issues = const [],
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'role': role,
    'content': content,
    'feedback': feedback,
    'issues': [for (final i in issues) i.toJson()],
    'createdAt': createdAt,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> m) {
    final rawIssues = m['issues'] as List? ?? const [];
    return ChatMessage(
      id: (m['id'] as num).toInt(),
      sessionId: (m['sessionId'] as num).toInt(),
      role: m['role'] as String,
      content: m['content'] as String,
      feedback: m['feedback'] as String?,
      issues: rawIssues
          .whereType<Map<String, dynamic>>()
          .map(WritingIssue.fromJson)
          .toList(),
      createdAt: m['createdAt'] as String,
    );
  }
}

class StudyCard {
  final int id;
  final String source; // 'chat' | 'translation' | 'manual'
  final String sourceLabel;
  final WritingIssueCategory category;
  final String front;
  final String back;
  final String? typingAnswer;
  final String originalText;
  final String suggestionText;
  final List<String> tags;
  final int? ankiNoteId; // Reserved for AnkiConnect returned Note ID
  final String ankiSyncStatus; // 'pending' | 'synced' | 'dirty'
  final String createdAt;
  final String updatedAt;

  const StudyCard({
    required this.id,
    required this.source,
    required this.sourceLabel,
    required this.category,
    required this.front,
    required this.back,
    this.typingAnswer,
    this.originalText = '',
    this.suggestionText = '',
    this.tags = const [],
    this.ankiNoteId,
    this.ankiSyncStatus = 'pending',
    required this.createdAt,
    required this.updatedAt,
  });

  StudyCard copyWith({
    String? source,
    String? sourceLabel,
    WritingIssueCategory? category,
    String? front,
    String? back,
    String? typingAnswer,
    bool clearTypingAnswer = false,
    String? originalText,
    String? suggestionText,
    List<String>? tags,
    int? ankiNoteId,
    bool clearAnkiNoteId = false,
    String? ankiSyncStatus,
    String? updatedAt,
  }) => StudyCard(
    id: id,
    source: source ?? this.source,
    sourceLabel: sourceLabel ?? this.sourceLabel,
    category: category ?? this.category,
    front: front ?? this.front,
    back: back ?? this.back,
    typingAnswer: clearTypingAnswer
        ? null
        : (typingAnswer ?? this.typingAnswer),
    originalText: originalText ?? this.originalText,
    suggestionText: suggestionText ?? this.suggestionText,
    tags: tags ?? this.tags,
    ankiNoteId: clearAnkiNoteId ? null : (ankiNoteId ?? this.ankiNoteId),
    ankiSyncStatus: ankiSyncStatus ?? this.ankiSyncStatus,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'source': source,
    'sourceLabel': sourceLabel,
    'category': category.name,
    'front': front,
    'back': back,
    'typingAnswer': typingAnswer,
    'originalText': originalText,
    'suggestionText': suggestionText,
    'tags': tags,
    'ankiNoteId': ankiNoteId,
    'ankiSyncStatus': ankiSyncStatus,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  factory StudyCard.fromJson(Map<String, dynamic> m) => StudyCard(
    id: (m['id'] as num).toInt(),
    source: m['source'] as String? ?? 'manual',
    sourceLabel: m['sourceLabel'] as String? ?? '',
    category: WritingIssueCategory.fromString(m['category']?.toString()),
    front: m['front'] as String? ?? '',
    back: m['back'] as String? ?? '',
    typingAnswer: m['typingAnswer'] as String?,
    originalText: m['originalText'] as String? ?? '',
    suggestionText: m['suggestionText'] as String? ?? '',
    tags: (m['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
    ankiNoteId: (m['ankiNoteId'] as num?)?.toInt(),
    ankiSyncStatus: m['ankiSyncStatus'] as String? ?? 'pending',
    createdAt: m['createdAt'] as String? ?? '',
    updatedAt: m['updatedAt'] as String? ?? '',
  );
}

class TranslationRecord {
  final int id;
  final String direction;
  final String sourceText;
  final String userTranslation;
  final String referenceTranslation;
  final String correctedText;
  final String feedback;
  final List<WritingIssue> issues;
  final bool isFavorite;
  final String createdAt;

  const TranslationRecord({
    required this.id,
    required this.direction,
    required this.sourceText,
    required this.userTranslation,
    required this.referenceTranslation,
    this.correctedText = '',
    required this.feedback,
    this.issues = const [],
    required this.isFavorite,
    required this.createdAt,
  });

  TranslationRecord copyWith({bool? isFavorite}) => TranslationRecord(
    id: id,
    direction: direction,
    sourceText: sourceText,
    userTranslation: userTranslation,
    referenceTranslation: referenceTranslation,
    correctedText: correctedText,
    feedback: feedback,
    issues: issues,
    isFavorite: isFavorite ?? this.isFavorite,
    createdAt: createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'direction': direction,
    'sourceText': sourceText,
    'userTranslation': userTranslation,
    'referenceTranslation': referenceTranslation,
    'correctedText': correctedText,
    'feedback': feedback,
    'issues': [for (final i in issues) i.toJson()],
    'isFavorite': isFavorite,
    'createdAt': createdAt,
  };

  factory TranslationRecord.fromJson(Map<String, dynamic> m) {
    final rawIssues = m['issues'] as List? ?? const [];
    return TranslationRecord(
      id: (m['id'] as num).toInt(),
      direction: m['direction'] as String,
      sourceText: m['sourceText'] as String,
      userTranslation: m['userTranslation'] as String,
      referenceTranslation: m['referenceTranslation'] as String,
      correctedText: m['correctedText'] as String? ?? '',
      feedback: m['feedback'] as String,
      issues: rawIssues
          .whereType<Map<String, dynamic>>()
          .map(WritingIssue.fromJson)
          .toList(),
      isFavorite: m['isFavorite'] == true,
      createdAt: m['createdAt'] as String,
    );
  }
}

class VocabWord {
  final int id;
  final String word;
  final String phonetic;
  final String partOfSpeech;
  final String meaningZh;
  final String exampleEn;
  final String exampleZh;
  final int familiarity;
  final double easeFactor;
  final double intervalDays;
  final int repetitions;
  final int lapseCount;
  final String nextReviewAt;
  final String? lastReviewedAt;

  const VocabWord({
    required this.id,
    required this.word,
    required this.phonetic,
    required this.partOfSpeech,
    required this.meaningZh,
    required this.exampleEn,
    required this.exampleZh,
    required this.familiarity,
    required this.easeFactor,
    required this.intervalDays,
    required this.repetitions,
    required this.lapseCount,
    required this.nextReviewAt,
    this.lastReviewedAt,
  });

  VocabWord copyWith({
    int? familiarity,
    double? easeFactor,
    double? intervalDays,
    int? repetitions,
    int? lapseCount,
    String? nextReviewAt,
    String? lastReviewedAt,
  }) => VocabWord(
    id: id,
    word: word,
    phonetic: phonetic,
    partOfSpeech: partOfSpeech,
    meaningZh: meaningZh,
    exampleEn: exampleEn,
    exampleZh: exampleZh,
    familiarity: familiarity ?? this.familiarity,
    easeFactor: easeFactor ?? this.easeFactor,
    intervalDays: intervalDays ?? this.intervalDays,
    repetitions: repetitions ?? this.repetitions,
    lapseCount: lapseCount ?? this.lapseCount,
    nextReviewAt: nextReviewAt ?? this.nextReviewAt,
    lastReviewedAt: lastReviewedAt ?? this.lastReviewedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'word': word,
    'phonetic': phonetic,
    'partOfSpeech': partOfSpeech,
    'meaningZh': meaningZh,
    'exampleEn': exampleEn,
    'exampleZh': exampleZh,
    'familiarity': familiarity,
    'easeFactor': easeFactor,
    'intervalDays': intervalDays,
    'repetitions': repetitions,
    'lapseCount': lapseCount,
    'nextReviewAt': nextReviewAt,
    'lastReviewedAt': lastReviewedAt,
  };

  factory VocabWord.fromJson(Map<String, dynamic> m) => VocabWord(
    id: (m['id'] as num).toInt(),
    word: m['word'] as String,
    phonetic: m['phonetic'] as String? ?? '',
    partOfSpeech: m['partOfSpeech'] as String? ?? '',
    meaningZh: m['meaningZh'] as String? ?? '',
    exampleEn: m['exampleEn'] as String? ?? '',
    exampleZh: m['exampleZh'] as String? ?? '',
    familiarity: (m['familiarity'] as num?)?.toInt() ?? 0,
    easeFactor: (m['easeFactor'] as num?)?.toDouble() ?? 2.5,
    intervalDays: (m['intervalDays'] as num?)?.toDouble() ?? 0,
    repetitions: (m['repetitions'] as num?)?.toInt() ?? 0,
    lapseCount: (m['lapseCount'] as num?)?.toInt() ?? 0,
    nextReviewAt: m['nextReviewAt'] as String,
    lastReviewedAt: m['lastReviewedAt'] as String?,
  );
}

class ReviewResult {
  final VocabWord word;
  final bool requeueInSession;

  const ReviewResult({required this.word, required this.requeueInSession});
}

class VocabStats {
  final int totalWords;
  final int dueToday;
  final int masteredWords;
  final int reviewedToday;

  const VocabStats({
    required this.totalWords,
    required this.dueToday,
    required this.masteredWords,
    required this.reviewedToday,
  });
}

class AiProfile {
  final String id;
  final String name;
  final String baseUrl;
  final String apiKey;
  final String model;

  const AiProfile({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
  });

  AiProfile copyWith({
    String? name,
    String? baseUrl,
    String? apiKey,
    String? model,
  }) => AiProfile(
    id: id,
    name: name ?? this.name,
    baseUrl: baseUrl ?? this.baseUrl,
    apiKey: apiKey ?? this.apiKey,
    model: model ?? this.model,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'apiKey': apiKey,
    'model': model,
  };

  factory AiProfile.fromJson(Map<String, dynamic> m) => AiProfile(
    id: m['id'] as String,
    name: m['name'] as String,
    baseUrl: m['baseUrl'] as String,
    apiKey: m['apiKey'] as String? ?? '',
    model: m['model'] as String,
  );
}

class AppSettings {
  final String themeMode;
  final String themeColor;
  final int dailyNewWords;
  final int dailyReviewLimit;
  final bool autoPlayAudio;
  final String aiBaseUrl;
  final String aiApiKey;
  final String aiModel;
  final List<AiProfile> aiProfiles;
  final String activeProfileId;
  final String englishLevel;
  final String correctionStyle;
  final String customCorrectionPrompt;
  final String customQaPrompt;
  final String maimemoToken;
  final String maimemoBaseUrl;
  final double uiScale;
  final String ankiConnectUrl;
  final String ankiConnectKey;
  final String ankiDeck;
  final String ankiModel;
  final List<String> ankiModelFields;
  final Map<String, String> ankiFieldMap;
  final String ankiExtraTags;
  final bool ankiAllowDuplicate;
  final String pbUrl;
  final String pbEmail;
  final String pbToken;
  final String pbUserId;
  final bool pbAutoSync;
  final bool pbSyncSettings;
  final String pbLastSyncAt;

  const AppSettings({
    this.themeMode = 'light',
    this.themeColor = 'indigo',
    this.dailyNewWords = 20,
    this.dailyReviewLimit = 80,
    this.autoPlayAudio = true,
    this.aiBaseUrl = 'https://api.openai.com/v1',
    this.aiApiKey = '',
    this.aiModel = 'gpt-4o-mini',
    this.aiProfiles = const [
      AiProfile(
        id: 'default',
        name: '默认配置',
        baseUrl: 'https://api.openai.com/v1',
        apiKey: '',
        model: 'gpt-4o-mini',
      ),
    ],
    this.activeProfileId = 'default',
    this.englishLevel = 'B1',
    this.correctionStyle = 'gentle',
    this.customCorrectionPrompt = '',
    this.customQaPrompt = '',
    this.maimemoToken = '',
    this.maimemoBaseUrl = '',
    this.uiScale = 1.0,
    this.ankiConnectUrl = 'http://127.0.0.1:8765',
    this.ankiConnectKey = '',
    this.ankiDeck = '',
    this.ankiModel = '',
    this.ankiModelFields = const <String>[],
    this.ankiFieldMap = const <String, String>{},
    this.ankiExtraTags = 'LingoX',
    this.ankiAllowDuplicate = false,
    this.pbUrl = 'https://pb.mushishixian.space',
    this.pbEmail = '',
    this.pbToken = '',
    this.pbUserId = '',
    this.pbAutoSync = true,
    this.pbSyncSettings = true,
    this.pbLastSyncAt = '',
  });

  AiProfile get activeProfile {
    for (final p in aiProfiles) {
      if (p.id == activeProfileId) return p;
    }
    return aiProfiles.isNotEmpty
        ? aiProfiles.first
        : AiProfile(
            id: activeProfileId,
            name: '默认配置',
            baseUrl: aiBaseUrl,
            apiKey: aiApiKey,
            model: aiModel,
          );
  }

  AppSettings copyWith({
    String? themeMode,
    String? themeColor,
    int? dailyNewWords,
    int? dailyReviewLimit,
    bool? autoPlayAudio,
    String? aiBaseUrl,
    String? aiApiKey,
    String? aiModel,
    List<AiProfile>? aiProfiles,
    String? activeProfileId,
    String? englishLevel,
    String? correctionStyle,
    String? customCorrectionPrompt,
    String? customQaPrompt,
    String? maimemoToken,
    String? maimemoBaseUrl,
    double? uiScale,
    String? ankiConnectUrl,
    String? ankiConnectKey,
    String? ankiDeck,
    String? ankiModel,
    List<String>? ankiModelFields,
    Map<String, String>? ankiFieldMap,
    String? ankiExtraTags,
    bool? ankiAllowDuplicate,
    String? pbUrl,
    String? pbEmail,
    String? pbToken,
    String? pbUserId,
    bool? pbAutoSync,
    bool? pbSyncSettings,
    String? pbLastSyncAt,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    themeColor: themeColor ?? this.themeColor,
    dailyNewWords: dailyNewWords ?? this.dailyNewWords,
    dailyReviewLimit: dailyReviewLimit ?? this.dailyReviewLimit,
    autoPlayAudio: autoPlayAudio ?? this.autoPlayAudio,
    aiBaseUrl: aiBaseUrl ?? this.aiBaseUrl,
    aiApiKey: aiApiKey ?? this.aiApiKey,
    aiModel: aiModel ?? this.aiModel,
    aiProfiles: aiProfiles ?? this.aiProfiles,
    activeProfileId: activeProfileId ?? this.activeProfileId,
    englishLevel: englishLevel ?? this.englishLevel,
    correctionStyle: correctionStyle ?? this.correctionStyle,
    customCorrectionPrompt:
        customCorrectionPrompt ?? this.customCorrectionPrompt,
    customQaPrompt: customQaPrompt ?? this.customQaPrompt,
    maimemoToken: maimemoToken ?? this.maimemoToken,
    maimemoBaseUrl: maimemoBaseUrl ?? this.maimemoBaseUrl,
    uiScale: uiScale ?? this.uiScale,
    ankiConnectUrl: ankiConnectUrl ?? this.ankiConnectUrl,
    ankiConnectKey: ankiConnectKey ?? this.ankiConnectKey,
    ankiDeck: ankiDeck ?? this.ankiDeck,
    ankiModel: ankiModel ?? this.ankiModel,
    ankiModelFields: ankiModelFields ?? this.ankiModelFields,
    ankiFieldMap: ankiFieldMap ?? this.ankiFieldMap,
    ankiExtraTags: ankiExtraTags ?? this.ankiExtraTags,
    ankiAllowDuplicate: ankiAllowDuplicate ?? this.ankiAllowDuplicate,
    pbUrl: pbUrl ?? this.pbUrl,
    pbEmail: pbEmail ?? this.pbEmail,
    pbToken: pbToken ?? this.pbToken,
    pbUserId: pbUserId ?? this.pbUserId,
    pbAutoSync: pbAutoSync ?? this.pbAutoSync,
    pbSyncSettings: pbSyncSettings ?? this.pbSyncSettings,
    pbLastSyncAt: pbLastSyncAt ?? this.pbLastSyncAt,
  );

  Map<String, dynamic> toJson() => {
    'themeMode': themeMode,
    'themeColor': themeColor,
    'dailyNewWords': dailyNewWords,
    'dailyReviewLimit': dailyReviewLimit,
    'autoPlayAudio': autoPlayAudio,
    'aiBaseUrl': aiBaseUrl,
    'aiApiKey': aiApiKey,
    'aiModel': aiModel,
    'aiProfiles': [for (final p in aiProfiles) p.toJson()],
    'activeProfileId': activeProfileId,
    'englishLevel': englishLevel,
    'correctionStyle': correctionStyle,
    'customCorrectionPrompt': customCorrectionPrompt,
    'customQaPrompt': customQaPrompt,
    'maimemoToken': maimemoToken,
    'maimemoBaseUrl': maimemoBaseUrl,
    'uiScale': uiScale,
    'ankiConnectUrl': ankiConnectUrl,
    'ankiConnectKey': ankiConnectKey,
    'ankiDeck': ankiDeck,
    'ankiModel': ankiModel,
    'ankiModelFields': ankiModelFields,
    'ankiFieldMap': ankiFieldMap,
    'ankiExtraTags': ankiExtraTags,
    'ankiAllowDuplicate': ankiAllowDuplicate,
    'pbUrl': pbUrl,
    'pbEmail': pbEmail,
    'pbToken': pbToken,
    'pbUserId': pbUserId,
    'pbAutoSync': pbAutoSync,
    'pbSyncSettings': pbSyncSettings,
    'pbLastSyncAt': pbLastSyncAt,
  };

  /// Settings payload synced across devices. Excludes device-local connection
  /// credentials/endpoints (PocketBase & AnkiConnect).
  Map<String, dynamic> toSyncJson() => {
    'themeMode': themeMode,
    'themeColor': themeColor,
    'dailyNewWords': dailyNewWords,
    'dailyReviewLimit': dailyReviewLimit,
    'autoPlayAudio': autoPlayAudio,
    'aiBaseUrl': aiBaseUrl,
    'aiApiKey': aiApiKey,
    'aiModel': aiModel,
    'aiProfiles': [for (final p in aiProfiles) p.toJson()],
    'activeProfileId': activeProfileId,
    'englishLevel': englishLevel,
    'correctionStyle': correctionStyle,
    'customCorrectionPrompt': customCorrectionPrompt,
    'customQaPrompt': customQaPrompt,
    'maimemoToken': maimemoToken,
    'maimemoBaseUrl': maimemoBaseUrl,
    'uiScale': uiScale,
    'ankiDeck': ankiDeck,
    'ankiModel': ankiModel,
    'ankiModelFields': ankiModelFields,
    'ankiFieldMap': ankiFieldMap,
    'ankiExtraTags': ankiExtraTags,
    'ankiAllowDuplicate': ankiAllowDuplicate,
  };

  /// Merges remotely synced preferences while preserving this device's
  /// PocketBase and AnkiConnect connection settings.
  AppSettings mergeFromSyncJson(Map<String, dynamic> m) {
    final parsed = AppSettings.fromJson(m);
    return parsed.copyWith(
      ankiConnectUrl: ankiConnectUrl,
      ankiConnectKey: ankiConnectKey,
      pbUrl: pbUrl,
      pbEmail: pbEmail,
      pbToken: pbToken,
      pbUserId: pbUserId,
      pbAutoSync: pbAutoSync,
      pbSyncSettings: pbSyncSettings,
      pbLastSyncAt: pbLastSyncAt,
    );
  }

  factory AppSettings.fromJson(Map<String, dynamic> m) {
    final rawProfiles = m['aiProfiles'] as List?;
    final profiles = rawProfiles != null && rawProfiles.isNotEmpty
        ? rawProfiles
              .map((e) => AiProfile.fromJson(e as Map<String, dynamic>))
              .toList()
        : const [
            AiProfile(
              id: 'default',
              name: '默认配置',
              baseUrl: 'https://api.openai.com/v1',
              apiKey: '',
              model: 'gpt-4o-mini',
            ),
          ];
    final rawThemeMode = m['themeMode'] as String?;
    final resolvedThemeMode = (rawThemeMode == null || rawThemeMode == 'system')
        ? 'light'
        : rawThemeMode;
    return AppSettings(
      themeMode: resolvedThemeMode,
      themeColor: m['themeColor'] as String? ?? 'indigo',
      dailyNewWords: (m['dailyNewWords'] as num?)?.toInt() ?? 20,
      dailyReviewLimit: (m['dailyReviewLimit'] as num?)?.toInt() ?? 80,
      autoPlayAudio: m['autoPlayAudio'] as bool? ?? true,
      aiBaseUrl: m['aiBaseUrl'] as String? ?? 'https://api.openai.com/v1',
      aiApiKey: m['aiApiKey'] as String? ?? '',
      aiModel: m['aiModel'] as String? ?? 'gpt-4o-mini',
      aiProfiles: profiles,
      activeProfileId: m['activeProfileId'] as String? ?? profiles.first.id,
      englishLevel: m['englishLevel'] as String? ?? 'B1',
      correctionStyle: m['correctionStyle'] as String? ?? 'gentle',
      customCorrectionPrompt: m['customCorrectionPrompt'] as String? ?? '',
      customQaPrompt: m['customQaPrompt'] as String? ?? '',
      maimemoToken: m['maimemoToken'] as String? ?? '',
      maimemoBaseUrl: m['maimemoBaseUrl'] as String? ?? '',
      uiScale: (m['uiScale'] as num?)?.toDouble() ?? 1.0,
      ankiConnectUrl: m['ankiConnectUrl'] as String? ?? 'http://127.0.0.1:8765',
      ankiConnectKey: m['ankiConnectKey'] as String? ?? '',
      ankiDeck: m['ankiDeck'] as String? ?? '',
      ankiModel: m['ankiModel'] as String? ?? '',
      ankiModelFields:
          (m['ankiModelFields'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[],
      ankiFieldMap:
          (m['ankiFieldMap'] as Map?)?.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          ) ??
          const <String, String>{},
      ankiExtraTags: m['ankiExtraTags'] as String? ?? 'LingoX',
      ankiAllowDuplicate: m['ankiAllowDuplicate'] as bool? ?? false,
      pbUrl: m['pbUrl'] as String? ?? 'https://pb.mushishixian.space',
      pbEmail: m['pbEmail'] as String? ?? '',
      pbToken: m['pbToken'] as String? ?? '',
      pbUserId: m['pbUserId'] as String? ?? '',
      pbAutoSync: m['pbAutoSync'] as bool? ?? true,
      pbSyncSettings: m['pbSyncSettings'] as bool? ?? true,
      pbLastSyncAt: m['pbLastSyncAt'] as String? ?? '',
    );
  }
}

class MaiMemoStudyProgress {
  final int finished;
  final int total;
  final int studyTimeMs;

  const MaiMemoStudyProgress({
    required this.finished,
    required this.total,
    required this.studyTimeMs,
  });
}

class MaiMemoTodayItem {
  final String vocId;
  final String spelling;
  final int order;
  final bool isNew;
  final bool isFinished;

  const MaiMemoTodayItem({
    required this.vocId,
    required this.spelling,
    required this.order,
    required this.isNew,
    required this.isFinished,
  });
}

class MaiMemoVocab {
  final String id;
  final String spelling;

  const MaiMemoVocab({required this.id, required this.spelling});
}

class MaiMemoNotepad {
  final String id;
  final String title;
  final String brief;
  final String status;
  final List<String> tags;

  const MaiMemoNotepad({
    required this.id,
    required this.title,
    required this.brief,
    required this.status,
    required this.tags,
  });
}

class MaiMemoSyncResult {
  final bool ok;
  final String message;

  const MaiMemoSyncResult({required this.ok, required this.message});
}

class MaiMemoStudyRecord {
  final String vocId;
  final String spelling;
  final int studyCount;
  final String? lastResponse;
  final String? nextStudyDate;
  final String tags;

  const MaiMemoStudyRecord({
    required this.vocId,
    required this.spelling,
    required this.studyCount,
    this.lastResponse,
    this.nextStudyDate,
    this.tags = '',
  });
}
