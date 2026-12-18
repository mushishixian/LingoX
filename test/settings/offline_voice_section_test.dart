// 设置 → 本地数据 → 离线语音: the model rows (sizes, download, installed state),
// the engine choice (disabled until a model is installed), the voice row, and
// deleting a model (confirmation, engine falls back to the system voice).

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/tts/local_tts_backend.dart';
import 'package:lingox/core/tts/local_tts_catalog.dart';
import 'package:lingox/core/tts/local_tts_models.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:path/path.dart' as p;

late Directory _tmp;
late LocalTtsModelManager _manager;
late LocalTtsCatalog _catalog;
AppController? _controller;

/// Lets real file IO started by the manager finish, then rebuilds.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Future<AppController> _pump(WidgetTester tester, {required Size size}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(
    repository: LocalFallbackRepository.inMemory(),
  );
  _controller = controller;
  await controller.initialize();
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  controller.setTab(LxTabs.settings);
  await tester.pumpAndSettle();
  await tester.tap(find.text('语音与本地数据').first);
  await tester.pumpAndSettle();
  await _settle(tester);
  return controller;
}

/// Writes the install marker for [id] the way the manager expects it.
void _markInstalled(String id) {
  final package = _catalog.byId(id)!.packageFor('android')!;
  final dir = Directory(p.join(_tmp.path, id))..createSync(recursive: true);
  File(p.join(dir.path, kLocalTtsInstalledMarker))
      .writeAsStringSync(package.sha256);
}

Finder _chip(String label) => find.widgetWithText(LxChip, label);

/// Runs [body] on Android (phone rules) and resets the override before the
/// test's invariant check.
void _test(
  String name,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(name, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void main() {
  setUp(() {
    _tmp = Directory.systemTemp.createTempSync('lingox_offline_voice_');
    _catalog = parseLocalTtsCatalog(
      File('assets/tts/tts_models.json').readAsStringSync(),
    );
    _manager = LocalTtsModelManager(
      catalog: _catalog,
      rootDir: () async => _tmp,
      client: MockClient((_) async => http.Response('', 404)),
      platformKey: 'android',
    );
    DefaultLocalTtsBackend.debugManager = _manager;
  });

  tearDown(() {
    DefaultLocalTtsBackend.debugManager = null;
    _manager.dispose();
    _controller = null;
    _tmp.deleteSync(recursive: true);
  });

  _test(
    'shows both models with sizes and download actions',
    (tester) async {
    await tester.runAsync(() => _manager.refresh());
    await _pump(tester, size: const Size(1280, 800));

    expect(tester.takeException(), isNull);
    expect(find.text('离线语音模型'), findsOneWidget);
    expect(find.text('Kokoro'), findsOneWidget);
    expect(find.text('KittenTTS'), findsOneWidget);
    expect(find.text('下载 127 MB · 占用 173 MB · Apache-2.0'), findsOneWidget);
    expect(find.text('下载 34.0 MB · 占用 52.0 MB · Apache-2.0'), findsOneWidget);
    expect(find.text('下载'), findsNWidgets(2));
    expect(find.text('试听'), findsOneWidget);
  });

  _test(
    'engines that are not installed are disabled',
    (tester) async {
    await tester.runAsync(() => _manager.refresh());
    await _pump(tester, size: const Size(1280, 800));

    expect(tester.widget<LxChip>(_chip('系统语音')).onTap, isNotNull);
    expect(
      tester.widget<LxChip>(_chip('Kokoro · 未下载')).onTap,
      isNull,
    );
    expect(
      tester.widget<LxChip>(_chip('KittenTTS · 未下载')).onTap,
      isNull,
    );
    await tester.tap(_chip('KittenTTS · 未下载'), warnIfMissed: false);
    await _settle(tester);
    expect(_controller!.settings.ttsEngine, 'system');
    expect(find.text('声音'), findsNothing);
  });

  _test(
    'installed KittenTTS can be selected and shows the voice row',
    (tester) async {
    _markInstalled('kitten');
    await tester.runAsync(() => _manager.refresh());
    final controller = await _pump(tester, size: const Size(1280, 800));

    expect(find.text('已安装'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(tester.widget<LxChip>(_chip('KittenTTS')).onTap, isNotNull);

    await tester.ensureVisible(_chip('KittenTTS'));
    await tester.tap(_chip('KittenTTS'));
    await _settle(tester);
    expect(controller.settings.ttsEngine, 'kitten');
    expect(find.text('声音'), findsOneWidget);
    expect(find.text('试听'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _test(
    'deleting asks first and resets the engine to system',
    (tester) async {
    _markInstalled('kitten');
    await tester.runAsync(() => _manager.refresh());
    final controller = await _pump(tester, size: const Size(1280, 800));
    await tester.ensureVisible(_chip('KittenTTS'));
    await tester.tap(_chip('KittenTTS'));
    await _settle(tester);
    expect(controller.settings.ttsEngine, 'kitten');

    await tester.tap(find.widgetWithText(FButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除 KittenTTS？'), findsOneWidget);
    expect(find.text('删除后需要重新下载才能使用。'), findsOneWidget);
    expect(_manager.isInstalled('kitten'), isTrue);

    await tester.tap(find.widgetWithText(FButton, '删除').last);
    await _settle(tester);
    expect(_manager.isInstalled('kitten'), isFalse);
    expect(controller.settings.ttsEngine, 'system');
    expect(find.text('声音'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    _test(
    'does not overflow at ${size.width.toInt()}x${size.height.toInt()}',
    (tester) async {
      _markInstalled('kitten');
      await tester.runAsync(() => _manager.refresh());
      final controller = await _pump(tester, size: size);
      await tester.ensureVisible(_chip('KittenTTS'));
    await tester.tap(_chip('KittenTTS'));
      await _settle(tester);
      expect(controller.settings.ttsEngine, 'kitten');

      expect(find.text('离线语音模型'), findsOneWidget);
      expect(find.text('KittenTTS'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
