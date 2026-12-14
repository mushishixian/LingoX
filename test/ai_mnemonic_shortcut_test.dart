import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/ui/components.dart';

Widget _host(
  Widget child, {
  bool compact = false,
}) {
  final body = Center(child: SizedBox(width: 400, child: child));
  // Keyed so a second pumpWidget with another compact value rebuilds the
  // Overlay entry (Overlay only reads initialEntries once).
  return Directionality(
    key: ValueKey('host-$compact'),
    textDirection: TextDirection.ltr,
    child: Overlay(
      initialEntries: [
        OverlayEntry(
          builder: (_) => MediaQuery(
            data: const MediaQueryData(size: Size(800, 600)),
            child: FTheme(
              data: buildLingoTheme(
                const AppSettings(),
                Brightness.light,
                touch: compact,
              ),
              child: LxScope(
                glass: false,
                compact: compact,
                accent: 'indigo',
                child: FToaster(child: body),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

void main() {
  group('AiWordActionRow R-to-refresh mnemonic (desktop)', () {
    testWidgets('R re-runs the mnemonic callback, repeatedly', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _host(
          AiWordActionRow(
            onMnemonic: () async {
              calls++;
            },
          ),
        ),
      );
      expect(find.text('AI 助记'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      expect(calls, 1);

      // Refresh again: each press re-rolls one new hook.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      expect(calls, 2);
    });

    testWidgets('phone (compact) layout ignores R', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _host(
          AiWordActionRow(
            onMnemonic: () async {
              calls++;
            },
          ),
          compact: true,
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      expect(calls, 0);
    });

    testWidgets('R is ignored while a mnemonic is generating', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _host(
          AiWordActionRow(
            busyKinds: const {'mnemonic'},
            onMnemonic: () async {
              calls++;
            },
          ),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      expect(calls, 0);
    });

    testWidgets('Ctrl+R is not a refresh', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _host(
          AiWordActionRow(
            onMnemonic: () async {
              calls++;
            },
          ),
        ),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(calls, 0);
    });

    testWidgets('typed r in a text field never refreshes', (tester) async {
      var calls = 0;
      final ctrl = TextEditingController();
      addTearDown(ctrl.dispose);
      await tester.pumpWidget(
        _host(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AiWordActionRow(
                onMnemonic: () async {
                  calls++;
                },
              ),
              const SizedBox(height: 12),
              FTextField(control: FTextFieldControl.managed(controller: ctrl)),
            ],
          ),
        ),
      );

      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(calls, 0);
    });
  });
}
