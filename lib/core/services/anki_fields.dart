import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/ui/markdown_view.dart';

/// A LingoX study-card column that can be mapped onto an Anki note field.
class AnkiColumn {
  final String key;
  final String label;
  final String Function(StudyCard) read;

  const AnkiColumn({
    required this.key,
    required this.label,
    required this.read,
  });
}

String _sourceLabel(String source) => switch (source) {
  'chat' => 'AI对话',
  'translation' => '翻译练习',
  'capture' => '划词翻译',
  'maimemo' => '墨墨',
  'manual' => '手动',
  _ => source,
};

String _formatDate(String raw) {
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) return '';
  final local = parsed.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)}';
}

final List<AnkiColumn> kAnkiColumns = [
  AnkiColumn(key: 'front', label: '正面 / 问题', read: (c) => c.front),
  AnkiColumn(key: 'back', label: '背面 / 答案', read: (c) => c.back),
  AnkiColumn(
    key: 'typingAnswer',
    label: '拼写答案',
    read: (c) => c.typingAnswer ?? '',
  ),
  AnkiColumn(key: 'originalText', label: '原句', read: (c) => c.originalText),
  AnkiColumn(
    key: 'suggestionText',
    label: '建议改写',
    read: (c) => c.suggestionText,
  ),
  AnkiColumn(key: 'category', label: '分类', read: (c) => c.category.labelZh),
  AnkiColumn(key: 'source', label: '来源', read: (c) => _sourceLabel(c.source)),
  AnkiColumn(key: 'sourceLabel', label: '来源详情', read: (c) => c.sourceLabel),
  AnkiColumn(key: 'tags', label: '标签', read: (c) => c.tags.join(', ')),
  AnkiColumn(key: 'lingoxId', label: 'LingoX ID', read: (c) => '${c.id}'),
  AnkiColumn(
    key: 'createdAt',
    label: '创建时间',
    read: (c) => _formatDate(c.createdAt),
  ),
];

/// Returns the HTML-safe value of [columnKey] for [c]. Unknown or empty keys
/// yield an empty string.
String ankiFieldValue(StudyCard c, String columnKey) {
  if (columnKey.isEmpty) return '';
  for (final column in kAnkiColumns) {
    if (column.key != columnKey) continue;
    // Card text is Markdown; Anki gets its HTML rendering.
    if (columnKey == 'front' || columnKey == 'back') {
      return markdownToAnkiHtml(column.read(c));
    }
    return column
        .read(c)
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('\r\n', '\n')
        .replaceAll('\n', '<br>');
  }
  return '';
}

const Map<String, List<String>> _suggestionKeywords = {
  'front': ['front', 'question', '正面', '问题', 'text', 'word', 'expression'],
  'back': ['back', 'answer', '背面', '答案', 'meaning', 'definition', 'extra'],
  'typingAnswer': ['typing', 'type', 'spell', '拼写'],
  'originalText': ['original', '原句'],
  'suggestionText': ['suggest', 'correction', '改写'],
  'category': ['category', '分类'],
  'source': ['source', '来源'],
  'tags': ['tag', '标签'],
};

/// Heuristic default mapping from Anki field names to column keys.
/// Each column is used at most once. Fields without a match are omitted.
Map<String, String> suggestFieldMap(List<String> ankiFields) {
  final result = <String, String>{};
  final used = <String>{};
  for (final field in ankiFields) {
    final name = field.trim().toLowerCase();
    for (final entry in _suggestionKeywords.entries) {
      if (used.contains(entry.key)) continue;
      if (entry.value.contains(name)) {
        result[field] = entry.key;
        used.add(entry.key);
        break;
      }
    }
  }
  if (result.isEmpty) {
    if (ankiFields.isNotEmpty) result[ankiFields[0]] = 'front';
    if (ankiFields.length > 1) result[ankiFields[1]] = 'back';
  }
  return result;
}

/// Card tags followed by the extra tags, whitespace-normalized for Anki.
List<String> ankiTagsFor(StudyCard c, String extraTags) {
  final out = <String>[];
  final candidates = [...c.tags, ...extraTags.split(RegExp(r'\s+'))];
  for (final raw in candidates) {
    final tag = raw.trim().replaceAll(RegExp(r'\s+'), '_');
    if (tag.isEmpty || out.contains(tag)) continue;
    out.add(tag);
  }
  return out;
}
