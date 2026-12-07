import 'package:flutter/widgets.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/practice/shared/practice_stats.dart';

/// The 统计 tab of 不规则动词 (the view is shared: PracticeStatsView).
class IrregularStatsView extends StatelessWidget {
  const IrregularStatsView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
  });

  final AppController controller;
  final List<IrregularVerb> items;
  final Map<String, PracticeProgress> progress;

  @override
  Widget build(BuildContext context) => PracticeStatsView<IrregularVerb>(
    controller: controller,
    items: items,
    progress: progress,
    noun: '动词',
    titleOf: (verb) => verb.base,
    newPerDayOf: (s) => s.irregularNewPerDay,
  );
}
