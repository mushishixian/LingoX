import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/crash/crash_http_client.dart';
import 'package:lingox/core/crash/crash_reporter.dart';
import 'package:lingox/core/models/models.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AppSettings.crashReportingEnabled', () {
    test('defaults on and survives a JSON round trip', () {
      expect(const AppSettings().crashReportingEnabled, isTrue);
      final restored = AppSettings.fromJson(
        const AppSettings(crashReportingEnabled: false).toJson(),
      );
      expect(restored.crashReportingEnabled, isFalse);
    });

    test('is device-local: not synced, kept on merge', () {
      const local = AppSettings(crashReportingEnabled: false);
      expect(
        local.toSyncJson().containsKey('crashReportingEnabled'),
        isFalse,
      );
      final merged = local.mergeFromSyncJson(
        const AppSettings(themeColor: 'green', crashReportingEnabled: true)
            .toSyncJson(),
      );
      expect(merged.crashReportingEnabled, isFalse);
      expect(merged.themeColor, 'green');
    });
  });

  group('CrashReporter', () {
    late Directory tempDir;
    late String crashDir;
    late MockClient client;
    late List<http.Request> requests;
    late int status;
    late CrashReporter reporter;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('lingox_crash_test_');
      crashDir = p.join(tempDir.path, 'crashes');
      requests = [];
      status = 200;
      client = MockClient((request) async {
        requests.add(request);
        return http.Response('{"ok":true}', status);
      });
      reporter = CrashReporter(
        client: client,
        endpoint: 'https://crash.example.test/api/lingox/crash',
        enableTimers: false,
        dedupeWindow: Duration.zero,
        versionLoader: () async => (version: '0.1.37', build: '38'),
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
    });

    test('writes, scrubs and uploads a Dart crash report', () async {
      await reporter.configure(
        enabled: true,
        dataDirectory: tempDir.path,
        secrets: const ['sk-secret-key-123456', 'maimemo-secret-token'],
      );
      reporter.addBreadcrumb(
        'http',
        'POST api.example.com/v1 -> 200 token=maimemo-secret-token',
      );
      expect(
        reporter.captureUncaught(
          StateError(
            'boom sk-secret-key-123456 Bearer abc.def api_key=plain123',
          ),
          StackTrace.current,
          source: 'dart',
        ),
        isTrue,
      );

      final files = Directory(crashDir)
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('dart_'))
          .toList();
      expect(files, hasLength(1));
      final raw = files.single.readAsStringSync();
      expect(raw, isNot(contains('sk-secret-key-123456')));
      expect(raw, isNot(contains('maimemo-secret-token')));
      expect(raw, isNot(contains('abc.def')));
      expect(raw, isNot(contains('plain123')));
      expect(raw, contains('***'));

      await reporter.uploadPending();
      expect(requests, hasLength(1));
      expect(requests.single.url.toString(), contains('/api/lingox/crash'));
      expect(
        requests.single.headers[kCrashReportKeyHeader],
        kCrashReportKey,
      );
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['source'], 'dart');
      expect(body['fatal'], isTrue);
      expect(body['appVersion'], '0.1.37');
      expect(body['buildNumber'], '38');
      expect(body['stack'], isNotEmpty);
      expect(
        (body['breadcrumbs'] as List).single['message'],
        isNot(contains('maimemo-secret-token')),
      );
      expect(
        Directory(crashDir)
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path).startsWith('dart_')),
        isEmpty,
      );
    });

    test('keeps reports on server errors and uploads them later', () async {
      await reporter.configure(enabled: true, dataDirectory: tempDir.path);
      reporter.captureUncaught(ArgumentError('first try'), StackTrace.current);
      status = 503;
      await reporter.uploadPending();
      expect(requests, hasLength(1));
      expect(
        Directory(crashDir)
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path).startsWith('dart_')),
        hasLength(1),
      );

      status = 200;
      await reporter.uploadPending();
      expect(requests, hasLength(2));
      expect(
        Directory(crashDir)
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path).startsWith('dart_')),
        isEmpty,
      );
    });

    test('merges native crash files with sibling breadcrumbs', () async {
      final dir = Directory(crashDir)..createSync(recursive: true);
      final base = p.join(dir.path, 'android_native_1_2_11');
      File('$base.json').writeAsStringSync(
        jsonEncode({
          'reportId': 'android_native_1_2_11',
          'source': 'android_native',
          'fatal': true,
          'timestampMs': 1767225600000,
          'platform': 'android',
          'error': 'SIGSEGV (11) at 0x0',
          'stack': '#00 libfoo.so+0x1234',
        }),
      );
      File('$base.breadcrumbs.json').writeAsStringSync(
        jsonEncode([
          {
            't': '2026-01-01T00:00:00.000Z',
            'level': 'info',
            'category': 'http',
            'message': 'GET api.example.com/v1 -> 200',
          },
          {
            't': '2026-01-01T00:00:01.000Z',
            'level': 'info',
            'category': 'http',
            'message': 'Authorization: Bearer secret-value',
          },
        ]),
      );

      await reporter.configure(enabled: true, dataDirectory: tempDir.path);
      await reporter.uploadPending();
      expect(requests, hasLength(1));
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['source'], 'android_native');
      expect(body['timestamp'], '2026-01-01T00:00:00.000Z');
      expect(body['appVersion'], '0.1.37');
      expect(body['installId'], isNotEmpty);
      expect(body['breadcrumbs'], hasLength(2));
      expect(
        body['breadcrumbs'][1]['message'],
        isNot(contains('secret-value')),
      );
      expect(File('$base.json').existsSync(), isFalse);
      expect(File('$base.breadcrumbs.json').existsSync(), isFalse);
    });

    test('drops corrupt queued files and honours the off switch', () async {
      final dir = Directory(crashDir)..createSync(recursive: true);
      File(p.join(dir.path, 'bad.json')).writeAsStringSync('{broken');
      await reporter.configure(enabled: true, dataDirectory: tempDir.path);
      await reporter.uploadPending();
      expect(requests, isEmpty);
      expect(File(p.join(dir.path, 'bad.json')).existsSync(), isFalse);

      reporter.captureUncaught(StateError('queued'), StackTrace.current);
      expect(
        dir.listSync().whereType<File>().where(
          (f) => p.basename(f.path).startsWith('dart_'),
        ),
        hasLength(1),
      );
      reporter.updateConfig(enabled: false);
      expect(
        dir.listSync().whereType<File>().where(
          (f) => p.basename(f.path).startsWith('dart_'),
        ),
        isEmpty,
      );
      expect(
        reporter.captureUncaught(StateError('ignored'), StackTrace.current),
        isFalse,
      );
    });

    test('keeps only the newest breadcrumbs and scrubs them', () async {
      await reporter.configure(
        enabled: true,
        dataDirectory: tempDir.path,
        secrets: const ['top-secret-token'],
      );
      for (var i = 0; i < 45; i++) {
        reporter.addBreadcrumb('test', 'event $i top-secret-token');
      }
      reporter.captureUncaught(StateError('boom'), StackTrace.current);
      final file = Directory(crashDir)
          .listSync()
          .whereType<File>()
          .firstWhere((f) => p.basename(f.path).startsWith('dart_'));
      final data =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final crumbs = data['breadcrumbs'] as List;
      expect(crumbs, hasLength(kCrashReportMaxBreadcrumbs));
      expect(crumbs.first['message'], contains('event 5'));
      expect(crumbs.last['message'], contains('event 44'));
      expect(
        crumbs.every(
          (c) => !(c['message'] as String).contains('top-secret-token'),
        ),
        isTrue,
      );
    });

    test('disabling during configure clears pending reports', () async {
      final dir = Directory(crashDir)..createSync(recursive: true);
      final queued = File(p.join(dir.path, 'dart_old.json'))
        ..writeAsStringSync(jsonEncode({'reportId': 'old', 'source': 'dart'}));
      await reporter.configure(enabled: false, dataDirectory: tempDir.path);
      expect(queued.existsSync(), isFalse);
      expect(requests, isEmpty);
    });
  });

  group('CrashBreadcrumbClient', () {
    test('records method, host, path and status without query/body', () async {
      final tempDir = Directory.systemTemp.createTempSync('lingox_crash_http_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final reporter = CrashReporter(
        client: MockClient((_) async => http.Response('{}', 200)),
        enableTimers: false,
        dedupeWindow: Duration.zero,
        versionLoader: () async => (version: '1.0.0', build: '1'),
      );
      await reporter.configure(
        enabled: true,
        dataDirectory: tempDir.path,
        secrets: const ['query-secret'],
      );
      final inner = MockClient((request) async {
        return http.Response('{"ok":true}', 200);
      });
      final client = CrashBreadcrumbClient(inner, reporter: reporter);
      await client.get(
        Uri.parse(
          'https://api.example.com/v1/chat?api_key=query-secret&x=1',
        ),
        headers: const {'Authorization': 'Bearer header-secret'},
      );
      reporter.captureUncaught(StateError('boom'), StackTrace.current);
      final file = Directory(p.join(tempDir.path, 'crashes'))
          .listSync()
          .whereType<File>()
          .firstWhere((f) => p.basename(f.path).startsWith('dart_'));
      final raw = file.readAsStringSync();
      expect(raw, contains('GET api.example.com/v1/chat -> 200'));
      expect(raw, isNot(contains('query-secret')));
      expect(raw, isNot(contains('x=1')));
      expect(raw, isNot(contains('header-secret')));
    });
  });
}
