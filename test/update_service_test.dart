import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/update/update_service.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _apkUrl = 'https://pb.mushishixian.space/lingox/LingoX-0.2.0+2.apk';
const _exeUrl = 'https://pb.mushishixian.space/lingox/LingoX-0.2.0+2-setup.exe';
const _base = 'https://pb.mushishixian.space/lingox/';

/// Fake update server: serves [files] by URL, counting every request.
class _Server {
  final Map<String, List<int>> files = {};
  final List<String> requested = [];

  late final http.Client client = MockClient.streaming((request, _) async {
    final url = request.url.toString();
    requested.add(url);
    final body = files[url];
    if (body == null) {
      return http.StreamedResponse(const Stream.empty(), 404);
    }
    return http.StreamedResponse(
      Stream.value(body),
      200,
      contentLength: body.length,
    );
  });

  int count(String url) => requested.where((u) => u == url).length;
}

String _manifestJson({
  int build = 2,
  String version = '0.2.0',
  String notes = '- 新增 词典\n- 修复 闪退',
  List<int> apk = const [],
  String? apkSha,
  String? exeSha,
  int? apkSize,
}) {
  return jsonEncode({
    'version': version,
    'build': build,
    'published': '2026-12-07T12:00:00+08:00',
    'notes': notes,
    'minSupportedBuild': 1,
    'android': {
      'url': _apkUrl,
      'sha256': apkSha ?? sha256.convert(apk).toString(),
      'size': apkSize ?? apk.length,
    },
    'windows': {
      'url': _exeUrl,
      'sha256': exeSha ?? sha256.convert(apk).toString(),
      'size': apk.length,
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SimpleKeyPair key;
  late String publicKeyB64;
  late Directory tmp;
  late _Server server;

  Future<String> sign(String body, {SimpleKeyPair? with_}) async {
    final sig = await Ed25519().sign(
      utf8.encode(body),
      keyPair: with_ ?? key,
    );
    return base64Encode(sig.bytes);
  }

  /// Publishes a signed manifest; [payload] is served at both installer URLs.
  Future<void> publish(
    String body, {
    SimpleKeyPair? signWith,
    List<int> payload = const [],
  }) async {
    server.files[_apkUrl] = payload;
    server.files[_exeUrl] = payload;
    server.files['${_base}latest.json'] = utf8.encode(body);
    server.files['${_base}latest.json.sig'] = utf8.encode(
      await sign(body, with_: signWith),
    );
  }

  UpdateService service({
    TargetPlatform platform = TargetPlatform.android,
    MethodChannel? channel,
    UpdateProcessStarter? startDetached,
    void Function()? exitApp,
  }) {
    return UpdateService(
      client: server.client,
      publicKeyBase64: publicKeyB64,
      platform: platform,
      tempRoot: () async => tmp.path,
      channel: channel,
      startDetached: startDetached,
      exitApp: exitApp,
    );
  }

  setUpAll(() async {
    key = await Ed25519().newKeyPair();
    final pub = await key.extractPublicKey();
    publicKeyB64 = base64Encode(pub.bytes);
    PackageInfo.setMockInitialValues(
      appName: 'LingoX',
      packageName: 'com.lingox.lingox',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lingox_update_test');
    server = _Server();
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  group('check', () {
    test('valid signature and newer build is available', () async {
      await publish(_manifestJson());
      final s = service();
      final result = await s.check();

      expect(result, isA<UpdateAvailable>());
      final m = (result as UpdateAvailable).manifest;
      expect(m.version, '0.2.0');
      expect(m.build, 2);
      expect(m.notes, contains('新增 词典'));
      expect(m.android!.url, _apkUrl);
      expect(s.pendingPrompt, isNotNull, reason: 'automatic check prompts');
    });

    test('manual check does not queue the startup prompt', () async {
      await publish(_manifestJson());
      final s = service();
      expect(await s.check(manual: true), isA<UpdateAvailable>());
      expect(s.pendingPrompt, isNull);
    });

    test('bad signature is an error and not an update', () async {
      final other = await Ed25519().newKeyPair();
      await publish(_manifestJson(), signWith: other);
      final s = service();
      final result = await s.check();

      expect(result, isA<UpdateCheckError>());
      expect((result as UpdateCheckError).message, '更新信息校验失败');
      expect(s.pendingPrompt, isNull);
    });

    test('tampered manifest bytes fail verification', () async {
      final body = _manifestJson();
      await publish(body);
      server.files['${_base}latest.json'] =
          utf8.encode(body.replaceFirst('"build":2', '"build":9'));
      final result = await service().check();
      expect(result, isA<UpdateCheckError>());
    });

    test('older or equal build is up to date', () async {
      for (final build in [1, 0]) {
        await publish(_manifestJson(build: build));
        expect(await service().check(), isA<UpdateUpToDate>(), reason: '$build');
      }
    });

    test('unsupported platform does not touch the network', () async {
      await publish(_manifestJson());
      final result = await service(platform: TargetPlatform.linux).check();
      expect(result, isA<UpdateUnsupported>());
      expect(server.requested, isEmpty);
    });
  });

  group('download and install', () {
    test('Android writes the APK, verifies it and calls installApk', () async {
      final apk = List<int>.generate(4096, (i) => i % 251);
      await publish(_manifestJson(apk: apk), payload: apk);
      final manifest = (await service().check() as UpdateAvailable).manifest;

      final calls = <MethodCall>[];
      const channel = MethodChannel('lingox/update');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return 'started';
          });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final s2 = service(channel: channel);
      final outcome = await s2.downloadAndInstall(manifest);

      final path = p(tmp, 'updates', 'LingoX-0.2.0+2.apk');
      expect(outcome, UpdateInstallOutcome.started);
      expect(File(path).readAsBytesSync(), apk);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'installApk');
      expect(calls.single.arguments, {'path': path});
      expect(s2.downloading, isFalse);
      expect(s2.downloadProgress, isNull);
    });

    test('needsPermission is returned from the channel', () async {
      final apk = List<int>.generate(100, (i) => i);
      await publish(_manifestJson(apk: apk), payload: apk);
      final manifest = (await service().check() as UpdateAvailable).manifest;

      const channel = MethodChannel('lingox/update');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => 'needsPermission');
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final outcome =
          await service(channel: channel).downloadAndInstall(manifest);
      expect(outcome, UpdateInstallOutcome.needsPermission);
    });

    test('a verified installer is reused, not downloaded again', () async {
      final apk = List<int>.generate(100, (i) => i);
      await publish(_manifestJson(apk: apk), payload: apk);
      final manifest = (await service().check() as UpdateAvailable).manifest;

      var installs = 0;
      const channel = MethodChannel('lingox/update');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        installs++;
        // First attempt stops at the permission gate, like a real device.
        return installs == 1 ? 'needsPermission' : 'started';
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final first =
          await service(channel: channel).downloadAndInstall(manifest);
      expect(first, UpdateInstallOutcome.needsPermission);
      expect(server.count(_apkUrl), 1);

      // A fresh service instance (sheet reopened after granting the
      // permission): goes straight to installing, no second download.
      final second =
          await service(channel: channel).downloadAndInstall(manifest);
      expect(second, UpdateInstallOutcome.started);
      expect(server.count(_apkUrl), 1, reason: 'installer reused from disk');
    });

    test('a stale cached installer is deleted and downloaded again', () async {
      final apk = List<int>.generate(100, (i) => i);
      await publish(_manifestJson(apk: apk), payload: apk);
      final manifest = (await service().check() as UpdateAvailable).manifest;

      // Same size, wrong bytes: only the SHA-256 check can catch this.
      Directory(p(tmp, 'updates')).createSync(recursive: true);
      File(p(tmp, 'updates', 'LingoX-0.2.0+2.apk'))
          .writeAsBytesSync(List<int>.filled(apk.length, 0xFF));

      const channel = MethodChannel('lingox/update');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => 'started');
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final outcome =
          await service(channel: channel).downloadAndInstall(manifest);
      expect(outcome, UpdateInstallOutcome.started);
      expect(server.count(_apkUrl), 1);
      expect(
        File(p(tmp, 'updates', 'LingoX-0.2.0+2.apk')).readAsBytesSync(),
        apk,
      );
    });

    test('wrong sha256 is an error and the file is deleted', () async {
      final apk = List<int>.generate(512, (i) => i);
      await publish(_manifestJson(apk: apk, apkSha: '0' * 64), payload: apk);
      final manifest = (await service().check() as UpdateAvailable).manifest;

      var channelCalled = false;
      const channel = MethodChannel('lingox/update');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            channelCalled = true;
            return 'started';
          });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      await expectLater(
        service(channel: channel).downloadAndInstall(manifest),
        throwsA(isA<UpdateException>().having(
          (e) => e.message,
          'message',
          contains('校验失败'),
        )),
      );
      final dir = Directory(p(tmp, 'updates'));
      expect(
        dir.listSync().whereType<File>().where((f) => f.path.contains('LingoX')),
        isEmpty,
      );
      expect(channelCalled, isFalse);
    });

    test('wrong size is an error', () async {
      final apk = List<int>.generate(512, (i) => i);
      await publish(_manifestJson(apk: apk, apkSize: 10), payload: apk);
      final manifest = (await service().check() as UpdateAvailable).manifest;
      await expectLater(
        service().downloadAndInstall(manifest),
        throwsA(isA<UpdateException>()),
      );
      expect(
        File(p(tmp, 'updates', 'LingoX-0.2.0+2.apk')).existsSync(),
        isFalse,
      );
    });

    test('Windows starts the installer detached with silent args, then exits',
        () async {
      final exe = List<int>.generate(2048, (i) => (i * 7) % 256);
      await publish(_manifestJson(apk: exe), payload: exe);
      final manifest = (await service(platform: TargetPlatform.windows)
              .check() as UpdateAvailable)
          .manifest;

      String? started;
      List<String>? startedArgs;
      var exited = false;
      final s = service(
        platform: TargetPlatform.windows,
        startDetached: (executable, arguments) async {
          started = executable;
          startedArgs = arguments;
        },
        exitApp: () => exited = true,
      );
      final outcome = await s.downloadAndInstall(manifest);

      expect(outcome, UpdateInstallOutcome.windowsStarted);
      expect(started, p(tmp, 'LingoX-updates', 'LingoX-0.2.0+2-setup.exe'));
      expect(File(started!).readAsBytesSync(), exe);
      expect(startedArgs, [
        '/SILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/CLOSEAPPLICATIONS',
      ]);
      expect(exited, isFalse, reason: 'the sheet exits after a short delay');
      s.exitForInstall();
      expect(exited, isTrue);
    });
  });

  group('startup check throttle', () {
    test('shouldAutoCheckUpdate honours the 12 h interval', () {
      final now = DateTime(2026, 12, 7, 12);
      expect(shouldAutoCheckUpdate('', now), isTrue);
      expect(shouldAutoCheckUpdate('not a date', now), isTrue);
      expect(
        shouldAutoCheckUpdate(
          now.subtract(const Duration(hours: 11, minutes: 59)).toIso8601String(),
          now,
        ),
        isFalse,
      );
      expect(
        shouldAutoCheckUpdate(
          now.subtract(const Duration(hours: 12)).toIso8601String(),
          now,
        ),
        isTrue,
      );
      expect(
        shouldAutoCheckUpdate(
          now.add(const Duration(hours: 1)).toIso8601String(),
          now,
        ),
        isTrue,
        reason: 'a last check in the future (clock change) does not block',
      );
    });

    test('startup check calls the server once within 12 h', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await publish(_manifestJson());
      final s = service();
      final controller = AppController(
        repository: LocalFallbackRepository.inMemory(),
        updateService: s,
      );
      await controller.initialize();

      final t0 = DateTime(2026, 12, 7, 9);
      await controller.checkForUpdatesOnStartup(now: t0);
      expect(server.count('${_base}latest.json'), 1);
      expect(server.count('${_base}latest.json.sig'), 1);
      expect(controller.settings.lastUpdateCheck, t0.toIso8601String());
      expect(s.pendingPrompt, isNotNull);

      await controller.checkForUpdatesOnStartup(
        now: t0.add(const Duration(hours: 1)),
      );
      expect(server.count('${_base}latest.json'), 1, reason: 'throttled');

      await controller.checkForUpdatesOnStartup(
        now: t0.add(const Duration(hours: 12)),
      );
      expect(server.count('${_base}latest.json'), 2);
      controller.dispose();
    });

    test('startup check is off when autoCheckUpdates is false', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await publish(_manifestJson());
      final controller = AppController(
        repository: LocalFallbackRepository.inMemory(),
        updateService: service(),
      );
      await controller.initialize();
      await controller.updateSettings(
        controller.settings.copyWith(autoCheckUpdates: false),
      );
      await controller.checkForUpdatesOnStartup();
      expect(server.requested, isEmpty);
      controller.dispose();
    });
  });
}

String p(Directory root, String a, [String? b, String? c]) {
  final parts = [root.path, a, if (b != null) b, if (c != null) c];
  return parts.join(Platform.pathSeparator);
}
