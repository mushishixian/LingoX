import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// In-process PocketBase stand-in for sync tests (no network).
class FakePocketBaseServer {
  final Map<String, ({String id, String email, String password})> users = {};
  final Map<String, String> tokens = {};
  final Map<String, Map<String, dynamic>> syncItems = {};
  int _seq = 1;
  int _clockMs = DateTime.utc(2026, 12, 4, 6, 0, 0).millisecondsSinceEpoch;

  String _nextTimestamp() {
    // Real PocketBase stamps `updated` at second precision; keep one
    // timestamp per request burst by advancing a full second each call
    // (successive calls still differ, bursts within one sync share the
    // millisecond value through the cursor test's manual rewrite).
    _clockMs += 1000;
    final dt = DateTime.fromMillisecondsSinceEpoch(_clockMs, isUtc: true);
    return dt.toIso8601String().replaceFirst('T', ' ');
  }

  /// Rewrites every stored record's `updated` to [value] (test seam for
  /// same-second cursor cases).
  void rewriteAllUpdated(String value) {
    for (final id in syncItems.keys.toList()) {
      syncItems[id] = {...syncItems[id]!, 'updated': value};
    }
  }

  MockClient buildClient() => MockClient(_handle);

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    final method = request.method;

    if (method == 'GET' && path == '/api/health') {
      return _json(200, {'code': 200, 'message': 'API is healthy.'});
    }

    if (method == 'POST' && path == '/api/collections/users/records') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final email = (body['email'] as String).trim();
      final password = body['password'] as String;
      if (users.containsKey(email)) {
        return _json(400, {'message': 'Email already exists'});
      }
      final id = 'usr_${_seq++}';
      users[email] = (id: id, email: email, password: password);
      return _json(200, {'id': id, 'email': email});
    }

    if (method == 'POST' &&
        path == '/api/collections/users/auth-with-password') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final email = (body['identity'] as String).trim();
      final password = body['password'] as String;
      final user = users[email];
      if (user == null || user.password != password) {
        return _json(400, {'message': 'Failed to authenticate.'});
      }
      final token = 'tok_${user.id}_${_seq++}';
      tokens[token] = user.id;
      return _json(200, {
        'token': token,
        'record': {'id': user.id, 'email': user.email},
      });
    }

    if (method == 'POST' && path == '/api/collections/users/auth-refresh') {
      final token = request.headers['Authorization'];
      final uid = token != null ? tokens[token] : null;
      if (uid == null) {
        return _json(401, {'message': 'Unauthorized'});
      }
      final user = users.values.firstWhere((u) => u.id == uid);
      final newToken = 'tok_refresh_${_seq++}';
      tokens[newToken] = uid;
      return _json(200, {
        'token': newToken,
        'record': {'id': user.id, 'email': user.email},
      });
    }

    final authToken = request.headers['Authorization'];
    final userId = authToken != null ? tokens[authToken] : null;
    if (userId == null) {
      return _json(401, {'message': 'Unauthorized'});
    }

    if (method == 'GET' && path == '/api/collections/sync_items/records') {
      final filter = request.url.queryParameters['filter'] ?? '';
      var items = syncItems.values.where((r) => r['owner'] == userId).toList();

      final updatedMatch = RegExp(r'updated>=?"([^"]+)"').firstMatch(filter);
      if (updatedMatch != null) {
        final cursor = updatedMatch.group(1)!;
        final inclusive = filter.contains('updated>=');
        items = items
            .where(
              (r) => inclusive
                  ? (r['updated'] as String).compareTo(cursor) >= 0
                  : (r['updated'] as String).compareTo(cursor) > 0,
            )
            .toList();
      }

      final typeMatch = RegExp(r'entity_type="([^"]+)"').firstMatch(filter);
      final keyMatch = RegExp(r'sync_key="([^"]+)"').firstMatch(filter);
      if (typeMatch != null && keyMatch != null) {
        final et = typeMatch.group(1)!;
        final sk = keyMatch.group(1)!;
        items = items
            .where((r) => r['entity_type'] == et && r['sync_key'] == sk)
            .toList();
      }

      items.sort(
        (a, b) => (a['updated'] as String).compareTo(b['updated'] as String),
      );
      return _json(200, {
        'page': 1,
        'perPage': 200,
        'totalItems': items.length,
        'totalPages': 1,
        'items': items,
      });
    }

    if (method == 'POST' && path == '/api/collections/sync_items/records') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final dup = syncItems.values.any(
        (r) =>
            r['owner'] == userId &&
            r['entity_type'] == body['entity_type'] &&
            r['sync_key'] == body['sync_key'],
      );
      if (dup) {
        return _json(400, {'message': 'Duplicate sync_key'});
      }
      final id = 'rec_${_seq++}';
      final now = _nextTimestamp();
      final rec = {
        ...body,
        'id': id,
        'owner': userId,
        'created': now,
        'updated': now,
      };
      syncItems[id] = rec;
      return _json(200, rec);
    }

    if (method == 'PATCH' &&
        path.startsWith('/api/collections/sync_items/records/')) {
      final id = path.split('/').last;
      final existing = syncItems[id];
      if (existing == null || existing['owner'] != userId) {
        return _json(404, {'message': 'Not found'});
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final updated = {...existing, ...body, 'updated': _nextTimestamp()};
      syncItems[id] = updated;
      return _json(200, updated);
    }

    return _json(404, {'message': 'Unknown endpoint: $method $path'});
  }

  http.Response _json(int status, Map<String, dynamic> data) => http.Response(
    jsonEncode(data),
    status,
    headers: {'content-type': 'application/json'},
  );
}
