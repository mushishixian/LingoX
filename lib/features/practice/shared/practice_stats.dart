import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/practice/practice_srs.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// Counts for the 统计 view of one module. Pure so it can be tested without
/// widgets.
class PracticeStats<T extends PracticeItem> {
  final int total;
  final int learned;
  final int mastered;
  final int dueToday;

  /// Item count per familiarity level; all five levels are present.
  final Map<FamiliarityLevel, int> levelCounts;
  final List<(T, PracticeProgress)> mostWrong;

  const PracticeStats({
    required this.total,
    required this.learned,
    required this.mastered,
    required this.dueToday,
    required this.levelCounts,
    required this.mostWrong,
  });

  static PracticeStats<T> compute<T extends PracticeItem>(
    List<T> items,
    Map<String, PracticeProgress> progress, {
    required DateTime now,
    required int dayStartHour,
    required int newPerDay,
  }) {
    final queue = PracticeQueue.build(
      items,
      progress,
      now: now,
      dayStartHour: dayStartHour,
      newPerDay: newPerDay,
    );
    final levelCounts = {for (final l in FamiliarityLevel.values) l: 0};
    var learned = 0;
    final wrong = <(T, PracticeProgress)>[];
    for (final item in items) {
      final p = progress[item.id];
      final level = familiarityLevel(p);
      levelCounts[level] = levelCounts[level]! + 1;
      if (p == null) continue;
      if (p.schedule != null || p.manualLevel != null) learned++;
      if (p.wrong > 0) wrong.add((item, p));
    }
    wrong.sort((a, b) => b.$2.wrong.compareTo(a.$2.wrong));
    return PracticeStats<T>(
      total: items.length,
      learned: learned,
      mastered: levelCounts[FamiliarityLevel.mastered]!,
      dueToday: queue.due.length,
      levelCounts: levelCounts,
      mostWrong: wrong.take(5).toList(),
    );
  }
}

/// The 统计 tab of a module: the familiarity distribution, four counters and
/// the most-missed items.
class PracticeStatsView<T extends PracticeItem> extends StatelessWidget {
  const PracticeStatsView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
    required this.noun,
    required this.titleOf,
    required this.newPerDayOf,
  });

  final AppController controller;
  final List<T> items;
  final Map<String, PracticeProgress> progress;

  /// The item noun in the labels, for example 组 or 短语.
  final String noun;
  final String Function(T item) titleOf;
  final int Function(AppSettings settings) newPerDayOf;

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final stats = PracticeStats.compute(
      items,
      progress,
      now: DateTime.now(),
      dayStartHour: controller.settings.srsDayStartHour,
      newPerDay: newPerDayOf(controller.settings),
    );
    final levelColors = familiarityColors(lx);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(pad, 4, pad, pad + LxSpace.lg),
          itemCount: 3 + (stats.mostWrong.isEmpty ? 1 : stats.mostWrong.length),
          itemBuilder: (context, index) {
            switch (index) {
              case 0:
                return Padding(
                  padding: const EdgeInsets.only(bottom: LxSpace.lg),
                  child: LxCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '熟悉度分布',
                          style: typography.sm.copyWith(
                            fontWeight: FontWeight.w600,
                            color: lx.text,
                          ),
                        ),
                        const SizedBox(height: LxSpace.sm),
                        PracticeDistributionBar(
                          levelCounts: stats.levelCounts,
                          total: stats.total,
                        ),
                        const SizedBox(height: LxSpace.sm),
                        Wrap(
                          spacing: LxSpace.md,
                          runSpacing: LxSpace.xs,
                          children: [
                            for (final level in FamiliarityLevel.values)
                              PracticeLegendEntry(
                                color: levelColors[level]!,
                                text:
                                    '${level.label} ${stats.levelCounts[level]}'
                                    '（${_percent(stats.levelCounts[level]!, stats.total)}%）',
                                style: typography.xs.copyWith(
                                  color: lx.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              case 1:
                return Padding(
                  padding: const EdgeInsets.only(bottom: LxSpace.lg),
                  child: LxCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: LxStatTile(
                                label: '总$noun数',
                                value: '${stats.total}',
                                icon: FIcons.layers,
                              ),
                            ),
                            Expanded(
                              child: LxStatTile(
                                label: '已学',
                                value: '${stats.learned}',
                                icon: FIcons.bookOpen,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: LxStatTile(
                                label: '已掌握',
                                value: '${stats.mastered}',
                                icon: FIcons.trophy,
                                tone: lx.success,
                              ),
                            ),
                            Expanded(
                              child: LxStatTile(
                                label: '今日到期',
                                value: '${stats.dueToday}',
                                icon: FIcons.timer,
                                tone: lx.warning,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              case 2:
                return LxSectionTitle('错误最多的$noun');
              default:
                if (stats.mostWrong.isEmpty) {
                  return LxCard(
                    child: Text(
                      '还没有错题记录。',
                      style: typography.sm.copyWith(color: lx.textMuted),
                    ),
                  );
                }
                final (item, p) = stats.mostWrong[index - 3];
                return Padding(
                  padding: const EdgeInsets.only(bottom: LxSpace.sm),
                  child: LxCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            titleOf(item),
                            style: typography.sm.copyWith(
                              fontWeight: FontWeight.w600,
                              color: lx.text,
                            ),
                          ),
                        ),
                        Text(
                          '错 ${p.wrong} 次 · 对 ${p.correct} 次',
                          style: typography.xs.copyWith(color: lx.textMuted),
                        ),
                      ],
                    ),
                  ),
                );
            }
          },
        ),
      ),
    );
  }

  static int _percent(int count, int total) =>
      total == 0 ? 0 : (count / total * 100).round();
}

/// The familiarity distribution as one stacked bar.
class PracticeDistributionBar extends StatelessWidget {
  const PracticeDistributionBar({
    super.key,
    required this.levelCounts,
    required this.total,
  });

  final Map<FamiliarityLevel, int> levelCounts;
  final int total;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final colors = familiarityColors(lx);
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: SizedBox(
        height: 10,
        child: total == 0
            ? ColoredBox(color: lx.surfaceMuted)
            : Row(
                children: [
                  for (final level in FamiliarityLevel.values)
                    if ((levelCounts[level] ?? 0) > 0)
                      Expanded(
                        flex: levelCounts[level]!,
                        child: ColoredBox(color: colors[level]!),
                      ),
                ],
              ),
      ),
    );
  }
}

/// One legend entry: colour dot and text.
class PracticeLegendEntry extends StatelessWidget {
  const PracticeLegendEntry({
    super.key,
    required this.color,
    required this.text,
    required this.style,
  });

  final Color color;
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(text, style: style),
      ],
    );
  }
}
