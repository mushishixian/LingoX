import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/update/changelog.dart';
import 'package:lingox/core/update/update_service.dart';

const _served = '[{"version":"0.1.9","build":10,"date":"2026-12-09","notes":"- 新增：服务器上的版本"},'
    '{"version":"0.1.8","build":9,"date":"2026-12-08","notes":"- 新增：旧版本"}]';
const _bundled = '[{"version":"0.1.8","build":9,"date":"2026-12-08","notes":"- 新增：内置"}]';

UpdateService _service(http.Client client, {Future<String> Function()? bundled}) {
  return UpdateService(
    client: client,
    bundledChangelog: bundled ?? () async => _bundled,
  );
}

void main() {
  group('parseChangelog', () {
    test('parses and sorts newest first by build', () {
      final entries = parseChangelog(
        '[{"version":"0.1.1","build":2,"date":"2026-12-07","notes":"a"},'
        '{"version":"0.1.3","build":4,"date":"2026-12-07","notes":"c"},'
        '{"version":"0.1.2","build":3,"date":"2026-12-07","notes":"b"}]',
      );
      expect(entries.map((e) => e.version), ['0.1.3', '0.1.2', '0.1.1']);
      expect(entries.first.date, '2026-12-07');
      expect(entries.first.notes, 'c');
    });

    test('skips entries without a version or build, and non-object items', () {
      final entries = parseChangelog(
        '[{"build":5,"notes":"no version"},'
        '{"version":"0.1.5","notes":"no build"},'
        '"text",'
        '{"version":"0.1.4","build":5,"notes":"ok"}]',
      );
      expect(entries.map((e) => e.version), ['0.1.4']);
      expect(entries.single.date, '');
    });

    test('throws FormatException when the top level is not an array or not JSON', () {
      expect(() => parseChangelog('{"version":"0.1.1"}'), throwsFormatException);
      expect(() => parseChangelog('not json'), throwsFormatException);
    });
  });

  group('changelogBetween', () {
    final all = parseChangelog(jsonEncode([
      for (var b = 2; b <= 9; b++)
        {'version': '0.1.${b - 1}', 'build': b, 'notes': 'n$b'},
    ]));

    test('picks the releases after the installed build up to the new one, newest first', () {
      final picked = changelogBetween(all, currentBuild: 6, newBuild: 9);
      expect(picked.map((e) => e.build), [9, 8, 7]);
    });

    test('is empty when already on the new build, and keeps nothing past it', () {
      expect(changelogBetween(all, currentBuild: 9, newBuild: 9), isEmpty);
      expect(changelogBetween(all, currentBuild: 2, newBuild: 4).map((e) => e.build), [4, 3]);
    });
  });

  group('UpdateService.loadChangelog', () {
    test('uses the server copy when it is served and valid', () async {
      final requested = <Uri>[];
      final service = _service(MockClient((request) async {
        requested.add(request.url);
        return http.Response.bytes(utf8.encode(_served), 200);
      }));
      final entries = await service.loadChangelog();
      expect(requested.single.toString(), 'https://pb.mushishixian.space/lingox/changelog.json');
      expect(entries.map((e) => e.version), ['0.1.9', '0.1.8']);
      expect(entries.first.notes, '- 新增：服务器上的版本');
    });

    test('falls back to the bundled copy on 404, 500, a network error, or bad JSON', () async {
      final responses = <Future<http.Response> Function(http.Request)>[
        (_) async => http.Response('missing', 404),
        (_) async => http.Response('boom', 500),
        (_) async => http.Response('<html>', 200),
        (_) => throw const SocketLike(),
      ];
      for (final respond in responses) {
        final service = _service(MockClient(respond));
        final entries = await service.loadChangelog();
        expect(entries.map((e) => e.notes), ['- 新增：内置']);
      }
    });

    test('caches the result for the session unless refresh is asked', () async {
      var calls = 0;
      final service = _service(MockClient((_) async {
        calls++;
        return http.Response.bytes(utf8.encode(_served), 200);
      }));
      await service.loadChangelog();
      await service.loadChangelog();
      expect(calls, 1);
      await service.loadChangelog(refresh: true);
      expect(calls, 2);
    });

    test('returns an empty list when the bundled copy cannot be read either', () async {
      final service = _service(
        MockClient((_) async => http.Response('boom', 500)),
        bundled: () async => throw StateError('no asset'),
      );
      expect(await service.loadChangelog(), isEmpty);
    });

    test('the bundled asset in the repo parses and lists every release, newest first', () async {
      final source = File('docs/changelog.json').readAsStringSync();
      final entries = parseChangelog(source);
      // Each release adds an entry on top; the history from 0.1.8 down stays.
      final versions = entries.map((e) => e.version).toList();
      expect(versions.sublist(versions.indexOf('0.1.8')), [
        '0.1.8', '0.1.7', '0.1.6', '0.1.5', '0.1.4', '0.1.3', '0.1.2', '0.1.1',
      ]);
      final builds = entries.map((e) => e.build).toList();
      for (var i = 1; i < builds.length; i++) {
        expect(builds[i], lessThan(builds[i - 1]), reason: 'newest first');
      }
      expect(entries.every((e) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(e.date)), isTrue);
    });
  });
}

/// Any error thrown by the mock client, to exercise the network-failure path.
class SocketLike implements Exception {
  const SocketLike();
}
