import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:lingox/core/models/models.dart';
import 'package:lingox/features/translation/translation_diff.dart';

class AiChatReply {
  final String reply;
  final String? feedback;
  final List<WritingIssue> issues;

  const AiChatReply({
    required this.reply,
    this.feedback,
    this.issues = const [],
  });
}

class AiConnectionTestResult {
  final bool ok;
  final int latencyMs;
  final String message;

  const AiConnectionTestResult({
    required this.ok,
    required this.latencyMs,
    required this.message,
  });
}

class AiPolishResult {
  final String polished;
  final String explanation;

  const AiPolishResult({required this.polished, required this.explanation});
}

class AiInputEvaluation {
  final int grammarScore;
  final int naturalnessScore;
  final int vocabScore;
  final String idiomaticRewrite;
  final String critique;

  const AiInputEvaluation({
    required this.grammarScore,
    required this.naturalnessScore,
    required this.vocabScore,
    required this.idiomaticRewrite,
    required this.critique,
  });
}

class AiReplySuggestion {
  final String level;
  final String text;
  final String translationZh;

  const AiReplySuggestion({
    required this.level,
    required this.text,
    required this.translationZh,
  });
}

class AiTranslationEvaluation {
  final int accuracyScore;
  final int naturalnessScore;
  final int grammarScore;
  final String casualVersion;
  final String formalVersion;
  final String advancedVersion;
  final String referenceTranslation;
  final String feedback;

  const AiTranslationEvaluation({
    required this.accuracyScore,
    required this.naturalnessScore,
    required this.grammarScore,
    required this.casualVersion,
    required this.formalVersion,
    required this.advancedVersion,
    required this.referenceTranslation,
    required this.feedback,
  });
}

class AiMnemonicResult {
  final String mnemonic;
  final String exampleEn;
  final String exampleZh;

  const AiMnemonicResult({
    required this.mnemonic,
    required this.exampleEn,
    required this.exampleZh,
  });
}

/// Answer and suggested cards of one AI query. [modeId] is the type the AI
/// chose (always one of the modes passed to `AiClient.query`).
class AiQueryResult {
  final String answer;
  final String modeId;
  final List<AiQueryCard> cards;

  const AiQueryResult({
    required this.answer,
    required this.modeId,
    required this.cards,
  });
}

/// Preface of the AI query system prompt: the AI routes the question to one
/// of the types listed after it.
const String _kAiQueryPreface =
    '你是一名面向中文母语者的英语学习助手。先判断用户输入属于下列哪一种类型，再严格按照该类型的回答要求作答。';

/// Fixed output contract appended to every AI query prompt (not user-editable).
const String _kAiQueryFormatBlock =
    '输出格式（系统固定要求，必须遵守）：只返回一个 JSON 对象，不要输出 JSON 以外的任何文字，也不要使用 Markdown 代码块。'
    'JSON 结构如下：'
    '{"type": "<所选类型的 id>", '
    '"answer": "给用户看的回答，纯文本，以中文为主；不要使用 #、*、** 等 Markdown 符号；用换行分段，小标题用【小标题】格式", '
    '"cards": [{"question": "清晰具体的中文提示或挖空题", '
    '"answer": "完整但简洁的答案", '
    '"typingAnswer": "用于拼写练习的简短英文答案，没有则为空字符串", '
    '"category": "grammar|preposition|tense|vocabulary|spelling|style|other"}]}。'
    'cards 为 1-3 张最值得记忆的卡片（Anki 风格）；没有值得记忆的内容时 cards 为空数组 []。';

/// System prompt: preface, one block per type (id, name, 适用场景, 回答要求),
/// the fixed format contract, then the optional custom Q&A instructions.
String _buildAiQuerySystemPrompt(AppSettings settings, List<AiQueryMode> modes) {
  final blocks = <String>[
    _kAiQueryPreface,
    ...modes.map((mode) {
      final scenario = mode.hint.trim();
      return '类型 id: ${mode.id}（${mode.name}）\n'
          '适用场景：${scenario.isEmpty ? '未填写，请根据类型名称判断' : scenario}\n'
          '回答要求：${mode.prompt.trim()}';
    }),
    _kAiQueryFormatBlock,
  ];
  final customQa = settings.customQaPrompt.trim();
  return [
    blocks.join('\n\n'),
    if (customQa.isNotEmpty) 'Custom Anki Q&A card instructions: $customQa',
  ].join('\n');
}

/// The type the AI chose when it is one of [modes]; otherwise `free`, else the
/// first mode.
String _resolveAiQueryModeId(String? chosen, List<AiQueryMode> modes) {
  if (chosen != null && modes.any((m) => m.id == chosen)) return chosen;
  if (modes.any((m) => m.id == 'free')) return 'free';
  return modes.first.id;
}

const Set<String> _kKnownCategoryNames = {
  'grammar',
  'preposition',
  'particle',
  'tense',
  'conjugation',
  'vocabulary',
  'word',
  'spelling',
  'style',
  'other',
};

class AiClient {
  String _normalizeBaseUrl(String raw) =>
      raw.trim().replaceAll(RegExp(r'/+$'), '');

  bool _isLocalOllama(String baseUrl) =>
      baseUrl.contains('localhost') || baseUrl.contains('127.0.0.1');

  bool _canCallRemote(AppSettings settings) =>
      settings.aiApiKey.trim().isNotEmpty || _isLocalOllama(settings.aiBaseUrl);

  Future<String?> _chatCompletion({
    required AppSettings settings,
    required List<Map<String, String>> messages,
    double temperature = 0.5,
    int? maxTokens,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (!_canCallRemote(settings)) return null;
    final baseUrl = _normalizeBaseUrl(settings.aiBaseUrl);
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (settings.aiApiKey.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${settings.aiApiKey.trim()}';
    }
    final body = <String, dynamic>{
      'model': settings.aiModel,
      'messages': messages,
      'temperature': temperature,
      if (maxTokens != null) 'max_tokens': maxTokens,
      // Disable chain-of-thought for every model: an English-learning app does
      // not need deep reasoning, and it makes every call noticeably slower.
      // Both keys are widely accepted by OpenAI-compatible endpoints; models
      // that don't support one simply ignore it.
      'enable_thinking': false,
      'reasoning_effort': 'none',
    };

    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/chat/completions'),
            headers: headers,
            body: jsonEncode(body),
          )
          .timeout(timeout);

      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return (data['choices'] as List).first['message']['content'] as String;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Map<String, dynamic>? _tryParseJson(String raw) {
    try {
      var cleaned = raw.trim();
      if (cleaned.startsWith('```')) {
        cleaned = cleaned
            .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
            .replaceFirst(RegExp(r'\s*```$'), '');
      }
      final start = cleaned.indexOf('{');
      final end = cleaned.lastIndexOf('}');
      if (start != -1 && end > start) {
        cleaned = cleaned.substring(start, end + 1);
      }
      final decoded = jsonDecode(cleaned);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  List<WritingIssue> _parseIssues(List? rawIssues, String sourceText) {
    return (rawIssues ?? const [])
        .map((item) {
          final m = item as Map<String, dynamic>;
          final rawQa = m['qa'] as Map<String, dynamic>?;
          final category = WritingIssueCategory.fromString(
            m['category']?.toString(),
          );
          final base = WritingIssue(
            kind: WritingIssueKind.fromString(
              m['kind']?.toString(),
              fallbackCategory: category,
            ),
            category: category,
            original: m['original']?.toString() ?? '',
            suggestion: m['suggestion']?.toString() ?? '',
            explanation: m['explanation']?.toString() ?? '',
            qa: rawQa != null
                ? WritingQa(
                    question: rawQa['question']?.toString() ?? '',
                    answer: rawQa['answer']?.toString() ?? '',
                    typingAnswer: rawQa['typing']?.toString(),
                  )
                : null,
          );
          return WritingIssue(
            kind: base.kind,
            category: base.category,
            original: base.original,
            suggestion: base.suggestion,
            explanation: base.explanation,
            qa: ensureIssueQa(base),
          );
        })
        .where((i) => _issueAnchoredIn(sourceText, i))
        .toList();
  }

  /// The model is asked to put an exact substring of the learner text in
  /// `original`, but it sometimes hallucinates issues from earlier turns or
  /// invents examples. Never display an issue that is not anchored in the text
  /// being corrected.
  bool _issueAnchoredIn(String source, WritingIssue issue) {
    String normalize(String s) =>
        s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final original = normalize(issue.original);
    if (original.isEmpty) return false;
    return normalize(source).contains(original);
  }

  Future<AiConnectionTestResult> testConnection(AppSettings settings) async {
    final baseUrl = _normalizeBaseUrl(settings.aiBaseUrl);
    if (baseUrl.isEmpty) {
      return const AiConnectionTestResult(
        ok: false,
        latencyMs: 0,
        message: '请先填写 Base URL',
      );
    }
    if (!_canCallRemote(settings)) {
      return const AiConnectionTestResult(
        ok: false,
        latencyMs: 0,
        message: '请先填写 API Key（本地 Ollama 除外）',
      );
    }

    final sw = Stopwatch()..start();
    try {
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (settings.aiApiKey.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${settings.aiApiKey.trim()}';
      }
      final res = await http
          .post(
            Uri.parse('$baseUrl/chat/completions'),
            headers: headers,
            body: jsonEncode({
              'model': settings.aiModel,
              'messages': [
                {'role': 'user', 'content': 'Hi'},
              ],
              'max_tokens': 5,
              'enable_thinking': false,
              'reasoning_effort': 'none',
            }),
          )
          .timeout(const Duration(seconds: 15));
      sw.stop();

      if (res.statusCode >= 200 && res.statusCode < 300) {
        return AiConnectionTestResult(
          ok: true,
          latencyMs: sw.elapsedMilliseconds,
          message: '连接成功 (${sw.elapsedMilliseconds} ms)',
        );
      }
      return AiConnectionTestResult(
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        message: 'HTTP ${res.statusCode}: ${res.body.split('\n').first}',
      );
    } catch (e) {
      sw.stop();
      return AiConnectionTestResult(
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        message: '请求失败: $e',
      );
    }
  }

  Future<List<String>> fetchModels(AppSettings settings) async {
    final baseUrl = _normalizeBaseUrl(settings.aiBaseUrl);
    if (baseUrl.isEmpty || !_canCallRemote(settings)) return [];

    try {
      final headers = <String, String>{};
      if (settings.aiApiKey.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${settings.aiApiKey.trim()}';
      }
      final res = await http
          .get(Uri.parse('$baseUrl/models'), headers: headers)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final items = data['data'] as List? ?? [];
        final ids =
            items
                .map((e) => (e as Map<String, dynamic>)['id']?.toString() ?? '')
                .where((id) => id.isNotEmpty)
                .toList()
              ..sort();
        return ids.take(24).toList();
      }
    } catch (_) {}
    return [];
  }

  String _customPromptBlock(AppSettings settings) {
    final p = settings.customCorrectionPrompt.trim();
    if (p.isEmpty) return '';
    return '\nUser custom correction/optimization instructions: $p';
  }

  String _qaPromptBlock(AppSettings settings) {
    final p = settings.customQaPrompt.trim();
    if (p.isNotEmpty) {
      return '\nCustom Anki Q&A card instructions: $p';
    }
    return '\nFor each item\'s "qa" field (for Anki review), make it genuinely thorough and memorable:\n'
        '- "question": a clear Chinese scenario/context prompt or contrast question (avoid vague 1-liners).\n'
        '- "answer": structured multi-line text containing: (1) 推荐表达, (2) 核心规则与中式英语避坑点, (3) 1-2 个实用中英双语例句（举一反三）. ';
  }

  Future<AiChatReply> sendChatMessage({
    required AppSettings settings,
    required String scenario,
    required List<ChatMessage> history,
    required String userInput,
    List<String> targetWords = const [],
    String customSystemPrompt = '',
  }) async {
    final styleInstruction = settings.correctionStyle == 'strict'
        ? 'Be strict when extracting mistakes into the "issues" array.'
        : 'Focus on key mistakes and natural phrasing improvements in the "issues" array.';
    final vocabHint = targetWords.isEmpty
        ? ''
        : ' Try to naturally weave 1-2 of these target vocabulary words into your reply when appropriate: ${targetWords.join(", ")}.';
    final personaRule = customSystemPrompt.trim().isNotEmpty
        ? 'Custom persona/prompt: ${customSystemPrompt.trim()}. '
        : 'Scenario: $scenario. Target learner level: ${settings.englishLevel}. ';

    final customBlock = _customPromptBlock(settings);
    final qaBlock = _qaPromptBlock(settings);
    final chatMessages = <Map<String, String>>[
      {
        'role': 'system',
        'content':
            'You are an immersive English conversation partner. $personaRule$vocabHint\n'
            'STRICT RULE FOR IMMERSION:\n'
            '- "reply" MUST be 100% pure, natural, in-character English dialogue ONLY (2-3 sentences). '
            'NEVER mention grammar rules, corrections, typos, or phrasing advice inside "reply"!\n'
            '- Put ALL corrections and phrasing improvements strictly inside the "issues" array '
            '(create a SEPARATE item for EACH distinct point in the user message, even if there are 2, 3, or more).\n'
            '- Classify each item\'s "kind": "correction" for actual errors (grammar, tense, spelling, wrong word/preposition), '
            'or "improvement" for already-correct phrasing that can sound more natural, idiomatic, or concise. '
            '$styleInstruction$customBlock$qaBlock\n'
            'Respond ONLY in valid JSON:\n'
            '{"reply": "pure in-character English dialogue", '
            '"feedback": "brief 1-sentence Chinese summary or empty string", '
            '"issues": [{"kind": "correction|improvement", '
            '"category": "grammar|preposition|tense|vocabulary|spelling|style|other", '
            '"original": "exact substring from userInput", "suggestion": "better expression", '
            '"explanation": "concise Chinese explanation", '
            '"qa": {"question": "Chinese Q&A prompt for Anki", "answer": "answer + rule", "typing": "optional short English answer <=20 chars"}}]}',
      },
      ...history.take(10).map((m) => {'role': m.role, 'content': m.content}),
      {'role': 'user', 'content': userInput},
    ];
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.65,
      messages: chatMessages,
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      if (parsed != null) {
        // Main call returned proper JSON: use its reply + issues + feedback.
        return AiChatReply(
          reply: parsed['reply']?.toString() ?? raw.trim(),
          feedback: parsed['feedback']?.toString(),
          issues: _parseIssues(parsed['issues'] as List?, userInput),
        );
      }

      // Reasoning-disabled models often ignore the long system prompt and
      // answer in plain text. Keep that reply intact (it has the conversation
      // context) and fetch corrections separately with a focused, history-free
      // prompt — history pulls the model back into free-form chat mode.
      final correctionRaw = await _chatCompletion(
        settings: settings,
        temperature: 0.3,
        messages: [
          {
            'role': 'system',
            'content':
                'OUTPUT VALID JSON ONLY - no prose, no markdown, start with { and end with }.\n'
                'Format: {"reply":"","feedback":"Chinese or empty",'
                '"issues":[{"kind":"correction|improvement","category":"grammar",'
                '"original":"exact substring of user message","suggestion":"better","explanation":"Chinese",'
                '"qa":{"question":"q","answer":"a","typing":"optional"}}]}\n'
                'Custom Anki Q&A instructions: $_qaPromptBlock(settings)\n'
                'Every grammar/phrasing fix goes in issues. Empty issues array if no mistakes.',
          },
          {'role': 'user', 'content': userInput},
        ],
      );
      final correctionParsed = correctionRaw != null
          ? _tryParseJson(correctionRaw)
          : null;
      final parts = raw.split('[表达建议]');
      return AiChatReply(
        reply: parts.first.trim(),
        feedback: correctionParsed?['feedback']?.toString() ??
            (parts.length > 1 ? parts[1].trim() : null),
        issues: _parseIssues(correctionParsed?['issues'] as List?, userInput),
      );
    }

    final words = userInput.trim().split(RegExp(r'\s+'));
    final snippet = words.length > 4
        ? words.take(4).join(' ')
        : userInput.trim();
    final sampleIssues = <WritingIssue>[];
    if (snippet.isNotEmpty) {
      final s1 = WritingIssue(
        kind: WritingIssueKind.improvement,
        category: WritingIssueCategory.style,
        original: snippet,
        suggestion: 'Actually, $snippet',
        explanation: '在口语开头加上衔接词能让对话衔接更自然（离线示例，配置 API Key 后将按你的原句逐条精准拆解）。',
      );
      sampleIssues.add(
        WritingIssue(
          kind: s1.kind,
          category: s1.category,
          original: s1.original,
          suggestion: s1.suggestion,
          explanation: s1.explanation,
          qa: ensureIssueQa(s1),
        ),
      );
      if (words.length >= 6) {
        final tail = words.skip(words.length - 3).join(' ');
        final s2 = WritingIssue(
          kind: WritingIssueKind.correction,
          category: WritingIssueCategory.vocabulary,
          original: tail,
          suggestion: tail,
          explanation: '离线示例第二条：配置第三方 API Key 后，多处语法/用词问题会分别列出并生成独立问答卡片。',
        );
        sampleIssues.add(
          WritingIssue(
            kind: s2.kind,
            category: s2.category,
            original: s2.original,
            suggestion: s2.suggestion,
            explanation: s2.explanation,
            qa: ensureIssueQa(s2),
          ),
        );
      }
    }
    return AiChatReply(
      reply:
          'Oh nice! Sounds like you had a pretty chill evening. '
          'What kind of games are you into lately?',
      feedback: '离线模拟模式（配置 API Key 后将对每条错误分别生成独立纠错与问答）',
      issues: sampleIssues,
    );
  }

  Future<AiPolishResult> polishInput({
    required AppSettings settings,
    required String draft,
  }) async {
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.3,
      messages: [
        {
          'role': 'system',
          'content':
              'You are an English writing & speaking coach. Fix grammar, translate any Chinese parts, '
              'and rewrite the user draft into natural English (level ${settings.englishLevel}).${_customPromptBlock(settings)} '
              'Respond ONLY in JSON: {"polished": "...", "explanation": "...(Chinese)"}',
        },
        {'role': 'user', 'content': draft},
      ],
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      if (parsed != null) {
        return AiPolishResult(
          polished: parsed['polished']?.toString() ?? draft,
          explanation: parsed['explanation']?.toString() ?? '',
        );
      }
    }

    final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(draft);
    if (hasCjk) {
      return const AiPolishResult(
        polished:
            "I'd like to share my thoughts on this topic more clearly and naturally.",
        explanation: '离线模拟润色：检测到中文草稿，已转换为常用口语过渡句（配置 API Key 后可精准直译你的原意）。',
      );
    }
    final normalized = draft.trim().replaceFirst(
      RegExp(r'^[a-z]'),
      draft.trim().isNotEmpty ? draft.trim()[0].toUpperCase() : '',
    );
    return AiPolishResult(
      polished: normalized.endsWith('.') || normalized.endsWith('?')
          ? normalized
          : '$normalized.',
      explanation: '离线模拟纠错：已规范首字母大写与句末标点；配置 API Key 后可进行深度语法与地道度润色。',
    );
  }

  Future<AiInputEvaluation> evaluateInput({
    required AppSettings settings,
    required String text,
    required String scenario,
  }) async {
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.3,
      messages: [
        {
          'role': 'system',
          'content':
              'Evaluate the learner English sentence for scenario "$scenario" (level ${settings.englishLevel}).${_customPromptBlock(settings)} '
              'Respond ONLY in JSON: {"grammar": 85, "naturalness": 80, "vocab": 78, "rewrite": "...", "critique": "...(Chinese)"}',
        },
        {'role': 'user', 'content': text},
      ],
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      if (parsed != null) {
        return AiInputEvaluation(
          grammarScore: (parsed['grammar'] as num?)?.toInt() ?? 85,
          naturalnessScore: (parsed['naturalness'] as num?)?.toInt() ?? 82,
          vocabScore: (parsed['vocab'] as num?)?.toInt() ?? 80,
          idiomaticRewrite: parsed['rewrite']?.toString() ?? text,
          critique: parsed['critique']?.toString() ?? '',
        );
      }
    }

    final words = text.trim().split(RegExp(r'\s+')).length;
    final bonus = words >= 8 ? 6 : 0;
    return AiInputEvaluation(
      grammarScore: 84 + bonus,
      naturalnessScore: 78 + bonus,
      vocabScore: 76 + bonus,
      idiomaticRewrite:
          "Actually, from my perspective, ${text.trim().replaceAll(RegExp(r'^[A-Z]'), text.trim().isNotEmpty ? text.trim()[0].toLowerCase() : '')}",
      critique: '离线评估：句意清晰。建议适当加入衔接词（如 Actually / From my perspective）提升口语自然度。',
    );
  }

  Future<List<AiReplySuggestion>> suggestReplies({
    required AppSettings settings,
    required String scenario,
    required List<ChatMessage> history,
  }) async {
    final lastAi =
        history.where((m) => m.role == 'assistant').lastOrNull?.content ?? '';
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.7,
      messages: [
        {
          'role': 'system',
          'content':
              'Given the last tutor message in scenario "$scenario", suggest 3 learner replies '
              '(基础, 自然, 进阶). Respond ONLY in JSON: {"items": [{"level": "基础", "text": "...", "zh": "..."}]}',
        },
        {'role': 'user', 'content': lastAi},
      ],
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      final items = parsed?['items'] as List?;
      if (items != null && items.isNotEmpty) {
        return items.map((e) {
          final m = e as Map<String, dynamic>;
          return AiReplySuggestion(
            level: m['level']?.toString() ?? '推荐',
            text: m['text']?.toString() ?? '',
            translationZh: m['zh']?.toString() ?? '',
          );
        }).toList();
      }
    }

    return const [
      AiReplySuggestion(
        level: '基础',
        text:
            "Honestly, it's been pretty busy, but I managed to learn something new.",
        translationZh: '老实说最近挺忙的，但我还是设法学了点新东西。',
      ),
      AiReplySuggestion(
        level: '自然',
        text: "I'm trying to stay consistent with a 15-minute daily routine.",
        translationZh: '我正在努力保持每天 15 分钟的固定练习节奏。',
      ),
      AiReplySuggestion(
        level: '进阶',
        text:
            "I've been streamlining my workflow so I can focus on high-impact tasks.",
        translationZh: '我一直在精简工作流，以便把精力集中在高价值任务上。',
      ),
    ];
  }

  Future<String> translateToZh({
    required AppSettings settings,
    required String englishText,
  }) async {
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.2,
      messages: [
        {
          'role': 'system',
          'content':
              'Translate the following English text into natural Simplified Chinese. Output only the translation.',
        },
        {'role': 'user', 'content': englishText},
      ],
    );
    if (raw != null && raw.trim().isNotEmpty) return raw.trim();
    return '（离线提示：配置第三方 API Key 后可实时翻译任意对话气泡内容）';
  }

  Future<AiTranslationEvaluation> evaluateTranslation({
    required AppSettings settings,
    required String direction,
    required String sourceText,
    required String userTranslation,
    required String defaultReference,
  }) async {
    final dirLabel = direction == 'zh2en' ? '中译英' : '英译中';
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.3,
      messages: [
        {
          'role': 'system',
          'content':
              'You are an English-Chinese translation coach. Respond ONLY in JSON: '
              '{"accuracy": 88, "naturalness": 84, "grammar": 90, '
              '"casual": "...", "formal": "...", "advanced": "...", '
              '"reference": "...", "feedback": "...(Chinese)"}',
        },
        {
          'role': 'user',
          'content': '方向: $dirLabel\n原文: $sourceText\n用户译文: $userTranslation',
        },
      ],
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      if (parsed != null) {
        return AiTranslationEvaluation(
          accuracyScore: (parsed['accuracy'] as num?)?.toInt() ?? 86,
          naturalnessScore: (parsed['naturalness'] as num?)?.toInt() ?? 84,
          grammarScore: (parsed['grammar'] as num?)?.toInt() ?? 88,
          casualVersion: parsed['casual']?.toString() ?? defaultReference,
          formalVersion: parsed['formal']?.toString() ?? defaultReference,
          advancedVersion: parsed['advanced']?.toString() ?? defaultReference,
          referenceTranslation:
              parsed['reference']?.toString() ?? defaultReference,
          feedback: parsed['feedback']?.toString() ?? '',
        );
      }
    }

    return AiTranslationEvaluation(
      accuracyScore: 85,
      naturalnessScore: 80,
      grammarScore: 88,
      casualVersion: defaultReference,
      formalVersion: defaultReference,
      advancedVersion: defaultReference,
      referenceTranslation: defaultReference,
      feedback:
          '本地离线批改模式：已为你保存翻译记录。在「设置 -> AI 配置」填入 API Key 后可生成三维评分与口语/正式/进阶三版改写。',
    );
  }

  Future<AiMnemonicResult> generateMnemonic({
    required AppSettings settings,
    required String word,
    required String meaningZh,
  }) async {
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.6,
      messages: [
        {
          'role': 'system',
          'content':
              'Create a concise Chinese memory hook (词根词缀/谐音/场景联想) and one practical bilingual example '
              'for the given English word. Respond ONLY in JSON: '
              '{"mnemonic": "...", "example_en": "...", "example_zh": "..."}',
        },
        {'role': 'user', 'content': 'Word: $word\nMeaning: $meaningZh'},
      ],
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      if (parsed != null) {
        return AiMnemonicResult(
          mnemonic: parsed['mnemonic']?.toString() ?? '',
          exampleEn: parsed['example_en']?.toString() ?? '',
          exampleZh: parsed['example_zh']?.toString() ?? '',
        );
      }
    }

    return AiMnemonicResult(
      mnemonic:
          '词义联想记忆：将 "$word"（$meaningZh）放入一个具体生活画面中复述 3 遍，效果比死记硬背更好。（配置 AI API Key 后可生成词根词缀拆解）',
      exampleEn:
          'Try to use "$word" naturally in your next English conversation.',
      exampleZh: '试着在下一次英文对话中自然地用出 "$word"。',
    );
  }

  Future<WritingCorrectionResult> correctTranslation({
    required AppSettings settings,
    required String direction,
    required String sourceText,
    required String userTranslation,
    String? referenceTranslation,
  }) async {
    final dirLabel = direction == 'zh2en' ? '中译英' : '英译中';
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.25,
      messages: [
        {
          'role': 'system',
          'content':
              'You are a meticulous $dirLabel translation & writing corrector (level ${settings.englishLevel}). '
              'Distinguish each issue\'s "kind": "correction" for actual errors (grammar, tense, spelling, wrong word/preposition), '
              'or "improvement" for already-correct phrasing that can be upgraded to sound more natural/idiomatic.${_customPromptBlock(settings)}${_qaPromptBlock(settings)} '
              'Return ONLY valid JSON: '
              '{"corrected": "...", "comment": "...(concise Chinese summary)", '
              '"issues": [{"kind": "correction|improvement", '
              '"category": "grammar|preposition|tense|vocabulary|spelling|style|other", '
              '"original": "exact substring from userTranslation", "suggestion": "replacement", '
              '"explanation": "...(Chinese)", '
              '"qa": {"question": "...(Chinese Q&A prompt for Anki flashcard)", "answer": "...(answer + key rule)", "typing": "optional short English answer <=20 chars"}}]}',
        },
        {
          'role': 'user',
          'content':
              '原文：$sourceText\n'
              '${referenceTranslation != null && referenceTranslation.isNotEmpty ? '参考译文：$referenceTranslation\n' : ''}'
              '用户译文：$userTranslation',
        },
      ],
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      if (parsed != null) {
        final rawIssues = parsed['issues'] as List? ?? [];
        final issues = rawIssues
            .map((item) {
              final m = item as Map<String, dynamic>;
              final rawQa = m['qa'] as Map<String, dynamic>?;
              final category = WritingIssueCategory.fromString(
                m['category']?.toString(),
              );
              final baseIssue = WritingIssue(
                kind: WritingIssueKind.fromString(
                  m['kind']?.toString(),
                  fallbackCategory: category,
                ),
                category: category,
                original: m['original']?.toString() ?? '',
                suggestion: m['suggestion']?.toString() ?? '',
                explanation: m['explanation']?.toString() ?? '',
                qa: rawQa != null
                    ? WritingQa(
                        question: rawQa['question']?.toString() ?? '',
                        answer: rawQa['answer']?.toString() ?? '',
                        typingAnswer: rawQa['typing']?.toString(),
                      )
                    : null,
              );
              return WritingIssue(
                kind: baseIssue.kind,
                category: baseIssue.category,
                original: baseIssue.original,
                suggestion: baseIssue.suggestion,
                explanation: baseIssue.explanation,
                qa: ensureIssueQa(baseIssue),
              );
            })
            .where((i) => _issueAnchoredIn(userTranslation, i))
            .toList();

        return WritingCorrectionResult(
          corrected: parsed['corrected']?.toString() ?? userTranslation,
          comment: parsed['comment']?.toString() ?? '',
          issues: issues,
        );
      }
    }

    // Rich offline fallback so PolyKoto-style diff + issue cards work out of the box.
    final trimmed = userTranslation.trim();
    if (referenceTranslation != null &&
        referenceTranslation.isNotEmpty &&
        trimmed.toLowerCase() != referenceTranslation.trim().toLowerCase()) {
      final words = trimmed.split(RegExp(r'\s+'));
      final sampleOriginal = words.length >= 3
          ? words.take(3).join(' ')
          : trimmed;
      final refWords = referenceTranslation.trim().split(RegExp(r'\s+'));
      final sampleSuggestion = refWords.length >= 3
          ? refWords.take(3).join(' ')
          : referenceTranslation.trim();

      final sampleIssue = WritingIssue(
        category: WritingIssueCategory.vocabulary,
        original: sampleOriginal,
        suggestion: sampleSuggestion,
        explanation: '参考表达更贴近母语者习惯，可对照右侧差异高亮查看具体改动。',
      );
      return WritingCorrectionResult(
        corrected: referenceTranslation.trim(),
        comment:
            '离线模拟批改：已对比参考译文生成逐词差异、问题标注与 Anki 问答数据；在「设置 -> AI 配置」中填入第三方 API Key 即可进行逐句精批。',
        issues: [
          WritingIssue(
            category: sampleIssue.category,
            original: sampleIssue.original,
            suggestion: sampleIssue.suggestion,
            explanation: sampleIssue.explanation,
            qa: ensureIssueQa(sampleIssue),
          ),
        ],
      );
    }

    return WritingCorrectionResult(
      corrected: trimmed,
      comment: '离线模拟批改：未发现明显结构问题，表达完整。',
      issues: const [],
    );
  }

  Future<List<WritingIssue>> extractChatKnowledgePoints({
    required AppSettings settings,
    required String scenario,
    required String userMessage,
  }) async {
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.3,
      messages: [
        {
          'role': 'system',
          'content':
              'Extract ALL distinct grammar, tense, plural, article, vocabulary, and natural-phrasing knowledge points '
              'from the learner English message (scenario: $scenario, level: ${settings.englishLevel}). '
              'Mark "kind" as "correction" for actual errors and "improvement" for natural-phrasing upgrades.${_customPromptBlock(settings)}${_qaPromptBlock(settings)} '
              'Return 2-4 focused items whenever possible. Respond ONLY in JSON:\n'
              '{"issues": [{"kind": "correction|improvement", '
              '"category": "grammar|preposition|tense|vocabulary|spelling|style|other", '
              '"original": "exact substring from userMessage", "suggestion": "better expression", '
              '"explanation": "concise Chinese explanation", '
              '"qa": {"question": "Chinese Q&A prompt for Anki", "answer": "answer + rule", "typing": "optional short English <=20 chars"}}]}',
        },
        {'role': 'user', 'content': userMessage},
      ],
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      final rawIssues = parsed?['issues'] as List?;
      if (rawIssues != null && rawIssues.isNotEmpty) {
        return rawIssues
            .map((item) {
              final m = item as Map<String, dynamic>;
              final rawQa = m['qa'] as Map<String, dynamic>?;
              final category = WritingIssueCategory.fromString(
                m['category']?.toString(),
              );
              final base = WritingIssue(
                kind: WritingIssueKind.fromString(
                  m['kind']?.toString(),
                  fallbackCategory: category,
                ),
                category: category,
                original: m['original']?.toString() ?? '',
                suggestion: m['suggestion']?.toString() ?? '',
                explanation: m['explanation']?.toString() ?? '',
                qa: rawQa != null
                    ? WritingQa(
                        question: rawQa['question']?.toString() ?? '',
                        answer: rawQa['answer']?.toString() ?? '',
                        typingAnswer: rawQa['typing']?.toString(),
                      )
                    : null,
              );
              return WritingIssue(
                kind: base.kind,
                category: base.category,
                original: base.original,
                suggestion: base.suggestion,
                explanation: base.explanation,
                qa: ensureIssueQa(base),
              );
            })
            .where((i) => _issueAnchoredIn(userMessage, i))
            .toList();
      }
    }

    final words = userMessage.trim().split(RegExp(r'\s+'));
    final firstPart = words.length > 3
        ? words.take(3).join(' ')
        : userMessage.trim();
    final lastPart = words.length > 5
        ? words.skip(words.length - 3).join(' ')
        : userMessage.trim();
    final i1 = WritingIssue(
      category: WritingIssueCategory.tense,
      original: firstPart,
      suggestion: firstPart,
      explanation:
          '知识点 1（时态/句首衔接）：检查过去时间状语是否搭配一般过去时，句首可加 Actually / Honestly 过渡。',
    );
    final i2 = WritingIssue(
      category: WritingIssueCategory.vocabulary,
      original: lastPart,
      suggestion: lastPart,
      explanation: '知识点 2（地道表达）：可替换为更自然的口语搭配；配置 AI API Key 后将按你这句话自动拆解全部知识点。',
    );
    return [
      WritingIssue(
        category: i1.category,
        original: i1.original,
        suggestion: i1.suggestion,
        explanation: i1.explanation,
        qa: ensureIssueQa(i1),
      ),
      if (lastPart != firstPart)
        WritingIssue(
          category: i2.category,
          original: i2.original,
          suggestion: i2.suggestion,
          explanation: i2.explanation,
          qa: ensureIssueQa(i2),
        ),
    ];
  }

  /// Runs one AI query. The AI picks one of [modes] as the question's type and
  /// answers in that type's style. Returns null when AI isn't configured or the
  /// request fails.
  Future<AiQueryResult?> query({
    required AppSettings settings,
    required List<AiQueryMode> modes,
    required String question,
  }) async {
    if (modes.isEmpty) return null;
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.4,
      maxTokens: 1500,
      timeout: const Duration(seconds: 60),
      messages: [
        {'role': 'system', 'content': _buildAiQuerySystemPrompt(settings, modes)},
        {'role': 'user', 'content': question.trim()},
      ],
    );
    if (raw == null) return null;

    final parsed = _tryParseJson(raw);
    final modeId = _resolveAiQueryModeId(
      parsed?['type']?.toString().trim(),
      modes,
    );
    if (parsed != null) {
      final answer = _cleanAiQueryText(parsed['answer']?.toString() ?? '');
      if (answer.isNotEmpty) {
        return AiQueryResult(
          answer: answer,
          modeId: modeId,
          cards: _parseAiQueryCards(parsed['cards'], modeId),
        );
      }
    }

    // Model ignored the JSON contract: show its text as the answer.
    final text = _cleanAiQueryText(raw);
    if (text.isEmpty) return null;
    return AiQueryResult(answer: text, modeId: modeId, cards: const []);
  }

  /// Removes Markdown fences, bold markers and leading heading hashes.
  String _cleanAiQueryText(String raw) {
    var text = raw.trim();
    text = text
        .replaceFirst(RegExp(r'^```[A-Za-z]*\s*'), '')
        .replaceFirst(RegExp(r'\s*```$'), '');
    text = text.replaceAll('**', '');
    text = text.replaceAll(RegExp(r'^[ \t]*#{1,6}[ \t]*', multiLine: true), '');
    return text.trim();
  }

  /// Skips malformed entries and keeps at most 5 cards.
  List<AiQueryCard> _parseAiQueryCards(Object? rawCards, String modeId) {
    if (rawCards is! List) return const [];
    final fallback = defaultCategoryForAiQueryMode(modeId);
    final cards = <AiQueryCard>[];
    for (final item in rawCards) {
      if (cards.length >= 5) break;
      if (item is! Map) continue;
      final question = item['question']?.toString().trim() ?? '';
      final answer = item['answer']?.toString().trim() ?? '';
      if (question.isEmpty || answer.isEmpty) continue;
      final rawCategory = item['category']?.toString().trim().toLowerCase();
      final category = _kKnownCategoryNames.contains(rawCategory)
          ? WritingIssueCategory.fromString(rawCategory)
          : fallback;
      final typing = item['typingAnswer']?.toString().trim();
      cards.add(
        AiQueryCard(
          question: question,
          answer: answer,
          typingAnswer: (typing == null || typing.isEmpty) ? null : typing,
          category: category,
        ),
      );
    }
    return cards;
  }
}
