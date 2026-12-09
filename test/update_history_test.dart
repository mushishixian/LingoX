import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/update/update_service.dart';
import 'package:lingox/core/update/changelog.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _base = 'https://pb.mushishixian.space/lingox/';

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required UpdateService service,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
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

/// Opens 关于软件 and then 更新日志 (phone list or desktop sidebar).
Future<void> _openHistory(WidgetTester tester, {required bool desktop}) async {
  final about = find.text('关于软件');
  final aboutTarget = desktop ? about.last : about.first;
  await tester.ensureVisible(aboutTarget);
  await tester.pumpAndSettle();
  await tester.tap(aboutTarget);
  await tester.pumpAndSettle();

  final row = find.text('更新日志');
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String changelogSource;

  setUpAll(() {
    changelogSource = File('docs/changelog.json').readAsStringSync();
    PackageInfo.setMockInitialValues(
      appName: 'LingoX',
      packageName: 'com.lingox.lingox',
      version: '0.1.7',
      buildNumber: '8',
      buildSignature: '',
    );
  });

  UpdateService serviceWith(String? changelog) => UpdateService(
    client: MockClient((request) async {
      if (changelog != null &&
          request.url.toString() == '${_base}changelog.json') {
        return http.Response.bytes(utf8.encode(changelog), 200);
      }
      return http.Response('', 404);
    }),
    publicKeyBase64: base64Encode(List<int>.filled(32, 0)),
    platform: TargetPlatform.android,
  );

  for (final desktop in [false, true]) {
    testWidgets(
      'the history lists every release and marks the installed one (${desktop ? 'desktop' : 'phone'})',
      (tester) async {
        await _pump(
          tester,
          size: desktop ? const Size(1280, 800) : const Size(390, 844),
          service: serviceWith(changelogSource),
        );
        await _openHistory(tester, desktop: desktop);

        for (final v in [
          'v0.1.8', 'v0.1.7', 'v0.1.6', 'v0.1.5',
          'v0.1.4', 'v0.1.3', 'v0.1.2', 'v0.1.1',
        ]) {
          expect(find.text(v), findsOneWidget, reason: v);
        }
        expect(find.text('当前版本'), findsOneWidget);
        // The badge sits on the same row as the installed version.
        expect(
          (tester.getCenter(find.text('当前版本')).dy -
                  tester.getCenter(find.text('v0.1.7')).dy)
              .abs(),
          lessThan(12),
        );
        // The newest is expanded, the others are collapsed. Its first note is
        // matched by its end: notes often share a start ("Android …").
        final newest = parseChangelog(changelogSource).first.notes
            .split('\n')
            .first
            .replaceFirst(RegExp(r'^\s*-\s*'), '')
            .split('：')
            .last;
        expect(
          find.textContaining(
            newest.substring(newest.length < 6 ? 0 : newest.length - 6),
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(find.textContaining('FSRS 参数优化', findRichText: true), findsNothing);

        await tester.ensureVisible(find.text('v0.1.7'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('v0.1.7'));
        await tester.pumpAndSettle();
        expect(find.textContaining('FSRS 参数优化', findRichText: true), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('without the server copy, the history falls back to the bundled asset', (tester) async {
    await _pump(
      tester,
      size: const Size(390, 844),
      service: serviceWith(null),
    );
    await _openHistory(tester, desktop: false);

    expect(find.text('v0.1.8'), findsOneWidget);
    expect(find.text('v0.1.1'), findsOneWidget);
    expect(find.text('当前版本'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
