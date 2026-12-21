import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/anki_fields.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';

Widget _host(Widget child, {Brightness brightness = Brightness.light}) {
  final settings = AppSettings(
    themeMode: brightness == Brightness.dark ? 'dark' : 'light',
  );
  return FTheme(
    data: buildLingoTheme(settings, brightness, touch: false),
    child: LxScope(
      glass: false,
      compact: false,
      accent: 'indigo',
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 480, child: child),
        ),
      ),
    ),
  );
}

Future<void> _pump(
  WidgetTester tester,
  String markdown, {
  TextAlign textAlign = TextAlign.start,
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    _host(LxMarkdown(markdown, textAlign: textAlign), brightness: brightness),
  );
}

/// The merged style that applies to the span whose text is exactly [target].
TextStyle? _styleOf(InlineSpan span, String target, TextStyle? parent) {
  if (span is! TextSpan) return null;
  final merged = parent == null ? span.style : parent.merge(span.style);
  if (span.text == target) return merged ?? const TextStyle();
  for (final child in span.children ?? const <InlineSpan>[]) {
    final found = _styleOf(child, target, merged);
    if (found != null) return found;
  }
  return null;
}

/// Style of the span [target] inside the single Text containing [containing].
TextStyle _styleIn(WidgetTester tester, String containing, String target) {
  final text = tester.widget<Text>(find.textContaining(containing).first);
  final style = _styleOf(text.textSpan!, target, text.style);
  expect(style, isNotNull, reason: 'no span "$target" in "$containing"');
  return style!;
}

String _plainOf(WidgetTester tester, String containing) {
  final text = tester.widget<Text>(find.textContaining(containing).first);
  return text.textSpan!.toPlainText();
}

void main() {
  group('LxMarkdown rendering', () {
    testWidgets('plain multi-line text keeps its lines', (tester) async {
      await _pump(tester, 'first line\nsecond line');
      expect(_plainOf(tester, 'first line'), 'first line\nsecond line');
    });

    testWidgets('empty and whitespace-only source renders nothing', (
      tester,
    ) async {
      await _pump(tester, '');
      expect(find.byType(Text), findsNothing);
      await _pump(tester, '   \n  ');
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('bold, italic, strikethrough and inline code are styled', (
      tester,
    ) async {
      await _pump(tester, 'a **bold** b *slanted* c ~~gone~~ d `mono` e');
      expect(_styleIn(tester, 'a bold', 'bold').fontWeight, FontWeight.w700);
      expect(
        _styleIn(tester, 'slanted', 'slanted').fontStyle,
        FontStyle.italic,
      );
      expect(
        _styleIn(tester, 'gone', 'gone').decoration,
        TextDecoration.lineThrough,
      );
      final code = _styleIn(tester, 'mono', 'mono');
      expect(code.fontFamily, 'monospace');
      expect(code.backgroundColor, isNotNull);
    });

    testWidgets('bullet and ordered lists show markers and nest', (
      tester,
    ) async {
      await _pump(
        tester,
        '- alpha\n  - nested one\n- beta\n\n1. first\n2. second',
      );
      expect(find.text('•'), findsNWidgets(2));
      expect(find.text('◦'), findsOneWidget);
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.textContaining('nested one'), findsOneWidget);
      expect(find.textContaining('second'), findsOneWidget);
    });

    testWidgets('blockquote gets a left accent border and its text', (
      tester,
    ) async {
      await _pump(tester, '> quoted words');
      expect(find.textContaining('quoted words'), findsOneWidget);
      final bordered = find.ancestor(
        of: find.textContaining('quoted words'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              ((w.decoration as BoxDecoration).border as Border?)?.left.width ==
                  3,
        ),
      );
      expect(bordered, findsOneWidget);
    });

    testWidgets('headings are bold and scale h1 > h2 > h3 > body', (
      tester,
    ) async {
      await _pump(tester, '# One\n\n## Two\n\n### Three\n\nbody text');
      double sizeOf(String s) =>
          tester.widget<Text>(find.text(s)).style!.fontSize!;
      final h1 = sizeOf('One');
      final h2 = sizeOf('Two');
      final h3 = sizeOf('Three');
      final body = tester.widget<Text>(find.textContaining('body')).style!;
      expect(h1, greaterThan(h2));
      expect(h2, greaterThan(h3));
      expect(h3, greaterThan(body.fontSize!));
      expect(
        tester.widget<Text>(find.text('One')).style!.fontWeight,
        FontWeight.w700,
      );
    });

    testWidgets('fenced code block is monospace in a horizontal scroller', (
      tester,
    ) async {
      await _pump(tester, '```\nfinal x = 1;\n```');
      expect(find.textContaining('final x = 1;'), findsOneWidget);
      final scroller = find.ancestor(
        of: find.textContaining('final x = 1;'),
        matching: find.byType(SingleChildScrollView),
      );
      expect(scroller, findsOneWidget);
      expect(
        tester.widget<SingleChildScrollView>(scroller).scrollDirection,
        Axis.horizontal,
      );
      expect(
        tester
            .widget<Text>(find.textContaining('final x = 1;'))
            .style!
            .fontFamily,
        'monospace',
      );
    });

    testWidgets('task list items show checkbox characters', (tester) async {
      await _pump(tester, '- [ ] todo\n- [x] done');
      expect(find.text('☐'), findsOneWidget);
      expect(find.text('☑'), findsOneWidget);
      expect(find.textContaining('todo'), findsOneWidget);
      expect(find.textContaining('done'), findsOneWidget);
    });

    testWidgets('links keep their text, accent colored and underlined', (
      tester,
    ) async {
      await _pump(tester, 'see [the docs](https://example.com) now');
      final link = _styleIn(tester, 'the docs', 'the docs');
      expect(link.decoration, TextDecoration.underline);
      expect(link.color, isNotNull);
    });

    testWidgets('images show their alt text in brackets', (tester) async {
      await _pump(tester, '![a cat](cat.png)');
      expect(find.textContaining('[a cat]'), findsOneWidget);
    });

    testWidgets('tables render as a bordered grid', (tester) async {
      await _pump(tester, '| h1 | h2 |\n|---|---|\n| 1 | 2 |');
      expect(find.byType(Table), findsOneWidget);
      expect(find.text('h1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('horizontal rule draws a 1px line', (tester) async {
      await _pump(tester, 'above\n\n---\n\nbelow');
      expect(
        find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.maxHeight == 1,
        ),
        findsOneWidget,
      );
    });

    testWidgets('textAlign applies to paragraphs', (tester) async {
      await _pump(tester, 'centered line', textAlign: TextAlign.center);
      expect(
        tester.widget<Text>(find.textContaining('centered line')).textAlign,
        TextAlign.center,
      );
    });

    testWidgets('textAlign centers only top-level paragraphs and headings', (
      tester,
    ) async {
      await _pump(
        tester,
        '# Centered head\n\nCentered para\n\n- list item\n\n> quoted line\n\n'
        '```\ncode line\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |',
        textAlign: TextAlign.center,
      );
      TextAlign alignOf(String s) =>
          tester.widget<Text>(find.textContaining(s).first).textAlign ??
          TextAlign.start;
      expect(alignOf('Centered head'), TextAlign.center);
      expect(alignOf('Centered para'), TextAlign.center);
      expect(alignOf('list item'), TextAlign.start);
      expect(alignOf('quoted line'), TextAlign.start);
      expect(alignOf('code line'), TextAlign.start);
      expect(alignOf('2'), TextAlign.start);
      expect(find.text('•'), findsOneWidget);
      expect(tester.widget<Text>(find.text('•')).textAlign, TextAlign.start);
    });

    testWidgets('renders in dark mode without errors', (tester) async {
      await _pump(
        tester,
        '# Title\n\n- item\n\n> quote\n\n`code`',
        brightness: Brightness.dark,
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('code'), findsOneWidget);
    });

    testWidgets('malformed markdown does not throw', (tester) async {
      const samples = [
        '**unclosed',
        '```\nno end fence',
        '| a | b |\n|',
        '[x](',
        '<div',
        '> > > ',
        '- \n-\n  - ',
        '# ',
        '\t\t\tdeep tab code',
        '![](',
        '&#xZZ; &unknown; &',
        '1. \n\n   \n2.',
      ];
      for (final sample in samples) {
        await _pump(tester, sample);
        expect(tester.takeException(), isNull, reason: sample);
      }
    });
  });

  group('markdownToPlainText', () {
    test('strips markup and joins blocks with spaces', () {
      expect(
        markdownToPlainText('**take off** 起飞\n- a\n- b'),
        'take off 起飞 a b',
      );
    });

    test('headings, quotes and code become single-line words', () {
      expect(markdownToPlainText('# Title\n\nbody'), 'Title body');
      expect(markdownToPlainText('> quoted\n> more'), 'quoted more');
      expect(markdownToPlainText('see `code` now'), 'see code now');
    });

    test('links keep their text, images their alt text', () {
      expect(
        markdownToPlainText('[link](https://x.y) and ![cat](c.png)'),
        'link and [cat]',
      );
    });

    test('tables and task lists flatten', () {
      expect(markdownToPlainText('| a | b |\n|---|---|\n| 1 | 2 |'), 'a b 1 2');
      expect(markdownToPlainText('- [x] done\n- [ ] open'), '☑ done ☐ open');
    });

    test('entities are decoded', () {
      expect(markdownToPlainText('&amp; &lt;tag&gt;'), '& <tag>');
    });

    test('empty and whitespace input give an empty string', () {
      expect(markdownToPlainText(''), '');
      expect(markdownToPlainText('  \n  '), '');
    });

    test('plain text is trimmed and lines are joined', () {
      expect(markdownToPlainText('  hello\nworld  '), 'hello world');
    });
  });

  group('markdownSourceForSelection', () {
    test('keeps inline formatting around the selected text', () {
      const source = '**affect** 是动词，表示“影响”。';
      expect(markdownSourceForSelection(source, 'affect'), '**affect**');
      expect(markdownSourceForSelection(source, '影响'), '影响');
      expect(
        markdownSourceForSelection(source, 'affect 是动词'),
        '**affect** 是动词',
      );
    });

    test('keeps list, heading and blockquote prefixes', () {
      const source = '# 标题\n\n- 表示影响\n- 常见搭配 effect\n\n> 引用内容';
      expect(markdownSourceForSelection(source, '表示影响'), '- 表示影响');
      expect(
        markdownSourceForSelection(source, '常见搭配 effect'),
        '- 常见搭配 effect',
      );
      expect(markdownSourceForSelection(source, '标题'), '# 标题');
      expect(markdownSourceForSelection(source, '引用内容'), '> 引用内容');
    });

    test('supports inline code, links and multi-block selections', () {
      expect(
        markdownSourceForSelection('see `code` now', 'code'),
        '`code`',
      );
      expect(
        markdownSourceForSelection('see [link](https://x.y) now', 'link'),
        '[link](https://x.y)',
      );
      const source = '**take off** 起飞\n- a\n- b';
      expect(
        markdownSourceForSelection(source, 'a b'),
        '- a\n- b',
      );
    });

    test('ignores rendered list markers in the selection', () {
      const source = '- 表示影响\n- 常见搭配 effect\n\n1. 第一项\n2. 第二项';
      expect(markdownSourceForSelection(source, '• 表示影响'), '- 表示影响');
      expect(
        markdownSourceForSelection(source, '• 表示影响\n• 常见搭配 effect'),
        '- 表示影响\n- 常见搭配 effect',
      );
      expect(
        markdownSourceForSelection(source, '1. 第一项\n2. 第二项'),
        '1. 第一项\n2. 第二项',
      );
    });

    test('returns null when the selection is not found', () {
      expect(markdownSourceForSelection('hello world', 'missing'), isNull);
      expect(markdownSourceForSelection('hello', '  '), isNull);
      expect(markdownSourceForSelection('', 'x'), isNull);
    });
  });

  group('markdownToAnkiHtml', () {
    test('text is HTML-escaped', () {
      expect(markdownToAnkiHtml('a < b & c'), 'a &lt; b &amp; c');
    });

    test('raw HTML in the source is escaped, not emitted', () {
      expect(markdownToAnkiHtml('<b>x</b>'), '&lt;b&gt;x&lt;/b&gt;');
      expect(
        markdownToAnkiHtml('<div>hi</div>\n\nnext'),
        contains('&lt;div&gt;hi&lt;/div&gt;'),
      );
    });

    test('single newlines become line breaks', () {
      expect(markdownToAnkiHtml('line1\nline2'), 'line1<br>line2');
    });

    test('a single plain paragraph has no <p> wrapper', () {
      expect(markdownToAnkiHtml('hello there'), 'hello there');
      expect(
        markdownToAnkiHtml('**bold**\nnext'),
        '<strong>bold</strong><br>next',
      );
    });

    test('multiple blocks keep their tags and have no trailing newline', () {
      final html = markdownToAnkiHtml('# T\n\nbody');
      expect(html, '<h1>T</h1>\n<p>body</p>');
      expect(html.endsWith('\n'), isFalse);
    });

    test('code blocks are kept verbatim', () {
      expect(
        markdownToAnkiHtml('```\na < b\n  x\n```'),
        '<pre><code>a &lt; b\n  x\n</code></pre>',
      );
    });

    test('images become their alt text and checkboxes become characters', () {
      expect(markdownToAnkiHtml('![a](b.png)'), '[a]');
      expect(markdownToAnkiHtml('- [ ] x'), contains('☐ x'));
    });

    test('empty input gives an empty string', () {
      expect(markdownToAnkiHtml(''), '');
    });

    test('malformed input does not throw', () {
      for (final sample in ['**x', '```', '| a |\n|', '[x](', '<div', '&']) {
        expect(() => markdownToAnkiHtml(sample), returnsNormally);
        expect(() => markdownToPlainText(sample), returnsNormally);
      }
    });
  });

  group('ankiFieldValue', () {
    final card = StudyCard(
      id: 1,
      front: '**take off** a < b',
      back: 'line one\n- item',
      source: 'manual',
      sourceLabel: '',
      category: WritingIssueCategory.vocabulary,
      originalText: 'x\ny',
      suggestionText: '',
      createdAt: '2026-01-01T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
      tags: const [],
      typingAnswer: null,
    );

    test('front and back use the Markdown HTML rendering', () {
      expect(
        ankiFieldValue(card, 'front'),
        '<strong>take off</strong> a &lt; b',
      );
      expect(
        ankiFieldValue(card, 'back'),
        '<p>line one</p>\n<ul>\n<li>item</li>\n</ul>',
      );
    });

    test('other columns keep the plain escaping', () {
      expect(ankiFieldValue(card, 'originalText'), 'x<br>y');
    });
  });
}
