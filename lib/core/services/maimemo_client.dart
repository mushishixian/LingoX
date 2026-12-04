import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/models/models.dart';

class MaiMemoTestResult {
  final bool ok;
  final int latencyMs;
  final MaiMemoStudyProgress? progress;
  final String message;

  const MaiMemoTestResult({
    required this.ok,
    required this.latencyMs,
    this.progress,
    required this.message,
  });
}

class MaiMemoClient {
  final Queue<DateTime> _recentRequests = Queue<DateTime>();

  String resolveBaseUrl(AppSettings settings) {
    final custom = settings.maimemoBaseUrl.trim().replaceAll(
      RegExp(r'/+$'),
      '',
    );
    if (custom.isNotEmpty) return custom;
    return kIsWeb ? 'http://localhost:18081' : 'https://open.maimemo.com';
  }

  void _enforceRateLimit() {
    final now = DateTime.now();
    while (_recentRequests.isNotEmpty &&
        now.difference(_recentRequests.first) > const Duration(seconds: 10)) {
      _recentRequests.removeFirst();
    }
    if (_recentRequests.length >= 15) {
      throw StateError('触发本地频控保护（10秒内最多15次），请稍后再试');
    }
    _recentRequests.addLast(now);
  }

  Map<String, String> _headers(String token) => {
    'Accept': 'application/json',
    'Content-Type': 'application/json',
    'Authorization': 'Bearer ${token.trim()}',
  };

  Future<Map<String, dynamic>> _request(
    AppSettings settings,
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final token = settings.maimemoToken.trim();
    if (token.isEmpty) {
      throw StateError('请先在「设置 -> 墨墨 API」填入 Token');
    }
    _enforceRateLimit();

    final uri = Uri.parse('${resolveBaseUrl(settings)}$path');
    final headers = _headers(token);
    late final http.Response res;
    if (method == 'GET') {
      res = await http
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));
    } else {
      res = await http
          .post(uri, headers: headers, body: jsonEncode(body ?? {}))
          .timeout(const Duration(seconds: 15));
    }

    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode < 200 ||
        res.statusCode >= 300 ||
        decoded['success'] == false) {
      final errs =
          (decoded['errors'] as List?)?.join('; ') ?? 'HTTP ${res.statusCode}';
      throw StateError(errs.isEmpty ? '请求失败 (${res.statusCode})' : errs);
    }
    return (decoded['data'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  }

  Future<MaiMemoTestResult> testConnection(AppSettings settings) async {
    if (settings.maimemoToken.trim().isEmpty) {
      return const MaiMemoTestResult(
        ok: false,
        latencyMs: 0,
        message: '请先填入墨墨开放 API Token',
      );
    }
    final sw = Stopwatch()..start();
    try {
      final data = await _request(
        settings,
        'POST',
        '/open/api/v1/memo/study/get_study_progress',
        body: {},
      );
      sw.stop();
      final p = data['progress'] as Map<String, dynamic>? ?? {};
      final progress = MaiMemoStudyProgress(
        finished: (p['finished'] as num?)?.toInt() ?? 0,
        total: (p['total'] as num?)?.toInt() ?? 0,
        studyTimeMs: (p['study_time'] as num?)?.toInt() ?? 0,
      );
      return MaiMemoTestResult(
        ok: true,
        latencyMs: sw.elapsedMilliseconds,
        progress: progress,
        message:
            '连接成功 (${sw.elapsedMilliseconds} ms) · 今日进度 ${progress.finished}/${progress.total}',
      );
    } catch (e) {
      sw.stop();
      return MaiMemoTestResult(
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        message: '连接失败: $e',
      );
    }
  }

  Future<List<MaiMemoTodayItem>> getTodayItems(
    AppSettings settings, {
    int limit = 20,
    bool onlyUnfinished = true,
  }) async {
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/study/get_today_items',
      body: {if (onlyUnfinished) 'is_finished': false, 'limit': limit},
    );
    final items = data['today_items'] as List? ?? [];
    return items
        .map((raw) {
          final m = raw as Map<String, dynamic>;
          return MaiMemoTodayItem(
            vocId: m['voc_id']?.toString() ?? '',
            spelling: m['voc_spelling']?.toString() ?? '',
            order: (m['order'] as num?)?.toInt() ?? 0,
            isNew: m['is_new'] == true,
            isFinished: m['is_finished'] == true,
          );
        })
        .where((e) => e.spelling.isNotEmpty)
        .toList();
  }

  Future<MaiMemoVocab?> queryVocabulary(
    AppSettings settings,
    String spelling,
  ) async {
    final clean = spelling.trim();
    if (clean.isEmpty) return null;
    final encoded = Uri.encodeQueryComponent(clean);
    final data = await _request(
      settings,
      'GET',
      '/open/api/v1/memo/vocabulary?spelling=$encoded',
    );
    final voc = data['voc'] as Map<String, dynamic>?;
    if (voc == null) return null;
    return MaiMemoVocab(
      id: voc['id']?.toString() ?? '',
      spelling: voc['spelling']?.toString() ?? clean,
    );
  }

  Future<int> addWordsToStudy(
    AppSettings settings,
    List<String> vocIds, {
    bool advance = false,
  }) async {
    if (vocIds.isEmpty) return 0;
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/study/add_words',
      body: {
        'words': [
          for (final id in vocIds) {'id': id},
        ],
        'advance': advance,
      },
    );
    return (data['added_count'] as num?)?.toInt() ?? 0;
  }

  Future<List<MaiMemoNotepad>> listNotepads(
    AppSettings settings, {
    int limit = 20,
  }) async {
    final data = await _request(
      settings,
      'GET',
      '/open/api/v1/memo/notepads?limit=$limit',
    );
    final list = data['notepads'] as List? ?? [];
    return list.map((raw) {
      final m = raw as Map<String, dynamic>;
      return MaiMemoNotepad(
        id: m['id']?.toString() ?? '',
        title: m['title']?.toString() ?? '',
        brief: m['brief']?.toString() ?? '',
        status: m['status']?.toString() ?? '',
        tags:
            (m['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      );
    }).toList();
  }

  Future<void> createPhrase(
    AppSettings settings, {
    required String vocId,
    required String phrase,
    required String interpretation,
    List<String> tags = const ['LingoX'],
    String origin = 'LingoX',
  }) async {
    await _request(
      settings,
      'POST',
      '/open/api/v1/memo/phrases',
      body: {
        'phrase': {
          'voc_id': vocId,
          'phrase': phrase,
          'interpretation': interpretation,
          'tags': tags,
          'origin': origin,
        },
      },
    );
  }

  Future<MaiMemoSyncResult> syncWordWithExample(
    AppSettings settings, {
    required String word,
    String? exampleEn,
    String? exampleZh,
  }) async {
    try {
      final voc = await queryVocabulary(settings, word);
      if (voc == null || voc.id.isEmpty) {
        return MaiMemoSyncResult(ok: false, message: '墨墨词库未找到 "$word"');
      }

      final added = await addWordsToStudy(settings, [voc.id]);
      var detail = added > 0 ? '已加入墨墨学习计划' : '单词已在墨墨学习计划中';

      if (exampleEn != null && exampleEn.trim().isNotEmpty) {
        await createPhrase(
          settings,
          vocId: voc.id,
          phrase: exampleEn.trim(),
          interpretation: (exampleZh != null && exampleZh.trim().isNotEmpty)
              ? exampleZh.trim()
              : '来自 LingoX 对话/翻译语境',
        );
        detail += '，并同步语境例句';
      }

      return MaiMemoSyncResult(ok: true, message: detail);
    } catch (e) {
      return MaiMemoSyncResult(ok: false, message: '同步墨墨失败: $e');
    }
  }

  Future<void> createNote(
    AppSettings settings, {
    required String vocId,
    required String note,
    String noteType = 'AI 助记',
  }) async {
    await _request(
      settings,
      'POST',
      '/open/api/v1/memo/notes',
      body: {
        'note': {'voc_id': vocId, 'note_type': noteType, 'note': note},
      },
    );
  }

  Future<MaiMemoSyncResult> syncMnemonicNote(
    AppSettings settings, {
    required String word,
    required String note,
  }) async {
    try {
      final voc = await queryVocabulary(settings, word);
      if (voc == null || voc.id.isEmpty) {
        return MaiMemoSyncResult(ok: false, message: '墨墨词库未找到 "$word"');
      }
      await createNote(settings, vocId: voc.id, note: note);
      return const MaiMemoSyncResult(ok: true, message: '已将助记写回墨墨');
    } catch (e) {
      return MaiMemoSyncResult(ok: false, message: '写回助记失败: $e');
    }
  }

  Future<int> advanceStudy(AppSettings settings, List<String> vocIds) async {
    if (vocIds.isEmpty) return 0;
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/study/advance_study',
      body: {'voc_ids': vocIds},
    );
    return (data['advanced_count'] as num?)?.toInt() ?? 0;
  }

  Future<MaiMemoSyncResult> advanceWordBySpelling(
    AppSettings settings,
    String word,
  ) async {
    try {
      final voc = await queryVocabulary(settings, word);
      if (voc == null || voc.id.isEmpty) {
        return MaiMemoSyncResult(ok: false, message: '墨墨词库未找到 "$word"');
      }
      final count = await advanceStudy(settings, [voc.id]);
      return MaiMemoSyncResult(
        ok: true,
        message: count > 0 ? '已在墨墨中安排提前复习' : '该词尚未加入墨墨学习计划或已安排',
      );
    } catch (e) {
      return MaiMemoSyncResult(ok: false, message: '提前复习失败: $e');
    }
  }

  Future<MaiMemoNotepad> createNotepad(
    AppSettings settings, {
    required String title,
    required String content,
    String brief = '由 LingoX 导出的生词本',
    List<String> tags = const ['LingoX'],
  }) async {
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/notepads',
      body: {
        'notepad': {
          'status': 'PUBLISHED',
          'title': title,
          'brief': brief,
          'content': content,
          'tags': tags,
        },
      },
    );
    final np = data['notepad'] as Map<String, dynamic>? ?? {};
    return MaiMemoNotepad(
      id: np['id']?.toString() ?? '',
      title: np['title']?.toString() ?? title,
      brief: np['brief']?.toString() ?? brief,
      status: np['status']?.toString() ?? 'PUBLISHED',
      tags: (np['tags'] as List?)?.map((e) => e.toString()).toList() ?? tags,
    );
  }

  Future<List<MaiMemoStudyRecord>> queryStudyRecords(
    AppSettings settings, {
    String? tag,
    int limit = 20,
  }) async {
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/study/query_study_records',
      body: {if (tag != null && tag.isNotEmpty) 'tags': tag, 'limit': limit},
    );
    final rawList =
        (data['study_records'] as List?) ??
        (data['records'] as List?) ??
        const [];
    return rawList
        .map((raw) {
          final m = raw as Map<String, dynamic>;
          return MaiMemoStudyRecord(
            vocId: m['voc_id']?.toString() ?? '',
            spelling: m['voc_spelling']?.toString() ?? '',
            studyCount: (m['study_count'] as num?)?.toInt() ?? 0,
            lastResponse: m['last_response']?.toString(),
            nextStudyDate: m['next_study_date']?.toString(),
            tags: m['tags']?.toString() ?? '',
          );
        })
        .where((e) => e.spelling.isNotEmpty)
        .toList();
  }
}
