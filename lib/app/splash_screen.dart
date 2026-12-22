import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lingox/core/crash/crash_reporter.dart';
import 'package:lingox/core/state/app_controller.dart';

import 'app.dart';

const _splashChannel = MethodChannel('lingox/splash');

/// Animated launch logo shown from the first Flutter frame until app
/// initialization completes. On Windows the native splash window covers
/// the earlier gap (process start -> first frame); the gate signals
/// 'ready' after its first frame so the native window hands over to
/// this widget, which then cross-fades into the app.
class LxSplashGate extends StatefulWidget {
  const LxSplashGate({super.key, required this.init});

  /// Resolves with the fully initialized controller (store opened,
  /// settings loaded, listeners wired).
  final Future<AppController> init;

  @override
  State<LxSplashGate> createState() => _LxSplashGateState();
}

class _LxSplashGateState extends State<LxSplashGate> {
  AppController? _controller;
  Object? _error;
  bool _signaled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _signalReady());
    widget.init.then(
      (controller) {
        if (mounted) setState(() => _controller = controller);
      },
      onError: (Object error, StackTrace stack) {
        CrashReporter.instance.captureUncaught(
          error,
          stack,
          source: 'zone',
          fatal: true,
        );
        if (mounted) setState(() => _error = error);
      },
    );
  }

  Future<void> _signalReady() async {
    if (_signaled) return;
    _signaled = true;
    try {
      await _splashChannel.invokeMethod<void>('ready');
    } on MissingPluginException {
      // No native splash on this platform (Android shows the system
      // splash until this first frame; Linux/web have none).
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: _controller != null
          ? LingoXApp(key: const ValueKey('app'), controller: _controller!)
          : LxSplashScreen(key: const ValueKey('splash'), error: _error),
    );
  }
}

/// The launch logo screen: the app icon, still, on the light launch
/// backdrop (matching the native Windows splash and the Android system
/// splash). No icon animation — the native window's fade is enough.
class LxSplashScreen extends StatelessWidget {
  const LxSplashScreen({super.key, this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFF6F7FB),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/brand/lingox_logo.png',
              width: 150,
              height: 150,
              semanticLabel: 'LingoX',
            ),
            if (error != null) ...[
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  '启动失败：$error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFF5B6475),
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
