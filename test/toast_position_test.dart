import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/app/responsive_shell.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

Future<BuildContext> _pump(WidgetTester tester, {required Size size}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final controller = AppController(repository: LocalFallbackRepository.inMemory());
  await controller.initialize();
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  return tester.element(find.byType(ResponsiveShell));
}

/// Shows a toast, lets it animate in, and returns the centre of its text.
Future<Offset> _showToast(WidgetTester tester, BuildContext context, String title) async {
  showFToast(context: context, title: Text(title));
  await tester.pump(const Duration(seconds: 1));
  return tester.getCenter(find.text(title));
}

void main() {
  testWidgets('toasts go top-center on a phone', (tester) async {
    final context = await _pump(tester, size: const Size(390, 844));
    final center = await _showToast(tester, context, '提示测试');
    expect((center.dx - 195).abs(), lessThanOrEqualTo(40));
    expect(tester.getRect(find.text('提示测试')).top, lessThan(844 / 3));

    // Dismiss: pump past the 5 s toast duration so no timers stay pending.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('toasts stay bottom-end on desktop', (tester) async {
    final context = await _pump(tester, size: const Size(1280, 800));
    final center = await _showToast(tester, context, '提示测试');
    expect(center.dx, greaterThan(640));
    expect(center.dy, greaterThan(400));

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('resizing from desktop to phone moves new toasts to top-center', (tester) async {
    final context = await _pump(tester, size: const Size(1280, 800));
    final desktop = await _showToast(tester, context, '桌面提示');
    expect(desktop.dx, greaterThan(640));
    expect(desktop.dy, greaterThan(400));
    // Let the desktop toast expire before the resize so it cannot interfere.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    await tester.pumpAndSettle();

    final phone = await _showToast(tester, context, '手机提示');
    expect((phone.dx - 195).abs(), lessThanOrEqualTo(40));
    expect(tester.getRect(find.text('手机提示')).top, lessThan(844 / 3));

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
}
