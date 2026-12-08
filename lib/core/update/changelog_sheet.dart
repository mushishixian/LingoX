import 'package:flutter/widgets.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

import 'changelog.dart';
import 'release_notes_view.dart';
import 'update_service.dart';

/// Opens the full version history (更新日志) as a sheet or dialog.
Future<void> showChangelogSheet(BuildContext context, UpdateService service) {
  return showLxSheet<void>(
    context,
    title: '更新日志',
    builder: (_) => ChangelogBody(service: service),
  );
}

/// Timeline of every release, newest first. The newest is expanded, the rest
/// collapse, and the installed version carries a 当前版本 badge.
class ChangelogBody extends StatefulWidget {
  final UpdateService service;

  const ChangelogBody({super.key, required this.service});

  @override
  State<ChangelogBody> createState() => _ChangelogBodyState();
}

class _ChangelogBodyState extends State<ChangelogBody> {
  late final Future<List<ChangelogEntry>> _history =
      widget.service.loadChangelog();
  late final Future<({String version, int build})> _current =
      widget.service.currentVersion();

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return FutureBuilder<List<ChangelogEntry>>(
      future: _history,
      builder: (context, history) {
        if (history.connectionState != ConnectionState.done) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              '正在加载…',
              style: releaseNoteText(context, size: 14, color: lx.textMuted),
            ),
          );
        }
        final entries = history.data ?? const <ChangelogEntry>[];
        if (entries.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              '暂无更新日志',
              style: releaseNoteText(context, size: 14, color: lx.textMuted),
            ),
          );
        }
        return FutureBuilder<({String version, int build})>(
          future: _current,
          builder: (context, current) {
            final currentBuild = current.data?.build;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < entries.length; i++)
                  _TimelineRow(
                    entry: entries[i],
                    current: entries[i].build == currentBuild,
                    expanded: i == 0,
                    last: i == entries.length - 1,
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _TimelineRow extends StatelessWidget {
  final ChangelogEntry entry;
  final bool current;
  final bool expanded;
  final bool last;

  const _TimelineRow({
    required this.entry,
    required this.current,
    required this.expanded,
    required this.last,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 22,
            child: Column(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(top: 7),
                  decoration: BoxDecoration(
                    color: current ? lx.accentFill : lx.borderStrong,
                    shape: BoxShape.circle,
                  ),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: lx.border,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 18),
              child: ReleaseVersionTile(
                version: entry.version,
                date: entry.date,
                notes: entry.notes,
                current: current,
                initiallyExpanded: expanded,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
