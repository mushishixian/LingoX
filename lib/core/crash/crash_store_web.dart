import 'dart:convert';
import 'dart:math';

import 'package:web/web.dart' as web;

import 'crash_reporter_constants.dart';
import 'crash_store_common.dart';

/// Web preview has no filesystem: reports live in localStorage until uploaded.
CrashStore? openCrashStore(String dataDirectory) => _WebCrashStore();

class _WebCrashStore implements CrashStore {
  static const _pendingKey = 'lingox_crash_pending_v1';
  static const _installIdKey = 'lingox_crash_install_id_v1';

  String? _memoryInstallId;

  @override
  String installId() {
    try {
      final existing = web.window.localStorage.getItem(_installIdKey);
      if (existing != null && RegExp(r'^[a-f0-9]{32}$').hasMatch(existing)) {
        return existing;
      }
      final generated = _generateInstallId();
      web.window.localStorage.setItem(_installIdKey, generated);
      return generated;
    } catch (_) {
      return _memoryInstallId ??= _generateInstallId();
    }
  }

  @override
  List<String> pendingIds() {
    return [for (final item in _load()) _idOf(item)];
  }

  @override
  PendingCrash? readPending(String id) {
    for (final item in _load()) {
      if (_idOf(item) != id) continue;
      final breadcrumbsRaw = item['breadcrumbs'];
      return PendingCrash(
        id: id,
        data: item,
        breadcrumbs: breadcrumbsRaw is List
            ? [
                for (final c in breadcrumbsRaw)
                  if (c is Map) Map<String, dynamic>.from(c),
              ]
            : null,
      );
    }
    return null;
  }

  @override
  void writeReportSync(Map<String, dynamic> report) {
    try {
      final list = _load();
      final id = _idOf(report);
      list.removeWhere((item) => _idOf(item) == id);
      list.add(Map<String, dynamic>.from(report));
      while (list.length > kCrashReportMaxPending) {
        list.removeAt(0);
      }
      web.window.localStorage.setItem(_pendingKey, jsonEncode(list));
    } catch (_) {
      // Quota exceeded or storage disabled: nothing else to persist to.
    }
  }

  @override
  void deletePending(String id) {
    try {
      final list = _load()..removeWhere((item) => _idOf(item) == id);
      web.window.localStorage.setItem(_pendingKey, jsonEncode(list));
    } catch (_) {}
  }

  @override
  void clear() {
    try {
      web.window.localStorage.removeItem(_pendingKey);
    } catch (_) {}
  }

  @override
  void writeBreadcrumbsSync(List<Map<String, dynamic>> breadcrumbs) {
    // Native handlers do not exist on web; Dart crash reports embed
    // breadcrumbs directly.
  }

  List<Map<String, dynamic>> _load() {
    try {
      final raw = web.window.localStorage.getItem(_pendingKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [
        for (final item in decoded)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    } catch (_) {
      return [];
    }
  }

  String _idOf(Map<String, dynamic> item) => item['reportId']?.toString() ?? '';

  String _generateInstallId() {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}
