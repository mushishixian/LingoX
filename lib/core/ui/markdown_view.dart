import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:markdown/markdown.dart' as md;

import 'tokens.dart';
import 'word_hover_popup.dart';

/// Copies [markdown]'s source text to the clipboard (not just the rendered
/// plain text) and shows a confirmation toast when a toaster is available.
Future<void> copyMarkdownToClipboard(
  BuildContext context,
  String markdown,
) async {
  await Clipboard.setData(ClipboardData(text: markdown));
  if (!context.mounted) return;
  if (context.findAncestorStateOfType<FToasterState>() == null) return;
  showFToast(context: context, title: const Text('已复制 Markdown'));
}

/// Renders card Markdown (front/back of a StudyCard) with the design system.
///
/// Single newlines render as line breaks (GitHub-comment style). Text is a
/// `Text.rich`, so it stays selectable inside `LxSelectable`.
class LxMarkdown extends StatelessWidget {
  /// Markdown source.
  final String data;

  /// Base text style for paragraphs (size, color, height). Headings, code
  /// and quotes derive from it.
  final TextStyle? style;

  /// Centers paragraphs (used on the review card front).
  final TextAlign textAlign;

  /// When true, English tokens in the text become hover/tap words that
  /// pop up their dictionary explanation (see word_hover_popup.dart).
  /// Off by default; card review turns it on for fronts and backs.
  final bool hoverWords;

  /// Adds a popped-up word as a card; enables the popup's plus button.
  final Future<void> Function(String word)? onAddWord;

  /// Already-in-cards check for those popups (check instead of plus).
  final Future<bool> Function(String word)? inCards;

  const LxMarkdown(
    this.data, {
    super.key,
    this.style,
    this.textAlign = TextAlign.start,
    this.hoverWords = false,
    this.onAddWord,
    this.inCards,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final body = FTheme.of(context).typography.md.copyWith(color: lx.text);
    final base = DefaultTextStyle.of(context).style.merge(body.merge(style));
    try {
      final nodes = _prepare(data, encodeHtml: false, keepCheckboxes: true);
      if (nodes.isEmpty) return const SizedBox.shrink();
      final renderer = _Renderer(
        lx: lx,
        hoverWords: hoverWords,
        onAddWord: onAddWord,
        inCards: inCards,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _interleave(
          renderer.blocks(nodes, base: base, depth: 0, align: textAlign),
          _kBlockGap,
        ),
      );
    } catch (_) {
      // The renderer should not throw; if it ever does, show the source.
      return Text(data, style: base, textAlign: textAlign);
    }
  }
}

/// Markdown converted to plain text for one-line previews (list rows,
/// search): markup removed, block breaks collapsed to spaces.
String markdownToPlainText(String data) {
  try {
    final buffer = StringBuffer();
    for (final node in _prepare(
      data,
      encodeHtml: false,
      keepCheckboxes: false,
    )) {
      _plainInto(buffer, node);
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  } catch (_) {
    return data.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

/// Maps a rendered plain-text [selection] from [data] back to the Markdown
/// source that produced it.
///
/// Surrounding inline markup (`**bold**`, `*em*`, `` `code` ``, `~~del~~`),
/// links and line prefixes (`- `, `1. `, `> `, `# `) are kept when the
/// selection covers the corresponding visible text, so copying or adding a
/// selected passage keeps its Markdown formatting. Returns null when the
/// selection cannot be located in [data].
String? markdownSourceForSelection(String data, String selection) {
  final needles = _selectionNeedles(selection);
  if (needles.isEmpty) return null;
  try {
    final source = data.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final nodes = _prepare(source, encodeHtml: false, keepCheckboxes: false);
    final chars = <String>[];
    final offsets = <int>[];
    var cursor = 0;

    void addText(String text, int? baseOffset) {
      for (var i = 0; i < text.length; i++) {
        final ch = text[i];
        chars.add(ch == '\n' ? ' ' : ch);
        offsets.add(baseOffset == null ? -1 : baseOffset + i);
      }
    }

    void walk(md.Node node) {
      if (node is md.Text) {
        final text = node.text;
        if (text.isEmpty) return;
        final at = source.indexOf(text, cursor);
        if (at >= 0) {
          addText(text, at);
          cursor = at + text.length;
        } else {
          // Synthetic text (image alt / checkbox) or decoded entities cannot
          // anchor a source range, but still take part in matching.
          addText(text, null);
        }
        return;
      }
      if (node is! md.Element) {
        addText(node.textContent, null);
        return;
      }
      if (node.tag == 'br') {
        chars.add(' ');
        offsets.add(-1);
        return;
      }
      final children = node.children;
      if (children == null) return;
      final inline = _inlineTags.contains(node.tag);
      if (!inline) {
        chars.add(' ');
        offsets.add(-1);
      }
      for (final child in children) {
        walk(child);
      }
      if (!inline) {
        chars.add(' ');
        offsets.add(-1);
      }
    }

    for (final node in nodes) {
      walk(node);
    }

    // Collapse whitespace the same way markdownToPlainText does, keeping the
    // source offset for each visible character.
    final plainBuffer = StringBuffer();
    final plainOffsets = <int>[];
    var pendingSpace = false;
    for (var i = 0; i < chars.length; i++) {
      final ch = chars[i];
      if (ch.trim().isEmpty) {
        pendingSpace = plainBuffer.length > 0;
        continue;
      }
      if (pendingSpace) {
        plainBuffer.write(' ');
        plainOffsets.add(-1);
        pendingSpace = false;
      }
      plainBuffer.write(ch);
      plainOffsets.add(offsets[i]);
    }
    final plain = plainBuffer.toString();

    // Selection across block widgets may have no separating space.
    final compactBuffer = StringBuffer();
    final compactOffsets = <int>[];
    for (var i = 0; i < plain.length; i++) {
      if (plain[i] == ' ') continue;
      compactBuffer.write(plain[i]);
      compactOffsets.add(plainOffsets[i]);
    }
    final compact = compactBuffer.toString();

    String? matchedNeedle;
    var matchedOffsets = plainOffsets;
    var matchedAt = -1;
    for (final needle in needles) {
      var at = plain.indexOf(needle);
      if (at >= 0) {
        matchedNeedle = needle;
        matchedOffsets = plainOffsets;
        matchedAt = at;
        break;
      }
      final compactNeedle = needle.replaceAll(' ', '');
      if (compactNeedle.isEmpty) continue;
      at = compact.indexOf(compactNeedle);
      if (at >= 0) {
        matchedNeedle = compactNeedle;
        matchedOffsets = compactOffsets;
        matchedAt = at;
        break;
      }
    }
    if (matchedAt < 0 || matchedNeedle == null) return null;
    var first = matchedAt;
    var last = matchedAt + matchedNeedle.length - 1;
    // Synthetic characters (list markers, images, checkboxes, layout
    // separators) have no source offset; anchor on the first/last real one.
    while (first <= last && matchedOffsets[first] < 0) {
      first++;
    }
    while (last >= first && matchedOffsets[last] < 0) {
      last--;
    }
    if (first > last) return null;
    final startOffset = matchedOffsets[first];
    final endOffset = matchedOffsets[last];
    if (startOffset < 0 || endOffset < 0 || endOffset < startOffset) {
      return null;
    }
    return _expandMarkdownSelection(source, startOffset, endOffset);
  } catch (_) {
    return null;
  }
}

/// Whitespace-normalized selection candidates: the selection as-is, then
/// variants without the list markers the renderer shows in separate text
/// widgets (`•`/`◦`/`▪` or `1.`), which are not part of the AST item text.
List<String> _selectionNeedles(String selection) {
  String collapse(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final exact = collapse(selection);
  if (exact.isEmpty) return const [];

  final lines = selection
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final withoutLineMarkers = <String>[];
  for (final raw in lines) {
    final line = raw
        .trim()
        .replaceFirst(RegExp(r'^(?:[•◦▪]|\d+[.)])\s*'), '')
        .trim();
    if (line.isNotEmpty) withoutLineMarkers.add(line);
  }
  final lineCandidate = collapse(withoutLineMarkers.join(' '));

  // When SelectionArea joins rows without a newline, strip markers inline.
  final inlineCandidate = collapse(
    selection
        .replaceAll(RegExp(r'[•◦▪]'), ' ')
        .replaceAll(RegExp(r'(?:^|\s)\d+[.)]\s*'), ' '),
  );

  return <String>{
    exact,
    if (lineCandidate.isNotEmpty) lineCandidate,
    if (inlineCandidate.isNotEmpty) inlineCandidate,
  }.toList();
}

String _expandMarkdownSelection(String source, int start, int end) {
  var from = start;
  var to = end + 1;
  if (to > source.length) to = source.length;

  // Inline wrappers touching the selection boundaries: **bold**, *em*,
  // `code`, ~~del~~. Left and right runs are handled independently so a
  // selection that starts at the first character of a formatted span and
  // continues past it still keeps the opening markers (and vice versa).
  bool isInlineMarker(String ch) =>
      ch == '*' || ch == '_' || ch == '~' || ch == '`';
  if (from > 0 && isInlineMarker(source[from - 1])) {
    final marker = source[from - 1];
    var left = from;
    while (left > 0 && source[left - 1] == marker) {
      left--;
    }
    from = left;
  }
  if (to < source.length && isInlineMarker(source[to])) {
    final marker = source[to];
    var right = to;
    while (right < source.length && source[right] == marker) {
      right++;
    }
    to = right;
  }

  // Link label: [label](url), including when the selection starts/ends at a
  // label boundary and continues outside the link.
  if (from > 0 &&
      source[from - 1] == '[' &&
      source.indexOf('](', from) >= 0) {
    from -= 1;
  }
  if (to < source.length &&
      source[to] == ']' &&
      to + 1 < source.length &&
      source[to + 1] == '(') {
    final close = source.indexOf(')', to + 2);
    if (close >= 0) to = close + 1;
  }

  // Keep the block prefix when the selection starts at the first visible
  // character of a list item, heading, or blockquote line.
  final lineStart = from == 0 ? 0 : source.lastIndexOf('\n', from - 1) + 1;
  if (lineStart <= from) {
    final prefix = source.substring(lineStart, from);
    if (RegExp(
      r'^\s*(?:#{1,6}\s+|>\s*|[-*+]\s+|\d+[.)]\s+)?$',
    ).hasMatch(prefix)) {
      from = lineStart;
    }
  }

  return source.substring(from, to).trim();
}

/// Markdown converted to HTML for Anki note fields.
///
/// Text is HTML-escaped, single newlines become `<br>`, and a lone paragraph
/// is emitted without its `<p>` wrapper.
String markdownToAnkiHtml(String data) {
  try {
    final nodes = _prepare(data, encodeHtml: true, keepCheckboxes: false);
    if (nodes.isEmpty) return '';
    final single = nodes.length == 1 ? nodes.first : null;
    final toRender = single is md.Element && single.tag == 'p'
        ? (single.children ?? const <md.Node>[])
        : nodes;
    return md
        .renderToHtml(toRender)
        .replaceAll('<br />\n', '<br>')
        .replaceAll('<br />', '<br>')
        .trim();
  } catch (_) {
    return data
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .trim();
  }
}

// ---------------------------------------------------------------------------
// Parsing and normalization
// ---------------------------------------------------------------------------

const double _kBlockGap = 8;
const double _kItemGap = 4;

const _inlineTags = {
  'a',
  'br',
  'code',
  'del',
  'em',
  'input',
  'img',
  'kbd',
  'span',
  'strong',
  'sub',
  'sup',
  'u',
  's',
};

const _monoFallback = ['Consolas', 'Menlo', 'Courier New'];

/// A line starting with `<` is parsed as an ordinary paragraph, so its text
/// is inline-parsed and escaped like everything else. Without this, the HTML
/// block syntax emits the raw line, which Anki HTML would then carry unescaped.
class _HtmlLineAsParagraph extends md.BlockSyntax {
  const _HtmlLineAsParagraph();

  @override
  RegExp get pattern => RegExp(r'^ {0,3}<');

  @override
  bool canParse(md.BlockParser parser) =>
      pattern.hasMatch(parser.current.content);

  @override
  md.Node? parse(md.BlockParser parser) =>
      const md.ParagraphSyntax().parse(parser);
}

/// GitHub-flavored syntax without raw inline HTML either.
final md.ExtensionSet _gfmNoHtml = md.ExtensionSet(
  [
    const _HtmlLineAsParagraph(),
    ...md.ExtensionSet.gitHubFlavored.blockSyntaxes,
  ],
  md.ExtensionSet.gitHubFlavored.inlineSyntaxes
      .where((s) => s is! md.InlineHtmlSyntax)
      .toList(),
);

/// Parses [data] and normalizes the tree for rendering:
/// - raw HTML / unparsed blocks become literal text;
/// - newlines inside text (outside code) become `br` elements;
/// - images become their alt text in brackets;
/// - task checkboxes become ☐/☑ text unless [keepCheckboxes] is set.
List<md.Node> _prepare(
  String data, {
  required bool encodeHtml,
  required bool keepCheckboxes,
}) {
  final source = data.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (source.trim().isEmpty) return const [];
  final document = md.Document(
    extensionSet: _gfmNoHtml,
    encodeHtml: encodeHtml,
  );
  final out = <md.Node>[];
  for (final node in document.parse(source)) {
    _normalizeInto(out, node, keepCheckboxes: keepCheckboxes);
  }
  return out;
}

void _normalizeInto(
  List<md.Node> out,
  md.Node node, {
  required bool keepCheckboxes,
}) {
  if (node is md.Text) {
    if (!node.text.contains('\n')) {
      out.add(node);
      return;
    }
    final lines = node.text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) out.add(md.Element.empty('br'));
      if (lines[i].isNotEmpty) out.add(md.Text(lines[i]));
    }
    return;
  }
  if (node is! md.Element) {
    out.add(md.Text(node.textContent));
    return;
  }
  switch (node.tag) {
    case 'img':
      final alt = (node.attributes['alt'] ?? '').trim();
      out.add(md.Text(alt.isEmpty ? '[image]' : '[$alt]'));
      return;
    case 'input':
      if (keepCheckboxes) {
        out.add(node);
      } else {
        final checked = node.attributes.containsKey('checked');
        out.add(md.Text(checked ? '☑ ' : '☐ '));
      }
      return;
    case 'pre':
    case 'code':
      // Code keeps its newlines and text verbatim.
      out.add(node);
      return;
  }
  final children = node.children;
  if (children == null) {
    out.add(node);
    return;
  }
  final normalized = <md.Node>[];
  for (final child in children) {
    _normalizeInto(normalized, child, keepCheckboxes: keepCheckboxes);
  }
  out.add(md.Element(node.tag, normalized)..attributes.addAll(node.attributes));
}

// ---------------------------------------------------------------------------
// Plain text
// ---------------------------------------------------------------------------

void _plainInto(StringBuffer buffer, md.Node node) {
  if (node is md.Text) {
    buffer.write(node.text.replaceAll('\n', ' '));
    return;
  }
  if (node is! md.Element) {
    buffer.write(node.textContent);
    return;
  }
  if (node.tag == 'br') {
    buffer.write(' ');
    return;
  }
  final children = node.children;
  if (children == null) return;
  // Inline markup concatenates; every block boundary becomes a space.
  final inline = _inlineTags.contains(node.tag);
  if (!inline) buffer.write(' ');
  for (final child in children) {
    _plainInto(buffer, child);
  }
  if (!inline) buffer.write(' ');
}

// ---------------------------------------------------------------------------
// Widget rendering
// ---------------------------------------------------------------------------

List<Widget> _interleave(List<Widget> items, double gap) {
  final out = <Widget>[];
  for (var i = 0; i < items.length; i++) {
    if (i > 0) out.add(SizedBox(height: gap));
    out.add(items[i]);
  }
  return out;
}

bool _isInline(md.Node node) {
  if (node is md.Text) return true;
  if (node is md.Element) return _inlineTags.contains(node.tag);
  return true;
}

bool _isBlankRun(List<md.Node> run) =>
    run.every((n) => n is md.Text && n.text.trim().isEmpty);

class _Renderer {
  final LxColors lx;
  final bool hoverWords;
  final Future<void> Function(String word)? onAddWord;
  final Future<bool> Function(String word)? inCards;

  const _Renderer({
    required this.lx,
    this.hoverWords = false,
    this.onAddWord,
    this.inCards,
  });

  /// Block widgets for [nodes]. Runs of inline nodes become paragraphs.
  List<Widget> blocks(
    List<md.Node> nodes, {
    required TextStyle base,
    required int depth,
    required TextAlign align,
  }) {
    final out = <Widget>[];
    final run = <md.Node>[];

    void flushRun() {
      if (run.isEmpty) return;
      if (!_isBlankRun(run)) {
        out.add(_paragraph(List.of(run), base, align));
      }
      run.clear();
    }

    for (final node in nodes) {
      if (_isInline(node)) {
        run.add(node);
        continue;
      }
      flushRun();
      out.add(
        _block(node as md.Element, base: base, depth: depth, align: align),
      );
    }
    flushRun();
    return out;
  }

  Widget _block(
    md.Element el, {
    required TextStyle base,
    required int depth,
    required TextAlign align,
  }) {
    final tag = el.tag;
    final children = el.children ?? const <md.Node>[];
    switch (tag) {
      case 'p':
        return _paragraph(children, base, align);
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        return _heading(tag, children, base, align);
      case 'ul':
      case 'ol':
        return _list(el, base: base, depth: depth);
      case 'blockquote':
        return Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: lx.accent, width: 3)),
          ),
          padding: const EdgeInsets.only(left: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _interleave(
              blocks(
                children,
                base: base.copyWith(color: lx.textMuted),
                depth: depth,
                align: TextAlign.start,
              ),
              _kBlockGap,
            ),
          ),
        );
      case 'pre':
        return _codeBlock(el, base);
      case 'hr':
        return Container(height: 1, color: lx.border);
      case 'table':
        return _table(el, base);
      default:
        // Unknown block containers: render their content in place.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _interleave(
            blocks(children, base: base, depth: depth, align: align),
            _kBlockGap,
          ),
        );
    }
  }

  Widget _paragraph(List<md.Node> nodes, TextStyle base, TextAlign align) =>
      Text.rich(
        TextSpan(children: _spans(nodes, base)),
        style: base,
        textAlign: align,
      );

  Widget _heading(
    String tag,
    List<md.Node> nodes,
    TextStyle base,
    TextAlign align,
  ) {
    final size = base.fontSize ?? 15;
    final factor = switch (tag) {
      'h1' => 1.35,
      'h2' => 1.2,
      'h3' => 1.1,
      'h5' => 0.95,
      _ => 1.0,
    };
    final headingStyle = base.copyWith(
      fontSize: size * factor,
      fontWeight: FontWeight.w700,
      height: 1.3,
    );
    return Text.rich(
      TextSpan(children: _spans(nodes, base, headingStyle)),
      style: headingStyle,
      textAlign: align,
    );
  }

  Widget _list(md.Element el, {required TextStyle base, required int depth}) {
    final ordered = el.tag == 'ol';
    final start = int.tryParse(el.attributes['start'] ?? '') ?? 1;
    final items = (el.children ?? const <md.Node>[])
        .whereType<md.Element>()
        .where((n) => n.tag == 'li')
        .toList();
    if (items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _interleave(
          blocks(
            el.children ?? const [],
            base: base,
            depth: depth,
            align: TextAlign.start,
          ),
          _kBlockGap,
        ),
      );
    }

    final size = base.fontSize ?? 15;
    final bullets = const ['•', '◦', '▪'];
    final bullet = bullets[depth % bullets.length];
    final labels = [
      for (var i = 0; i < items.length; i++) ordered ? '${start + i}.' : bullet,
    ];
    final markerWidth = ordered
        ? size *
                  0.62 *
                  labels.map((l) => l.length).reduce((a, b) => a > b ? a : b) +
              size * 0.5
        : size * 1.4;

    final rows = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final checked = _taskState(item);
      final marker = checked == null ? labels[i] : (checked ? '☑' : '☐');
      final content = checked == null
          ? (item.children ?? const <md.Node>[])
          : _stripCheckbox(item);
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: markerWidth,
              child: Text(
                marker,
                style: base,
                textAlign: ordered && checked == null
                    ? TextAlign.end
                    : TextAlign.start,
              ),
            ),
            SizedBox(width: size * 0.4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _interleave(
                  blocks(
                    content,
                    base: base,
                    depth: depth + 1,
                    align: TextAlign.start,
                  ),
                  _kItemGap,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(left: depth == 0 ? 0 : size * 0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _interleave(rows, _kItemGap),
      ),
    );
  }

  /// Checkbox state of a task list item, or null for a plain item.
  bool? _taskState(md.Element item) {
    final children = item.children ?? const <md.Node>[];
    if (children.isEmpty) return null;
    final first = children.first;
    if (first is md.Element && first.tag == 'input') {
      return first.attributes.containsKey('checked');
    }
    if (first is md.Element &&
        first.tag == 'p' &&
        (first.children?.isNotEmpty ?? false)) {
      final inner = first.children!.first;
      if (inner is md.Element && inner.tag == 'input') {
        return inner.attributes.containsKey('checked');
      }
    }
    return null;
  }

  /// Item content with the leading checkbox removed.
  List<md.Node> _stripCheckbox(md.Element item) {
    final children = List<md.Node>.of(item.children ?? const <md.Node>[]);
    final first = children.first;
    if (first is md.Element && first.tag == 'input') {
      children.removeAt(0);
    } else if (first is md.Element && first.tag == 'p') {
      final kids = List<md.Node>.of(first.children ?? const <md.Node>[]);
      kids.removeAt(0);
      children[0] = md.Element('p', kids);
    }
    return children;
  }

  Widget _codeBlock(md.Element pre, TextStyle base) {
    var code = pre.textContent;
    if (code.endsWith('\n')) code = code.substring(0, code.length - 1);
    return Container(
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      padding: const EdgeInsets.all(LxSpace.md),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text(code, style: _mono(base).copyWith(color: lx.text)),
      ),
    );
  }

  Widget _table(md.Element table, TextStyle base) {
    final rows = <md.Element>[];
    var headerCount = 0;
    for (final section in (table.children ?? const <md.Node>[])) {
      if (section is! md.Element) continue;
      if (section.tag == 'tr') {
        rows.add(section);
      } else if (section.tag == 'thead' || section.tag == 'tbody') {
        if (section.tag == 'thead') headerCount = rows.length + 1;
        rows.addAll(
          (section.children ?? const <md.Node>[]).whereType<md.Element>().where(
            (n) => n.tag == 'tr',
          ),
        );
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();

    final columns = rows
        .map((r) => (r.children ?? const <md.Node>[]).length)
        .reduce((a, b) => a > b ? a : b);
    final size = base.fontSize ?? 15;
    final cellPadding = EdgeInsets.symmetric(
      horizontal: size * 0.7,
      vertical: size * 0.45,
    );

    final tableRows = <TableRow>[];
    for (var r = 0; r < rows.length; r++) {
      final isHeader = r < headerCount;
      final cells = (rows[r].children ?? const <md.Node>[])
          .whereType<md.Element>()
          .toList();
      final cellStyle = isHeader
          ? base.copyWith(fontWeight: FontWeight.w700)
          : base;
      tableRows.add(
        TableRow(
          decoration: isHeader ? BoxDecoration(color: lx.surfaceMuted) : null,
          children: [
            for (var c = 0; c < columns; c++)
              Padding(
                padding: cellPadding,
                child: Text.rich(
                  TextSpan(
                    children: c < cells.length
                        ? _spans(cells[c].children ?? const [], base, cellStyle)
                        : const [],
                  ),
                  style: cellStyle,
                ),
              ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: lx.border),
          defaultVerticalAlignment: TableCellVerticalAlignment.top,
          children: tableRows,
        ),
      ),
    );
  }

  /// Inline spans for [nodes]. [style] is the accumulated style at this
  /// level, used only when [hoverWords] wraps English tokens (their
  /// hover widgets need an explicit style); otherwise leaves stay
  /// unstyled and inherit as before.
  List<InlineSpan> _spans(
    List<md.Node> nodes,
    TextStyle base, [
    TextStyle? style,
  ]) {
    final cur = style ?? base;
    final out = <InlineSpan>[];
    for (final node in nodes) {
      if (node is md.Text) {
        if (hoverWords) {
          out.addAll(
            hoverEnglishSpans(
              node.text,
              cur,
              onAddWord: onAddWord,
              inCards: inCards,
            ),
          );
        } else {
          out.add(TextSpan(text: node.text));
        }
        continue;
      }
      if (node is! md.Element) {
        if (hoverWords) {
          out.addAll(
            hoverEnglishSpans(
              node.textContent,
              cur,
              onAddWord: onAddWord,
              inCards: inCards,
            ),
          );
        } else {
          out.add(TextSpan(text: node.textContent));
        }
        continue;
      }
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'br':
          out.add(const TextSpan(text: '\n'));
        case 'input':
        case 'img':
          // Checkboxes are drawn by the list; images are normalized to text.
          break;
        case 'strong':
          out.add(
            TextSpan(
              style: const TextStyle(fontWeight: FontWeight.w700),
              children: _spans(
                children,
                base,
                cur.merge(const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          );
        case 'em':
          out.add(
            TextSpan(
              style: const TextStyle(fontStyle: FontStyle.italic),
              children: _spans(
                children,
                base,
                cur.merge(const TextStyle(fontStyle: FontStyle.italic)),
              ),
            ),
          );
        case 'del':
          out.add(
            TextSpan(
              style: const TextStyle(decoration: TextDecoration.lineThrough),
              children: _spans(
                children,
                base,
                cur.merge(
                  const TextStyle(decoration: TextDecoration.lineThrough),
                ),
              ),
            ),
          );
        case 'a':
          final linkStyle = TextStyle(
            color: lx.accent,
            decoration: TextDecoration.underline,
            decorationColor: lx.accent,
          );
          out.add(
            TextSpan(
              style: linkStyle,
              children: _spans(children, base, cur.merge(linkStyle)),
            ),
          );
        case 'code':
          out.add(
            TextSpan(
              text: node.textContent,
              style: _mono(base).copyWith(backgroundColor: lx.surfaceMuted),
            ),
          );
        default:
          out.add(TextSpan(children: _spans(children, base, cur)));
      }
    }
    return out;
  }

  TextStyle _mono(TextStyle base) => base.copyWith(
    fontFamily: 'monospace',
    fontFamilyFallback: [..._monoFallback, ...?base.fontFamilyFallback],
    fontSize: (base.fontSize ?? 15) * 0.92,
  );
}
