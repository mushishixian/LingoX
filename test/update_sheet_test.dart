import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/update/update_service.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _base = 'https://pb.mushishixian.space/lingox/';

/// Serves a manifest signed with [key] (the public key is injected into the
/// service), so the settings card's 检查更新 runs the real verify path.
class _FakeUpdateServer {
  final SimpleKeyPair key;
  final String manifest;

  _FakeUpdateServer({required this.key, required this.manifest});

  Future<http.Client> client() async {
    final sig = await Ed25519().sign(utf8.encode(manifest), keyPair: key);
    final files = {
      '${_base}latest.json': utf8.encode(manifest),
      '${_base}latest.json.sig': utf8.encode(base64Encode(sig.bytes)),
    };
    return MockClient.streaming((request, _) async {
      final body = files[request.url.toString()];
      if (body == null) {
        return http.StreamedResponse(const Stream.empty(), 404);
      }
      return http.StreamedResponse(Stream.value(body), 200);
    });
  }
}

const _notes = '- 新增 离线词典搜索\n- 修复 复习卡片闪退';

String _manifest() => jsonEncode({
  'version': '0.2.0',
  'build': 2,
  'published': '2026-12-07T12:00:00+08:00',
  'notes': _notes,
  'minSupportedBuild': 1,
  'android': {
    'url': '${_base}LingoX-0.2.0+2.apk',
    'sha256': '0' * 64,
    'size': 1000,
  },
  'windows': {
    'url': '${_base}LingoX-0.2.0+2-setup.exe',
    'sha256': '0' * 64,
    'size': 1000,
  },
});

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required TargetPlatform platform,
  required UpdateService service,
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
  controller.setTab(LxTabs.settings);

  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
}

/// Opens the 关于软件 tab (the settings list on phone, the sidebar tab on
/// desktop; desktop shows the label twice, so take the last).
Future<void> _openAbout(WidgetTester tester, {required bool desktop}) async {
  final finder = find.text('关于软件');
  final target = desktop ? finder.last : finder.first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SimpleKeyPair key;
  late String publicKeyB64;

  setUpAll(() async {
    key = await Ed25519().newKeyPair();
    publicKeyB64 = base64Encode((await key.extractPublicKey()).bytes);
    PackageInfo.setMockInitialValues(
      appName: 'LingoX',
      packageName: 'com.lingox.lingox',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  Future<UpdateService> serviceFor(
    TargetPlatform platform, {
    String manifest = '',
  }) async {
    final server = _FakeUpdateServer(
      key: key,
      manifest: manifest.isEmpty ? _manifest() : manifest,
    );
    return UpdateService(
      client: await server.client(),
      publicKeyBase64: publicKeyB64,
      platform: platform,
    );
  }

  for (final phone in [true, false]) {
    testWidgets(
      '检查更新 with a newer manifest opens the sheet (${phone ? '390x844' : 'desktop'})',
      (tester) async {
        final platform = phone ? TargetPlatform.android : TargetPlatform.windows;
        await _pump(
          tester,
          size: phone ? const Size(390, 844) : const Size(1280, 800),
          platform: platform,
          service: await serviceFor(platform),
        );
        await _openAbout(tester, desktop: !phone);

        expect(find.text('版本 0.1.0 (1)'), findsOneWidget);
        expect(find.text('自动检查更新'), findsOneWidget);
        expect(find.text('下载页面'), findsOneWidget);
        expect(find.text('离线词典'), findsOneWidget);

        final check = find.text('检查更新');
        await tester.ensureVisible(check);
        await tester.pumpAndSettle();
        await tester.tap(check);
        await tester.pumpAndSettle();

        expect(find.text('软件更新'), findsOneWidget);
        expect(find.text('发现新版本'), findsOneWidget);
        expect(find.text('v0.1.0'), findsOneWidget);
        expect(find.text('v0.2.0'), findsWidgets);
        expect(find.byType(LxMarkdown), findsWidgets);
        expect(find.textContaining('离线词典搜索', findRichText: true), findsOneWidget);
        expect(find.text('稍后'), findsOneWidget);
        expect(find.text('立即更新'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unsupported platform shows only the version', (tester) async {
    await _pump(
      tester,
      size: const Size(1280, 800),
      platform: TargetPlatform.linux,
      service: await serviceFor(TargetPlatform.linux),
    );
    await _openAbout(tester, desktop: true);

    expect(find.text('版本 0.1.0 (1)'), findsOneWidget);
    expect(find.text('离线词典'), findsOneWidget);
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('自动检查更新'), findsNothing);
  });

  testWidgets('a mandatory update hides 稍后', (tester) async {
    final manifest = jsonDecode(_manifest()) as Map<String, dynamic>;
    manifest['minSupportedBuild'] = 2;
    final service = await serviceFor(
      TargetPlatform.android,
      manifest: jsonEncode(manifest),
    );
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      service: service,
    );
    await _openAbout(tester, desktop: false);

    final check = find.text('检查更新');
    await tester.ensureVisible(check);
    await tester.pumpAndSettle();
    await tester.tap(check);
    await tester.pumpAndSettle();

    expect(find.text('此版本必须更新后才能继续使用'), findsOneWidget);
    expect(find.text('稍后'), findsNothing);
    expect(find.text('立即更新'), findsOneWidget);
  });
}
