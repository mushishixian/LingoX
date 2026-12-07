import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/confusables/confusable_queue.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';

/// Counts for the 统计 view. Pure so it can be tested without widgets.
class ConfusableStats {
  final int total;
  final int learned;
  final int mastered;
  final int dueToday;
  final List<(ConfusableGroup, ConfusableProgress)> mostWrong;

  const ConfusableStats({
    required this.total,
    required this.learned,
    required this.mastered,
    required this.dueToday,
    required this.mostWrong,
  });

  factory ConfusableStats.compute(
    List<ConfusableGroup> groups,
    Map<String, ConfusableProgress> progress, {
    required DateTime now,
    required int dayStartHour,
  }) {
    final queue = ConfusableQueue.build(
      groups,
      progress,
      now: now,
      dayStartHour: dayStartHour,
      newPerDay: kConfusableNewPerDay,
    );
    final learned = <ConfusableProgress>[];
    final wrong = <(ConfusableGroup, ConfusableProgress)>[];
    for (final g in groups) {
      final p = progress[g.id];
      if (p == null) continue;
      if (p.schedule != null) learned.add(p);
      if (p.wrong > 0) wrong.add((g, p));
    }
    wrong.sort((a, b) => b.$2.wrong.compareTo(a.$2.wrong));
    return ConfusableStats(
      total: groups.length,
      learned: learned.length,
      mastered: learned.where((p) => p.mastered).length,
      dueToday: queue.due.length,
      mostWrong: wrong.take(5).toList(),
    );
  }
}

class ConfusableStatsView extends StatelessWidget {
  const ConfusableStatsView({
    super.key,
    required this.controller,
    required this.groups,
    required this.progress,
  });

  final AppController controller;
  final List<ConfusableGroup> groups;
  final Map<String, ConfusableProgress> progress;

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final stats = ConfusableStats.compute(
      groups,
      progress,
      now: DateTime.now(),
      dayStartHour: controller.settings.srsDayStartHour,
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 4, pad, pad + LxSpace.lg),
          children: [
            LxCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: LxStatTile(
                          label: '总组数',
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
            const SizedBox(height: LxSpace.lg),
            const LxSectionTitle('错误最多的组'),
            if (stats.mostWrong.isEmpty)
              LxCard(
                child: Text(
                  '还没有错题记录。',
                  style: typography.sm.copyWith(color: lx.textMuted),
                ),
              )
            else
              for (final (group, p) in stats.mostWrong)
                Padding(
                  padding: const EdgeInsets.only(bottom: LxSpace.sm),
                  child: LxCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            group.title,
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
                ),
          ],
        ),
      ),
    );
  }
}
