import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/ui/tokens.dart';

import 'changelog.dart';
import 'release_notes.dart';

/// Text style on the forui typography scale, at [size] px.
TextStyle releaseNoteText(
  BuildContext context, {
  required double size,
  required Color color,
  FontWeight weight = FontWeight.w400,
  double? height,
}) {
  return FTheme.of(context).typography.sm.copyWith(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
  );
}

/// Label, icon and colour of one category, from the current colour tokens.
({String label, IconData icon, Color color}) _categoryStyle(
  ReleaseNoteCategory category,
  LxColors lx,
) => switch (category) {
  ReleaseNoteCategory.added => (label: '新功能', icon: FIcons.sparkles, color: lx.success),
  ReleaseNoteCategory.improved => (label: '优化', icon: FIcons.zap, color: lx.accent),
  ReleaseNoteCategory.fixed => (label: '修复', icon: FIcons.wrench, color: lx.warning),
  ReleaseNoteCategory.other => (label: '其他', icon: FIcons.info, color: lx.textMuted),
};

/// Release notes as one soft card per category (新功能, 优化, 修复, 其他).
/// Shows 暂无更新说明 when [notes] has no lines.
class ReleaseNoteGroups extends StatelessWidget {
  final String notes;

  const ReleaseNoteGroups({super.key, required this.notes});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final groups = groupReleaseNotes(parseReleaseNotes(notes));
    if (groups.isEmpty) {
      return Text(
        '暂无更新说明',
        style: releaseNoteText(context, size: 14, color: lx.textMuted),
      );
    }
    final entries = groups.entries.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < entries.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _GroupCard(category: entries[i].key, items: entries[i].value),
        ],
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  final ReleaseNoteCategory category;
  final List<ReleaseNoteItem> items;

  const _GroupCard({required this.category, required this.items});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final style = _categoryStyle(category, lx);
    return LxCard(
      muted: true,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: style.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(LxRadius.sm),
                ),
                child: Icon(style.icon, size: 15, color: style.color),
              ),
              const SizedBox(width: 10),
              Text(
                style.label,
                style: releaseNoteText(
                  context,
                  size: 13.5,
                  color: style.color,
                  weight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${items.length}',
                style: releaseNoteText(
                  context,
                  size: 12,
                  color: lx.textSubtle,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(top: 8, right: 10),
                    decoration: BoxDecoration(
                      color: style.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  Expanded(
                    child: LxMarkdown(
                      item.text,
                      style: const TextStyle(fontSize: 14.5, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One release: version header (with date and an optional 当前版本 badge)
/// that toggles its grouped notes.
class ReleaseVersionTile extends StatefulWidget {
  final String version;
  final String date;
  final String notes;
  final bool current;
  final bool initiallyExpanded;

  const ReleaseVersionTile({
    super.key,
    required this.version,
    this.date = '',
    required this.notes,
    this.current = false,
    this.initiallyExpanded = false,
  });

  @override
  State<ReleaseVersionTile> createState() => _ReleaseVersionTileState();
}

class _ReleaseVersionTileState extends State<ReleaseVersionTile> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    'v${widget.version}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: releaseNoteText(
                      context,
                      size: 16,
                      color: lx.text,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
                if (widget.current) ...[
                  const SizedBox(width: 8),
                  _Pill(label: '当前版本', color: lx.accent, background: lx.accentSoft),
                ],
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.date,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: releaseNoteText(context, size: 12.5, color: lx.textMuted),
                  ),
                ),
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(FIcons.chevronDown, size: 16, color: lx.textSubtle),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _expanded
              ? Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: ReleaseNoteGroups(notes: widget.notes),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// A collapsed "更早版本 (N)" section; expanding it lists each release as a
/// collapsible [ReleaseVersionTile].
class ReleaseHistoryFold extends StatefulWidget {
  final List<ChangelogEntry> entries;
  final int? currentBuild;

  const ReleaseHistoryFold({super.key, required this.entries, this.currentBuild});

  @override
  State<ReleaseHistoryFold> createState() => _ReleaseHistoryFoldState();
}

class _ReleaseHistoryFoldState extends State<ReleaseHistoryFold> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Text(
                  '更早版本 (${widget.entries.length})',
                  style: releaseNoteText(
                    context,
                    size: 14,
                    color: lx.textMuted,
                    weight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(FIcons.chevronDown, size: 16, color: lx.textSubtle),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _expanded
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final e in widget.entries)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: ReleaseVersionTile(
                          version: e.version,
                          date: e.date,
                          notes: e.notes,
                          current: e.build == widget.currentBuild,
                        ),
                      ),
                  ],
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  final Color background;

  const _Pill({required this.label, required this.color, required this.background});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: releaseNoteText(context, size: 11.5, color: color, weight: FontWeight.w600),
      ),
    );
  }
}
