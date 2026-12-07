import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/irregular/irregular_catalog.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/irregular/irregular_browse.dart';
import 'package:lingox/features/practice/irregular/irregular_review.dart';
import 'package:lingox/features/practice/irregular/irregular_stats.dart';
import 'package:lingox/features/practice/shared/practice_scaffold.dart';
import 'package:lingox/features/practice/shared/practice_stats.dart';

/// The verbs and the user's progress on them.
typedef IrregularState = ({
  List<IrregularVerb> items,
  Map<String, PracticeProgress> progress,
});

Future<IrregularState> loadIrregularState(
  AppController controller, {
  AssetBundle? bundle,
}) async {
  final items = await loadIrregularVerbs(bundle: bundle);
  final rows = await controller.repository.listIrregularProgress();
  return (items: items, progress: {for (final p in rows) p.itemId: p});
}

/// The 不规则动词 page: 复习 (today's quiz), 动词表 (browse) and 统计.
class IrregularVerbsPage extends StatefulWidget {
  const IrregularVerbsPage({super.key, required this.controller, this.onBack});

  final AppController controller;

  /// When set, the header shows a back button that calls it.
  final VoidCallback? onBack;

  @override
  State<IrregularVerbsPage> createState() => _IrregularVerbsPageState();
}

enum _IrregularView { review, browse, stats }

class _IrregularVerbsPageState extends State<IrregularVerbsPage> {
  _IrregularView _view = _IrregularView.review;
  List<IrregularVerb> _items = const [];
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
      final state = await loadIrregularState(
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
    return PracticeModuleScaffold<_IrregularView>(
      title: '不规则动词',
      onBack: widget.onBack,
      backTooltip: '返回英语练习',
      value: _view,
      onChanged: (v) => setState(() => _view = v),
      segments: const [
        LxSegment(_IrregularView.review, '复习', icon: FIcons.listChecks),
        LxSegment(_IrregularView.browse, '动词表', icon: FIcons.table),
        LxSegment(_IrregularView.stats, '统计', icon: FIcons.chartColumn),
      ],
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return LxEmptyState(
        icon: FIcons.circleAlert,
        title: '无法加载不规则动词',
        message: '$_error',
      );
    }
    if (!_loaded) return const SizedBox.shrink();
    return switch (_view) {
      _IrregularView.review => IrregularReviewView(
        controller: widget.controller,
        items: _items,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _IrregularView.browse => IrregularBrowseView(
        controller: widget.controller,
        items: _items,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _IrregularView.stats => IrregularStatsView(
        controller: widget.controller,
        items: _items,
        progress: _progress,
      ),
    };
  }
}

/// One muted line for the 英语练习 hub: verbs, mastered and due today.
class IrregularVerbsSummary extends StatelessWidget {
  const IrregularVerbsSummary({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final bundle = DefaultAssetBundle.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => FutureBuilder<IrregularState>(
        future: loadIrregularState(controller, bundle: bundle),
        builder: (context, snapshot) {
          final state = snapshot.data;
          final text = state == null ? ' ' : _summaryText(state, controller);
          return Text(text, style: typography.xs.copyWith(color: lx.textMuted));
        },
      ),
    );
  }

  static String _summaryText(IrregularState state, AppController controller) {
    final settings = controller.settings;
    final stats = PracticeStats.compute(
      state.items,
      state.progress,
      now: DateTime.now(),
      dayStartHour: settings.srsDayStartHour,
      newPerDay: settings.irregularNewPerDay,
    );
    return '${stats.total} 个动词 · 已掌握 ${stats.mastered} · 今日待复习 ${stats.dueToday}';
  }
}
