import 'package:http/http.dart' as http;

import 'crash_reporter.dart';

/// Records sanitized HTTP breadcrumbs (method, host, path, status, latency)
/// without query strings, headers or bodies.
class CrashBreadcrumbClient extends http.BaseClient {
  CrashBreadcrumbClient(this._inner, {CrashReporter? reporter})
    : _reporter = reporter ?? CrashReporter.instance;

  final http.Client _inner;
  final CrashReporter _reporter;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final label = '${request.method} ${request.url.host}${request.url.path}';
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _inner.send(request);
      _reporter.addBreadcrumb(
        'http',
        '$label -> ${response.statusCode} (${stopwatch.elapsedMilliseconds}ms)',
      );
      return response;
    } catch (error) {
      _reporter.addBreadcrumb(
        'http',
        '$label failed: ${error.runtimeType} (${stopwatch.elapsedMilliseconds}ms)',
        level: 'warning',
      );
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}
