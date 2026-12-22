import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:lingox/app/splash_screen.dart';
import 'package:lingox/core/crash/crash_data_dir.dart';
import 'package:lingox/core/crash/crash_reporter.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/storage/local_storage.dart';
import 'package:lingox/core/storage/rust_store_open.dart';
import 'package:lingox/core/ui/smooth_scroll.dart';
import 'package:lingox/features/capture/capture_android_app.dart';
import 'package:lingox/features/capture/capture_window_app.dart';

Future<void> main() async {
  await runZonedGuarded<Future<void>>(
    () async {
      final crash = CrashReporter.instance;
      crash.installErrorHandlers();
      LxBinding.ensureInitialized();
      // First frame (splash) goes up immediately; initialization runs
      // behind it and the gate swaps in the app when it resolves. The
      // Windows native splash covers the gap before this first frame.
      runApp(LxSplashGate(init: _initApp(crash)));
    },
    (error, stack) {
      CrashReporter.instance.captureUncaught(
        error,
        stack,
        source: 'zone',
        fatal: true,
      );
    },
  );
}

Future<AppController> _initApp(CrashReporter crash) async {
  await initLocalStorage();

  final opened = openLocalStorage();
  // Prefer the Rust-backed store (same lingox.db, async writes on the
  // Rust thread pool) when the native library is present; the Dart
  // SQLite store stays as the fallback everywhere else.
  final store = await preferRustStore(opened.store);
  final repository = LocalFallbackRepository(store: store);
  final controller = AppController(repository: repository)
    ..storageWarning = opened.warning;
  await controller.initialize();

  await crash.configure(
    enabled: controller.settings.crashReportingEnabled,
    dataDirectory: crashDataDirectory(),
    secrets: crashSecretsFromSettings(controller.settings),
  );
  var crashSettingsKey = _crashSettingsKey(controller.settings);
  void applyCrashSettings() {
    final settings = controller.settings;
    final key = _crashSettingsKey(settings);
    if (key == crashSettingsKey) return;
    crashSettingsKey = key;
    crash.updateConfig(
      enabled: settings.crashReportingEnabled,
      secrets: crashSecretsFromSettings(settings),
    );
  }

  controller.addListener(applyCrashSettings);
  crash.addBreadcrumb('lifecycle', 'app started');

  void applySmoothScroll() => LxSmoothScroll.enabled =
      controller.settings.smoothScroll &&
      lxSmoothScrollSupported(defaultTargetPlatform);
  applySmoothScroll();
  controller.addListener(applySmoothScroll);

  // Engine and voices last warmed; a change of any of them re-warms the offline voice.
  var ttsKey = (
    controller.settings.ttsEngine,
    controller.settings.ttsKokoroVoice,
    controller.settings.ttsKittenVoice,
  );
  void applyTts() {
    TtsService.instance.configure(controller.settings);
    final s = controller.settings;
    final key = (s.ttsEngine, s.ttsKokoroVoice, s.ttsKittenVoice);
    if (key == ttsKey) return;
    ttsKey = key;
    unawaited(TtsService.instance.warmUp());
  }

  applyTts();
  controller.addListener(applyTts);
  // Loads the offline voice a few seconds after launch, off the startup path.
  Timer(const Duration(seconds: 3), () => TtsService.instance.warmUp());

  // Startup update check: 5 s after launch, silent, at most every 12 h.
  Timer(
    const Duration(seconds: 5),
    () => controller.checkForUpdatesOnStartup(),
  );

  return controller;
}

String _crashSettingsKey(AppSettings settings) =>
    '${settings.crashReportingEnabled}|'
    '${crashSecretsFromSettings(settings).join('\u0000')}';

/// Entry point of CaptureActivity's engine (Android 划词翻译 sheet). It is a
/// separate Flutter engine, so it does not run main() and does not touch the
/// main app's state.
@pragma('vm:entry-point')
Future<void> captureMain() => runCaptureApp();

/// Entry point of the Windows 划词翻译 popup window's engine. Like
/// [captureMain] it is a separate engine: it never touches the main app's
/// state, repository or kv store.
@pragma('vm:entry-point')
Future<void> captureWindowMain() => runCaptureWindowApp();
