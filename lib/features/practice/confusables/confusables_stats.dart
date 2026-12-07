import 'package:flutter/widgets.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/practice/shared/practice_stats.dart';

/// Counts for the 统计 view of the confusable groups.
typedef ConfusableStats = PracticeStats<ConfusableGroup>;

/// The 统计 tab of 易混词 (the view is shared: PracticeStatsView).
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
  Widget build(BuildContext context) => PracticeStatsView<ConfusableGroup>(
    controller: controller,
    items: groups,
    progress: progress,
    noun: '组',
    titleOf: (group) => group.title,
    newPerDayOf: (AppSettings s) => s.confusableNewPerDay,
  );
}
