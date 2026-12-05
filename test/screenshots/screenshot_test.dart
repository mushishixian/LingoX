// Screenshot harness for reviewing UI redesigns.
//
// Skipped unless SCREENSHOT_DIR is set, so plain `flutter test` never runs it.
// Run with: test/screenshots/run.sh [output_dir]
//
// Env vars:
//   SCREENSHOT_DIR     output directory (required to run anything)
//   SCREENSHOT_FILTER  optional substring; only file names containing it render
@Tags(['screenshots'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/core/ui/tokens.dart';

const _themes = ['light', 'dark', 'glass'];
const _osFallbackFonts = ['Microsoft YaHei UI', 'Microsoft YaHei', 'sans-serif'];
const _tabs = [0, 1, 2, 3, 4, 5];

final String? _outDir = Platform.environment['SCREENSHOT_DIR'];
final String? _filter = () {
  final f = Platform.environment['SCREENSHOT_FILTER'];
  return (f == null || f.isEmpty) ? null : f;
}();

/// Font files, registered under the exact family names the app resolves.
///
/// - Inter (forui's default typography, `packages/forui/Inter`) ships in the
///   forui package itself.
/// - Lucide icons (`packages/forui_assets/ForuiLucideIcons`) ship in forui_assets.
/// - CJK: Microsoft YaHei from the Windows font directory, under the names in
///   app.dart's `_cjkFallback` list plus generic 'sans-serif'.
/// - Material icons and Roboto from the Flutter SDK, for any Material widgets.
const _fontSpecs = <String, List<String>>{
  'packages/forui/Inter': [
    '~/.pub-cache/hosted/pub.dev/forui-0.21.3/assets/fonts/inter/Inter-Light.ttf',
    '~/.pub-cache/hosted/pub.dev/forui-0.21.3/assets/fonts/inter/Inter-Regular.ttf',
    '~/.pub-cache/hosted/pub.dev/forui-0.21.3/assets/fonts/inter/Inter-Medium.ttf',
    '~/.pub-cache/hosted/pub.dev/forui-0.21.3/assets/fonts/inter/Inter-SemiBold.ttf',
    '~/.pub-cache/hosted/pub.dev/forui-0.21.3/assets/fonts/inter/Inter-Bold.ttf',
  ],
  'packages/forui_assets/ForuiLucideIcons': [
    '~/.pub-cache/hosted/pub.dev/forui_assets-0.21.0/assets/lucide.ttf',
  ],
  'Microsoft YaHei UI': ['/mnt/c/Windows/Fonts/msyh.ttc'],
  'Microsoft YaHei': ['/mnt/c/Windows/Fonts/msyh.ttc'],
  'sans-serif': ['/mnt/c/Windows/Fonts/msyh.ttc'],
  'MaterialIcons': [
    '/usr/local/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ],
  'Roboto': [
    '/usr/local/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
    '/usr/local/flutter/bin/cache/artifacts/material_fonts/Roboto-Medium.ttf',
    '/usr/local/flutter/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf',
  ],
};

String _expand(String path) {
  if (!path.startsWith('~/')) return path;
  final home = Platform.environment['HOME'] ?? '/home/xian';
  return '$home/${path.substring(2)}';
}

bool _fontsLoaded = false;

/// Loads every font in [_fontSpecs]. Must run inside `tester.runAsync`
/// because it does real file I/O.
Future<void> _loadFonts() async {
  if (_fontsLoaded) return;
  for (final entry in _fontSpecs.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      final file = File(_expand(path));
      if (!file.existsSync()) {
        throw StateError('Font file missing for ${entry.key}: ${file.path}');
      }
      final bytes = await file.readAsBytes();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
  _fontsLoaded = true;
}

/// Pumps frames until the tree is quiet, falling back to fixed-step pumps
/// when something (e.g. a looping animation) never settles.
Future<void> _settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 2),
    );
  } catch (_) {
    // Never settled; the fixed pumps below are enough for a still frame.
  }
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// Errors collected for one screenshot, keyed by its file name.
final Map<String, List<String>> _errorsByShot = {};

String _summarize(Object error) {
  final text = error.toString().trim();
  final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
  final head = lines.take(2).join(' | ');
  return head.length > 400 ? '${head.substring(0, 400)}...' : head;
}

void _runViewport({
  required String name,
  required Size logicalSize,
  required double dpr,
}) {
  testWidgets(
    'capture $name screenshots',
    (WidgetTester tester) async {
      await tester.runAsync(_loadFonts);

      final outDir = Directory(_outDir!)..createSync(recursive: true);

      tester.view.physicalSize = Size(
        logicalSize.width * dpr,
        logicalSize.height * dpr,
      );
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);

      final controller = AppController(repository: LocalFallbackRepository());
      await controller.initialize();
      controller.setPhonePreview(false);

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          // Emulates the OS font fallback that real devices provide. Without
          // it, Material text (e.g. TextField labels in Roboto) has no CJK
          // fallback in tests and renders as boxes.
          child: DefaultTextStyle(
            style: const TextStyle(fontFamilyFallback: _osFallbackFonts),
            child: LingoXApp(controller: controller),
          ),
        ),
      );
      await _settle(tester);

      for (final theme in _themes) {
        for (final tab in _tabs) {
          final shot = '${name}_${theme}_tab$tab.png';
          if (_filter != null && !shot.contains(_filter!)) continue;

          final errors = <String>[];
          final previousOnError = FlutterError.onError;
          FlutterError.onError = (FlutterErrorDetails details) {
            errors.add(_summarize(details.exception));
          };

          try {
            await controller.updateSettings(
              controller.settings.copyWith(
                themeMode: theme,
                themeColor: _accent,
                uiScale: 1.0,
              ),
            );
            controller.setTab(tab);
            await tester.pump();
            await _settle(tester);

            final thrown = tester.takeException();
            if (thrown != null) errors.add(_summarize(thrown));

            final png = await tester.runAsync(() async {
              final boundary =
                  boundaryKey.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await boundary.toImage(pixelRatio: dpr);
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              image.dispose();
              return data!.buffer.asUint8List();
            });
            File('${outDir.path}/$shot').writeAsBytesSync(png!);
          } finally {
            FlutterError.onError = previousOnError;
          }
          _errorsByShot[shot] = errors;
        }
      }
    },
    // Skipped unless SCREENSHOT_DIR is set (run via test/screenshots/run.sh).
    skip: _outDir == null,
  );
}

/// Gallery of every shared component from spec section 3, rendered with the
/// same FTheme + LxScope setup the shell uses.
Widget _componentGallery({
  required dynamic settings,
  required bool compact,
  required Size size,
}) {
  return MediaQuery(
    data: MediaQueryData(size: size, devicePixelRatio: 1),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: DefaultTextStyle(
        style: const TextStyle(fontFamilyFallback: _osFallbackFonts),
        child: FTheme(
          data: buildLingoTheme(settings, Brightness.light, touch: compact),
          child: LxScope(
            glass: isGlassMode(settings),
            compact: compact,
            accent: settings.themeColor,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: Builder(builder: (context) => _GalleryBody(size: size)),
            ),
          ),
        ),
      ),
    ),
  );
}

class _GalleryBody extends StatelessWidget {
  final Size size;

  const _GalleryBody({required this.size});

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final gap = compact ? 12.0 : 16.0;

    return ColoredBox(
      color: lx.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LxPageHeader(
            title: '组件预览',
            subtitle: 'Components',
            actions: [
              LxIconAction(
                icon: FIcons.search,
                tooltip: '搜索',
                onPress: () {},
              ),
              LxIconAction(
                icon: FIcons.plus,
                tooltip: '新增',
                filled: true,
                onPress: () {},
              ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                compact ? 16 : 28,
                0,
                compact ? 16 : 28,
                24,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: compact ? double.infinity : 880,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const LxSectionTitle('LxSegmented'),
                      LxSegmented<String>(
                        segments: const [
                          LxSegment('chat', '对话', icon: FIcons.botMessageSquare),
                          LxSegment('tr', '翻译', icon: FIcons.languages),
                          LxSegment('cards', '卡片'),
                        ],
                        value: 'chat',
                        onChanged: (_) {},
                        expand: compact,
                      ),
                      SizedBox(height: gap),
                      const LxSectionTitle('LxChipBar / LxChip'),
                      LxChipBar(
                        children: [
                          LxChip(label: '全部', selected: true, count: 24, onTap: () {}),
                          LxChip(label: '今日', count: 8, onTap: () {}),
                          LxChip(label: '认识', count: 6, onTap: () {}),
                          LxChip(label: '模糊', count: 3, onTap: () {}),
                          LxChip(label: '忘记', count: 2, onTap: () {}),
                          LxChip(label: '置顶', icon: FIcons.pin, onTap: () {}),
                          LxChip(label: '拼写', onTap: () {}),
                          LxChip(label: '收藏', onTap: () {}),
                        ],
                      ),
                      SizedBox(height: gap),
                      const LxSectionTitle('LxStatRow'),
                      LxStatRow(
                        tiles: const [
                          LxStatTile(label: '今日新词', value: '20', icon: FIcons.sparkles),
                          LxStatTile(label: '待复习', value: '42'),
                          LxStatTile(label: '连续天数', value: '7'),
                        ],
                      ),
                      SizedBox(height: gap),
                      const LxSectionTitle('LxCard'),
                      LxCard(
                        onTap: () {},
                        child: Text(
                          '卡片内容示例 · Card body text',
                          style: TextStyle(color: lx.text, fontSize: 14),
                        ),
                      ),
                      SizedBox(height: gap),
                      const LxSectionTitle('LxIconAction'),
                      Row(
                        children: [
                          LxIconAction(icon: FIcons.bookOpen, tooltip: 'ghost', onPress: () {}),
                          const SizedBox(width: 8),
                          LxIconAction(icon: FIcons.bookOpen, tooltip: 'active', active: true, onPress: () {}),
                          const SizedBox(width: 8),
                          LxIconAction(icon: FIcons.bookOpen, tooltip: 'filled', filled: true, onPress: () {}),
                          const SizedBox(width: 8),
                          LxIconAction(icon: FIcons.bell, tooltip: 'badge', badge: '3', onPress: () {}),
                        ],
                      ),
                      SizedBox(height: gap),
                      const LxSectionTitle('LxEmptyState'),
                      LxCard(
                        child: LxEmptyState(
                          icon: FIcons.inbox,
                          title: '暂无内容',
                          message: '添加一些单词后，这里会显示学习进度。',
                          actionLabel: '开始添加',
                          onAction: () {},
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _runComponentGallery({
  required String name,
  required Size logicalSize,
  required double dpr,
}) {
  testWidgets(
    'capture $name component gallery',
    (WidgetTester tester) async {
      await tester.runAsync(_loadFonts);
      final outDir = Directory(_outDir!)..createSync(recursive: true);

      tester.view.physicalSize = Size(
        logicalSize.width * dpr,
        logicalSize.height * dpr,
      );
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);

      final controller = AppController(repository: LocalFallbackRepository());
      await controller.initialize();
      final boundaryKey = GlobalKey();

      for (final theme in _themes) {
        final shot = '${name}_${theme}_components.png';
        if (_filter != null && !shot.contains(_filter!)) continue;

        final errors = <String>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails details) {
          errors.add(_summarize(details.exception));
        };

        try {
          final settings = controller.settings.copyWith(
            themeMode: theme,
            themeColor: _accent,
            uiScale: 1.0,
          );
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundaryKey,
              child: _componentGallery(
                settings: settings,
                compact: name == 'phone',
                size: logicalSize,
              ),
            ),
          );
          await _settle(tester);

          final thrown = tester.takeException();
          if (thrown != null) errors.add(_summarize(thrown));

          final png = await tester.runAsync(() async {
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: dpr);
            final data = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            return data!.buffer.asUint8List();
          });
          File('${outDir.path}/$shot').writeAsBytesSync(png!);
        } finally {
          FlutterError.onError = previousOnError;
        }
        _errorsByShot[shot] = errors;
      }
    },
    skip: _outDir == null,
  );
}


/// Accent used for screenshots (env SCREENSHOT_ACCENT, default indigo), so shots
/// don't depend on settings left in ~/.lingox by other test runs.
final String _accent =
    Platform.environment['SCREENSHOT_ACCENT'] ?? 'indigo';

void main() {
  _runViewport(name: 'phone', logicalSize: const Size(390, 844), dpr: 3);
  _runViewport(name: 'desktop', logicalSize: const Size(1280, 800), dpr: 1.5);
  _runComponentGallery(name: 'phone', logicalSize: const Size(390, 844), dpr: 3);
  _runComponentGallery(name: 'desktop', logicalSize: const Size(1280, 800), dpr: 1.5);

  tearDownAll(() {
    final dir = _outDir;
    if (dir == null || _errorsByShot.isEmpty) return;
    final buffer = StringBuffer();
    final names = _errorsByShot.keys.toList()..sort();
    for (final name in names) {
      final errors = _errorsByShot[name]!;
      if (errors.isEmpty) {
        buffer.writeln('$name: no errors');
      } else {
        buffer.writeln('$name: ${errors.length} error(s)');
        for (final e in errors) {
          buffer.writeln('    - $e');
        }
      }
    }
    Directory(dir).createSync(recursive: true);
    File('$dir/errors.txt').writeAsStringSync(buffer.toString());
  });
}
