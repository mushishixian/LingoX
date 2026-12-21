import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/models/models.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'crash_platform.dart';
import 'crash_store.dart';

/// Self-hosted crash endpoint handled by the PocketBase server
/// (pb_hooks/lingox_crash.pb.js).
const String kCrashReportEndpoint =
    'https://pb.mushishixian.space/api/lingox/crash';

/// Fixed app-embedded key checked by the PocketBase hook. It is a level-1
/// abuse deterrent (public endpoint, not a real secret: it can be extracted
/// from the binary), paired with body limits and admin-only reads.
const String kCrashReportKeyHeader = 'X-Lingox-Crash-Key';
const String kCrashReportKey = '494539e2991a9c79d72f84df644aa687';

const int kCrashReportMaxBreadcrumbs = 40;
const int kCrashReportMaxFieldChars = 8 * 1024;
const int kCrashReportMaxStackChars = 32 * 1024;
const int kCrashReportMaxBreadcrumbChars = 500;
const int kCrashReportMaxBodyBytes = 200 * 1024;
const Duration kCrashReportUploadTimeout = Duration(seconds: 15);

enum _UploadOutcome {
  done,
  keep,
  offline,
}

/// Collects uncaught Dart/Flutter errors, native crash files and recent
/// breadcrumbs, persists them locally, and uploads them (retrying on the next
/// launch) to the self-hosted endpoint.
///
/// Crash reports are scrubbed of API keys/tokens and never include request
/// bodies, headers, chat content or user settings. Breadcrumbs only record
/// method + host + path + status and explicit lifecycle events.
class CrashReporter {
  CrashReporter({
    http.Client? client,
    String endpoint = kCrashReportEndpoint,
    DateTime Function()? clock,
    Future<({String version, String build})> Function()? versionLoader,
    bool enableTimers = true,
    Duration dedupeWindow = const Duration(seconds: 2),
  }) : _http = client ?? http.Client(),
       _endpoint = Uri.parse(endpoint),
       _clock = clock ?? DateTime.now,
       _versionLoader = versionLoader,
       _useTimers = enableTimers,
       _dedupeWindow = dedupeWindow;

  static final CrashReporter instance = CrashReporter();

  final http.Client _http;
  final Uri _endpoint;
  final DateTime Function() _clock;
  final Future<({String version, String build})> Function()? _versionLoader;
  final bool _useTimers;
  final Duration _dedupeWindow;

  CrashStore? _store;
  bool _configured = false;
  bool _enabled = true;
  bool _handlersInstalled = false;
  bool _uploading = false;
  String _installId = '';
  String _appVersion = '';
  String _buildNumber = '';
  List<String> _secrets = const [];
  final List<Map<String, dynamic>> _breadcrumbs = [];
  final List<Map<String, dynamic>> _earlyReports = [];
  final List<Map<String, dynamic>> _memoryReports = [];
  final Map<String, DateTime> _recentFingerprints = {};
  Timer? _breadcrumbTimer;
  Timer? _uploadTimer;

  bool get isEnabled => _enabled;
  String get installId => _installId;

  /// Installs the global Flutter/Dart error hooks. Safe to call before
  /// [configure]: errors are buffered in memory and flushed once configured.
  void installErrorHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;
    final previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      try {
        captureFlutterError(details);
      } catch (_) {}
      if (previous != null) {
        previous(details);
      } else {
        FlutterError.presentError(details);
      }
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      try {
        return captureUncaught(error, stack, source: 'dart', fatal: true);
      } catch (_) {
        return false;
      }
    };
  }

  /// Sets up storage and version info, then uploads anything pending from a
  /// previous session. Call once after local storage/settings are available.
  Future<void> configure({
    required bool enabled,
    required String dataDirectory,
    Iterable<String> secrets = const [],
  }) async {
    _secrets = _cleanSecrets(secrets);
    CrashStore? store;
    try {
      store = openCrashStore(dataDirectory);
    } catch (_) {
      store = null;
    }
    _store = store;

    if (_appVersion.isEmpty && _buildNumber.isEmpty) {
      try {
        final loader = _versionLoader ?? _defaultVersionLoader;
        final info = await loader();
        _appVersion = info.version;
        _buildNumber = info.build;
      } catch (_) {}
    }

    if (store != null) {
      try {
        _installId = store.installId();
      } catch (_) {
        _installId = _generateInstallId();
      }
    } else if (_installId.isEmpty) {
      _installId = _generateInstallId();
    }

    _configured = true;
    final wasEnabled = _enabled;
    _enabled = enabled;
    if (!enabled) {
      _discardAll();
      return;
    }

    final early = List<Map<String, dynamic>>.of(_earlyReports);
    _earlyReports.clear();
    for (final report in early) {
      _enrichReport(report);
      if (store != null) {
        try {
          store.writeReportSync(report);
          continue;
        } catch (_) {}
      }
      _addMemoryReport(report);
    }

    if (_breadcrumbs.isNotEmpty) _writeBreadcrumbs();

    var hasPending = early.isNotEmpty || _memoryReports.isNotEmpty;
    if (!hasPending && store != null) {
      try {
        hasPending = store.pendingIds().isNotEmpty;
      } catch (_) {}
    }
    if (hasPending) {
      _scheduleUpload(
        wasEnabled ? const Duration(seconds: 2) : const Duration(seconds: 1),
      );
    }
  }

  /// Applies a settings change at runtime (the 崩溃日志上报 switch and the
  /// values that must be scrubbed). Disabling drops queued reports.
  void updateConfig({required bool enabled, Iterable<String> secrets = const []}) {
    _secrets = _cleanSecrets(secrets);
    if (enabled == _enabled) return;
    _enabled = enabled;
    if (!enabled) {
      _discardAll();
      return;
    }
    if (_configured) {
      _scheduleUpload(const Duration(seconds: 2));
    }
  }

  /// Records one breadcrumb. [message] must be a short static description;
  /// never pass request bodies, headers or user content.
  void addBreadcrumb(String category, String message, {String level = 'info'}) {
    if (!_enabled) return;
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;
    _breadcrumbs.add({
      't': _clock().toUtc().toIso8601String(),
      'level': level,
      'category': category,
      'message': _scrub(_trim(trimmed, kCrashReportMaxBreadcrumbChars)),
    });
    while (_breadcrumbs.length > kCrashReportMaxBreadcrumbs) {
      _breadcrumbs.removeAt(0);
    }
    _scheduleBreadcrumbWrite();
  }

  /// Writes the breadcrumb snapshot now (normally debounced).
  void flushBreadcrumbs() {
    _breadcrumbTimer?.cancel();
    _breadcrumbTimer = null;
    _writeBreadcrumbs();
  }

  /// Captures an uncaught/zone error. Returns true when reporting is enabled
  /// (so PlatformDispatcher.onError knows the error was handled).
  bool captureUncaught(
    Object error,
    StackTrace? stack, {
    String source = 'dart',
    bool fatal = true,
    String? context,
  }) {
    if (!_enabled) return false;
    final errorText = '${error.runtimeType}: $error';
    final stackText = stack?.toString() ?? '';
    final report = _buildReport(
      source: source,
      fatal: fatal,
      error: errorText,
      stack: stackText,
      context: context ?? '',
    );
    final fingerprint =
        '$source|$errorText|${stackText.length > 200 ? stackText.substring(0, 200) : stackText}';
    _submit(report, fingerprint: fingerprint);
    return true;
  }

  /// Captures a Flutter framework error (`FlutterError.onError`).
  void captureFlutterError(FlutterErrorDetails details) {
    if (!_enabled) return;
    if (details.silent) return;
    final extra = StringBuffer();
    if (details.library != null) extra.writeln('library: ${details.library}');
    if (details.context != null) extra.writeln('context: ${details.context}');
    final collector = details.informationCollector;
    if (collector != null) {
      try {
        for (final node in collector()) {
          extra.writeln(node.toString());
        }
      } catch (_) {}
    }
    final error = details.exceptionAsString();
    final stack = details.stack?.toString() ?? '';
    final report = _buildReport(
      source: 'flutter',
      fatal: false,
      error: error,
      stack: stack,
      context: extra.toString(),
    );
    final fingerprint =
        'flutter|${error.split('\n').first}|${stack.length > 200 ? stack.substring(0, 200) : stack}';
    _submit(report, fingerprint: fingerprint);
  }

  /// Uploads the persisted queue and any in-memory reports. Keeps reports on
  /// network/5xx/429 failures for the next attempt; drops invalid ones.
  Future<void> uploadPending() async {
    if (!_enabled || !_configured || _uploading) return;
    _uploading = true;
    try {
      final store = _store;
      if (store != null) {
        List<String> ids;
        try {
          ids = store.pendingIds();
        } catch (_) {
          ids = const [];
        }
        for (final id in ids) {
          if (!_enabled) break;
          PendingCrash? pending;
          try {
            pending = store.readPending(id);
          } catch (_) {
            pending = null;
          }
          if (pending == null) continue;
          if (pending.data == null) {
            _deletePending(store, id);
            continue;
          }
          final report = _prepareForUpload(pending.data!, pending.breadcrumbs);
          final outcome = await _uploadReport(report);
          if (outcome == _UploadOutcome.done) _deletePending(store, id);
          if (outcome == _UploadOutcome.offline) break;
        }
      }
      for (final report in List<Map<String, dynamic>>.of(_memoryReports)) {
        if (!_enabled) break;
        final outcome = await _uploadReport(
          _prepareForUpload(report, const []),
        );
        if (outcome == _UploadOutcome.done) _memoryReports.remove(report);
        if (outcome == _UploadOutcome.offline) break;
      }
    } finally {
      _uploading = false;
    }
  }

  void _submit(Map<String, dynamic> report, {String? fingerprint}) {
    if (!_enabled) return;
    if (fingerprint != null && _dedupeWindow > Duration.zero) {
      final now = _clock();
      _recentFingerprints.removeWhere(
        (_, at) => now.difference(at) >= _dedupeWindow,
      );
      final previous = _recentFingerprints[fingerprint];
      if (previous != null) {
        final elapsed = now.difference(previous);
        if (elapsed >= Duration.zero && elapsed < _dedupeWindow) return;
      }
      _recentFingerprints[fingerprint] = now;
      if (_recentFingerprints.length > 64) _recentFingerprints.clear();
    }
    if (!_configured) {
      _earlyReports.add(report);
      if (_earlyReports.length > 10) _earlyReports.removeAt(0);
      return;
    }
    _enrichReport(report);
    final store = _store;
    if (store != null) {
      try {
        store.writeReportSync(report);
        _scheduleUpload(const Duration(seconds: 2));
        return;
      } catch (_) {}
    }
    _addMemoryReport(report);
    _scheduleUpload(const Duration(seconds: 2));
  }

  void _addMemoryReport(Map<String, dynamic> report) {
    _memoryReports.add(report);
    if (_memoryReports.length > 10) _memoryReports.removeAt(0);
  }

  Map<String, dynamic> _buildReport({
    required String source,
    required bool fatal,
    required String error,
    required String stack,
    required String context,
  }) {
    final now = _clock().toUtc();
    return {
      'reportId': _newReportId(now),
      'installId': _installId,
      'source': source,
      'fatal': fatal,
      'timestamp': now.toIso8601String(),
      'appVersion': _appVersion,
      'buildNumber': _buildNumber,
      'platform': _platformName(),
      'osVersion': crashOsVersion(),
      'locale': PlatformDispatcher.instance.locale.toString(),
      'error': _scrub(_trim(error, kCrashReportMaxFieldChars)),
      'stack': _scrub(_trim(stack, kCrashReportMaxStackChars)),
      'context': _scrub(_trim(context, kCrashReportMaxFieldChars)),
      'breadcrumbs': [
        for (final item in _breadcrumbs) _normalizeBreadcrumb(item),
      ],
    };
  }

  void _enrichReport(Map<String, dynamic> report) {
    if (_string(report['reportId']).isEmpty) {
      report['reportId'] = _newReportId(_clock().toUtc());
    }
    if (_string(report['installId']).isEmpty) {
      report['installId'] = _installId;
    }
    var timestamp = _string(report['timestamp']);
    if (timestamp.isEmpty) {
      final ms = report['timestampMs'];
      timestamp = ms is num
          ? DateTime.fromMillisecondsSinceEpoch(
              ms.toInt(),
              isUtc: true,
            ).toIso8601String()
          : _clock().toUtc().toIso8601String();
      report['timestamp'] = timestamp;
    }
    if (_string(report['source']).isEmpty) report['source'] = 'unknown';
    if (report['fatal'] is! bool) report['fatal'] = true;
    if (_string(report['appVersion']).isEmpty) {
      report['appVersion'] = _appVersion;
    }
    if (_string(report['buildNumber']).isEmpty) {
      report['buildNumber'] = _buildNumber;
    }
    if (_string(report['platform']).isEmpty) {
      report['platform'] = _platformName();
    }
    if (_string(report['osVersion']).isEmpty) {
      report['osVersion'] = crashOsVersion();
    }
    if (_string(report['locale']).isEmpty) {
      report['locale'] = PlatformDispatcher.instance.locale.toString();
    }
    if (_string(report['error']).isEmpty) {
      report['error'] = 'Unknown error';
    }
    if (report['stack'] == null) report['stack'] = '';
    if (report['context'] == null) report['context'] = '';
  }

  Map<String, dynamic> _prepareForUpload(
    Map<String, dynamic> raw,
    List<Map<String, dynamic>>? siblingBreadcrumbs,
  ) {
    final report = Map<String, dynamic>.from(raw);
    _enrichReport(report);
    final crumbs = _normalizeBreadcrumbs(
      report['breadcrumbs'],
      siblingBreadcrumbs ?? const [],
    );
    return {
      'reportId': _scrub(_trim(_string(report['reportId']), 80)),
      'installId': _scrub(_trim(_string(report['installId']), 80)),
      'source': _scrub(_trim(_string(report['source']), 40)),
      'fatal': report['fatal'] == true,
      'timestamp': _scrub(_trim(_string(report['timestamp']), 64)),
      'appVersion': _scrub(_trim(_string(report['appVersion']), 40)),
      'buildNumber': _scrub(_trim(_string(report['buildNumber']), 40)),
      'platform': _scrub(_trim(_string(report['platform']), 40)),
      'osVersion': _scrub(_trim(_string(report['osVersion']), 300)),
      'locale': _scrub(_trim(_string(report['locale']), 40)),
      'error': _scrub(_trim(_string(report['error']), kCrashReportMaxFieldChars)),
      'stack': _scrub(_trim(_string(report['stack']), kCrashReportMaxStackChars)),
      'context': _scrub(
        _trim(_string(report['context']), kCrashReportMaxFieldChars),
      ),
      'breadcrumbs': crumbs,
    };
  }

  List<Map<String, dynamic>> _normalizeBreadcrumbs(
    Object? raw,
    List<Map<String, dynamic>> fallback,
  ) {
    var source = raw is List ? raw : const [];
    if (source.isEmpty && fallback.isNotEmpty) source = fallback;
    final result = <Map<String, dynamic>>[];
    for (final item in source) {
      if (item is Map) result.add(_normalizeBreadcrumb(item));
    }
    if (result.length > kCrashReportMaxBreadcrumbs) {
      result.removeRange(0, result.length - kCrashReportMaxBreadcrumbs);
    }
    return result;
  }

  Map<String, dynamic> _normalizeBreadcrumb(Map<dynamic, dynamic> item) {
    final map = Map<String, dynamic>.from(item);
    return {
      't': _scrub(_trim(_string(map['t'] ?? map['timestamp']), 64)),
      'level': _scrub(_trim(_string(map['level']), 16)),
      'category': _scrub(_trim(_string(map['category']), 64)),
      'message': _scrub(
        _trim(_string(map['message']), kCrashReportMaxBreadcrumbChars),
      ),
    };
  }

  Future<_UploadOutcome> _uploadReport(Map<String, dynamic> report) async {
    var body = jsonEncode(report);
    if (utf8.encode(body).length > kCrashReportMaxBodyBytes) {
      // Degrade oversized reports instead of retrying forever. Keep the
      // first 8 KB of the stack trace and drop breadcrumbs/snippets.
      report = Map<String, dynamic>.from(report)
        ..['stack'] = _trim(_string(report['stack']), 8 * 1024)
        ..['context'] = ''
        ..['error'] = _trim(_string(report['error']), 2 * 1024)
        ..['breadcrumbs'] = const [];
      body = jsonEncode(report);
    }
    if (utf8.encode(body).length > kCrashReportMaxBodyBytes) {
      return _UploadOutcome.done;
    }
    final version = _appVersion.isEmpty ? 'unknown' : _appVersion;
    final build = _buildNumber.isEmpty ? '0' : _buildNumber;
    try {
      final response = await _http
          .post(
            _endpoint,
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              'Accept': 'application/json',
              kCrashReportKeyHeader: kCrashReportKey,
              'User-Agent': 'LingoX/$version ($build)',
            },
            body: body,
          )
          .timeout(kCrashReportUploadTimeout);
      final code = response.statusCode;
      if (code >= 200 && code < 300) return _UploadOutcome.done;
      if (code == 400 || code == 413 || code == 422) return _UploadOutcome.done;
      if (code == 429 || code >= 500) return _UploadOutcome.offline;
      return _UploadOutcome.keep;
    } catch (_) {
      return _UploadOutcome.offline;
    }
  }

  void _scheduleUpload(Duration delay) {
    if (!_useTimers || !_enabled) return;
    _uploadTimer?.cancel();
    _uploadTimer = Timer(delay, () {
      _uploadTimer = null;
      unawaited(uploadPending());
    });
  }

  void _scheduleBreadcrumbWrite() {
    if (!_useTimers || !_configured || _store == null) return;
    if (_breadcrumbTimer != null) return;
    _breadcrumbTimer = Timer(const Duration(milliseconds: 500), () {
      _breadcrumbTimer = null;
      _writeBreadcrumbs();
    });
  }

  void _writeBreadcrumbs() {
    final store = _store;
    if (store == null || !_enabled) return;
    try {
      store.writeBreadcrumbsSync(List.of(_breadcrumbs));
    } catch (_) {}
  }

  void _deletePending(CrashStore store, String id) {
    try {
      store.deletePending(id);
    } catch (_) {}
  }

  void _discardAll() {
    _earlyReports.clear();
    _memoryReports.clear();
    _breadcrumbs.clear();
    _cancelTimers();
    try {
      _store?.clear();
    } catch (_) {}
  }

  void _cancelTimers() {
    _breadcrumbTimer?.cancel();
    _breadcrumbTimer = null;
    _uploadTimer?.cancel();
    _uploadTimer = null;
  }

  String _platformName() {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.fuchsia => 'fuchsia',
    };
  }

  String _newReportId(DateTime now) =>
      '${now.millisecondsSinceEpoch.toRadixString(16)}-${_randomHex(4)}';

  String _generateInstallId() => _randomHex(16);

  String _randomHex(int bytes) {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  List<String> _cleanSecrets(Iterable<String> raw) {
    final values = <String>{
      for (final s in raw)
        if (s.trim().length >= 4) s.trim(),
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    return values;
  }

  String _scrub(String input) {
    if (input.isEmpty) return input;
    var out = input;
    for (final secret in _secrets) {
      out = out.replaceAll(secret, '***');
    }
    out = out.replaceAllMapped(
      RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
      (_) => 'Bearer ***',
    );
    out = out.replaceAll(RegExp(r'\bsk-[A-Za-z0-9_-]{8,}'), 'sk-***');
    out = out.replaceAll(
      RegExp(
        r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
      ),
      '***',
    );
    out = out.replaceAllMapped(
      RegExp(
        r'''([A-Za-z_]*(?:api[_-]?key|token|password|secret|authorization)[A-Za-z_]*)(\s*["']?\s*[:=]\s*["']?)([^\s"',}]+)''',
        caseSensitive: false,
      ),
      (m) => '${m[1]}${m[2]}***',
    );
    return out;
  }

  String _string(Object? value) => value == null ? '' : value.toString();

  String _trim(String value, int max) {
    if (value.length <= max) return value;
    return '${value.substring(0, max)}…[truncated]';
  }
}

Future<({String version, String build})> _defaultVersionLoader() async {
  try {
    final info = await PackageInfo.fromPlatform();
    return (version: info.version, build: info.buildNumber);
  } catch (_) {
    return (version: '', build: '');
  }
}

/// Values that must never appear in an uploaded crash report.
List<String> crashSecretsFromSettings(AppSettings settings) => [
  settings.aiApiKey,
  settings.maimemoToken,
  settings.pbToken,
  settings.ankiConnectKey,
  if (settings.pbEmail.trim().length >= 5) settings.pbEmail,
  for (final profile in settings.aiProfiles) profile.apiKey,
];
