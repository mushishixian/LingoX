import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/update/release_notes.dart';

void main() {
  group('parseReleaseNotes', () {
    test('maps 新增 / 优化 / 修复 and 改进 / 修正, with full- or half-width colons', () {
      final items = parseReleaseNotes(
        '- 新增：离线词典\n'
        '- 优化: 朗读更快\n'
        '- 修复：闪退\n'
        '- 改进：数据库\n'
        '- 修正：错别字',
      );
      expect(items.map((i) => i.category), [
        ReleaseNoteCategory.added,
        ReleaseNoteCategory.improved,
        ReleaseNoteCategory.fixed,
        ReleaseNoteCategory.improved,
        ReleaseNoteCategory.fixed,
      ]);
      expect(items.map((i) => i.text), [
        '离线词典',
        '朗读更快',
        '闪退',
        '数据库',
        '错别字',
      ]);
    });

    test('lines without a prefix are other, with the whole line as text', () {
      final items = parseReleaseNotes('- 常规更新\n- 新增：一项');
      expect(items.first.category, ReleaseNoteCategory.other);
      expect(items.first.text, '常规更新');
      expect(items.last.category, ReleaseNoteCategory.added);
    });

    test('an unknown prefix is other and keeps the colon', () {
      final items = parseReleaseNotes('- 删除：旧功能');
      expect(items.single.category, ReleaseNoteCategory.other);
      expect(items.single.text, '删除：旧功能');
    });

    test('keeps inline Markdown in the text', () {
      final items = parseReleaseNotes('- 修复：**卡片**里的 `code` 闪退');
      expect(items.single.text, '**卡片**里的 `code` 闪退');
    });

    test('bullets are optional, blank lines are skipped, empty prefixed lines dropped', () {
      final items = parseReleaseNotes('新增：A\n\n* 优化：B\n1. 修复：C\n- 新增：\n');
      expect(items.map((i) => i.text), ['A', 'B', 'C']);
      expect(items.map((i) => i.category), [
        ReleaseNoteCategory.added,
        ReleaseNoteCategory.improved,
        ReleaseNoteCategory.fixed,
      ]);
    });

    test('empty or blank notes give no items', () {
      expect(parseReleaseNotes(''), isEmpty);
      expect(parseReleaseNotes('  \n\t\n'), isEmpty);
    });
  });

  group('groupReleaseNotes', () {
    test('groups in display order and leaves out empty categories', () {
      final items = parseReleaseNotes(
        '- 其他一\n- 修复：甲\n- 新增：乙\n- 优化：丙\n- 新增：丁',
      );
      final groups = groupReleaseNotes(items);
      expect(groups.keys.toList(), [
        ReleaseNoteCategory.added,
        ReleaseNoteCategory.improved,
        ReleaseNoteCategory.fixed,
        ReleaseNoteCategory.other,
      ]);
      expect(groups[ReleaseNoteCategory.added]!.map((i) => i.text), ['乙', '丁']);
      expect(groupReleaseNotes(parseReleaseNotes('- 新增：只有一类')).keys.toList(), [
        ReleaseNoteCategory.added,
      ]);
    });
  });
}
