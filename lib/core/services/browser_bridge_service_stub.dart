import 'package:lingox/core/state/app_controller.dart';

/// No-op browser extension bridge on platforms without `dart:io` (Web).
class BrowserBridgeService {
  BrowserBridgeService(AppController _);

  int? get boundPort => null;

  Future<void> start({int port = 38471, bool allowInTest = false}) async {}

  Future<void> stop() async {}
}
