import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
export 'package:lingox/core/services/ai_stream.dart'
    show AiCancelToken, AiStreamUpdate, AiUpdateCallback;
import 'package:lingox/core/crash/crash_http_client.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_stream.dart';
import 'package:lingox/core/services/chat_reply.dart';
import 'package:lingox/features/translation/translation_diff.dart';

/// Topic seeds for AI-generated practice questions (deduplicated).
const _kPromptTopicSeeds = [
  '日常生活',
  '职场沟通',
  '科技产品',
  '旅行出行',
  '健康运动',
  '个人理财',
  '饮食烹饪',
  '环境保护',
  '教育学习',
  '社交媒体',
  '人际关系',
  '城市交通',
  '历史文化',
  '心理情绪',
  '科学发现',
  '电影音乐',
  '体育赛事',
  '购物消费',
  '家庭育儿',
  '宠物动物',
  '天气季节',
  '新闻时事',
  '艺术设计',
  '创业商业',
  '法律常识',
  '医疗就诊',
  '住房租房',
  '节日习俗',
  '网络安全',
  '人工智能',
  '阅读写作',
  '自然风景',
  '志愿公益',
  '时间管理',
  '职业规划',
  '运动健身',
  '游戏娱乐',
  '交通出行',
  '餐厅点餐',
  '求职面试',
];

/// Sentence patterns for generated questions; one is picked per question.
const _kPromptPatterns = [
  '定语从句',
  '被动语态',
  '虚拟语气/条件句',
  '比较结构',
  '让步状语（although/even though）',
  '倒装',
  '非谓语动词',
  '常用短语动词',
  '习语/固定搭配',
  '强调句',
  '名词性从句',
  '时间状语从句',
  '因果表达',
  '情态动词推测',
  '并列与转折',
];

/// Simpler half of [_kPromptPatterns], used for level A2.
const _kSimplePromptPatterns = [
  '定语从句',
  '被动语态',
  '比较结构',
  '时间状语从句',
  '因果表达',
  '情态动词推测',
  '并列与转折',
  '常用短语动词',
];

const _kPromptLengthGuide = {
  'A2': '8–15 个汉字 / 6–12 个英文单词',
  'B1': '15–30 个汉字 / 10–18 个英文单词',
  'B2': '25–45 个汉字 / 15–25 个英文单词',
  'C1': '35–60 个汉字 / 20–35 个英文单词',
};

const _kPromptFormatError = 'AI 返回格式有误，请重试';

class GeneratedPromptsResult {
  final List<TranslationPrompt> prompts; // may be fewer than asked
  final String? error; // null on success; Chinese message otherwise
  const GeneratedPromptsResult(this.prompts, {this.error});
}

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

  /// Base form of the looked-up word (word type only, else '').
  final String headword;

  /// 5 中文助记 for [headword] (word type only, else empty).
  final List<String> mnemonics;

  const AiQueryResult({
    required this.answer,
    required this.modeId,
    required this.cards,
    this.headword = '',
    this.mnemonics = const [],
  });
}

/// One meaning of a term, grouped by part of speech (e.g. pos 'v.').
class CaptureSense {
  const CaptureSense({required this.pos, required this.meaning});

  final String pos;
  final String meaning;
}

/// Result of one 划词翻译 request.
class CaptureTranslation {
  const CaptureTranslation({
    required this.source,
    required this.sourceLang,
    required this.translation,
    this.isTerm = false,
    this.phonetic = '',
    this.senses = const [],
    this.exampleEn = '',
    this.exampleZh = '',
    this.note = '',
  });

  /// The text that was translated (trimmed, truncated).
  final String source;

  /// 'zh', 'en', another ISO code, or '' when unknown.
  final String sourceLang;
  final String translation;

  /// A single word or short phrase (about 4 words or 8 Chinese characters).
  final bool isTerm;

  /// IPA for English terms, pinyin for Chinese terms, otherwise ''.
  final String phonetic;

  /// At most 5 meanings for a term; empty otherwise.
  final List<CaptureSense> senses;
  final String exampleEn;
  final String exampleZh;

  /// One short usage note, optional.
  final String note;
}

/// System prompt for 划词翻译. [target] is 'auto', 'zh' or 'en'.
String _buildCaptureSystemPrompt(String target) {
  final direction = switch (target) {
    'zh' => '无论原文是什么语言，都翻译成自然、准确的简体中文。',
    'en' => '无论原文是什么语言，都翻译成自然、准确的英文。',
    _ => '如果原文主要是中文，就翻译成自然、准确的英文；否则翻译成自然、准确的简体中文。',
  };
  return '你是一名面向中文母语者的翻译助手，服务于划词翻译弹窗。$direction\n'
      '先判断原文是不是单词或短语（英文不超过约 4 个词，中文不超过约 8 个字）。'
      'isTerm 为 true 时：phonetic 给出音标（英文用 IPA，如 /əˈbriːv/；中文用带声调的拼音）；'
      'senses 按词性列出释义，最多 5 条（英文词的释义用中文，中文词的释义用英文，pos 用 n.、v.、adj.、adv. 等）；'
      'exampleEn 给一个简短的英文例句，exampleZh 给它的中文翻译。'
      'isTerm 为 false（句子或段落）时，phonetic、senses、exampleEn、exampleZh 都必须为空字符串或空数组。'
      'note 是一句简短的用法提示，没有则为空字符串。'
      'translation 必须保留原文的换行和段落结构。'
      'sourceLang 填原文语言的 ISO 代码，如 zh、en。'
      '输出格式（系统固定要求，必须遵守）：只返回一个 JSON 对象，不要输出 JSON 以外的任何文字，也不要使用 Markdown 代码块。'
      'JSON 结构如下：'
      '{"sourceLang": "zh", "translation": "译文", "isTerm": true, "phonetic": "", '
      '"senses": [{"pos": "v.", "meaning": "释义"}], "exampleEn": "", "exampleZh": "", "note": ""}';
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
    '"headword": "仅当类型为 word 时填写：所查英文单词或短语的原形；其他类型为空字符串", '
    '"mnemonics": ["仅当类型为 word 时填写：恰好 5 条针对 headword 的中文助记，每条不超过 60 个汉字，每条使用不同的记忆技巧，并以技巧名放在【】中作为开头，技巧从【词根词缀】【拆分联想】【谐音】【场景故事】【形近对比】中选取；若某种技巧确实不适用，可用【同源词】或【搭配记忆】代替；其他类型为空数组 []"], '
    '"cards": [{"question": "卡片正面：核心知识点本身（英文词/短语/句型）或清晰的中文提示；若用户指定了卡片形式则严格遵循用户要求", '
    '"answer": "完整但简洁的答案", '
    '"typingAnswer": "用于拼写练习的简短英文答案，没有则为空字符串", '
    '"category": "grammar|preposition|tense|vocabulary|spelling|style|other"}]}。'
    'cards 为 1-3 张最值得记忆的卡片（Anki 风格）；没有值得记忆的内容时 cards 为空数组 []。';

/// System prompt: preface, one block per type (id, name, 适用场景, 回答要求),
/// the fixed format contract, then the optional custom Q&A instructions.
String _buildAiQuerySystemPrompt(
  AppSettings settings,
  List<AiQueryMode> modes,
) {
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
  /// Consecutive 【易混词组句】 results per normalized word, this session.
  /// The default strategy prefers a confusable hook, and a model can find
  /// one for almost any word — without rotation strategy 2 would never
  /// run. After two confusable hooks in a row the next generation for
  /// that word is forced to strategy 2 (see [generateMnemonic]); a
  /// non-confusable result resets the streak. In-memory on purpose: it
  /// only steers repeated refreshes within the session.
  final Map<String, int> _confusableStreaks = {};

  String _normalizeBaseUrl(String raw) =>
      raw.trim().replaceAll(RegExp(r'/+$'), '');

  bool _isLocalOllama(String baseUrl) =>
      baseUrl.contains('localhost') || baseUrl.contains('127.0.0.1');

  bool _canCallRemote(AppSettings settings) =>
      settings.aiApiKey.trim().isNotEmpty || _isLocalOllama(settings.aiBaseUrl);

  bool isConfigured(AppSettings settings) => _canCallRemote(settings);

  Future<String?> _chatCompletion({
    required AppSettings settings,
    required List<Map<String, String>> messages,
    double temperature = 0.5,
    int? maxTokens,
    Duration timeout = const Duration(seconds: 25),
    AiUpdateEmitter? emitter,
    AiCancelToken? cancel,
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
    final uri = Uri.parse('$baseUrl/chat/completions');

    if (emitter == null || !emitter.enabled) {
      final client = CrashBreadcrumbClient(http.Client());
      try {
        final res = await client
            .post(uri, headers: headers, body: jsonEncode(body))
            .timeout(timeout);

        if (res.statusCode >= 200 && res.statusCode < 300) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          return (data['choices'] as List).first['message']['content']
              as String;
        }
      } catch (_) {
        return null;
      } finally {
        client.close();
      }
      return null;
    }

    final content = await _streamChatCompletion(
      uri: uri,
      headers: headers,
      body: body,
      timeout: timeout,
      onChunk: emitter.add,
      cancel: cancel,
    );
    if (content == null) {
      emitter.dispose();
    } else {
      emitter.finish();
    }
    return content;
  }

  /// Streaming variant of [_chatCompletion]. Sends `stream: true` and reads the
  /// SSE `data:` lines, calling [onChunk] with the accumulated text after each
  /// delta. [timeout] is the budget for the response headers (the first byte),
  /// then each chunk must arrive within [_streamIdleTimeout]. If the server
  /// answers with a plain JSON body instead (it ignored `stream`), that body is
  /// parsed as usual. Errors, timeouts and cancellation return null.
  Future<String?> _streamChatCompletion({
    required Uri uri,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    required Duration timeout,
    required void Function(String accumulated) onChunk,
    AiCancelToken? cancel,
  }) async {
    final client = CrashBreadcrumbClient(http.Client());
    Future<String?> run() async {
      try {
        final request = http.Request('POST', uri)
          ..headers.addAll(headers)
          ..body = jsonEncode({...body, 'stream': true});
        final response = await client
            .send(request)
            .timeout(aiStreamFirstByteTimeout ?? timeout);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        final contentType = response.headers['content-type'] ?? '';
        if (!contentType.toLowerCase().contains('text/event-stream')) {
          final res = await http.Response.fromStream(response).timeout(timeout);
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final content =
              (data['choices'] as List).first['message']['content'] as String;
          onChunk(content);
          return content;
        }
        return await _readSseContent(response.stream, onChunk: onChunk);
      } catch (_) {
        return null;
      }
    }

    try {
      if (cancel == null) return await run();
      return await Future.any<String?>([
        run(),
        cancel.whenCancelled.then<String?>((_) => null),
      ]);
    } finally {
      // Closing the client aborts the request and ends any pending read.
      client.close();
    }
  }

  /// Reads an SSE body and returns the accumulated `choices[0].delta.content`.
  /// Throws on an idle timeout or a broken stream (the caller maps it to null).
  Future<String?> _readSseContent(
    Stream<List<int>> bytes, {
    required void Function(String accumulated) onChunk,
  }) async {
    final lines = bytes.transform(utf8.decoder).transform(const LineSplitter());
    final iterator = StreamIterator(lines);
    final buffer = StringBuffer();
    try {
      while (await iterator.moveNext().timeout(aiStreamIdleTimeout)) {
        final line = iterator.current;
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty) continue;
        if (payload == '[DONE]') break;
        final Object? event;
        try {
          event = jsonDecode(payload);
        } catch (_) {
          continue;
        }
        if (event is! Map) continue;
        if (event['error'] != null) return null;
        final choices = event['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final first = choices.first;
        if (first is! Map) continue;
        final delta = first['delta'] ?? first['message'];
        final piece = delta is Map ? delta['content'] : null;
        if (piece is String && piece.isNotEmpty) {
          buffer.write(piece);
          onChunk(buffer.toString());
        }
      }
    } finally {
      await iterator.cancel();
    }
    return buffer.toString();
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
    Random? random,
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
    final globalStyle = effectiveChatGlobalPrompt(settings.chatGlobalPrompt);
    final lengthLine = settings.chatGlobalPrompt.trim().isEmpty
        ? 'Length for this reply: ${chatReplyShapeInstruction(pickChatReplyShape(random ?? Random()))}\n'
        : '';
    final chatMessages = <Map<String, String>>[
      {
        'role': 'system',
        'content':
            'Global style (applies to every conversation): $globalStyle\n'
            '$lengthLine'
            'You are an immersive English conversation partner. $personaRule$vocabHint\n'
            'STRICT RULE FOR IMMERSION:\n'
            '- "reply" MUST be 100% pure, natural, in-character English dialogue ONLY. Its length and tone follow the global style. '
            'To send several separate chat messages in one reply, put the exact token ||| between them (at most 3; most replies are a single message with no |||), e.g. "Wait, really?|||You did what?". '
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
    final emitter = AiUpdateEmitter(
      onUpdate,
      textKey: 'reply',
      listKey: 'issues',
    );
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
      temperature: 0.65,
      messages: chatMessages,
    );

    if (raw != null) {
      final parsed = _tryParseJson(raw);
      if (parsed != null) {
        // Main call returned proper JSON: use its reply + issues + feedback.
        return AiChatReply(
          reply: normalizeChatReply(parsed['reply']?.toString() ?? raw.trim()),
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
        reply: normalizeChatReply(parts.first),
        feedback:
            correctionParsed?['feedback']?.toString() ??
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final emitter = AiUpdateEmitter(onUpdate, textKey: 'polished');
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final emitter = AiUpdateEmitter(onUpdate, textKey: 'critique');
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final lastAi =
        history.where((m) => m.role == 'assistant').lastOrNull?.content ?? '';
    final emitter = AiUpdateEmitter(onUpdate, listKey: 'items');
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final emitter = AiUpdateEmitter(onUpdate);
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final dirLabel = direction == 'zh2en' ? '中译英' : '英译中';
    final emitter = AiUpdateEmitter(onUpdate, textKey: 'feedback');
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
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

  Future<AiMnemonicResult?> generateMnemonic({
    required AppSettings settings,
    required String word,
    required String meaningZh,
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final emitter = AiUpdateEmitter(onUpdate, textKey: 'mnemonic');
    // The strategy section comes from the active preset (built-in default
    // or a user-defined one); the JSON contract around it stays fixed. An
    // empty custom prompt (synced junk) falls back to the built-in. The
    // dictionary's stored confusables are deliberately not sent: the
    // default strategy finds the confusable itself, since the stored list
    // is incomplete and often not the pair learners actually mix up.
    final presetPrompt = settings.activeAiMnemonicPrompt.prompt.trim();
    final strategyPrompt = presetPrompt.isEmpty
        ? kDefaultAiMnemonicPromptPreset.prompt
        : presetPrompt;
    // Rotation (unmodified built-in default preset only): after two
    // confusable hooks in a row for this word, force strategy 2 this time
    // so repeated refreshes actually reach the root/scene hook. Custom
    // presets — and an edited default prompt — keep their own strategy
    // untouched and do not feed the streak.
    final isDefaultPreset =
        presetPrompt.isEmpty ||
        (settings.activeAiMnemonicPrompt.id ==
                kDefaultAiMnemonicPromptPreset.id &&
            settings.aiMnemonicDefaultPrompt.trim().isEmpty);
    final streakKey = normalizeAiWordKey(word);
    final forceRootScene =
        isDefaultPreset && (_confusableStreaks[streakKey] ?? 0) >= 2;
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
      temperature: 0.6,
      messages: [
        {
          'role': 'system',
          'content':
              '为给定英文词或词组生成一条简洁的中文记忆钩子（mnemonic）。'
              '只返回一个 JSON 对象：{"mnemonic": "..."}，不要代码块、不要额外文字。\n'
              '$strategyPrompt'
              '${forceRootScene ? '\n本次特别要求：不要使用策略1（易混词组句），也不要找任何易混词做对比；直接用策略2（词根词缀拆解或具体场景联想）生成，mnemonic 开头标注【词根拆解】或【场景联想】。' : ''}',
        },
        {'role': 'user', 'content': 'Word: $word\nMeaning: $meaningZh'},
      ],
    );

    // Failure/cancellation must surface as null (callers toast and do NOT
    // persist anything): never fabricate a canned mnemonic that would be
    // saved and synced as if the AI had produced it.
    if (raw == null) return null;
    final parsed = _tryParseJson(raw);
    String mnemonic = '';
    var exampleEn = '';
    var exampleZh = '';
    if (parsed != null) {
      mnemonic = parsed['mnemonic']?.toString().trim() ?? '';
      // Older replies may still include example fields; keep parsing them
      // for API compatibility even though the prompt no longer asks for
      // them (the stored AI助记 record is the mnemonic only).
      exampleEn = parsed['example_en']?.toString().trim() ?? '';
      exampleZh = parsed['example_zh']?.toString().trim() ?? '';
    } else {
      // Models occasionally ignore the JSON instruction and answer with the
      // hook as plain text; accept that instead of throwing it away.
      final plain = cleanAiText(raw).trim();
      if (plain.isNotEmpty &&
          !plain.startsWith('{') &&
          !plain.startsWith('[')) {
        mnemonic = plain;
      }
    }
    if (mnemonic.isEmpty) return null;
    if (isDefaultPreset) {
      if (mnemonic.startsWith('【易混词组句】')) {
        _confusableStreaks[streakKey] =
            (_confusableStreaks[streakKey] ?? 0) + 1;
      } else {
        _confusableStreaks.remove(streakKey);
      }
    }
    return AiMnemonicResult(
      mnemonic: mnemonic,
      exampleEn: exampleEn,
      exampleZh: exampleZh,
    );
  }

  /// Rewrites a user-drafted AI助记 strategy [draft] into a polished,
  /// directly usable prompt (the “优化提示词” button in the preset
  /// editor). Returns null when AI is not configured or unusable; the
  /// caller keeps the draft then.
  Future<String?> optimizeMnemonicPrompt({
    required AppSettings settings,
    required String draft,
  }) async {
    if (!_canCallRemote(settings) || draft.trim().isEmpty) return null;
    final raw = await _chatCompletion(
      settings: settings,
      temperature: 0.4,
      messages: [
        {
          'role': 'system',
          'content':
              '你是一位提示词优化专家。把用户给出的助记策略草稿改写成一条简洁、明确、可直接执行的提示词：'
              '保留用户意图和全部关键约束，删掉含糊和重复的表述，让 AI 在实际生成时知道先做什么、什么时候换策略。'
              '这条提示词会被拼进系统提示，用于让 AI 为中文学习者给一个英文单词或词组生成一条助记；'
              'JSON 输出格式由系统固定，不要把输出格式写进提示词。'
              '只输出优化后的提示词正文，不要解释、标题或代码围栏。',
        },
        {'role': 'user', 'content': draft.trim()},
      ],
    );
    final text = raw?.trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// Generates the dictionary-detail categories for one word (AI完善):
  /// phonetic, senses, examples, collocations, synonyms, antonyms, family,
  /// decomposition (only when the word genuinely breaks down),
  /// confusables, phrases and irregular forms — deliberately no mnemonics
  /// (those are the separate AI助记 action). Returns null when AI is not
  /// configured or the reply cannot be used.
  ///
  /// [existingContext] is what the offline dictionary already provides,
  /// keyed by the same category names; [missingCategories] lists the
  /// categories still missing. When given, the prompt forbids repeating the
  /// existing categories/items and asks only for the missing ones (the
  /// caller also prunes any duplicates from the reply).
  Future<Map<String, dynamic>?> enrichWord({
    required AppSettings settings,
    required String word,
    String? meaningZhHint,
    Map<String, dynamic> existingContext = const {},
    List<String> missingCategories = const [],
    bool exampleMustContainWord = false,
    void Function(Map<String, dynamic> partial)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    if (!_canCallRemote(settings) || word.trim().isEmpty) return null;
    final emitter = AiUpdateEmitter(
      onUpdate == null
          ? null
          : (u) {
              final partial = normalizeAiEnrichment(partialJsonMap(u.raw));
              if (partial.isNotEmpty) onUpdate(partial);
            },
    );
    final hint = (meaningZhHint ?? '').trim();
    // Forced examples (spelling practice) must be generated even when the
    // dictionary already has examples, so drop `examples` from the
    // "already exists, do not generate" context; otherwise the prompt tells
    // the model both "examples already exist, don't generate" and "return
    // at least one example".
    final existingForPrompt = Map<String, dynamic>.of(existingContext);
    if (exampleMustContainWord) existingForPrompt.remove('examples');
    final hasExisting = existingForPrompt.isNotEmpty;
    final onlyMissing = hasExisting && missingCategories.isNotEmpty;
    final existingRule = onlyMissing
        ? '词典已有信息如下（JSON，键为类别名）：${jsonEncode(existingForPrompt)}。'
              '只能补全缺失类别：${missingCategories.join('、')}。'
              '已有类别一律不要生成（留空数组或省略键），'
              '列表类别（collocations/synonyms/antonyms/family/confusables/phrases/examples）'
              '只能给出已有列表之外的条目，禁止与已有信息重复。'
        : '';
    // Spelling practice blanks the headword out of an example, so a forced
    // example must use the headword itself — an inflected-only example
    // (went for go, exemplifies for exemplify) cannot be blanked.
    final exampleRule = exampleMustContainWord
        ? 'examples 至少返回一条，其 en 必须原样包含单词「${word.trim()}」'
              '（词形用原形，不要只用它的过去式、复数、-ing 等屈折形式），'
              '以便挖空出题。'
        : '';
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
      temperature: 0.4,
      maxTokens: 1600,
      timeout: const Duration(seconds: 45),
      messages: [
        {
          'role': 'system',
          'content':
              '你是一名面向中文母语者的英语词典编辑。根据给定英文单词补全词典信息，'
              '只返回一个 JSON 对象，不要 Markdown 代码块，不要任何额外文字。'
              '键固定为：phonetic（string 音标）、senses（array of {"pos":string,"meaning":string}，'
              '义项用中文，最多5条）、examples（array of {"en":string,"zh":string}，最多2条）、'
              'collocations（string 数组，最多5个）、synonyms（string 数组，最多5个）、'
              'antonyms（string 数组，最多3个）、family（string 数组，最多5个派生/同族词）、'
              'decomposition（object 或 null，仅当单词能明确拆成前缀/词根/后缀或复合成分时填 '
              '{"parts":[{"text":string,"role":string,"meaningZh":string}],"summary":string}，'
              'parts 按拼写顺序列出每一部分（如 disable 拆为 dis + able），role 用中文（前缀/词根/后缀/复合成分），'
              'meaningZh 说明该部分在本词中的含义，summary 用中文说明各部分组合后如何得到词义；'
              '不可拆或拆了会误导的词填 null）、'
              'confusables（array of {"word":string,"meaningZh":string}，最多4个易混词）、'
              'phrases（array of {"phrase":string,"meaningZh":string,"exampleEn":string,"exampleZh":string}，'
              '最多3个含该词的短语或短语动词）、irregular（object 或 null，仅不规则动词时填 '
              '{"past":[...],"participle":[...]}，否则 null）。不要生成助记口诀。'
              '不确定的类别留空数组，宁缺毋滥，不要编造明显错误的信息。'
              '$existingRule'
              '$exampleRule',
        },
        {
          'role': 'user',
          'content':
              'Word: ${word.trim()}'
              '${hint.isEmpty ? '' : '\n已知中文义项参考：$hint'}',
        },
      ],
    );
    if (raw == null) return null;
    final normalized = normalizeAiEnrichment(_tryParseJson(raw));
    return normalized.isEmpty ? null : normalized;
  }

  /// Normalizes a decoded AI完善 reply into the stored enrich map: only the
  /// known categories, trimmed/deduped/capped, empty categories omitted.
  static Map<String, dynamic> normalizeAiEnrichment(Object? decoded) {
    if (decoded is! Map) return const {};

    String str(Object? v) => v?.toString().trim() ?? '';

    List<String> strings(Object? v, int cap) {
      if (v is! List) return const [];
      final out = <String>[];
      for (final e in v) {
        final s = str(e);
        if (s.isNotEmpty && !out.contains(s)) out.add(s);
        if (out.length >= cap) break;
      }
      return out;
    }

    List<Map<String, dynamic>> maps(
      Object? v,
      int cap,
      String requiredKey,
      List<String> keys,
    ) {
      if (v is! List) return const [];
      final out = <Map<String, dynamic>>[];
      for (final e in v) {
        if (e is! Map) continue;
        final item = <String, dynamic>{};
        for (final k in keys) {
          final s = str(e[k]);
          if (s.isNotEmpty) item[k] = s;
          // Accept snake_case aliases for the example fields.
          if (k == 'exampleEn') {
            final alias = str(e['example_en']);
            if (alias.isNotEmpty) item[k] = alias;
          }
          if (k == 'exampleZh') {
            final alias = str(e['example_zh']);
            if (alias.isNotEmpty) item[k] = alias;
          }
          if (k == 'meaningZh') {
            final alias = str(e['meaning']) + str(e['zh']);
            if (!item.containsKey(k) && alias.isNotEmpty) item[k] = alias;
          }
        }
        if ((item[requiredKey] as String?)?.isNotEmpty ?? false) {
          out.add(item);
        }
        if (out.length >= cap) break;
      }
      return out;
    }

    final out = <String, dynamic>{};
    final phonetic = str(decoded['phonetic']);
    if (phonetic.isNotEmpty) out['phonetic'] = phonetic;
    final senses = maps(decoded['senses'], 5, 'meaning', ['pos', 'meaning']);
    if (senses.isNotEmpty) out['senses'] = senses;
    final examples = maps(decoded['examples'], 2, 'en', ['en', 'zh']);
    if (examples.isNotEmpty) out['examples'] = examples;
    void putStrings(String key, Object? v, int cap) {
      final list = strings(v, cap);
      if (list.isNotEmpty) out[key] = list;
    }

    putStrings('collocations', decoded['collocations'], 5);
    putStrings('synonyms', decoded['synonyms'], 5);
    putStrings('antonyms', decoded['antonyms'], 3);
    putStrings('family', decoded['family'], 5);
    final decompositionRaw = decoded['decomposition'];
    if (decompositionRaw is Map) {
      final rawParts = decompositionRaw['parts'];
      if (rawParts is List) {
        final parts = <Map<String, dynamic>>[];
        for (final e in rawParts) {
          if (e is! Map) continue;
          final item = <String, dynamic>{};
          for (final k in ['text', 'role', 'meaningZh']) {
            final s = str(e[k]);
            if (s.isNotEmpty) item[k] = s;
          }
          if ((item['text'] as String?)?.isNotEmpty ?? false) {
            parts.add(item);
          }
          if (parts.length >= 5) break;
        }
        if (parts.isNotEmpty) {
          final summary = str(decompositionRaw['summary']);
          out['decomposition'] = {
            'parts': parts,
            if (summary.isNotEmpty) 'summary': summary,
          };
        }
      }
    }
    final confusables = maps(decoded['confusables'], 4, 'word', [
      'word',
      'meaningZh',
    ]);
    if (confusables.isNotEmpty) out['confusables'] = confusables;
    final phrases = maps(decoded['phrases'], 3, 'phrase', [
      'phrase',
      'meaningZh',
      'exampleEn',
      'exampleZh',
    ]);
    if (phrases.isNotEmpty) out['phrases'] = phrases;
    final irregularRaw = decoded['irregular'];
    if (irregularRaw is Map) {
      final past = strings(irregularRaw['past'], 3);
      final participle = strings(
        irregularRaw['participle'] ?? irregularRaw['pastParticiple'],
        3,
      );
      if (past.isNotEmpty && participle.isNotEmpty) {
        out['irregular'] = {'past': past, 'participle': participle};
      }
    }
    return out;
  }

  Future<List<DictExample>> generateExamples({
    required AppSettings settings,
    required String word,
    required String meaningZh,
    int count = 2,
    AiCancelToken? cancel,
  }) async {
    if (count <= 0 || word.trim().isEmpty) return [];
    if (!isConfigured(settings)) return [];
    try {
      final w = word.trim().toLowerCase();
      // Loose acceptance check: keep a sentence if it contains the full word
      // or the first 3 characters of any of its tokens (so inflected forms
      // like "abandoned" for "abandon" pass, as does "took off" for
      // "take off" via the "off" token).
      final prefixes = <String>[
        for (final token in w.split(RegExp(r'\s+')))
          if (token.length >= 3) token.substring(0, 3),
      ];
      if (prefixes.isEmpty) prefixes.add(w);

      final raw = await _chatCompletion(
        settings: settings,
        emitter: AiUpdateEmitter(null),
        cancel: cancel,
        temperature: 0.7,
        messages: [
          {
            'role': 'system',
            'content':
                'Write $count natural, everyday English example sentences (8–20 words each) that use the given English word or phrase (any inflected form) in the given meaning, each with a fluent Simplified Chinese translation. Different sentence patterns. Respond ONLY in JSON: {"examples":[{"en":"...","zh":"..."}]}',
          },
          {'role': 'user', 'content': 'Word: $word\nMeaning: $meaningZh'},
        ],
      );
      if (raw == null) return [];

      final parsed = _tryParseJson(raw);
      final items = parsed?['examples'];
      if (parsed == null || items is! List) return [];

      final results = <DictExample>[];
      final seenEn = <String>{};
      for (final item in items) {
        if (item is! Map) continue;
        final en = item['en']?.toString().trim() ?? '';
        final zh = item['zh']?.toString().trim() ?? '';
        if (en.isEmpty || zh.isEmpty) continue;
        final enLower = en.toLowerCase();
        final containsWord =
            enLower.contains(w) || prefixes.any(enLower.contains);
        if (!containsWord) continue;
        if (!seenEn.add(enLower)) continue;
        results.add(DictExample(en: en, zh: zh, ai: true));
      }
      return results.take(count).toList();
    } catch (_) {
      return [];
    }
  }

  /// What [word] means in [sentence] and a Chinese translation of the whole
  /// sentence, for the 划词翻译 popup's 原句 block. Null when AI isn't
  /// configured, either field comes back empty, or the request fails.
  Future<({String meaning, String translation})?> contextMeaning({
    required AppSettings settings,
    required String word,
    required String sentence,
    AiCancelToken? cancel,
  }) async {
    if (word.trim().isEmpty || sentence.trim().isEmpty) return null;
    if (!isConfigured(settings)) return null;
    try {
      final raw = await _chatCompletion(
        settings: settings,
        emitter: AiUpdateEmitter(null),
        cancel: cancel,
        temperature: 0.2,
        maxTokens: 400,
        timeout: const Duration(seconds: 30),
        messages: [
          {
            'role': 'system',
            'content':
                '你是英语学习助手。用户给出一个词或短语以及它所在的原句。请判断它在这个句子里的具体含义。只返回 JSON：{"meaning":"该词在此句中的中文意思，简短，不超过20字","translation":"整句的自然中文翻译"}。如果该词是中文，meaning 给出对应的英文表达。不要输出 JSON 以外的任何文字。',
          },
          {'role': 'user', 'content': 'Word: $word\nSentence: $sentence'},
        ],
      );
      if (raw == null) return null;
      final parsed = _tryParseJson(raw);
      if (parsed == null) return null;
      final meaning = parsed['meaning']?.toString().trim() ?? '';
      final translation = parsed['translation']?.toString().trim() ?? '';
      if (meaning.isEmpty || translation.isEmpty) return null;
      return (meaning: meaning, translation: translation);
    } catch (_) {
      return null;
    }
  }

  /// Generates `count` fresh translation practice questions. Each question gets
  /// its own random topic (or a random angle on [topic]) and sentence pattern,
  /// plus a random nonce, so repeated calls differ. [avoid] lists sources that
  /// were already practiced; the most recent 60 are sent to the model.
  Future<GeneratedPromptsResult> generateTranslationPrompts({
    required AppSettings settings,
    required String direction,
    required String level,
    required int count,
    String topic = '',
    List<String> avoid = const [],
    Random? random,
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    if (!_canCallRemote(settings)) {
      return const GeneratedPromptsResult(
        [],
        error: '请先在「设置 → AI 配置」中填写 API Key',
      );
    }
    final n = count.clamp(1, 10).toInt();
    final rng = random ?? Random();
    final userTopic = topic.trim();
    final dirLabel = direction == 'zh2en' ? '中译英' : '英译中';

    final topicPicks = userTopic.isNotEmpty
        ? List<String>.filled(n, userTopic)
        : (List<String>.of(_kPromptTopicSeeds)..shuffle(rng)).take(n).toList();
    final patternPool = level == 'A2'
        ? _kSimplePromptPatterns
        : _kPromptPatterns;
    final patternPicks = [
      for (var i = 0; i < n; i++) patternPool[rng.nextInt(patternPool.length)],
    ];

    // Dedupe the avoid list; keys cover every entry and are also used to drop
    // duplicate items from the reply.
    final seenKeys = <String>{};
    final avoidLines = <String>[];
    for (final raw in avoid) {
      final key = TranslationPrompt.normalizeSource(raw);
      if (key.isEmpty || !seenKeys.add(key)) continue;
      if (avoidLines.length < 60) {
        final text = raw.trim();
        avoidLines.add(text.length > 80 ? text.substring(0, 80) : text);
      }
    }

    final nonce = String.fromCharCodes(
      List.generate(6, (_) => 97 + rng.nextInt(26)),
    );
    final user = StringBuffer()
      ..writeln('请生成 $n 道$dirLabel练习题，CEFR 等级 $level。')
      ..writeln('随机标记：$nonce（仅用于区分每次请求，无需体现在内容中）')
      ..writeln(
        '句长参考：${_kPromptLengthGuide[level] ?? _kPromptLengthGuide['B1']}',
      )
      ..writeln()
      ..writeln('逐题要求（按序号一一对应，每题都必须同时符合主题和句型）：');
    for (var i = 0; i < n; i++) {
      final angle = userTopic.isNotEmpty ? '（从「$userTopic」下一个不同的场景或角度出发）' : '';
      user.writeln('${i + 1}. 主题：${topicPicks[i]}；句型：${patternPicks[i]}$angle');
    }
    if (avoidLines.isNotEmpty) {
      user
        ..writeln()
        ..writeln('已经出过的题目（不要重复，也不要只做同义改写）：');
      for (var i = 0; i < avoidLines.length; i++) {
        user.writeln('${i + 1}. ${avoidLines[i]}');
      }
    }

    final system =
        '你是资深的英语教学出题专家。请为「$dirLabel」翻译练习生成 $n 个彼此独立的练习句。'
        '方向说明：中译英时，source 为自然的简体中文，reference 为地道的英文译文；'
        '英译中时，source 为自然的英文，reference 为地道的简体中文译文。'
        '难度为 CEFR $level 级别。每题必须贴合分配给它的主题与句型，句子要自然、真实、符合日常语境，'
        '避免教科书式的套话与陈词滥调。不同题目之间不得共享同一场景，句子开头要多样化。'
        '只返回 JSON，格式为 {"items": [{"source": "...", "reference": "...", "topic": "简短的中文主题标签"}]}，不要输出其他内容。'
        '${_customPromptBlock(settings)}';

    final emitter = AiUpdateEmitter(onUpdate, listKey: 'items');
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
      temperature: 0.9,
      timeout: const Duration(seconds: 60),
      messages: [
        {'role': 'system', 'content': system},
        {'role': 'user', 'content': user.toString()},
      ],
    );
    if (raw == null) {
      return const GeneratedPromptsResult([], error: '生成失败，请检查网络或 AI 配置后重试');
    }
    final rawItems = _tryParseJson(raw)?['items'];
    if (rawItems is! List) {
      return const GeneratedPromptsResult([], error: _kPromptFormatError);
    }

    final now = DateTime.now();
    final micros = now.microsecondsSinceEpoch;
    final prompts = <TranslationPrompt>[];
    for (final item in rawItems) {
      if (prompts.length >= n) break;
      if (item is! Map) continue;
      final source = (item['source'] ?? '').toString().trim();
      final reference = (item['reference'] ?? '').toString().trim();
      if (source.isEmpty || reference.isEmpty) continue;
      if (!seenKeys.add(TranslationPrompt.normalizeSource(source))) continue;
      final index = prompts.length;
      final itemTopic = (item['topic'] ?? '').toString().trim();
      prompts.add(
        TranslationPrompt(
          id: 'gen-$micros-$index',
          level: level,
          direction: direction,
          source: source,
          reference: reference,
          topic: itemTopic.isNotEmpty ? itemTopic : topicPicks[index],
          generated: true,
          createdAt: now,
        ),
      );
    }
    if (prompts.isEmpty) {
      return const GeneratedPromptsResult([], error: _kPromptFormatError);
    }
    return GeneratedPromptsResult(prompts);
  }

  Future<WritingCorrectionResult> correctTranslation({
    required AppSettings settings,
    required String direction,
    required String sourceText,
    required String userTranslation,
    String? referenceTranslation,
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final dirLabel = direction == 'zh2en' ? '中译英' : '英译中';
    final emitter = AiUpdateEmitter(
      onUpdate,
      textKey: 'comment',
      listKey: 'issues',
    );
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    final emitter = AiUpdateEmitter(onUpdate, listKey: 'issues');
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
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
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    if (modes.isEmpty) return null;
    final emitter = AiUpdateEmitter(
      onUpdate,
      textKey: 'answer',
      listKey: 'cards',
    );
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
      temperature: 0.4,
      maxTokens: 2000,
      timeout: const Duration(seconds: 60),
      messages: [
        {
          'role': 'system',
          'content': _buildAiQuerySystemPrompt(settings, modes),
        },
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
          headword: modeId == 'word'
              ? (parsed['headword']?.toString().trim() ?? '')
              : '',
          mnemonics: modeId == 'word'
              ? _parseAiQueryMnemonics(parsed['mnemonics'])
              : const [],
        );
      }
    }

    // Model ignored the JSON contract: show its text as the answer.
    final text = _cleanAiQueryText(raw);
    if (text.isEmpty) return null;
    return AiQueryResult(answer: text, modeId: modeId, cards: const []);
  }

  /// Answers a follow-up question about a [StudyCard] during review.
  ///
  /// Returns Markdown split into independent sections by blank lines so the
  /// caller can cherry-pick blocks to append to `card.back`. Returns null when
  /// [question] is empty, AI is unconfigured, or the request fails/cancels.
  Future<String?> askCardSupplement({
    required AppSettings settings,
    required StudyCard card,
    required String question,
    List<({String role, String content})> history = const [],
    void Function(String partial)? onChunk,
    AiCancelToken? cancel,
  }) async {
    final trimmed = question.trim();
    if (trimmed.isEmpty || !_canCallRemote(settings)) return null;

    final backPreview = card.back.trim();
    final systemPrompt =
        '''
你是一位英语学习助教，正在帮助学习者补充一张记忆卡片（分类：${card.category.labelZh}）。
卡片正面：${card.front.trim()}
卡片当前背面：${backPreview.isEmpty ? '（暂无）' : backPreview}

请用简洁清晰的中文 + 英文 Markdown 回答学习者的问题。
要求：
1. 将不同维度的内容（如释义补充、地道例句、易混词辨析、词根助记、固定搭配等）分成相互独立的段落，段落之间用空行分隔，方便学习者逐段勾选加入卡片。
2. 不要输出寒暄或多余开场白，直接给出实用内容。''';

    final messages = <Map<String, String>>[
      {'role': 'system', 'content': systemPrompt},
      for (final h in history) {'role': h.role, 'content': h.content},
      {'role': 'user', 'content': trimmed},
    ];

    if (onChunk == null) {
      return _chatCompletion(
        settings: settings,
        messages: messages,
        temperature: 0.4,
        maxTokens: 1200,
        timeout: const Duration(seconds: 45),
        cancel: cancel,
      );
    }

    final baseUrl = _normalizeBaseUrl(settings.aiBaseUrl);
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (settings.aiApiKey.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${settings.aiApiKey.trim()}';
    }
    final body = <String, dynamic>{
      'model': settings.aiModel,
      'messages': messages,
      'temperature': 0.4,
      'max_tokens': 1200,
      'enable_thinking': false,
      'reasoning_effort': 'none',
    };
    return _streamChatCompletion(
      uri: Uri.parse('$baseUrl/chat/completions'),
      headers: headers,
      body: body,
      timeout: const Duration(seconds: 45),
      onChunk: onChunk,
      cancel: cancel,
    );
  }

  /// Translates a selection for the 划词翻译 popup. [target] is 'auto'
  /// (Chinese to English, anything else to Chinese), 'zh' or 'en'. Returns null
  /// when AI isn't configured, the text is empty, or the request fails.
  Future<CaptureTranslation?> captureTranslate({
    required AppSettings settings,
    required String text,
    String target = 'auto',
    void Function(AiStreamUpdate update)? onUpdate,
    AiCancelToken? cancel,
  }) async {
    var source = text.trim();
    if (source.isEmpty) return null;
    if (source.length > 4000) source = source.substring(0, 4000);
    final emitter = AiUpdateEmitter(
      onUpdate,
      textKey: 'translation',
      listKey: 'senses',
    );
    final raw = await _chatCompletion(
      settings: settings,
      emitter: emitter,
      cancel: cancel,
      temperature: 0.2,
      maxTokens: 1200,
      timeout: const Duration(seconds: 45),
      messages: [
        {'role': 'system', 'content': _buildCaptureSystemPrompt(target)},
        {'role': 'user', 'content': source},
      ],
    );
    if (raw == null) return null;

    final parsed = _tryParseJson(raw);
    if (parsed == null) {
      // Model ignored the JSON contract: show its text as the translation.
      final text = _cleanAiQueryText(raw);
      if (text.isEmpty) return null;
      return CaptureTranslation(
        source: source,
        sourceLang: '',
        translation: text,
      );
    }

    String field(String key) => parsed[key]?.toString().trim() ?? '';
    final translation = field('translation');
    if (translation.isEmpty) return null;

    final rawTerm = parsed['isTerm'];
    final isTerm =
        rawTerm == true || rawTerm?.toString().trim().toLowerCase() == 'true';
    final senses = <CaptureSense>[];
    final rawSenses = parsed['senses'];
    if (rawSenses is List) {
      for (final item in rawSenses) {
        if (senses.length >= 5) break;
        if (item is! Map) continue;
        final meaning = item['meaning']?.toString().trim() ?? '';
        if (meaning.isEmpty) continue;
        senses.add(
          CaptureSense(
            pos: item['pos']?.toString().trim() ?? '',
            meaning: meaning,
          ),
        );
      }
    }

    return CaptureTranslation(
      source: source,
      sourceLang: field('sourceLang').toLowerCase(),
      translation: translation,
      isTerm: isTerm,
      phonetic: field('phonetic'),
      senses: senses,
      exampleEn: field('exampleEn'),
      exampleZh: field('exampleZh'),
      note: field('note'),
    );
  }

  String _cleanAiQueryText(String raw) => cleanAiText(raw);

  /// Skips malformed entries and keeps at most 5 cards.
  /// Trimmed, non-empty, de-duplicated 助记 texts, at most 8.
  List<String> _parseAiQueryMnemonics(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    for (final item in raw) {
      final text = item?.toString().trim() ?? '';
      if (text.isEmpty || out.contains(text)) continue;
      out.add(text);
      if (out.length == 8) break;
    }
    return out;
  }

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
