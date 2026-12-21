import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:lingox/core/crash/crash_http_client.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/services/pb_http_client.dart';

class PocketBaseException implements Exception {
  final String message;
  final int? statusCode;

  const PocketBaseException(this.message, {this.statusCode});

  bool get isAuthError => statusCode == 401 || statusCode == 403;

  @override
  String toString() => message;
}

class PocketBaseAuthResult {
  final String token;
  final String userId;
  final String email;

  const PocketBaseAuthResult({
    required this.token,
    required this.userId,
    required this.email,
  });
}

class PocketBaseClient {
  static const defaultBaseUrl = 'https://pb.mushishixian.space';
  static const _timeout = Duration(seconds: 15);
  static const _syncCollection = 'sync_items';

  final bool _ownsHttp;
  http.Client _http;

  PocketBaseClient({http.Client? httpClient})
    : _ownsHttp = httpClient == null,
      _http = httpClient ?? CrashBreadcrumbClient(createPbHttpClient());

  /// Drops the underlying HTTP connection pool and opens a fresh client.
  /// Called after timeouts or when resuming from mobile background so zombie
  /// keep-alive TCP sockets are aborted immediately instead of stalling the
  /// next sync.
  void resetConnection() {
    if (!_ownsHttp) return;
    final previous = _http;
    _http = CrashBreadcrumbClient(createPbHttpClient());
    previous.close();
  }

  void close() {
    if (!_ownsHttp) return;
    _http.close();
  }

  /// Expiry (`exp`) of a PocketBase JWT auth token, or null when [token] is
  /// not a JWT carrying an `exp` claim (e.g. test doubles).
  static DateTime? tokenExpiry(String token) {
    final parts = token.trim().split('.');
    if (parts.length != 3) return null;
    try {
      var payload = parts[1];
      final remainder = payload.length % 4;
      if (remainder > 0) payload += '=' * (4 - remainder);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(payload)));
      if (decoded is Map<String, dynamic>) {
        final exp = (decoded['exp'] as num?)?.toInt();
        if (exp != null) {
          return DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true);
        }
      }
    } catch (_) {
      // Not a decodable JWT payload.
    }
    return null;
  }

  String normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultBaseUrl;
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  Uri _uri(
    String baseUrl,
    String path, [
    Map<String, String>? queryParameters,
  ]) {
    final base = Uri.parse(normalizeBaseUrl(baseUrl));
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final fullPath = base.path.isEmpty || base.path == '/'
        ? normalizedPath
        : '${base.path.replaceAll(RegExp(r'/+$'), '')}$normalizedPath';
    return base.replace(path: fullPath, queryParameters: queryParameters);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    Uri uri, {
    String? token,
    Map<String, dynamic>? body,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': token,
    };

    late final http.Response resp;
    final client = _http;
    try {
      final encoded = body != null ? jsonEncode(body) : null;
      resp = await switch (method) {
        'GET' => client.get(uri, headers: headers).timeout(_timeout),
        'POST' =>
          client.post(uri, headers: headers, body: encoded).timeout(_timeout),
        'PATCH' =>
          client.patch(uri, headers: headers, body: encoded).timeout(_timeout),
        'DELETE' => client.delete(uri, headers: headers).timeout(_timeout),
        _ => throw ArgumentError('Unsupported HTTP method: $method'),
      };
    } on TimeoutException {
      resetConnection();
      throw const PocketBaseException('网络请求超时，请检查网络连接');
    } catch (e) {
      throw PocketBaseException('网络请求失败：$e');
    }

    Map<String, dynamic> decoded = const {};
    if (resp.body.isNotEmpty) {
      try {
        final raw = jsonDecode(resp.body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}
    }

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return decoded;
    }

    final msg = decoded['message']?.toString().trim();
    final dataMap = decoded['data'];
    var detail = '';
    if (dataMap is Map && dataMap.isNotEmpty) {
      final parts = <String>[];
      for (final entry in dataMap.entries) {
        final v = entry.value;
        if (v is Map && v['message'] != null) {
          parts.add('${entry.key}: ${v['message']}');
        }
      }
      if (parts.isNotEmpty) detail = ' (${parts.join(', ')})';
    }
    throw PocketBaseException(
      ((msg != null && msg.isNotEmpty) ? msg : 'HTTP ${resp.statusCode}') +
          detail,
      statusCode: resp.statusCode,
    );
  }

  Future<String> health(String baseUrl) async {
    final data = await _send('GET', _uri(baseUrl, '/api/health'));
    return data['message']?.toString() ?? 'API is healthy.';
  }

  Future<PocketBaseAuthResult> authWithPassword(
    String baseUrl, {
    required String email,
    required String password,
  }) async {
    final data = await _send(
      'POST',
      _uri(baseUrl, '/api/collections/users/auth-with-password'),
      body: {'identity': email.trim(), 'password': password},
    );
    final token = data['token'] as String? ?? '';
    final record = data['record'] as Map<String, dynamic>? ?? const {};
    final userId = record['id'] as String? ?? '';
    final recordEmail = record['email'] as String? ?? email.trim();
    if (token.isEmpty || userId.isEmpty) {
      throw const PocketBaseException('登录响应缺少 token 或用户信息');
    }
    return PocketBaseAuthResult(
      token: token,
      userId: userId,
      email: recordEmail,
    );
  }

  Future<PocketBaseAuthResult> registerAndAuth(
    String baseUrl, {
    required String email,
    required String password,
  }) async {
    final trimmedEmail = email.trim();
    await _send(
      'POST',
      _uri(baseUrl, '/api/collections/users/records'),
      body: {
        'email': trimmedEmail,
        'password': password,
        'passwordConfirm': password,
      },
    );
    return authWithPassword(baseUrl, email: trimmedEmail, password: password);
  }

  Future<PocketBaseAuthResult> authRefresh(String baseUrl, String token) async {
    final data = await _send(
      'POST',
      _uri(baseUrl, '/api/collections/users/auth-refresh'),
      token: token,
    );
    final nextToken = data['token'] as String? ?? '';
    final record = data['record'] as Map<String, dynamic>? ?? const {};
    final userId = record['id'] as String? ?? '';
    final email = record['email'] as String? ?? '';
    if (nextToken.isEmpty || userId.isEmpty) {
      throw const PocketBaseException('刷新登录态失败');
    }
    return PocketBaseAuthResult(token: nextToken, userId: userId, email: email);
  }

  /// Lists sync items newer than [updatedAfter] (the last-seen remote
  /// `updated` cursor). The filter is `>=` (not `>`): PocketBase stamps
  /// `updated` at second precision, so several items rewritten in the same
  /// second the cursor was taken from would otherwise be skipped forever,
  /// since a later sync only asks for strictly newer rows. Re-fetching the
  /// cursor row itself is harmless: the sync service dedupes by composite
  /// key and the LWW check ignores rows that are not newer locally.
  Future<List<SyncItemRecord>> listSyncItems(
    String baseUrl,
    String token, {
    String? updatedAfter,
    bool Function()? isCancelled,
    void Function(int page, int totalPages)? onPage,
  }) async {
    final results = <SyncItemRecord>[];
    var page = 1;
    while (true) {
      if (isCancelled?.call() ?? false) break;
      final query = <String, String>{
        'page': page.toString(),
        'perPage': '200',
        'sort': 'updated',
        if (updatedAfter != null && updatedAfter.isNotEmpty)
          'filter': 'updated>="${_escapeFilter(updatedAfter)}"',
      };
      final data = await _send(
        'GET',
        _uri(baseUrl, '/api/collections/$_syncCollection/records', query),
        token: token,
      );
      final rawItems = data['items'] as List? ?? const [];
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          results.add(SyncItemRecord.fromPocketBase(raw));
        } else if (raw is Map) {
          results.add(
            SyncItemRecord.fromPocketBase(
              raw.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
      final totalPages = (data['totalPages'] as num?)?.toInt() ?? 1;
      onPage?.call(page, totalPages);
      if (page >= totalPages || rawItems.isEmpty) break;
      page++;
    }
    return results;
  }

  Future<SyncItemRecord?> findSyncItem(
    String baseUrl,
    String token, {
    required String entityType,
    required String syncKey,
  }) async {
    final filter =
        'entity_type="${_escapeFilter(entityType)}" && sync_key="${_escapeFilter(syncKey)}"';
    final data = await _send(
      'GET',
      _uri(baseUrl, '/api/collections/$_syncCollection/records', {
        'page': '1',
        'perPage': '1',
        'filter': filter,
      }),
      token: token,
    );
    final rawItems = data['items'] as List? ?? const [];
    if (rawItems.isEmpty) return null;
    final first = rawItems.first;
    if (first is Map<String, dynamic>) {
      return SyncItemRecord.fromPocketBase(first);
    }
    if (first is Map) {
      return SyncItemRecord.fromPocketBase(
        first.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  Future<SyncItemRecord> upsertSyncItem(
    String baseUrl,
    String token, {
    required String ownerId,
    required SyncItemRecord item,
    String? existingRecordId,
  }) async {
    final body = <String, dynamic>{
      'owner': ownerId,
      'entity_type': item.entityType,
      'sync_key': item.syncKey,
      'payload': item.payload,
      'deleted': item.deleted,
      'client_updated_at': item.clientUpdatedAt,
      'device_id': item.deviceId,
    };

    if (existingRecordId != null && existingRecordId.isNotEmpty) {
      final data = await _send(
        'PATCH',
        _uri(
          baseUrl,
          '/api/collections/$_syncCollection/records/$existingRecordId',
        ),
        token: token,
        body: body,
      );
      return SyncItemRecord.fromPocketBase(data);
    }

    try {
      final data = await _send(
        'POST',
        _uri(baseUrl, '/api/collections/$_syncCollection/records'),
        token: token,
        body: body,
      );
      return SyncItemRecord.fromPocketBase(data);
    } on PocketBaseException catch (e) {
      if (e.statusCode == 400) {
        final existing = await findSyncItem(
          baseUrl,
          token,
          entityType: item.entityType,
          syncKey: item.syncKey,
        );
        if (existing?.remoteId != null) {
          final data = await _send(
            'PATCH',
            _uri(
              baseUrl,
              '/api/collections/$_syncCollection/records/${existing!.remoteId}',
            ),
            token: token,
            body: body,
          );
          return SyncItemRecord.fromPocketBase(data);
        }
      }
      rethrow;
    }
  }

  static String _escapeFilter(String value) =>
      value.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
}
