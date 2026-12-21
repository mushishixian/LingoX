import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/crash/crash_http_client.dart';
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

  /// Injectable clock for the local rate limiter (tests pass a fake).
  final DateTime Function() _clock;

  MaiMemoClient({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  String resolveBaseUrl(AppSettings settings) {
    final custom = settings.maimemoBaseUrl.trim().replaceAll(
      RegExp(r'/+$'),
      '',
    );
    if (custom.isNotEmpty) return custom;
    return kIsWeb ? 'http://localhost:18081' : 'https://open.maimemo.com';
  }

  /// Local guard against the official limits (20/10 s, 40/60 s, 2000/5 h):
  /// at most 15 requests per 10 s and 35 per 60 s.
  void _enforceRateLimit() {
    final now = _clock();
    while (_recentRequests.isNotEmpty &&
        now.difference(_recentRequests.first) > const Duration(seconds: 60)) {
      _recentRequests.removeFirst();
    }
    final inLast10s = _recentRequests
        .where((t) => now.difference(t) <= const Duration(seconds: 10))
        .length;
    if (inLast10s >= 15) {
      throw StateError('触发本地频控保护（10秒内最多15次），请稍后再试');
    }
    if (_recentRequests.length >= 35) {
      throw StateError('触发本地频控保护（60秒内最多35次），请稍后再试');
    }
    _recentRequests.addLast(now);
  }

  Map<String, String> _headers(String token) => {
    'Accept': 'application/json',
    'Content-Type': 'application/json',
    'Authorization': 'Bearer ${token.trim()}',
  };

  /// Formats one entry of the API `errors` array: prefers `info`, then `msg`,
  /// then `code`. Plain strings are used as-is.
  static String _formatError(Object? error) {
    if (error is Map) {
      for (final key in const ['info', 'msg', 'code']) {
        final value = error[key]?.toString().trim() ?? '';
        if (value.isNotEmpty) return value;
      }
      return '';
    }
    return error?.toString().trim() ?? '';
  }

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
    final client = CrashBreadcrumbClient(http.Client());
    try {
      if (method == 'GET') {
        res = await client
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 15));
      } else {
        res = await client
            .post(uri, headers: headers, body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 15));
      }
    } finally {
      client.close();
    }

    final Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(res.body) as Map<String, dynamic>;
    } on FormatException {
      throw StateError('请求失败 (HTTP ${res.statusCode})');
    }
    if (res.statusCode < 200 ||
        res.statusCode >= 300 ||
        decoded['success'] == false) {
      final errs = (decoded['errors'] as List?)
              ?.map(_formatError)
              .where((e) => e.isNotEmpty)
              .join('; ') ??
          '';
      throw StateError(errs.isEmpty ? '请求失败 (HTTP ${res.statusCode})' : errs);
    }
    return (decoded['data'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  }

  /// Today's planned study quota (`finished`/`total`). The daily review/new
  /// cap in 墨墨 settings drives `total`; the due pool from [getTodayItems]
  /// can be much larger (the overflow rolls to later days).
  Future<MaiMemoStudyProgress> getStudyProgress(AppSettings settings) async {
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/study/get_study_progress',
      body: {},
    );
    final p = data['progress'] as Map<String, dynamic>? ?? {};
    return MaiMemoStudyProgress(
      finished: (p['finished'] as num?)?.toInt() ?? 0,
      total: (p['total'] as num?)?.toInt() ?? 0,
      studyTimeMs: (p['study_time'] as num?)?.toInt() ?? 0,
    );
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
      final progress = await getStudyProgress(settings);
      sw.stop();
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

  /// All words due today (the due pool, in 墨墨 queue order). This can far
  /// exceed today's planned quota ([getStudyProgress] `total`, driven by the
  /// daily cap in settings); callers wanting today's plan take the first
  /// `total` items.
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
            firstResponse: m['first_response']?.toString(),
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
    final found = await _lookupVocabs(settings, [clean]);
    return found[clean.toLowerCase()];
  }

  /// Trims, drops empties and de-duplicates case-insensitively, keeping the
  /// first spelling seen.
  static List<String> _uniqueSpellings(List<String> spellings) {
    final seen = <String>{};
    final unique = <String>[];
    for (final raw in spellings) {
      final clean = raw.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) unique.add(clean);
    }
    return unique;
  }

  /// Batch lookup via `memo/vocabulary/query` (chunks of 1000). Unknown
  /// spellings are absent from the result. Keys are lower-cased spellings.
  Future<Map<String, MaiMemoVocab>> _lookupVocabs(
    AppSettings settings,
    List<String> spellings,
  ) async {
    final unique = _uniqueSpellings(spellings);
    final found = <String, MaiMemoVocab>{};
    for (var start = 0; start < unique.length; start += 1000) {
      final chunk = unique.skip(start).take(1000).toList();
      final data = await _request(
        settings,
        'POST',
        '/open/api/v1/memo/vocabulary/query',
        body: {'spellings': chunk},
      );
      final list = data['voc'] as List? ?? const [];
      for (final raw in list) {
        final m = raw as Map<String, dynamic>;
        final id = m['id']?.toString() ?? '';
        final spelling = m['spelling']?.toString().trim() ?? '';
        if (id.isEmpty || spelling.isEmpty) continue;
        found[spelling.toLowerCase()] = MaiMemoVocab(
          id: id,
          spelling: spelling,
        );
      }
    }
    return found;
  }

  /// Batch lookup of vocabulary ids. Returns lower-cased spelling -> id;
  /// spellings unknown to 墨墨 are absent.
  Future<Map<String, String>> lookupVocabularyIds(
    AppSettings settings,
    List<String> spellings,
  ) async {
    final vocs = await _lookupVocabs(settings, spellings);
    return {for (final e in vocs.entries) e.key: e.value.id};
  }

  /// Looks up [spellings] (one query request), then adds the found words to
  /// the study plan (one add_words request per 1000 ids).
  Future<AddWordsReport> addWordsBySpelling(
    AppSettings settings,
    List<String> spellings, {
    bool advance = false,
  }) async {
    final unique = _uniqueSpellings(spellings);
    if (unique.isEmpty) {
      return const AddWordsReport(
        requested: 0,
        found: 0,
        added: 0,
        notFound: <String>[],
      );
    }
    final vocs = await _lookupVocabs(settings, unique);
    final ids = <String>{};
    final notFound = <String>[];
    for (final s in unique) {
      final voc = vocs[s.toLowerCase()];
      if (voc == null) {
        notFound.add(s);
      } else {
        ids.add(voc.id);
      }
    }
    final idList = ids.toList();
    var added = 0;
    for (var start = 0; start < idList.length; start += 1000) {
      added += await addWordsToStudy(
        settings,
        idList.skip(start).take(1000).toList(),
        advance: advance,
      );
    }
    return AddWordsReport(
      requested: unique.length,
      found: ids.length,
      added: added,
      notFound: notFound,
    );
  }

  /// Returns up to [limit] non-empty note texts the user wrote for [spelling].
  /// Returns [] (after one lookup request) when the word is unknown.
  Future<List<String>> getMyNotes(
    AppSettings settings,
    String spelling, {
    int limit = 10,
  }) async {
    final clean = spelling.trim();
    if (clean.isEmpty || limit <= 0) return const [];
    final voc = (await _lookupVocabs(settings, [clean]))[clean.toLowerCase()];
    if (voc == null) return const [];
    final data = await _request(
      settings,
      'GET',
      '/open/api/v1/memo/notes?voc_id=${Uri.encodeQueryComponent(voc.id)}',
    );
    final list = data['notes'] as List? ?? const [];
    final notes = <String>[];
    for (final raw in list) {
      if (notes.length >= limit) break;
      final text = (raw as Map<String, dynamic>)['note']?.toString().trim() ?? '';
      if (text.isNotEmpty) notes.add(text);
    }
    return notes;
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

  /// Lists notepads. The API caps `limit` at 10 per request, so this pages
  /// through with `limit=10&offset=N`, stopping at a short or empty page.
  /// [limit] is the total maximum (default 100, at most 10 pages).
  Future<List<MaiMemoNotepad>> listNotepads(
    AppSettings settings, {
    int limit = 100,
  }) async {
    const pageSize = 10;
    const maxPages = 10;
    final maxTotal = limit.clamp(1, pageSize * maxPages).toInt();
    final notepads = <MaiMemoNotepad>[];
    for (var page = 0; page < maxPages && notepads.length < maxTotal; page++) {
      final data = await _request(
        settings,
        'GET',
        '/open/api/v1/memo/notepads?limit=$pageSize&offset=${page * pageSize}',
      );
      final list = data['notepads'] as List? ?? [];
      for (final raw in list) {
        if (notepads.length >= maxTotal) break;
        final m = raw as Map<String, dynamic>;
        notepads.add(
          MaiMemoNotepad(
            id: m['id']?.toString() ?? '',
            title: m['title']?.toString() ?? '',
            brief: m['brief']?.toString() ?? '',
            status: m['status']?.toString() ?? '',
            tags:
                (m['tags'] as List?)?.map((e) => e.toString()).toList() ??
                const [],
          ),
        );
      }
      if (list.length < pageSize) break;
    }
    return notepads;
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

  static const _beijingOffset = Duration(hours: 8);

  /// The Beijing (UTC+8) calendar day containing [instant], as a UTC-midnight
  /// DateTime so that day arithmetic is exact.
  static DateTime _beijingDay(DateTime instant) {
    final shifted = instant.toUtc().add(_beijingOffset);
    return DateTime.utc(shifted.year, shifted.month, shifted.day);
  }

  /// Formats [day] as `yyyy-MM-ddTHH:mm:ss+08:00` at 00:00:00 (start of day)
  /// or 23:59:59 (end of day) Beijing time.
  static String _beijingStamp(DateTime day, {required bool endOfDay}) {
    String two(int v) => v.toString().padLeft(2, '0');
    final date =
        '${day.year.toString().padLeft(4, '0')}-${two(day.month)}-${two(day.day)}';
    final time = endOfDay ? '23:59:59' : '00:00:00';
    return '${date}T$time+08:00';
  }

  Future<int> _countStudyRecords(
    AppSettings settings,
    Map<String, dynamic> filter,
  ) async {
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/study/query_study_records',
      body: {...filter, 'as_count': true},
    );
    return (data['count'] as num?)?.toInt() ?? 0;
  }

  /// Today's progress plus plan-wide and upcoming due counts. Due windows are
  /// Beijing calendar days: tomorrow, and tomorrow through the next 7 days.
  Future<MaiMemoPlanSummary> getPlanSummary(
    AppSettings settings, {
    DateTime? now,
  }) async {
    final progress = await getStudyProgress(settings);

    final today = _beijingDay(now ?? DateTime.now());
    final tomorrow = today.add(const Duration(days: 1));
    final weekEnd = tomorrow.add(const Duration(days: 6));

    final planTotal = await _countStudyRecords(settings, const {});
    final dueTomorrow = await _countStudyRecords(settings, {
      'next_study_date': {
        'start': _beijingStamp(tomorrow, endOfDay: false),
        'end': _beijingStamp(tomorrow, endOfDay: true),
      },
    });
    final dueNext7Days = await _countStudyRecords(settings, {
      'next_study_date': {
        'start': _beijingStamp(tomorrow, endOfDay: false),
        'end': _beijingStamp(weekEnd, endOfDay: true),
      },
    });

    return MaiMemoPlanSummary(
      todayFinished: progress.finished,
      todayTotal: progress.total,
      dueTomorrow: dueTomorrow,
      dueNext7Days: dueNext7Days,
      planTotal: planTotal,
    );
  }

  /// Study records due between today and today + [days] (Beijing time).
  Future<List<MaiMemoStudyRecord>> getUpcomingWords(
    AppSettings settings, {
    int days = 3,
    int limit = 20,
    DateTime? now,
  }) async {
    final today = _beijingDay(now ?? DateTime.now());
    final end = today.add(Duration(days: days));
    final data = await _request(
      settings,
      'POST',
      '/open/api/v1/memo/study/query_study_records',
      body: {
        'next_study_date': {
          'start': _beijingStamp(today, endOfDay: false),
          'end': _beijingStamp(end, endOfDay: true),
        },
        'limit': limit,
      },
    );
    return _parseStudyRecords(data);
  }

  static List<MaiMemoStudyRecord> _parseStudyRecords(
    Map<String, dynamic> data,
  ) {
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
            addDate: m['add_date']?.toString(),
            firstStudyDate: m['first_study_date']?.toString(),
            lastStudyDate: m['last_study_date']?.toString(),
            tags: m['tags']?.toString() ?? '',
          );
        })
        .where((e) => e.spelling.isNotEmpty)
        .toList();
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
    return _parseStudyRecords(data);
  }

  /// 墨墨 study records for [spellings] (chunks of 1000), keyed by lower-cased
  /// spelling. Spellings not in the user's 墨墨 plan are absent.
  Future<Map<String, MaiMemoStudyRecord>> studyRecordsBySpellings(
    AppSettings settings,
    List<String> spellings,
  ) async {
    final unique = _uniqueSpellings(spellings);
    if (unique.isEmpty) return {};
    final found = <String, MaiMemoStudyRecord>{};
    for (var start = 0; start < unique.length; start += 1000) {
      final chunk = unique.skip(start).take(1000).toList();
      final data = await _request(
        settings,
        'POST',
        '/open/api/v1/memo/study/query_study_records',
        body: {'spellings': chunk, 'limit': 1000},
      );
      for (final record in _parseStudyRecords(data)) {
        found[record.spelling.toLowerCase()] = record;
      }
    }
    return found;
  }

  /// Every 墨墨 sticking (STICKING) word. The API has no offset, so pages of
  /// 1000 are walked by next_study_date (inclusive start = last record's date),
  /// de-duplicated by voc_id. [onProgress] reports (fetched, total).
  Future<({List<MaiMemoStudyRecord> words, int total})> fetchAllStickingWords(
    AppSettings settings, {
    void Function(int fetched, int total)? onProgress,
  }) async {
    final total = await _countStudyRecords(settings, const {'tags': 'STICKING'});
    final byId = <String, MaiMemoStudyRecord>{};
    String? start;
    for (var pageNum = 0; pageNum < 50; pageNum++) {
      final data = await _request(
        settings,
        'POST',
        '/open/api/v1/memo/study/query_study_records',
        body: {
          'tags': 'STICKING',
          'limit': 1000,
          if (start != null) 'next_study_date': {'start': start},
        },
      );
      final page = _parseStudyRecords(data);
      var added = 0;
      for (final record in page) {
        final before = byId.length;
        byId.putIfAbsent(record.vocId, () => record);
        if (byId.length > before) added++;
      }
      onProgress?.call(byId.length, total);
      if (page.length < 1000) break;
      if (byId.length >= total) break;
      if (added == 0) break;
      final lastDate = page.last.nextStudyDate;
      if (lastDate == null || lastDate.isEmpty) break;
      start = lastDate;
    }
    return (words: byId.values.toList(), total: total);
  }
}
