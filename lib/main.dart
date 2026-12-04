import 'package:flutter/widgets.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Swap with RustBridgeRepository() after running `flutter_rust_bridge_codegen generate`.
  final repository = LocalFallbackRepository();
  final controller = AppController(repository: repository);
  await controller.initialize();

  runApp(LingoXApp(controller: controller));
}
