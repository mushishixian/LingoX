import 'dart:convert';

/// Category of one release-note line, from its prefix (新增 / 优化 / 修复).
enum ReleaseNoteCategory { added, improved, fixed, other }

/// One line of release notes. [text] keeps inline Markdown (bold, code).
class ReleaseNoteItem {
  final ReleaseNoteCategory category;
  final String text;

  const ReleaseNoteItem({required this.category, required this.text});

  @override
  String toString() => 'ReleaseNoteItem(${category.name}, $text)';
}

/// `新增：` `优化：` `修复：` (and 改进 / 修正) at the start of a bullet, with
/// either a full-width or a half-width colon.
final _prefixPattern = RegExp(r'^(新增|优化|修复|改进|修正)\s*[:：]\s*(.*)$');

/// A Markdown list marker (`- `, `* `, `+ `, `• `, `1. `) in front of a line.
final _bulletPattern = RegExp(r'^(?:[-*+•]|\d+\.)\s+');

ReleaseNoteCategory? _categoryFor(String prefix) => switch (prefix) {
  '新增' => ReleaseNoteCategory.added,
  '优化' || '改进' => ReleaseNoteCategory.improved,
  '修复' || '修正' => ReleaseNoteCategory.fixed,
  _ => null,
};

/// Splits Markdown release notes into items. Blank lines are skipped. A line
/// with a known prefix gets its category and the text after the colon; any
/// other line (including old notes with no prefix) is [ReleaseNoteCategory.other]
/// with the whole line as text.
List<ReleaseNoteItem> parseReleaseNotes(String notes) {
  final items = <ReleaseNoteItem>[];
  for (final raw in const LineSplitter().convert(notes)) {
    final line = raw.trim().replaceFirst(_bulletPattern, '').trim();
    if (line.isEmpty) continue;
    final match = _prefixPattern.firstMatch(line);
    final category = match == null ? null : _categoryFor(match.group(1)!);
    if (match != null && category != null) {
      final text = match.group(2)!.trim();
      if (text.isNotEmpty) items.add(ReleaseNoteItem(category: category, text: text));
    } else {
      items.add(ReleaseNoteItem(category: ReleaseNoteCategory.other, text: line));
    }
  }
  return items;
}

/// Items grouped by category, in display order (added, improved, fixed,
/// other). Empty categories are left out.
Map<ReleaseNoteCategory, List<ReleaseNoteItem>> groupReleaseNotes(
  List<ReleaseNoteItem> items,
) {
  final groups = <ReleaseNoteCategory, List<ReleaseNoteItem>>{};
  for (final category in ReleaseNoteCategory.values) {
    final list = [for (final i in items) if (i.category == category) i];
    if (list.isNotEmpty) groups[category] = list;
  }
  return groups;
}
