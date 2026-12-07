import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/phrases/phrase_catalog.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';

import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/phrases/phrases_browse.dart';
import 'package:lingox/features/practice/phrases/phrases_review.dart';
import 'package:lingox/features/practice/phrases/phrases_stats.dart';
import 'package:lingox/features/practice/shared/practice_scaffold.dart';

/// The phrases and the user's progress on them.
typedef PhraseState = ({
  List<PhraseItem> items,
  Map<String, PracticeProgress> progress,
});

Future<PhraseState> loadPhraseState(
  AppController controller, {
  AssetBundle? bundle,
}) async {
  final items = await loadPhraseItems(bundle: bundle);
  final rows = await controller.repository.listPhraseProgress();
  return (items: items, progress: {for (final p in rows) p.itemId: p});
}

/// The 短语 page: 复习 (today's quiz), 短语 (browse) and 统计.
class PhrasesPage extends StatefulWidget {
  const PhrasesPage({super.key, required this.controller, this.onBack});

  final AppController controller;

  /// When set, the header shows a back button that calls it.
  final VoidCallback? onBack;

  @override
  State<PhrasesPage> createState() => _PhrasesPageState();
}

enum _PhraseView { review, browse, stats }

class _PhrasesPageState extends State<PhrasesPage> {
  _PhraseView _view = _PhraseView.review;
  List<PhraseItem> _items = const [];
  Map<String, PracticeProgress> _progress = const {};
  bool _loaded = false;
  Object? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    try {
      final state = await loadPhraseState(
        widget.controller,
        bundle: DefaultAssetBundle.of(context),
      );
      if (!mounted) return;
      setState(() {
        _items = state.items;
        _progress = state.progress;
        _loaded = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loaded = true;
      });
    }
  }

  void _onProgress(PracticeProgress saved) {
    setState(() => _progress = {..._progress, saved.itemId: saved});
  }

  @override
  Widget build(BuildContext context) {
    return PracticeModuleScaffold<_PhraseView>(
      title: '短语',
      onBack: widget.onBack,
      backTooltip: '返回英语练习',
      value: _view,
      onChanged: (v) => setState(() => _view = v),
      segments: const [
        LxSegment(_PhraseView.review, '复习', icon: FIcons.listChecks),
        LxSegment(_PhraseView.browse, '短语', icon: FIcons.textQuote),
        LxSegment(_PhraseView.stats, '统计', icon: FIcons.chartColumn),
      ],
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return LxEmptyState(
        icon: FIcons.circleAlert,
        title: '无法加载短语',
        message: '$_error',
      );
    }
    if (!_loaded) return const SizedBox.shrink();
    return switch (_view) {
      _PhraseView.review => PhrasesReviewView(
        controller: widget.controller,
        items: _items,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _PhraseView.browse => PhrasesBrowseView(
        controller: widget.controller,
        items: _items,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _PhraseView.stats => PhrasesStatsView(
        controller: widget.controller,
        items: _items,
        progress: _progress,
      ),
    };
  }
}

/// One muted line for the 英语练习 hub: phrases, mastered and due today.
class PhrasesSummary extends StatelessWidget {
  const PhrasesSummary({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final bundle = DefaultAssetBundle.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => FutureBuilder<PhraseState>(
        future: loadPhraseState(controller, bundle: bundle),
        builder: (context, snapshot) {
          final state = snapshot.data;
          final text = state == null ? ' ' : _summaryText(state, controller);
          return Text(text, style: typography.xs.copyWith(color: lx.textMuted));
        },
      ),
    );
  }

  static String _summaryText(PhraseState state, AppController controller) {
    final settings = controller.settings;
    final stats = PhraseStats.compute(
      state.items,
      state.progress,
      now: DateTime.now(),
      dayStartHour: settings.srsDayStartHour,
      newPerDay: settings.phraseNewPerDay,
    );
    return '${stats.total} 条 · 已掌握 ${stats.mastered} · 今日待复习 ${stats.dueToday}';
  }
}
