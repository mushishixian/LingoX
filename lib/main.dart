import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/storage/kv_store.dart';
import 'package:lingox/core/ui/smooth_scroll.dart';

Future<void> main() async {
  LxBinding.ensureInitialized();
  await initKvStore();

  // Swap with RustBridgeRepository() after running `flutter_rust_bridge_codegen generate`.
  final repository = LocalFallbackRepository();
  final controller = AppController(repository: repository);
  await controller.initialize();

  void applySmoothScroll() => LxSmoothScroll.enabled =
      controller.settings.smoothScroll &&
      lxSmoothScrollSupported(defaultTargetPlatform);
  applySmoothScroll();
  controller.addListener(applySmoothScroll);

  runApp(LingoXApp(controller: controller));
}
