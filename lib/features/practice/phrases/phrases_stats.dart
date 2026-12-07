import 'package:flutter/widgets.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/practice/shared/practice_stats.dart';

/// Counts for the 统计 view of the phrases.
typedef PhraseStats = PracticeStats<PhraseItem>;

/// The 统计 tab of 短语 (the view is shared: PracticeStatsView).
class PhrasesStatsView extends StatelessWidget {
  const PhrasesStatsView({
    super.key,
    required this.controller,
    required this.items,
    required this.progress,
  });

  final AppController controller;
  final List<PhraseItem> items;
  final Map<String, PracticeProgress> progress;

  @override
  Widget build(BuildContext context) => PracticeStatsView<PhraseItem>(
    controller: controller,
    items: items,
    progress: progress,
    noun: '短语',
    titleOf: (item) => item.phrase,
    newPerDayOf: (AppSettings s) => s.phraseNewPerDay,
  );
}
