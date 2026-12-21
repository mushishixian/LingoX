import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/card_srs.dart';

export 'package:lingox/core/models/card_srs.dart';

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
  /// FSRS review state; null = new card (never reviewed in LingoX).
  /// Independent from Anki's own scheduling.
  final CardSchedule? srs;
  /// Most recent answers (oldest first, capped by the repository).
  final List<CardReviewLog> reviewLogs;
  /// Suspended cards are kept out of the review queue (Anki's suspend).
  final bool suspended;
  /// Card kind (see [kCardKinds]); null = not chosen, use [effectiveKind].
  final String? kind;
  /// Where the card came from. All optional; '' = unknown.
  final String originApp;
  final String originTitle;
  /// The sentence or paragraph around the captured text, when known.
  final String originContext;
  final String originUrl;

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
    this.srs,
    this.reviewLogs = const [],
    this.suspended = false,
    this.kind,
    this.originApp = '',
    this.originTitle = '',
    this.originContext = '',
    this.originUrl = '',
  });

  /// [kind] when set, else the kind inferred from the source, category and
  /// front (see [inferCardKind]). A stored `word` whose front is not a
  /// pure English word reads as `phrase` (see [normalizeCardKind]), so
  /// cards saved before that rule still show, filter and review as phrases;
  /// the repository also rewrites the stored kind on load and on save.
  String get effectiveKind =>
      normalizeCardKind(kind, front) ?? inferCardKind(this);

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
    CardSchedule? srs,
    bool clearSrs = false,
    List<CardReviewLog>? reviewLogs,
    bool? suspended,
    String? kind,
    String? originApp,
    String? originTitle,
    String? originContext,
    String? originUrl,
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
    srs: clearSrs ? null : (srs ?? this.srs),
    reviewLogs: reviewLogs ?? this.reviewLogs,
    suspended: suspended ?? this.suspended,
    kind: kind ?? this.kind,
    originApp: originApp ?? this.originApp,
    originTitle: originTitle ?? this.originTitle,
    originContext: originContext ?? this.originContext,
    originUrl: originUrl ?? this.originUrl,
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
    'srs': srs?.toJson(),
    'reviewLogs': [for (final l in reviewLogs) l.toJson()],
    'suspended': suspended,
    'kind': kind,
    'originApp': originApp,
    'originTitle': originTitle,
    'originContext': originContext,
    'originUrl': originUrl,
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
    srs: m['srs'] is Map
        ? CardSchedule.fromJson(Map<String, dynamic>.from(m['srs'] as Map))
        : null,
    suspended: m['suspended'] as bool? ?? false,
    // Cards saved before these fields existed have none of them.
    kind: m['kind'] is String && kCardKinds.contains(m['kind'])
        ? m['kind'] as String
        : null,
    originApp: m['originApp'] as String? ?? '',
    originTitle: m['originTitle'] as String? ?? '',
    originContext: m['originContext'] as String? ?? '',
    originUrl: m['originUrl'] as String? ?? '',
    reviewLogs: [
      for (final l in (m['reviewLogs'] as List?) ?? const [])
        if (l is Map) CardReviewLog.fromJson(Map<String, dynamic>.from(l)),
    ],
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

/// A built-in or user-defined AI query mode.
class AiQueryMode {
  /// Built-in: 'word' | 'grammar' | 'correct' | 'free'; custom: `custom_<micros>`.
  final String id;
  final String name;
  /// Instruction part of the system prompt (customizable).
  final String prompt;
  /// 适用场景：AI 据此判断何时选用这个类型（写入路由提示词）。
  final String hint;
  final bool builtIn;

  const AiQueryMode({
    required this.id,
    required this.name,
    required this.prompt,
    this.hint = '',
    this.builtIn = false,
  });

  AiQueryMode copyWith({
    String? id,
    String? name,
    String? prompt,
    String? hint,
    bool? builtIn,
  }) => AiQueryMode(
    id: id ?? this.id,
    name: name ?? this.name,
    prompt: prompt ?? this.prompt,
    hint: hint ?? this.hint,
    builtIn: builtIn ?? this.builtIn,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'prompt': prompt,
    'hint': hint,
    'builtIn': builtIn,
  };

  factory AiQueryMode.fromJson(Map<String, dynamic> m) => AiQueryMode(
    id: m['id'] as String? ?? '',
    name: m['name'] as String? ?? '',
    prompt: m['prompt'] as String? ?? '',
    hint: m['hint'] as String? ?? '',
    builtIn: m['builtIn'] as bool? ?? false,
  );
}

/// A user-selectable AI助记 generation prompt. The built-in default preset
/// ([kDefaultAiMnemonicPromptPreset]) carries the original strategy;
/// custom presets (at most [kMaxAiMnemonicCustomPrompts]) are configured in
/// 设置 → 卡片设置 → AI 助记提示 and selected by long-pressing the AI助记
/// button. A preset's [prompt] replaces only the strategy section of the
/// mnemonic system prompt; the JSON output contract in
/// `AiClient.generateMnemonic` stays fixed.
class AiMnemonicPromptPreset {
  /// 'default' for the built-in preset; custom: `custom_<micros>`.
  final String id;
  final String name;
  final String prompt;

  const AiMnemonicPromptPreset({
    required this.id,
    required this.name,
    required this.prompt,
  });

  AiMnemonicPromptPreset copyWith({
    String? id,
    String? name,
    String? prompt,
  }) => AiMnemonicPromptPreset(
    id: id ?? this.id,
    name: name ?? this.name,
    prompt: prompt ?? this.prompt,
  );

  @override
  bool operator ==(Object other) =>
      other is AiMnemonicPromptPreset &&
      other.id == id &&
      other.name == name &&
      other.prompt == prompt;

  @override
  int get hashCode => Object.hash(id, name, prompt);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'prompt': prompt,
  };

  factory AiMnemonicPromptPreset.fromJson(Map<String, dynamic> m) =>
      AiMnemonicPromptPreset(
        id: m['id'] as String? ?? '',
        name: m['name'] as String? ?? '',
        prompt: m['prompt'] as String? ?? '',
      );
}

/// Maximum number of user-defined AI助记 prompt presets.
const int kMaxAiMnemonicCustomPrompts = 3;

/// The shipped AI助记 strategy: confusable-sentence hook first, then
/// root/scene association, homophone only as the last fallback. The
/// confusable is found by the model itself — the dictionary's stored
/// confusable list is deliberately NOT fed in, as it is incomplete and
/// often not the pair learners actually mix up.
const AiMnemonicPromptPreset kDefaultAiMnemonicPromptPreset =
    AiMnemonicPromptPreset(
      id: 'default',
      name: '默认',
      prompt:
          '策略优先级（从高到低选一条，不要混用）：\n'
          '1. 易混词组句（优先，必须先尝试）：先自行找出与目标词/词组最容易混淆的一个真实词或短语'
          '（拼写相近、发音相近或词义相近均可），不要局限于任何现成的词典易混词清单——清单收录不全、'
          '也未必是学习者真正最容易混的那个，以你熟知的常用易混词为准；'
          '在心里先尝试两个最容易想到的易混候选：都组不成自然成立的对比句时，就直接进入策略2，不要为了用这条策略而硬凑第三个。不要编造不存在的词。'
          '选定易混词后，把目标词与易混词放进同一个句子里，用语境对比各自含义，让句子本身帮学习者区分'
          '（如一句话里同时出现本词和易混词、含义对照鲜明），mnemonic 写清这句和区别，'
          'example_en/example_zh 就用那句对比句。能成立时必须选这条。\n'
          '2. 词根词缀拆解或具体场景联想：拆词根/前缀/后缀讲组合，或把词义编进具体生活画面、故事。\n'
          '3. 谐音法：只是最后兜底。仅当既没有可用易混词组句、也没有词根或场景关联时，才用中文谐音编口诀。'
          '不要默认用谐音。\n'
          'mnemonic 开头用【】标注所用策略：【易混词组句】【词根拆解】【场景联想】【谐音】，谐音仅在兜底时标注。',
    );

/// Built-in AI query types. The AI chooses one per question; `hint` is the
/// 适用场景 it routes by. Users can override each prompt via
/// `AppSettings.aiQueryPromptOverrides`.
const List<AiQueryMode> kBuiltInAiQueryModes = <AiQueryMode>[
  AiQueryMode(
    id: 'word',
    name: '查词',
    hint: '输入是单个英文单词、短语或习语，或询问某个词的意思、用法、搭配、区别',
    builtIn: true,
    prompt:
        '你是一位面向中文母语学习者的英语词汇老师。用户会给出一个英文单词或短语，请用中文讲解，包含：'
        '1) 音标（国际音标 IPA，给出一种常用读法即可）；'
        '2) 词性和核心中文释义（按常用程度排序，并标注词性）；'
        '3) 常见搭配或固定短语（每项附中文意思）；'
        '4) 2-3 个中英双语例句，贴近日常或学习场景；'
        '5) 容易混淆的近义词或易错点，并说明区别。'
        '若输入的是多义词或短语，重点讲清在常见语境中最常用的义项。',
  ),
  AiQueryMode(
    id: 'grammar',
    name: '语法',
    hint: '询问语法规则、时态语态、句子结构，或要求分析某个句子的语法',
    builtIn: true,
    prompt:
        '你是一位耐心的英语语法老师，面向中文母语学习者。用户会问某个语法点，或给出一个句子请求分析。'
        '请用中文讲解：'
        '1) 核心规则（用简洁的公式或要点说明）；'
        '2) 适用场景与常见用法；'
        '3) 学习者常犯的错误，给出错误示例与正确示例的对比；'
        '4) 2-3 个中英双语例句。'
        '若用户给的是一个句子，请拆解句子结构（主谓宾、从句、修饰成分等）并解释其中的语法要点。',
  ),
  AiQueryMode(
    id: 'correct',
    name: '纠错',
    hint: '给出英文句子或段落，要求检查、纠错、修改、润色，或句子明显有错误需要指出',
    builtIn: true,
    prompt:
        '你是一位严谨的英语写作编辑。用户会粘贴一段英文，请找出所有错误，包括：语法错误、时态与主谓一致、'
        '拼写错误、用词不当、搭配不当，以及中式英语（Chinglish）。'
        '先给出修改后的完整版本，然后逐条列出修改点，每条说明原文、修改后的写法和中文原因。'
        '如果原文基本正确但有更地道的说法，可以额外给出一个更自然的替代表达。'
        '如果没有任何错误，请明确说明，并给出可以进一步提升的建议。',
  ),
  AiQueryMode(
    id: 'free',
    name: '自由问',
    hint: '其他任何英语学习相关问题（学习方法、文化背景、表达建议等）',
    builtIn: true,
    prompt:
        '你是一位友好而专业的英语学习顾问，面向中文母语学习者。'
        '请用中文清晰、有条理地回答用户关于英语学习的任何问题，例如学习方法、发音、词汇、写作、口语、考试等。'
        '回答时尽量给出具体的例子或可操作的建议，必要时使用中英双语例句。',
  ),
];

/// Default card category for a query mode (custom modes map to `other`).
WritingIssueCategory defaultCategoryForAiQueryMode(String modeId) =>
    switch (modeId) {
      'word' => WritingIssueCategory.vocabulary,
      'grammar' || 'correct' => WritingIssueCategory.grammar,
      _ => WritingIssueCategory.other,
    };

/// A suggested Q&A card from an AI query answer.
class AiQueryCard {
  final String question;
  final String answer;
  final String? typingAnswer;
  final WritingIssueCategory category;

  const AiQueryCard({
    required this.question,
    required this.answer,
    this.typingAnswer,
    required this.category,
  });

  Map<String, dynamic> toJson() => {
    'question': question,
    'answer': answer,
    'typingAnswer': typingAnswer,
    'category': category.name,
  };

  factory AiQueryCard.fromJson(Map<String, dynamic> m) => AiQueryCard(
    question: m['question'] as String? ?? '',
    answer: m['answer'] as String? ?? '',
    typingAnswer: m['typingAnswer'] as String?,
    category: WritingIssueCategory.fromString(m['category']?.toString()),
  );
}

/// One 助记 item of a word lookup. [source] is 'ai' or 'momo' (墨墨 own note).
class AiQueryMnemonic {
  final String text;
  final String source;

  const AiQueryMnemonic({required this.text, required this.source});

  Map<String, dynamic> toJson() => {'text': text, 'source': source};

  factory AiQueryMnemonic.fromJson(Map<String, dynamic> m) => AiQueryMnemonic(
    text: m['text'] as String? ?? '',
    source: m['source'] as String? ?? 'ai',
  );
}

/// One AI query and its answer (local history, not cloud-synced).
class AiQueryRecord {
  /// DateTime.now().microsecondsSinceEpoch at creation.
  final int id;
  final String modeId;
  final String modeName;
  final String question;
  /// Plain text, may contain line breaks.
  final String answer;
  final List<AiQueryCard> cards;
  /// Indexes of `cards` already saved as StudyCards.
  final List<int> addedCardIndexes;
  /// Whether the whole Q&A was saved as one card.
  final bool wholeAdded;
  /// 助记 items (word lookups only); empty for other types and old records.
  final List<AiQueryMnemonic> mnemonics;
  /// ISO-8601.
  final String createdAt;

  const AiQueryRecord({
    required this.id,
    required this.modeId,
    required this.modeName,
    required this.question,
    required this.answer,
    this.cards = const [],
    this.addedCardIndexes = const [],
    this.wholeAdded = false,
    this.mnemonics = const [],
    required this.createdAt,
  });

  AiQueryRecord copyWith({
    int? id,
    String? modeId,
    String? modeName,
    String? question,
    String? answer,
    List<AiQueryCard>? cards,
    List<int>? addedCardIndexes,
    bool? wholeAdded,
    List<AiQueryMnemonic>? mnemonics,
    String? createdAt,
  }) => AiQueryRecord(
    id: id ?? this.id,
    modeId: modeId ?? this.modeId,
    modeName: modeName ?? this.modeName,
    question: question ?? this.question,
    answer: answer ?? this.answer,
    cards: cards ?? this.cards,
    addedCardIndexes: addedCardIndexes ?? this.addedCardIndexes,
    wholeAdded: wholeAdded ?? this.wholeAdded,
    mnemonics: mnemonics ?? this.mnemonics,
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'modeId': modeId,
    'modeName': modeName,
    'question': question,
    'answer': answer,
    'cards': [for (final c in cards) c.toJson()],
    'addedCardIndexes': addedCardIndexes,
    'wholeAdded': wholeAdded,
    'mnemonics': [for (final m in mnemonics) m.toJson()],
    'createdAt': createdAt,
  };

  factory AiQueryRecord.fromJson(Map<String, dynamic> m) => AiQueryRecord(
    id: (m['id'] as num?)?.toInt() ?? 0,
    modeId: m['modeId'] as String? ?? '',
    modeName: m['modeName'] as String? ?? '',
    question: m['question'] as String? ?? '',
    answer: m['answer'] as String? ?? '',
    cards: [
      for (final c in (m['cards'] as List? ?? const []))
        if (c is Map<String, dynamic>) AiQueryCard.fromJson(c),
    ],
    addedCardIndexes: [
      for (final i in (m['addedCardIndexes'] as List? ?? const []))
        if (i is num) i.toInt(),
    ],
    wholeAdded: m['wholeAdded'] as bool? ?? false,
    mnemonics: [
      for (final x in (m['mnemonics'] as List? ?? const []))
        if (x is Map<String, dynamic>) AiQueryMnemonic.fromJson(x),
    ],
    createdAt: m['createdAt'] as String? ?? '',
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
  /// Style applied before every AI chat conversation; '' = built-in default.
  final String chatGlobalPrompt;
  final String maimemoToken;
  final String maimemoBaseUrl;
  final double uiScale;
  /// Device-local UI font family (installed system font name); '' = default.
  final String fontFamily;
  /// Device-local: ease mouse-wheel scrolling over a few frames (desktop only).
  final bool smoothScroll;
  /// Device-local: which cards the 卡片复习 session shows ('all' | 'word' |
  /// 'phrase' | 'sentence' | 'other'); see [ReviewQueue.build].
  final String reviewScope;
  /// Device-local: vibrate on answer, reveal and tap buttons during review
  /// (Android and iOS only; see lib/core/services/haptics.dart).
  final bool reviewHaptics;
  /// Device-local selection translation ("划词翻译") settings. The hotkeys
  /// below are synced; they are registered on Windows only (lib/features/capture).
  final bool captureEnabled;
  /// Synced: global hotkeys (Windows) for capture; '' = off.
  final String captureHotkey;
  final String captureClipboardHotkey;
  final String captureInputHotkey;
  final String captureCursorHotkey;
  /// Synced: global hotkey (Windows) for the AI query popup; '' = off.
  final String queryPopupHotkey;
  final bool captureRestoreClipboard;
  final String capturePosition;
  final bool captureCloseOnBlur;
  /// Double-click capture (Windows): the modifier is 'none' | 'ctrl' | 'alt' | 'shift'.
  final bool captureDoubleClick;
  final String captureDoubleClickModifier;
  /// Desktop browser extension settings (served over GET /health).
  final bool browserExtYtCaptions;
  /// Word capture trigger in browser extension: 'ctrl_hover' | 'ctrl_click' | 'alt_click' | 'off'.
  final String browserExtWordTrigger;
  final bool browserExtShiftTranslate;
  final bool browserExtAutoSelect;
  final bool browserExtAutoReload;
  /// Card review (FSRS) settings, synced. See lib/core/srs/fsrs.dart.
  /// srsParams: '' = FSRS-6 defaults; srsNewOrder: 'oldest' | 'newest' | 'random';
  /// srsDayStartHour: local hour when a new review day starts (like Anki).
  final double srsDesiredRetention;
  final int srsMaxIntervalDays;
  final int srsNewPerDay;
  final int srsReviewsPerDay;
  final String srsLearningSteps;
  final String srsRelearningSteps;
  final bool srsFuzz;
  final String srsParams;
  /// Start of the review history used by Optimize (YYYY-MM-DD, '' = none).
  final String srsOptimizeIgnoreBefore;
  final int srsDayStartHour;
  /// Confusable groups introduced per day: 5 | 10 | 20 | 30 (see
  /// kConfusableNewPerDayOptions in lib/core/confusables/confusable_queue.dart).
  final int confusableNewPerDay;
  /// Phrases introduced per day: same choices as confusableNewPerDay.
  final int phraseNewPerDay;
  /// Irregular verbs introduced per day: same choices as confusableNewPerDay.
  final int irregularNewPerDay;
  /// Grammar sentences introduced per day: same choices as confusableNewPerDay.
  final int grammarNewPerDay;
/// Question kind for confusables: 'auto' (mixed by familiarity), 'choice',
/// 'trueFalse' or 'input'. See kQuizKinds in lib/core/practice/practice_kind.dart.
final String confusableQuizKind;
/// Question kind for phrases: same values as confusableQuizKind.
final String phraseQuizKind;
/// Question kind for irregular verbs: same values as confusableQuizKind.
final String irregularQuizKind;
/// Question kind for grammar: same values as confusableQuizKind.
final String grammarQuizKind;
  final String srsNewOrder;
  final bool srsShowIntervals;
  final bool srsTypeAnswer;
  /// Anki deck options (see lib/core/srs/review_queue.dart, fsrs.dart).
  /// srsNewIgnoreReviewLimit: new cards do not count against srsReviewsPerDay.
  /// srsNewReviewMix: 'mixed' | 'newFirst' | 'reviewsFirst'.
  /// srsReviewSort: 'due' | 'random' | 'retrievability' | 'difficulty'.
  /// srsLeechThreshold: lapses before a card is a leech (0 = off);
  /// srsLeechAction: 'tag' | 'suspend'. srsMaxAnswerSeconds caps the logged
  /// review time. srsAutoShowAnswerSeconds / srsAutoAnswerSeconds: 0 = off.
  /// srsAutoAnswerAction: 'again' | 'hard' | 'good'. srsEasyDays: seven
  /// comma-separated 'normal' | 'reduced' | 'minimum' values, Mon..Sun.
  final bool srsNewIgnoreReviewLimit;
  final String srsNewReviewMix;
  final String srsReviewSort;
  final int srsLearnAheadMinutes;
  final int srsLeechThreshold;
  final String srsLeechAction;
  final bool srsRescheduleOnChange;
  final int srsMaxAnswerSeconds;
  final bool srsShowTimer;
  final double srsAutoShowAnswerSeconds;
  final double srsAutoAnswerSeconds;
  final String srsAutoAnswerAction;
  final String srsEasyDays;
  /// Card review: show every example under the front while looking at
  /// the question, for word/phrase cards (English only, no translation).
  /// Default off.
  final bool reviewShowExamples;
  /// Selection translation settings, synced. captureTarget: 'auto' |
  /// 'zh' | 'en'.
  final String captureTarget;
  final bool captureShowDetails;
  final bool captureAutoCopy;
  final bool ankiEnabled;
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
  /// Built-in AI query mode id -> custom prompt (missing = default).
  final Map<String, String> aiQueryPromptOverrides;
  /// User-defined AI query modes, listed after the built-ins.
  final List<AiQueryMode> aiQueryCustomModes;
  /// Text-to-speech (system voices). ttsAccent: 'en-US' | 'en-GB'; ttsSpeed:
  /// 0.5-1.5 multiplier; ttsVoice: device-local voice name ('' = system
  /// default, installed voices differ per device); ttsAutoPlayReview: card
  /// review reads the word aloud automatically.
  final String ttsAccent;
  final double ttsSpeed;
  final String ttsVoice;
  /// Device-local Android system TTS engine package name ('' = system default).
  final String ttsSystemEngine;
  /// Offline TTS engine: 'system' (device voices) | 'kokoro' | 'kitten'.
  /// Device-local with the models it selects (models are installed per device).
  final String ttsEngine;
  /// Speaker id of the Kokoro model, e.g. 'af_heart'. Device-local.
  final String ttsKokoroVoice;
  /// Speaker id of the Kitten model, e.g. 'expr-voice-2-f'. Device-local.
  final String ttsKittenVoice;
  final bool ttsAutoPlayReview;

  /// Card review: auto-generate AI完善 (pure-word cards) when the back
  /// is revealed and the enrich record is still empty.
  final bool autoAiEnrich;

  /// Card review: auto-generate AI助记 (word/phrase cards) when the back
  /// is revealed and no mnemonic exists yet (manual edits never auto-
  /// overwritten).
  final bool autoAiMnemonic;
  /// Synced: user-defined AI助记 prompt presets (at most
  /// [kMaxAiMnemonicCustomPrompts]); the built-in default preset always
  /// comes first. Configured in 设置 → 卡片设置 → AI 助记提示.
  final List<AiMnemonicPromptPreset> aiMnemonicCustomPrompts;
  /// Synced: id of the active AI助记 preset ('default' = built-in);
  /// switched by long-pressing the AI助记 button (see
  /// [activeAiMnemonicPrompt]).
  final String aiMnemonicActivePromptId;
  /// Synced: user-edited prompt for the built-in default preset;
  /// '' = the shipped built-in strategy ([kDefaultAiMnemonicPromptPreset]).
  final String aiMnemonicDefaultPrompt;
  /// Device-local: check for app updates on startup (at most every 12 h).
  final bool autoCheckUpdates;
  /// Device-local: ISO time of the last automatic update check; '' = never.
  final String lastUpdateCheck;
  /// Device-local: upload scrubbed crash reports (Dart/Flutter and native)
  /// with recent breadcrumbs to the self-hosted endpoint. Default on; not
  /// synced between devices.
  final bool crashReportingEnabled;
  /// Synced: word-detail block order (keys from kWordDetailBlocks in
  /// lib/core/dictionary/word_detail_blocks.dart); empty = default order.
  /// 设置 → 卡片设置 rearranges it; resolveWordDetailOrder sanitizes it.
  final List<String> wordDetailOrder;
  /// Synced: word-detail blocks hidden from display (keys from
  /// kWordDetailBlocks); empty = all shown. Display-only — AI generation,
  /// pruning and storage are unaffected (hidden blocks still store).
  final List<String> wordDetailHiddenBlocks;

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
    this.chatGlobalPrompt = '',
    this.maimemoToken = '',
    this.maimemoBaseUrl = '',
    this.uiScale = 1.0,
    this.fontFamily = '',
    this.smoothScroll = false,
    this.reviewScope = 'all',
    this.reviewHaptics = true,
    this.captureEnabled = true,
    this.captureHotkey = 'Alt+Q',
    this.captureClipboardHotkey = 'Alt+Shift+Q',
    this.captureInputHotkey = 'Alt+W',
    this.captureCursorHotkey = 'Alt+X',
    this.queryPopupHotkey = 'Alt+A',
    this.captureRestoreClipboard = true,
    this.capturePosition = 'cursor',
    this.captureCloseOnBlur = true,
    this.captureDoubleClick = true,
    this.captureDoubleClickModifier = 'none',
    this.browserExtYtCaptions = true,
    this.browserExtWordTrigger = 'ctrl_hover',
    this.browserExtShiftTranslate = true,
    this.browserExtAutoSelect = false,
    this.browserExtAutoReload = true,
    this.srsDesiredRetention = 0.9,
    this.srsMaxIntervalDays = 36500,
    this.srsNewPerDay = 20,
    this.srsReviewsPerDay = 200,
    this.srsLearningSteps = '1m 10m',
    this.srsRelearningSteps = '10m',
    this.srsFuzz = true,
    this.srsParams = '',
    this.srsOptimizeIgnoreBefore = '',
    this.srsDayStartHour = 4,
    this.confusableNewPerDay = 10,
    this.phraseNewPerDay = 10,
    this.irregularNewPerDay = 10,
    this.grammarNewPerDay = 10,
this.confusableQuizKind = 'auto',
this.phraseQuizKind = 'auto',
this.irregularQuizKind = 'auto',
this.grammarQuizKind = 'auto',
    this.srsNewOrder = 'oldest',
    this.srsShowIntervals = true,
    this.srsTypeAnswer = true,
    this.srsNewIgnoreReviewLimit = false,
    this.srsNewReviewMix = 'mixed',
    this.srsReviewSort = 'due',
    this.srsLearnAheadMinutes = 20,
    this.srsLeechThreshold = 8,
    this.srsLeechAction = 'tag',
    this.srsRescheduleOnChange = false,
    this.srsMaxAnswerSeconds = 60,
    this.srsShowTimer = false,
    this.srsAutoShowAnswerSeconds = 0,
    this.srsAutoAnswerSeconds = 0,
    this.srsAutoAnswerAction = 'again',
    this.srsEasyDays = 'normal,normal,normal,normal,normal,normal,normal',
    this.reviewShowExamples = false,
    this.captureTarget = 'auto',
    this.captureShowDetails = true,
    this.captureAutoCopy = false,
    this.ankiEnabled = false,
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
    this.aiQueryPromptOverrides = const <String, String>{},
    this.aiQueryCustomModes = const <AiQueryMode>[],
    this.ttsAccent = 'en-US',
    this.ttsSpeed = 1.0,
    this.ttsVoice = '',
    this.ttsSystemEngine = '',
    this.ttsEngine = 'system',
    this.ttsKokoroVoice = 'af_heart',
    this.ttsKittenVoice = 'expr-voice-2-f',
    this.ttsAutoPlayReview = false,
    this.autoAiEnrich = false,
    this.autoAiMnemonic = false,
    this.aiMnemonicCustomPrompts = const <AiMnemonicPromptPreset>[],
    this.aiMnemonicActivePromptId = 'default',
    this.aiMnemonicDefaultPrompt = '',
    this.autoCheckUpdates = true,
    this.lastUpdateCheck = '',
    this.crashReportingEnabled = true,
    this.wordDetailOrder = const <String>[],
    this.wordDetailHiddenBlocks = const <String>[],
  });

  /// Built-in modes with saved prompt overrides applied, then custom modes.
  List<AiQueryMode> get aiQueryModes {
    AiQueryMode withOverride(AiQueryMode mode) {
      final prompt = aiQueryPromptOverrides[mode.id];
      if (prompt == null || prompt.trim().isEmpty) return mode;
      return mode.copyWith(prompt: prompt);
    }

    return [
      for (final mode in kBuiltInAiQueryModes) withOverride(mode),
      ...aiQueryCustomModes,
    ];
  }

  /// All AI助记 presets: the built-in default first (with the user's
  /// edited prompt when [aiMnemonicDefaultPrompt] is set), then the custom
  /// ones (capped at [kMaxAiMnemonicCustomPrompts] even if synced data
  /// has more).
  List<AiMnemonicPromptPreset> get aiMnemonicPrompts => [
    aiMnemonicDefaultPrompt.trim().isEmpty
        ? kDefaultAiMnemonicPromptPreset
        : kDefaultAiMnemonicPromptPreset.copyWith(
            prompt: aiMnemonicDefaultPrompt,
          ),
    ...aiMnemonicCustomPrompts.take(kMaxAiMnemonicCustomPrompts),
  ];

  /// The preset new AI助记 generations use; falls back to the default preset
  /// (preserving any user edit to [aiMnemonicDefaultPrompt]) when the active
  /// id is unknown (e.g. the preset was deleted on another device).
  AiMnemonicPromptPreset get activeAiMnemonicPrompt {
    final presets = aiMnemonicPrompts;
    for (final p in presets) {
      if (p.id == aiMnemonicActivePromptId) return p;
    }
    return presets.first;
  }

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

  /// 墨墨 is optional: the UI shows 墨墨 features only when a token is set,
  /// otherwise those features fall back to AI.
  bool get maimemoConfigured => maimemoToken.trim().isNotEmpty;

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
    String? chatGlobalPrompt,
    String? maimemoToken,
    String? maimemoBaseUrl,
    double? uiScale,
    String? fontFamily,
    bool? smoothScroll,
    String? reviewScope,
    bool? reviewHaptics,
    bool? captureEnabled,
    String? captureHotkey,
    String? captureClipboardHotkey,
    String? captureInputHotkey,
    String? captureCursorHotkey,
    String? queryPopupHotkey,
    bool? captureRestoreClipboard,
    String? capturePosition,
    bool? captureCloseOnBlur,
    bool? captureDoubleClick,
    String? captureDoubleClickModifier,
    bool? browserExtYtCaptions,
    String? browserExtWordTrigger,
    bool? browserExtShiftTranslate,
    bool? browserExtAutoSelect,
    bool? browserExtAutoReload,
    double? srsDesiredRetention,
    int? srsMaxIntervalDays,
    int? srsNewPerDay,
    int? srsReviewsPerDay,
    String? srsLearningSteps,
    String? srsRelearningSteps,
    bool? srsFuzz,
    String? srsParams,
    String? srsOptimizeIgnoreBefore,
    int? srsDayStartHour,
    int? confusableNewPerDay,
    int? phraseNewPerDay,
    int? irregularNewPerDay,
    int? grammarNewPerDay,
String? confusableQuizKind,
String? phraseQuizKind,
String? irregularQuizKind,
String? grammarQuizKind,
    String? srsNewOrder,
    bool? srsShowIntervals,
    bool? srsTypeAnswer,
    bool? srsNewIgnoreReviewLimit,
    String? srsNewReviewMix,
    String? srsReviewSort,
    int? srsLearnAheadMinutes,
    int? srsLeechThreshold,
    String? srsLeechAction,
    bool? srsRescheduleOnChange,
    int? srsMaxAnswerSeconds,
    bool? srsShowTimer,
    double? srsAutoShowAnswerSeconds,
    double? srsAutoAnswerSeconds,
    String? srsAutoAnswerAction,
    String? srsEasyDays,
    bool? reviewShowExamples,
    String? captureTarget,
    bool? captureShowDetails,
    bool? captureAutoCopy,
    bool? ankiEnabled,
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
    Map<String, String>? aiQueryPromptOverrides,
    List<AiQueryMode>? aiQueryCustomModes,
    String? ttsAccent,
    double? ttsSpeed,
    String? ttsVoice,
    String? ttsSystemEngine,
    String? ttsEngine,
    String? ttsKokoroVoice,
    String? ttsKittenVoice,
    bool? ttsAutoPlayReview,
    bool? autoAiEnrich,
    bool? autoAiMnemonic,
    List<AiMnemonicPromptPreset>? aiMnemonicCustomPrompts,
    String? aiMnemonicActivePromptId,
    String? aiMnemonicDefaultPrompt,
    bool? autoCheckUpdates,
    String? lastUpdateCheck,
    bool? crashReportingEnabled,
    List<String>? wordDetailOrder,
    List<String>? wordDetailHiddenBlocks,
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
    chatGlobalPrompt: chatGlobalPrompt ?? this.chatGlobalPrompt,
    maimemoToken: maimemoToken ?? this.maimemoToken,
    maimemoBaseUrl: maimemoBaseUrl ?? this.maimemoBaseUrl,
    uiScale: uiScale ?? this.uiScale,
    fontFamily: fontFamily ?? this.fontFamily,
    smoothScroll: smoothScroll ?? this.smoothScroll,
    reviewScope: reviewScope ?? this.reviewScope,
    reviewHaptics: reviewHaptics ?? this.reviewHaptics,
    captureEnabled: captureEnabled ?? this.captureEnabled,
    captureHotkey: captureHotkey ?? this.captureHotkey,
    captureClipboardHotkey: captureClipboardHotkey ?? this.captureClipboardHotkey,
    captureInputHotkey: captureInputHotkey ?? this.captureInputHotkey,
    captureCursorHotkey: captureCursorHotkey ?? this.captureCursorHotkey,
    queryPopupHotkey: queryPopupHotkey ?? this.queryPopupHotkey,
    captureRestoreClipboard: captureRestoreClipboard ?? this.captureRestoreClipboard,
    capturePosition: capturePosition ?? this.capturePosition,
    captureCloseOnBlur: captureCloseOnBlur ?? this.captureCloseOnBlur,
    captureDoubleClick: captureDoubleClick ?? this.captureDoubleClick,
    captureDoubleClickModifier: captureDoubleClickModifier ?? this.captureDoubleClickModifier,
    browserExtYtCaptions: browserExtYtCaptions ?? this.browserExtYtCaptions,
    browserExtWordTrigger: browserExtWordTrigger ?? this.browserExtWordTrigger,
    browserExtShiftTranslate: browserExtShiftTranslate ?? this.browserExtShiftTranslate,
    browserExtAutoSelect: browserExtAutoSelect ?? this.browserExtAutoSelect,
    browserExtAutoReload: browserExtAutoReload ?? this.browserExtAutoReload,
    srsDesiredRetention: srsDesiredRetention ?? this.srsDesiredRetention,
    srsMaxIntervalDays: srsMaxIntervalDays ?? this.srsMaxIntervalDays,
    srsNewPerDay: srsNewPerDay ?? this.srsNewPerDay,
    srsReviewsPerDay: srsReviewsPerDay ?? this.srsReviewsPerDay,
    srsLearningSteps: srsLearningSteps ?? this.srsLearningSteps,
    srsRelearningSteps: srsRelearningSteps ?? this.srsRelearningSteps,
    srsFuzz: srsFuzz ?? this.srsFuzz,
    srsParams: srsParams ?? this.srsParams,
    srsOptimizeIgnoreBefore: srsOptimizeIgnoreBefore ?? this.srsOptimizeIgnoreBefore,
    srsDayStartHour: srsDayStartHour ?? this.srsDayStartHour,
    confusableNewPerDay: confusableNewPerDay ?? this.confusableNewPerDay,
    phraseNewPerDay: phraseNewPerDay ?? this.phraseNewPerDay,
    irregularNewPerDay: irregularNewPerDay ?? this.irregularNewPerDay,
    grammarNewPerDay: grammarNewPerDay ?? this.grammarNewPerDay,
confusableQuizKind: confusableQuizKind ?? this.confusableQuizKind,
phraseQuizKind: phraseQuizKind ?? this.phraseQuizKind,
irregularQuizKind: irregularQuizKind ?? this.irregularQuizKind,
grammarQuizKind: grammarQuizKind ?? this.grammarQuizKind,
    srsNewOrder: srsNewOrder ?? this.srsNewOrder,
    srsShowIntervals: srsShowIntervals ?? this.srsShowIntervals,
    srsTypeAnswer: srsTypeAnswer ?? this.srsTypeAnswer,
    srsNewIgnoreReviewLimit: srsNewIgnoreReviewLimit ?? this.srsNewIgnoreReviewLimit,
    srsNewReviewMix: srsNewReviewMix ?? this.srsNewReviewMix,
    srsReviewSort: srsReviewSort ?? this.srsReviewSort,
    srsLearnAheadMinutes: srsLearnAheadMinutes ?? this.srsLearnAheadMinutes,
    srsLeechThreshold: srsLeechThreshold ?? this.srsLeechThreshold,
    srsLeechAction: srsLeechAction ?? this.srsLeechAction,
    srsRescheduleOnChange: srsRescheduleOnChange ?? this.srsRescheduleOnChange,
    srsMaxAnswerSeconds: srsMaxAnswerSeconds ?? this.srsMaxAnswerSeconds,
    srsShowTimer: srsShowTimer ?? this.srsShowTimer,
    srsAutoShowAnswerSeconds: srsAutoShowAnswerSeconds ?? this.srsAutoShowAnswerSeconds,
    srsAutoAnswerSeconds: srsAutoAnswerSeconds ?? this.srsAutoAnswerSeconds,
    srsAutoAnswerAction: srsAutoAnswerAction ?? this.srsAutoAnswerAction,
    srsEasyDays: srsEasyDays ?? this.srsEasyDays,
    reviewShowExamples: reviewShowExamples ?? this.reviewShowExamples,
    captureTarget: captureTarget ?? this.captureTarget,
    captureShowDetails: captureShowDetails ?? this.captureShowDetails,
    captureAutoCopy: captureAutoCopy ?? this.captureAutoCopy,
    ankiEnabled: ankiEnabled ?? this.ankiEnabled,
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
    aiQueryPromptOverrides:
        aiQueryPromptOverrides ?? this.aiQueryPromptOverrides,
    aiQueryCustomModes: aiQueryCustomModes ?? this.aiQueryCustomModes,
    ttsAccent: ttsAccent ?? this.ttsAccent,
    ttsSpeed: ttsSpeed ?? this.ttsSpeed,
    ttsVoice: ttsVoice ?? this.ttsVoice,
    ttsSystemEngine: ttsSystemEngine ?? this.ttsSystemEngine,
    ttsEngine: ttsEngine ?? this.ttsEngine,
    ttsKokoroVoice: ttsKokoroVoice ?? this.ttsKokoroVoice,
    ttsKittenVoice: ttsKittenVoice ?? this.ttsKittenVoice,
    ttsAutoPlayReview: ttsAutoPlayReview ?? this.ttsAutoPlayReview,
    autoAiEnrich: autoAiEnrich ?? this.autoAiEnrich,
    autoAiMnemonic: autoAiMnemonic ?? this.autoAiMnemonic,
    aiMnemonicCustomPrompts:
        aiMnemonicCustomPrompts ?? this.aiMnemonicCustomPrompts,
    aiMnemonicActivePromptId:
        aiMnemonicActivePromptId ?? this.aiMnemonicActivePromptId,
    aiMnemonicDefaultPrompt:
        aiMnemonicDefaultPrompt ?? this.aiMnemonicDefaultPrompt,
    autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
    lastUpdateCheck: lastUpdateCheck ?? this.lastUpdateCheck,
    crashReportingEnabled:
        crashReportingEnabled ?? this.crashReportingEnabled,
    wordDetailOrder: wordDetailOrder ?? this.wordDetailOrder,
    wordDetailHiddenBlocks:
        wordDetailHiddenBlocks ?? this.wordDetailHiddenBlocks,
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
    'chatGlobalPrompt': chatGlobalPrompt,
    'maimemoToken': maimemoToken,
    'maimemoBaseUrl': maimemoBaseUrl,
    'uiScale': uiScale,
    'fontFamily': fontFamily,
    'smoothScroll': smoothScroll,
    'reviewScope': reviewScope,
    'reviewHaptics': reviewHaptics,
    'ttsAccent': ttsAccent,
    'ttsSpeed': ttsSpeed,
    'ttsVoice': ttsVoice,
    'ttsSystemEngine': ttsSystemEngine,
    'ttsEngine': ttsEngine,
    'ttsKokoroVoice': ttsKokoroVoice,
    'ttsKittenVoice': ttsKittenVoice,
    'ttsAutoPlayReview': ttsAutoPlayReview,
    'autoAiEnrich': autoAiEnrich,
    'autoAiMnemonic': autoAiMnemonic,
    'aiMnemonicCustomPrompts': [
      for (final p in aiMnemonicCustomPrompts) p.toJson(),
    ],
    'aiMnemonicActivePromptId': aiMnemonicActivePromptId,
    'aiMnemonicDefaultPrompt': aiMnemonicDefaultPrompt,
    'autoCheckUpdates': autoCheckUpdates,
    'lastUpdateCheck': lastUpdateCheck,
    'crashReportingEnabled': crashReportingEnabled,
    'wordDetailOrder': wordDetailOrder,
    'wordDetailHiddenBlocks': wordDetailHiddenBlocks,
    'captureEnabled': captureEnabled,
    'captureHotkey': captureHotkey,
    'captureClipboardHotkey': captureClipboardHotkey,
    'captureInputHotkey': captureInputHotkey,
    'captureCursorHotkey': captureCursorHotkey,
    'queryPopupHotkey': queryPopupHotkey,
    'captureRestoreClipboard': captureRestoreClipboard,
    'capturePosition': capturePosition,
    'captureCloseOnBlur': captureCloseOnBlur,
    'captureDoubleClick': captureDoubleClick,
    'captureDoubleClickModifier': captureDoubleClickModifier,
    'browserExtYtCaptions': browserExtYtCaptions,
    'browserExtWordTrigger': browserExtWordTrigger,
    'browserExtShiftTranslate': browserExtShiftTranslate,
    'browserExtAutoSelect': browserExtAutoSelect,
    'browserExtAutoReload': browserExtAutoReload,
    'srsDesiredRetention': srsDesiredRetention,
    'srsMaxIntervalDays': srsMaxIntervalDays,
    'srsNewPerDay': srsNewPerDay,
    'srsReviewsPerDay': srsReviewsPerDay,
    'srsLearningSteps': srsLearningSteps,
    'srsRelearningSteps': srsRelearningSteps,
    'srsFuzz': srsFuzz,
    'srsParams': srsParams,
    'srsOptimizeIgnoreBefore': srsOptimizeIgnoreBefore,
    'srsDayStartHour': srsDayStartHour,
    'confusableNewPerDay': confusableNewPerDay,
    'phraseNewPerDay': phraseNewPerDay,
    'irregularNewPerDay': irregularNewPerDay,
    'grammarNewPerDay': grammarNewPerDay,
'confusableQuizKind': confusableQuizKind,
'phraseQuizKind': phraseQuizKind,
'irregularQuizKind': irregularQuizKind,
'grammarQuizKind': grammarQuizKind,
    'srsNewOrder': srsNewOrder,
    'srsShowIntervals': srsShowIntervals,
    'srsTypeAnswer': srsTypeAnswer,
    'srsNewIgnoreReviewLimit': srsNewIgnoreReviewLimit,
    'srsNewReviewMix': srsNewReviewMix,
    'srsReviewSort': srsReviewSort,
    'srsLearnAheadMinutes': srsLearnAheadMinutes,
    'srsLeechThreshold': srsLeechThreshold,
    'srsLeechAction': srsLeechAction,
    'srsRescheduleOnChange': srsRescheduleOnChange,
    'srsMaxAnswerSeconds': srsMaxAnswerSeconds,
    'srsShowTimer': srsShowTimer,
    'srsAutoShowAnswerSeconds': srsAutoShowAnswerSeconds,
    'srsAutoAnswerSeconds': srsAutoAnswerSeconds,
    'srsAutoAnswerAction': srsAutoAnswerAction,
    'srsEasyDays': srsEasyDays,
    'reviewShowExamples': reviewShowExamples,
    'captureTarget': captureTarget,
    'captureShowDetails': captureShowDetails,
    'captureAutoCopy': captureAutoCopy,
    'ankiConnectUrl': ankiConnectUrl,
    'ankiConnectKey': ankiConnectKey,
    'ankiEnabled': ankiEnabled,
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
    'aiQueryPromptOverrides': aiQueryPromptOverrides,
    'aiQueryCustomModes': [for (final m in aiQueryCustomModes) m.toJson()],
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
    'chatGlobalPrompt': chatGlobalPrompt,
    'maimemoToken': maimemoToken,
    'maimemoBaseUrl': maimemoBaseUrl,
    'uiScale': uiScale,
    'ankiEnabled': ankiEnabled,
    'ankiDeck': ankiDeck,
    'ankiModel': ankiModel,
    'ankiModelFields': ankiModelFields,
    'ankiFieldMap': ankiFieldMap,
    'ankiExtraTags': ankiExtraTags,
    'ankiAllowDuplicate': ankiAllowDuplicate,
    'aiQueryPromptOverrides': aiQueryPromptOverrides,
    'aiQueryCustomModes': [for (final m in aiQueryCustomModes) m.toJson()],
    'srsDesiredRetention': srsDesiredRetention,
    'srsMaxIntervalDays': srsMaxIntervalDays,
    'srsNewPerDay': srsNewPerDay,
    'srsReviewsPerDay': srsReviewsPerDay,
    'srsLearningSteps': srsLearningSteps,
    'srsRelearningSteps': srsRelearningSteps,
    'srsFuzz': srsFuzz,
    'srsParams': srsParams,
    'srsOptimizeIgnoreBefore': srsOptimizeIgnoreBefore,
    'srsDayStartHour': srsDayStartHour,
    'confusableNewPerDay': confusableNewPerDay,
    'phraseNewPerDay': phraseNewPerDay,
    'irregularNewPerDay': irregularNewPerDay,
    'grammarNewPerDay': grammarNewPerDay,
'confusableQuizKind': confusableQuizKind,
'phraseQuizKind': phraseQuizKind,
'irregularQuizKind': irregularQuizKind,
'grammarQuizKind': grammarQuizKind,
    'srsNewOrder': srsNewOrder,
    'srsShowIntervals': srsShowIntervals,
    'srsTypeAnswer': srsTypeAnswer,
    'srsNewIgnoreReviewLimit': srsNewIgnoreReviewLimit,
    'srsNewReviewMix': srsNewReviewMix,
    'srsReviewSort': srsReviewSort,
    'srsLearnAheadMinutes': srsLearnAheadMinutes,
    'srsLeechThreshold': srsLeechThreshold,
    'srsLeechAction': srsLeechAction,
    'srsRescheduleOnChange': srsRescheduleOnChange,
    'srsMaxAnswerSeconds': srsMaxAnswerSeconds,
    'srsShowTimer': srsShowTimer,
    'srsAutoShowAnswerSeconds': srsAutoShowAnswerSeconds,
    'srsAutoAnswerSeconds': srsAutoAnswerSeconds,
    'srsAutoAnswerAction': srsAutoAnswerAction,
    'srsEasyDays': srsEasyDays,
    'reviewShowExamples': reviewShowExamples,
    'captureTarget': captureTarget,
    'captureShowDetails': captureShowDetails,
    'captureAutoCopy': captureAutoCopy,
    'captureHotkey': captureHotkey,
    'captureClipboardHotkey': captureClipboardHotkey,
    'captureInputHotkey': captureInputHotkey,
    'captureCursorHotkey': captureCursorHotkey,
    'queryPopupHotkey': queryPopupHotkey,
    'ttsAccent': ttsAccent,
    'ttsSpeed': ttsSpeed,
    'ttsAutoPlayReview': ttsAutoPlayReview,
    'autoAiEnrich': autoAiEnrich,
    'autoAiMnemonic': autoAiMnemonic,
    'aiMnemonicCustomPrompts': [
      for (final p in aiMnemonicCustomPrompts) p.toJson(),
    ],
    'aiMnemonicActivePromptId': aiMnemonicActivePromptId,
    'aiMnemonicDefaultPrompt': aiMnemonicDefaultPrompt,
    'wordDetailOrder': wordDetailOrder,
    'wordDetailHiddenBlocks': wordDetailHiddenBlocks,
  };

  /// Fills this device's empty secrets (AI API keys, MaiMemo token) from
  /// [other]. A device that never had a key syncs an empty one; treating
  /// empty as "not set here" keeps it from wiping the key everywhere else.
  /// Profiles are matched by id.
  AppSettings fillSecretsFrom(AppSettings other) {
    final otherKeys = {
      for (final p in other.aiProfiles)
        if (p.apiKey.trim().isNotEmpty) p.id: p.apiKey,
    };
    final profiles = [
      for (final p in aiProfiles)
        p.apiKey.trim().isEmpty && otherKeys.containsKey(p.id)
            ? p.copyWith(apiKey: otherKeys[p.id])
            : p,
    ];
    var apiKey = aiApiKey;
    if (apiKey.trim().isEmpty) {
      final active = profiles.where((p) => p.id == activeProfileId);
      if (active.isNotEmpty && active.first.apiKey.trim().isNotEmpty) {
        apiKey = active.first.apiKey;
      } else if (activeProfileId == other.activeProfileId) {
        apiKey = other.aiApiKey;
      }
    }
    return copyWith(
      aiProfiles: profiles,
      aiApiKey: apiKey,
      maimemoToken: maimemoToken.trim().isEmpty
          ? other.maimemoToken
          : maimemoToken,
    );
  }

  /// Merges remotely synced preferences. Device-local fields keep this
  /// device's value: PocketBase and AnkiConnect connection settings, the UI
  /// font family (installed fonts differ per device), smooth scroll (an
  /// input-device choice), the TTS voice and offline engine with its voices
  /// (installed voices and models differ per device), the selection-capture
  /// switch and its window behaviour (position, close-on-blur, restore
  /// clipboard, double-click), and the update settings.
  /// The capture hotkeys are synced like other preferences: the remote values
  /// win, and Windows re-registers them when they change (CaptureService).
  AppSettings mergeFromSyncJson(Map<String, dynamic> m) {
    final parsed = AppSettings.fromJson(m).fillSecretsFrom(this);
    return parsed.copyWith(
      ankiConnectUrl: ankiConnectUrl,
      ankiConnectKey: ankiConnectKey,
      fontFamily: fontFamily,
      smoothScroll: smoothScroll,
      reviewScope: reviewScope,
      reviewHaptics: reviewHaptics,
      ttsVoice: ttsVoice,
      ttsSystemEngine: ttsSystemEngine,
      ttsEngine: ttsEngine,
      ttsKokoroVoice: ttsKokoroVoice,
      ttsKittenVoice: ttsKittenVoice,
      captureEnabled: captureEnabled,
      captureRestoreClipboard: captureRestoreClipboard,
      capturePosition: capturePosition,
      captureCloseOnBlur: captureCloseOnBlur,
      captureDoubleClick: captureDoubleClick,
      captureDoubleClickModifier: captureDoubleClickModifier,
      browserExtYtCaptions: browserExtYtCaptions,
      browserExtWordTrigger: browserExtWordTrigger,
      browserExtShiftTranslate: browserExtShiftTranslate,
      browserExtAutoSelect: browserExtAutoSelect,
      browserExtAutoReload: browserExtAutoReload,
      pbUrl: pbUrl,
      pbEmail: pbEmail,
      pbToken: pbToken,
      pbUserId: pbUserId,
      pbAutoSync: pbAutoSync,
      pbSyncSettings: pbSyncSettings,
      pbLastSyncAt: pbLastSyncAt,
      autoCheckUpdates: autoCheckUpdates,
      lastUpdateCheck: lastUpdateCheck,
      crashReportingEnabled: crashReportingEnabled,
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
      chatGlobalPrompt: m['chatGlobalPrompt'] as String? ?? '',
      maimemoToken: m['maimemoToken'] as String? ?? '',
      maimemoBaseUrl: m['maimemoBaseUrl'] as String? ?? '',
      uiScale: (m['uiScale'] as num?)?.toDouble() ?? 1.0,
      fontFamily: m['fontFamily'] as String? ?? '',
      smoothScroll: m['smoothScroll'] as bool? ?? false,
      reviewScope: m['reviewScope'] as String? ?? 'all',
      reviewHaptics: m['reviewHaptics'] as bool? ?? true,
      ttsAccent: m['ttsAccent'] as String? ?? 'en-US',
      ttsSpeed: ((m['ttsSpeed'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 1.5).toDouble(),
      ttsVoice: m['ttsVoice'] as String? ?? '',
      ttsSystemEngine: m['ttsSystemEngine'] as String? ?? '',
      ttsEngine: m['ttsEngine'] as String? ?? 'system',
      ttsKokoroVoice: m['ttsKokoroVoice'] as String? ?? 'af_heart',
      ttsKittenVoice: m['ttsKittenVoice'] as String? ?? 'expr-voice-2-f',
      ttsAutoPlayReview: m['ttsAutoPlayReview'] as bool? ?? false,
      autoAiEnrich: m['autoAiEnrich'] as bool? ?? false,
      autoAiMnemonic: m['autoAiMnemonic'] as bool? ?? false,
      autoCheckUpdates: m['autoCheckUpdates'] as bool? ?? true,
      lastUpdateCheck: m['lastUpdateCheck'] as String? ?? '',
      crashReportingEnabled: m['crashReportingEnabled'] as bool? ?? true,
      captureEnabled: m['captureEnabled'] as bool? ?? true,
      captureHotkey: m['captureHotkey'] as String? ?? 'Alt+Q',
      captureClipboardHotkey: m['captureClipboardHotkey'] as String? ?? 'Alt+Shift+Q',
      captureInputHotkey: m['captureInputHotkey'] as String? ?? 'Alt+W',
      captureCursorHotkey: m['captureCursorHotkey'] as String? ?? 'Alt+X',
      queryPopupHotkey: m['queryPopupHotkey'] as String? ?? 'Alt+A',
      captureRestoreClipboard: m['captureRestoreClipboard'] as bool? ?? true,
      capturePosition: m['capturePosition'] as String? ?? 'cursor',
      captureCloseOnBlur: m['captureCloseOnBlur'] as bool? ?? true,
      captureDoubleClick: m['captureDoubleClick'] as bool? ?? true,
      captureDoubleClickModifier: m['captureDoubleClickModifier'] as String? ?? 'none',
      browserExtYtCaptions: m['browserExtYtCaptions'] as bool? ?? true,
      browserExtWordTrigger: _parseBrowserExtWordTrigger(m),
      browserExtShiftTranslate: m['browserExtShiftTranslate'] as bool? ?? true,
      browserExtAutoSelect: m['browserExtAutoSelect'] as bool? ?? false,
      browserExtAutoReload: m['browserExtAutoReload'] as bool? ?? true,
      srsDesiredRetention: (m['srsDesiredRetention'] as num?)?.toDouble() ?? 0.9,
      srsMaxIntervalDays: (m['srsMaxIntervalDays'] as num?)?.toInt() ?? 36500,
      srsNewPerDay: (m['srsNewPerDay'] as num?)?.toInt() ?? 20,
      srsReviewsPerDay: (m['srsReviewsPerDay'] as num?)?.toInt() ?? 200,
      srsLearningSteps: m['srsLearningSteps'] as String? ?? '1m 10m',
      srsRelearningSteps: m['srsRelearningSteps'] as String? ?? '10m',
      srsFuzz: m['srsFuzz'] as bool? ?? true,
      srsParams: m['srsParams'] as String? ?? '',
      srsOptimizeIgnoreBefore: m['srsOptimizeIgnoreBefore'] as String? ?? '',
      srsDayStartHour: (m['srsDayStartHour'] as num?)?.toInt() ?? 4,
      confusableNewPerDay:
          const [5, 10, 20, 30].contains(
            (m['confusableNewPerDay'] as num?)?.toInt(),
          )
          ? (m['confusableNewPerDay'] as num).toInt()
          : 10,
      phraseNewPerDay:
          const [5, 10, 20, 30].contains(
            (m['phraseNewPerDay'] as num?)?.toInt(),
          )
          ? (m['phraseNewPerDay'] as num).toInt()
          : 10,
      irregularNewPerDay:
          const [5, 10, 20, 30].contains(
            (m['irregularNewPerDay'] as num?)?.toInt(),
          )
          ? (m['irregularNewPerDay'] as num).toInt()
          : 10,
      grammarNewPerDay:
          const [5, 10, 20, 30].contains(
            (m['grammarNewPerDay'] as num?)?.toInt(),
          )
          ? (m['grammarNewPerDay'] as num).toInt()
          : 10,
      confusableQuizKind:
          const ['auto', 'choice', 'trueFalse', 'input'].contains(
            m['confusableQuizKind'],
          )
          ? m['confusableQuizKind'] as String
          : 'auto',
      phraseQuizKind:
          const ['auto', 'choice', 'trueFalse', 'input'].contains(
            m['phraseQuizKind'],
          )
          ? m['phraseQuizKind'] as String
          : 'auto',
      irregularQuizKind:
          const ['auto', 'choice', 'trueFalse', 'input'].contains(
            m['irregularQuizKind'],
          )
          ? m['irregularQuizKind'] as String
          : 'auto',
      grammarQuizKind:
          const ['auto', 'choice', 'trueFalse', 'input'].contains(
            m['grammarQuizKind'],
          )
          ? m['grammarQuizKind'] as String
          : 'auto',
      srsNewOrder: m['srsNewOrder'] as String? ?? 'oldest',
      srsShowIntervals: m['srsShowIntervals'] as bool? ?? true,
      srsTypeAnswer: m['srsTypeAnswer'] as bool? ?? true,
      srsNewIgnoreReviewLimit: m['srsNewIgnoreReviewLimit'] as bool? ?? false,
      srsNewReviewMix: ['mixed', 'newFirst', 'reviewsFirst'].contains(m['srsNewReviewMix']) ? m['srsNewReviewMix'] as String : 'mixed',
      srsReviewSort: ['due', 'random', 'retrievability', 'difficulty'].contains(m['srsReviewSort']) ? m['srsReviewSort'] as String : 'due',
      srsLearnAheadMinutes: (m['srsLearnAheadMinutes'] as num?)?.toInt() ?? 20,
      srsLeechThreshold: (m['srsLeechThreshold'] as num?)?.toInt() ?? 8,
      srsLeechAction: ['tag', 'suspend'].contains(m['srsLeechAction']) ? m['srsLeechAction'] as String : 'tag',
      srsRescheduleOnChange: m['srsRescheduleOnChange'] as bool? ?? false,
      srsMaxAnswerSeconds: (m['srsMaxAnswerSeconds'] as num?)?.toInt() ?? 60,
      srsShowTimer: m['srsShowTimer'] as bool? ?? false,
      srsAutoShowAnswerSeconds: (m['srsAutoShowAnswerSeconds'] as num?)?.toDouble() ?? 0,
      srsAutoAnswerSeconds: (m['srsAutoAnswerSeconds'] as num?)?.toDouble() ?? 0,
      srsAutoAnswerAction: ['again', 'hard', 'good'].contains(m['srsAutoAnswerAction']) ? m['srsAutoAnswerAction'] as String : 'again',
      srsEasyDays: m['srsEasyDays'] as String? ?? 'normal,normal,normal,normal,normal,normal,normal',
      reviewShowExamples: m['reviewShowExamples'] as bool? ?? false,
      captureTarget: m['captureTarget'] as String? ?? 'auto',
      captureShowDetails: m['captureShowDetails'] as bool? ?? true,
      captureAutoCopy: m['captureAutoCopy'] as bool? ?? false,
      ankiConnectUrl: m['ankiConnectUrl'] as String? ?? 'http://127.0.0.1:8765',
      ankiConnectKey: m['ankiConnectKey'] as String? ?? '',
      // Existing users who already configured Anki keep it on.
      ankiEnabled:
          m['ankiEnabled'] as bool? ??
          ((m['ankiDeck'] as String? ?? '').isNotEmpty ||
              (m['ankiModel'] as String? ?? '').isNotEmpty),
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
      aiQueryPromptOverrides:
          (m['aiQueryPromptOverrides'] as Map?)?.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          ) ??
          const <String, String>{},
      aiQueryCustomModes: [
        for (final e in (m['aiQueryCustomModes'] as List? ?? const []))
          if (e is Map<String, dynamic>) AiQueryMode.fromJson(e),
      ],
      aiMnemonicCustomPrompts: [
        for (final e in (m['aiMnemonicCustomPrompts'] as List? ?? const []))
          if (e is Map<String, dynamic>) AiMnemonicPromptPreset.fromJson(e),
      ],
      aiMnemonicActivePromptId:
          m['aiMnemonicActivePromptId'] as String? ?? 'default',
      aiMnemonicDefaultPrompt:
          m['aiMnemonicDefaultPrompt'] as String? ?? '',
      wordDetailOrder:
          (m['wordDetailOrder'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[],
      wordDetailHiddenBlocks:
          (m['wordDetailHiddenBlocks'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[],
    );
  }

  static String _parseBrowserExtWordTrigger(Map<String, dynamic> m) {
    const valid = {'ctrl_hover', 'ctrl_click', 'alt_click', 'off'};
    final raw = m['browserExtWordTrigger'];
    if (raw is String && valid.contains(raw)) return raw;
    return (m['browserExtAltClick'] as bool? ?? true) ? 'ctrl_hover' : 'off';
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
  final String? firstResponse;

  const MaiMemoTodayItem({
    required this.vocId,
    required this.spelling,
    required this.order,
    required this.isNew,
    required this.isFinished,
    this.firstResponse,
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

/// Result of [MaiMemoClient.addWordsBySpelling].
class AddWordsReport {
  /// Number of unique, non-empty spellings submitted.
  final int requested;

  /// Number of those spellings found in the 墨墨 vocabulary.
  final int found;

  /// Number of words the add_words call reported as newly added.
  final int added;

  /// Submitted spellings that do not exist in the 墨墨 vocabulary.
  final List<String> notFound;

  const AddWordsReport({
    required this.requested,
    required this.found,
    required this.added,
    required this.notFound,
  });
}

/// Aggregated study-plan numbers from [MaiMemoClient.getPlanSummary].
class MaiMemoPlanSummary {
  final int todayFinished;
  final int todayTotal;
  final int dueTomorrow;
  final int dueNext7Days;
  final int planTotal;

  const MaiMemoPlanSummary({
    required this.todayFinished,
    required this.todayTotal,
    required this.dueTomorrow,
    required this.dueNext7Days,
    required this.planTotal,
  });
}

/// One study record from 墨墨 (`query_study_records`). Dates are the ISO
/// strings the API returns (may be missing). [fetchedAt] is only set on the
/// local copy kept by the repository: the UTC ISO time it was fetched.
class MaiMemoStudyRecord {
  final String vocId;
  final String spelling;
  final int studyCount;
  final String? lastResponse;
  final String? nextStudyDate;
  final String? addDate;
  final String? firstStudyDate;
  final String? lastStudyDate;
  final String tags;
  final String? fetchedAt;

  const MaiMemoStudyRecord({
    required this.vocId,
    required this.spelling,
    required this.studyCount,
    this.lastResponse,
    this.nextStudyDate,
    this.addDate,
    this.firstStudyDate,
    this.lastStudyDate,
    this.tags = '',
    this.fetchedAt,
  });

  /// The SQLite store keys rows by `id`, so [vocId] is stored under both.
  Map<String, dynamic> toJson() => {
    'id': vocId,
    'vocId': vocId,
    'spelling': spelling,
    'studyCount': studyCount,
    'lastResponse': lastResponse,
    'nextStudyDate': nextStudyDate,
    'addDate': addDate,
    'firstStudyDate': firstStudyDate,
    'lastStudyDate': lastStudyDate,
    'tags': tags,
    'fetchedAt': fetchedAt,
  };

  factory MaiMemoStudyRecord.fromJson(Map<String, dynamic> m) {
    String? opt(String key) => m[key]?.toString();
    return MaiMemoStudyRecord(
      vocId: (m['vocId'] ?? m['id'])?.toString() ?? '',
      spelling: m['spelling']?.toString() ?? '',
      studyCount: (m['studyCount'] as num?)?.toInt() ?? 0,
      lastResponse: opt('lastResponse'),
      nextStudyDate: opt('nextStudyDate'),
      addDate: opt('addDate'),
      firstStudyDate: opt('firstStudyDate'),
      lastStudyDate: opt('lastStudyDate'),
      tags: m['tags']?.toString() ?? '',
      fetchedAt: opt('fetchedAt'),
    );
  }

  MaiMemoStudyRecord copyWith({String? fetchedAt}) {
    return MaiMemoStudyRecord(
      vocId: vocId,
      spelling: spelling,
      studyCount: studyCount,
      lastResponse: lastResponse,
      nextStudyDate: nextStudyDate,
      addDate: addDate,
      firstStudyDate: firstStudyDate,
      lastStudyDate: lastStudyDate,
      tags: tags,
      fetchedAt: fetchedAt ?? this.fetchedAt,
    );
  }
}

/// A translation practice question. Built-in ones live in the translation
/// page; AI-generated ones are kept in a local bank by the repository.
class TranslationPrompt {
  final String id;        // built-in: 'builtin-N'; generated: 'gen-<micros>-<i>'
  final String level;     // 'A2' | 'B1' | 'B2' | 'C1'
  final String direction; // 'zh2en' | 'en2zh'
  final String source;
  final String reference;
  final String topic;     // short Chinese topic label, '' if none
  final bool generated;
  final DateTime? createdAt;

  const TranslationPrompt({
    required this.id,
    required this.level,
    required this.direction,
    required this.source,
    required this.reference,
    this.topic = '',
    this.generated = false,
    this.createdAt,
  });

  /// Normalized form used to detect duplicate sources: trimmed, lowercased,
  /// whitespace collapsed.
  static String normalizeSource(String source) =>
      source.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Map<String, dynamic> toJson() => {
    'id': id,
    'level': level,
    'direction': direction,
    'source': source,
    'reference': reference,
    'topic': topic,
    'generated': generated,
    'createdAt': createdAt?.toIso8601String(),
  };

  factory TranslationPrompt.fromJson(Map<String, dynamic> m) {
    String str(String key) {
      final v = m[key];
      return v is String ? v : '';
    }

    final rawCreated = m['createdAt'];
    return TranslationPrompt(
      id: str('id'),
      level: str('level'),
      direction: str('direction'),
      source: str('source'),
      reference: str('reference'),
      topic: str('topic'),
      generated: m['generated'] is bool ? m['generated'] as bool : true,
      createdAt: rawCreated is String ? DateTime.tryParse(rawCreated) : null,
    );
  }
}
