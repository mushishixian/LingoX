import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/confusables/confusable_catalog.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/confusables/confusable_queue.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/confusables/confusables_browse.dart';
import 'package:lingox/features/practice/confusables/confusables_review.dart';
import 'package:lingox/features/practice/confusables/confusables_stats.dart';

/// The bundled groups plus the user's progress on them.
typedef ConfusableState = ({
  List<ConfusableGroup> groups,
  Map<String, ConfusableProgress> progress,
});

Future<ConfusableState> loadConfusableState(
  AppController controller,
  AssetBundle bundle,
) async {
  final groups = await loadConfusableGroups(bundle: bundle);
  final rows = await controller.repository.listConfusableProgress();
  return (groups: groups, progress: {for (final p in rows) p.groupId: p});
}

/// The 易混词 page: 复习 (today's quiz), 词组 (browse) and 统计.
class ConfusablesPage extends StatefulWidget {
  const ConfusablesPage({super.key, required this.controller, this.onBack});

  final AppController controller;

  /// When set, the header shows a back button that calls it.
  final VoidCallback? onBack;

  @override
  State<ConfusablesPage> createState() => _ConfusablesPageState();
}

enum _ConfView { review, browse, stats }

class _ConfusablesPageState extends State<ConfusablesPage> {
  _ConfView _view = _ConfView.review;
  List<ConfusableGroup> _groups = const [];
  Map<String, ConfusableProgress> _progress = const {};
  bool _loaded = false;
  Object? _error;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load(DefaultAssetBundle.of(context));
  }

  Future<void> _load(AssetBundle bundle) async {
    try {
      final state = await loadConfusableState(widget.controller, bundle);
      if (!mounted) return;
      setState(() {
        _groups = state.groups;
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

  void _onProgress(ConfusableProgress saved) {
    setState(() => _progress = {..._progress, saved.groupId: saved});
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxPageHeader(
          title: '易混词',
          leading: widget.onBack == null
              ? null
              : LxIconAction(
                  icon: FIcons.arrowLeft,
                  tooltip: '返回英语练习',
                  onPress: widget.onBack,
                ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, LxSpace.md),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: LxSegmented<_ConfView>(
                expand: true,
                value: _view,
                onChanged: (v) => setState(() => _view = v),
                segments: const [
                  LxSegment(_ConfView.review, '复习', icon: FIcons.listChecks),
                  LxSegment(_ConfView.browse, '词组', icon: FIcons.bookOpen),
                  LxSegment(_ConfView.stats, '统计', icon: FIcons.chartColumn),
                ],
              ),
            ),
          ),
        ),
        Expanded(child: _buildBody()),
      ],
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return LxEmptyState(
        icon: FIcons.circleAlert,
        title: '无法加载易混词',
        message: '$_error',
      );
    }
    if (!_loaded) return const SizedBox.shrink();
    return switch (_view) {
      _ConfView.review => ConfusableReviewView(
        controller: widget.controller,
        groups: _groups,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _ConfView.browse => ConfusableBrowseView(
        controller: widget.controller,
        groups: _groups,
        progress: _progress,
        onProgress: _onProgress,
      ),
      _ConfView.stats => ConfusableStatsView(
        controller: widget.controller,
        groups: _groups,
        progress: _progress,
      ),
    };
  }
}

/// One muted line for the 英语练习 hub: groups and either today's due count
/// or the number mastered.
class ConfusablesSummary extends StatelessWidget {
  const ConfusablesSummary({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final bundle = DefaultAssetBundle.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => FutureBuilder<ConfusableState>(
        future: loadConfusableState(controller, bundle),
        builder: (context, snapshot) {
          final state = snapshot.data;
          final text = state == null ? ' ' : _summaryText(state, controller);
          return Text(text, style: typography.xs.copyWith(color: lx.textMuted));
        },
      ),
    );
  }

  static String _summaryText(ConfusableState state, AppController controller) {
    final stats = ConfusableStats.compute(
      state.groups,
      state.progress,
      now: DateTime.now(),
      dayStartHour: controller.settings.srsDayStartHour,
    );
    final queue = ConfusableQueue.build(
      state.groups,
      state.progress,
      now: DateTime.now(),
      dayStartHour: controller.settings.srsDayStartHour,
      newPerDay: kConfusableNewPerDay,
    );
    if (queue.length > 0) {
      return '${stats.total} 组 · 今日待复习 ${queue.length}';
    }
    return '${stats.total} 组 · 已掌握 ${stats.mastered}';
  }
}
