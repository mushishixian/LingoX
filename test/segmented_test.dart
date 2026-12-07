// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/ui/components.dart';

class _Host extends StatefulWidget {
  const _Host({required this.expand});
  final bool expand;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  String value = 'a';

  @override
  Widget build(BuildContext context) => LxSegmented<String>(
    expand: widget.expand,
    value: value,
    onChanged: (v) => setState(() => value = v),
    segments: const [
      LxSegment('a', '复习'),
      LxSegment('b', '短语和词组'),
      LxSegment('c', '统计'),
    ],
  );
}

Future<void> _pump(WidgetTester tester, {required bool expand}) async {
  await tester.pumpWidget(
    Localizations(
      locale: const Locale('zh'),
      delegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: FTheme(
            data: buildLingoTheme(
              const AppSettings(),
              Brightness.light,
              touch: false,
            ),
            child: LxScope(
              glass: false,
              compact: false,
              accent: 'indigo',
              child: Center(
                child: SizedBox(width: 600, child: _Host(expand: expand)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Every painted pill: the sliding highlight plus any segment painting its
/// own. In light mode a pill is the only decoration with a shadow (the track
/// has none).
List<Rect> _pills(WidgetTester tester) {
  final finder = find.descendant(
    of: find.byType(LxSegmented<String>),
    matching: find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).boxShadow != null,
    ),
  );
  return [
    for (var i = 0; i < finder.evaluate().length; i++)
      tester.getRect(finder.at(i)),
  ];
}

Rect _segment(WidgetTester tester, String label) => tester.getRect(
  find
      .ancestor(of: find.text(label), matching: find.byType(GestureDetector))
      .first,
);

void main() {
  for (final expand in const [false, true]) {
    testWidgets('one highlight slides to the tapped tab (expand: $expand)', (
      tester,
    ) async {
      await _pump(tester, expand: expand);
      expect(_pills(tester), hasLength(1));
      expect(_pills(tester).single, _segment(tester, '复习'));

      await tester.tap(find.text('短语和词组'));
      // Mid-animation: still exactly one painted pill (no second, fading
      // background on the old or new tab).
      for (var ms = 0; ms < 240; ms += 40) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(_pills(tester), hasLength(1), reason: '$ms ms');
      }
      await tester.pumpAndSettle();
      expect(_pills(tester).single, _segment(tester, '短语和词组'));
      expect(tester.takeException(), isNull);
    });
  }
}
