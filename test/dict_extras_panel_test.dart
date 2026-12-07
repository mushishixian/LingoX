// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/app/app.dart';

const _jacket = DictLookup(
  query: 'jacket',
  entry: DictEntry(
    word: 'jacket',
    phonetic: "'dʒækit",
    senses: [DictSense(pos: 'n.', meaning: '夹克, 外套, 护套')],
    tags: [],
    collins: 3,
    oxford3000: true,
    rank: 3000,
    forms: {
      '过去式': 'jacketed',
      '过去分词': 'jacketed',
      '现在分词': 'jacketing',
      '第三人称单数': 'jackets',
      '复数': 'jackets',
    },
    extras: DictExtras(
      cefr: 'A1',
      collocations: ['leather jacket', 'denim jacket'],
      synonyms: ['coat', 'blazer'],
    ),
  ),
);

Future<void> _pump(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (_) => MediaQuery(
                data: MediaQueryData(size: Size(width, 900)),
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
                    child: const Padding(
                      padding: EdgeInsets.all(16),
                      child: DictEntryView(_jacket),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
}

/// The text widget whose rich text contains [text].
Finder _item(String text) => find.byWidgetPredicate(
  (w) => w is RichText && w.text.toPlainText() == text,
);

void main() {
  for (final width in const [360.0, 540.0]) {
    testWidgets('forms and related words are separate items ($width px)', (
      tester,
    ) async {
      await _pump(tester, width);

      for (final label in ['词形', '搭配', '近义']) {
        expect(find.text(label), findsOneWidget);
      }
      // Each form is its own unit ("复数 jackets"), never split across items
      // or joined into one long line.
      expect(_item('复数 jackets'), findsOneWidget);
      expect(_item('过去式 jacketed'), findsOneWidget);
      expect(_item('leather jacket'), findsOneWidget);
      expect(_item('coat'), findsOneWidget);
      expect(find.textContaining(' · '), findsNothing);

      // Each item fits on one line at this width.
      final oneLine = tester.getSize(_item('coat')).height;
      expect(tester.getSize(_item('第三人称单数 jackets')).height, oneLine);
      expect(tester.takeException(), isNull);
    });
  }
}
