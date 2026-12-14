import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/update/update_files.dart';
import 'package:lingox/core/update/update_service.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _base = 'https://pb.mushishixian.space/lingox/';

/// Manifest for 0.1.8 (build 9). Notes cover 新功能, 优化, 修复 and one line
/// with no prefix (其他).
String _manifest({int minSupportedBuild = 0}) => jsonEncode({
  'version': '0.1.8',
  'build': 9,
  'published': '2026-12-08T10:00:00+08:00',
  'notes': '- 新增：复习时可追问 AI\n- 优化：朗读只读英文\n- 修复：划词闪退\n- 旧版说明没有前缀',
  'minSupportedBuild': minSupportedBuild,
  'android': {'url': '${_base}LingoX-0.1.8+9.apk', 'sha256': '0' * 64, 'size': 10485760},
  'windows': {'url': '${_base}LingoX-0.1.8+9-setup.exe', 'sha256': '0' * 64, 'size': 10485760},
});

/// Writes nothing and never finishes: reports 5 MB of a 10 MB download.
class _HoldingFiles extends UpdateFiles {
  final Completer<void> _hold = Completer<void>();

  _HoldingFiles();

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> delete(String path) async {}

  // No installer on disk: the service's reuse check must miss (without
  // touching real IO) so the held download below is what runs.
  @override
  Future<int> length(String path) async => 0;

  @override
  Future<String> sha256Hex(String path) async => '';

  @override
  Future<int> writeChunks(
    String path,
    Stream<List<int>> chunks, {
    required void Function(int total) onBytes,
    required bool Function() isCancelled,
  }) async {
    onBytes(5 * 1024 * 1024);
    await _hold.future;
    return 0;
  }
}

late SimpleKeyPair _key;
late String _publicKeyB64;
late String _changelogSource;

Future<UpdateService> _service({
  required TargetPlatform platform,
  String? manifest,
  UpdateFiles files = const UpdateFiles(),
}) async {
  final body = manifest ?? _manifest();
  final sig = await Ed25519().sign(utf8.encode(body), keyPair: _key);
  return UpdateService(
    client: MockClient((request) async {
      switch (request.url.toString()) {
        case '${_base}latest.json':
          return http.Response.bytes(utf8.encode(body), 200);
        case '${_base}latest.json.sig':
          return http.Response(base64Encode(sig.bytes), 200);
        case '${_base}changelog.json':
          return http.Response.bytes(utf8.encode(_changelogSource), 200);
        default:
          return http.Response('', 200);
      }
    }),
    publicKeyBase64: _publicKeyB64,
    platform: platform,
    files: files,
    tempRoot: () async => '/unused',
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required TargetPlatform platform,
  required UpdateService service,
  String themeMode = 'light',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
    updateService: service,
  );
  await controller.initialize();
  if (themeMode != 'light') {
    await controller.updateSettings(
      controller.settings.copyWith(themeMode: themeMode),
    );
  }
  controller.setTab(LxTabs.settings);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
}

/// 关于软件, then 检查更新 (which opens the sheet for the manifest).
Future<void> _openSheet(WidgetTester tester, {required bool desktop}) async {
  final about = find.text('关于软件');
  final aboutTarget = desktop ? about.last : about.first;
  await tester.ensureVisible(aboutTarget);
  await tester.pumpAndSettle();
  await tester.tap(aboutTarget);
  await tester.pumpAndSettle();

  final check = find.text('检查更新');
  await tester.ensureVisible(check);
  await tester.pumpAndSettle();
  await tester.tap(check);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    _changelogSource = File('docs/changelog.json').readAsStringSync();
    _key = await Ed25519().newKeyPair();
    _publicKeyB64 = base64Encode((await _key.extractPublicKey()).bytes);
  });

  /// The installed build; the manifest is 0.1.8 (build 9).
  void installed(String version, String build) {
    PackageInfo.setMockInitialValues(
      appName: 'LingoX',
      packageName: 'com.lingox.lingox',
      version: version,
      buildNumber: build,
      buildSignature: '',
    );
  }

  testWidgets('skipped versions are listed newest first, older ones folded (phone)', (tester) async {
    installed('0.1.5', '6');
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      service: await _service(platform: TargetPlatform.android),
    );
    await _openSheet(tester, desktop: false);

    expect(find.text('软件更新'), findsOneWidget);
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('build 9'), findsOneWidget);
    expect(find.text('更早版本 (2)'), findsOneWidget);
    // The folded versions are not built until the section opens.
    expect(find.text('v0.1.7'), findsNothing);

    await tester.ensureVisible(find.text('更早版本 (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更早版本 (2)'));
    await tester.pumpAndSettle();
    expect(find.text('v0.1.7'), findsOneWidget);
    expect(find.text('v0.1.6'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('v0.1.7')).dy,
      lessThan(tester.getTopLeft(find.text('v0.1.6')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('notes render in category groups, capped at half the screen height', (tester) async {
    installed('0.1.5', '6');
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      service: await _service(platform: TargetPlatform.android),
    );
    await _openSheet(tester, desktop: false);

    for (final label in ['新功能', '优化', '修复', '其他']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(
      find.byWidgetPredicate(
        (w) => w is ConstrainedBox && w.constraints.maxHeight == 844 * 0.5,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a mandatory update shows the 必须更新 pill and no 稍后', (tester) async {
    installed('0.1.5', '6');
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      service: await _service(
        platform: TargetPlatform.android,
        manifest: _manifest(minSupportedBuild: 7),
      ),
    );
    await _openSheet(tester, desktop: false);

    expect(find.text('必须更新'), findsOneWidget);
    expect(find.text('稍后'), findsNothing);
    expect(find.text('立即更新'), findsOneWidget);
  });

  testWidgets('download shows percentage, MB of MB, and 取消', (tester) async {
    installed('0.1.5', '6');
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      service: await _service(
        platform: TargetPlatform.android,
        files: _HoldingFiles(),
      ),
    );
    await _openSheet(tester, desktop: false);

    final install = find.text('立即更新');
    await tester.ensureVisible(install);
    await tester.pumpAndSettle();
    await tester.tap(install);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('50%'), findsOneWidget);
    expect(find.text('5.0 MB / 10.0 MB'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('立即更新'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final desktop in [false, true]) {
    final size = desktop ? const Size(1280, 800) : const Size(390, 844);
    testWidgets(
      'no overflow with several versions open (${desktop ? '1280x800' : '390x844'})',
      (tester) async {
        installed('0.1.5', '6');
        await _pump(
          tester,
          size: size,
          platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
          service: await _service(
            platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
          ),
        );
        await _openSheet(tester, desktop: desktop);
        await tester.ensureVisible(find.text('更早版本 (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更早版本 (2)'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the dark theme builds the sheet', (tester) async {
    installed('0.1.5', '6');
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      service: await _service(platform: TargetPlatform.android),
      themeMode: 'dark',
    );
    await _openSheet(tester, desktop: false);

    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('新功能'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
