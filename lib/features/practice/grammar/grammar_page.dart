import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/grammar/grammar_catalog.dart';
import 'package:lingox/core/grammar/grammar_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/grammar/grammar_browse.dart';
import 'package:lingox/features/practice/grammar/grammar_review.dart';
import 'package:lingox/features/practice/grammar/grammar_stats.dart';
import 'package:lingox/features/practice/shared/practice_scaffold.dart';
import 'package:lingox/features/practice/shared/practice_stats.dart';

/// The grammar set and the user's progress on its items.
typedef GrammarState = ({
  GrammarCatalog catalog,
  Map<String, PracticeProgress> progress,
});

Future<GrammarState> loadGrammarState(
  AppController controller, {
  AssetBundle? bundle,
}) async {
  final catalog = await loadGrammarCatalog(bundle: bundle);
  final rows = await controller.repository.listGrammarProgress();
  return (catalog: catalog, progress: {for (final p in rows) p.itemId: p});
}

/// The 语法 page: 复习 (today's quiz), 语法点 (browse) and 统计.
class GrammarPage extends StatefulWidget {
  const GrammarPage({super.key, required this.controller, this.onBack});

  final AppController controller;

  /// When set, the header shows a back button that calls it.
  final VoidCallback? onBack;

  @override
  State<GrammarPage> createState() => _GrammarPageState();
}

enum _GrammarView { review, browse, stats }

class _GrammarPageState extends State<GrammarPage> {
  _GrammarView _view = _GrammarView.review;
  GrammarCatalog _catalog = GrammarCatalog.empty;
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
      final state = await loadGrammarState(
        widget.controller,
        bundle: DefaultAssetBundle.of(context),
      );
      if (!mounted) return;
      setState(() {
        _catalog = state.catalog;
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
    return PracticeModuleScaffold<_GrammarView>(
      title: '语法',
      onBack: widget.onBack,
      backTooltip: '返回英语练习',
      value: _view,
      onChanged: (v) => setState(() => _view = v),
      segments: const [
        LxSegment(_GrammarView.review, '复习', icon: FIcons.listChecks),
        LxSegment(_GrammarView.browse, '语法点', icon: FIcons.bookOpen),
        LxSegment(_GrammarView.stats, '统计', icon: FIcons.chartColumn),
      ],
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return LxEmptyState(
        icon: FIcons.circleAlert,
        title: '无法加载语法题',
        message: '$_error',
      );
    }
    if (!_loaded) return const SizedBox.shrink();
    return switch (_view) {
      _GrammarView.review => GrammarReviewView(
        controller: widget.controller,
        catalog: _catalog,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _GrammarView.browse => GrammarBrowseView(
        controller: widget.controller,
        catalog: _catalog,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _GrammarView.stats => GrammarStatsView(
        controller: widget.controller,
        catalog: _catalog,
        progress: _progress,
      ),
    };
  }
}

/// One muted line for the 英语练习 hub: questions, mastered and due today.
class GrammarSummary extends StatelessWidget {
  const GrammarSummary({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final bundle = DefaultAssetBundle.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => FutureBuilder<GrammarState>(
        future: loadGrammarState(controller, bundle: bundle),
        builder: (context, snapshot) {
          final state = snapshot.data;
          final text = state == null ? ' ' : _summaryText(state, controller);
          return Text(text, style: typography.xs.copyWith(color: lx.textMuted));
        },
      ),
    );
  }

  static String _summaryText(GrammarState state, AppController controller) {
    final settings = controller.settings;
    final stats = PracticeStats.compute(
      state.catalog.items,
      state.progress,
      now: DateTime.now(),
      dayStartHour: settings.srsDayStartHour,
      newPerDay: settings.grammarNewPerDay,
    );
    return '${stats.total} 题 · 已掌握 ${stats.mastered} · 今日待复习 ${stats.dueToday}';
  }
}
