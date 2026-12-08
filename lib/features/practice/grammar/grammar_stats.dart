import 'package:flutter/widgets.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/practice/shared/practice_stats.dart';

/// The 统计 tab of 语法 (the view is shared: PracticeStatsView).
class GrammarStatsView extends StatelessWidget {
  const GrammarStatsView({
    super.key,
    required this.controller,
    required this.catalog,
    required this.progress,
  });

  final AppController controller;
  final GrammarCatalog catalog;
  final Map<String, PracticeProgress> progress;

  @override
  Widget build(BuildContext context) => PracticeStatsView<GrammarItem>(
    controller: controller,
    items: catalog.items,
    progress: progress,
    noun: '语法题',
    titleOf: (item) => item.right,
    newPerDayOf: (s) => s.grammarNewPerDay,
  );
}
