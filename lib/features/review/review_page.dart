import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/review_queue.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/cards/card_editor_page.dart';
import 'package:lingox/features/cards/card_review_view.dart';

/// Today's FSRS review session (the 卡片复习 tab).
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  List<StudyCard> _cards = [];
  bool _loading = true;
  int _lastDataVersion = 0;
  int _lastTab = -1;
  String _seenScope = 'all';

  // Queue memo (fallback until the child first reports stats): building
  // it walks every card, and this page rebuilds on controller notifies.
  ReviewQueue? _cachedQueue;
  List<StudyCard>? _cacheSource;
  String _cacheScope = '';
  String _cacheDay = '';

  /// Session totals reported by the child review view after each answer.
  /// The header shows these instead of reloading and rebuilding the
  /// queue (plus all five scope counts) on every rating.
  int? _statRemaining;
  int? _statAnswersToday;

  void _onQueueStats({required int remaining, required int answersToday}) {
    if (remaining == _statRemaining && answersToday == _statAnswersToday) {
      return;
    }
    setState(() {
      _statRemaining = remaining;
      _statAnswersToday = answersToday;
    });
  }

  /// Built once and reused across rebuilds: passing the identical widget
  /// instance lets Flutter skip rebuilding the review subtree when only
  /// this header's counts changed.
  late final Widget _reviewView = CardReviewView(
    controller: widget.controller,
    onQueueStats: _onQueueStats,
    onEdit: (card) => openCardEditor(
      context,
      controller: widget.controller,
      existing: card,
    ),
  );

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    _lastTab = widget.controller.currentTab;
    _seenScope = widget.controller.settings.reviewScope;
    widget.controller.addListener(_onControllerChanged);
    _loadCards();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final tab = widget.controller.currentTab;
    final becameReview = tab == LxTabs.review && _lastTab != LxTabs.review;
    _lastTab = tab;
    final scope = widget.controller.settings.reviewScope;
    if (scope != _seenScope) {
      _seenScope = scope;
      if (tab == LxTabs.review) setState(() {});
    }
    final v = widget.controller.dataVersion;
    final dataChanged = v != _lastDataVersion;
    _lastDataVersion = v;
    // Cards-only changes (own answers, ratings elsewhere) reach the
    // header through the child's stats callback while visible, and
    // through the reload on becoming this tab while offstage — either
    // way this page must not reload + rebuild per rating. Data changes
    // (sync/import) still refresh the card list for the scope picker.
    if (dataChanged && tab == LxTabs.review && !becameReview) _loadCards();
    if (becameReview) _loadCards();
  }

  Future<void> _loadCards() async {
    final list = await widget.controller.repository.listStudyCards();
    if (!mounted) return;
    setState(() {
      _cards = list;
      _loading = false;
    });
  }

  /// Device-local scope picker (全部 / 单词 / 短语 / 句子 / 其他). Changing it
  /// only filters the session; schedules are not touched.
  Future<void> _pickScope() async {
    // Scope counts are five queue builds — only worth it when the picker
    // actually opens, never per rebuild.
    final cards = await widget.controller.repository.listStudyCards();
    if (!mounted) return;
    final counts = reviewScopeDueCounts(
      cards,
      widget.controller.settings,
      DateTime.now(),
    );
    final current = widget.controller.settings.reviewScope;
    return showLxSheet<void>(
      context,
      title: '复习范围',
      builder: (sheetContext) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final scope in kReviewScopes)
            LxChip(
              label: reviewScopeLabel(scope),
              count: counts[scope],
              selected: current == scope,
              onTap: () {
                Navigator.of(sheetContext).pop();
                widget.controller.updateSettings(
                  widget.controller.settings.copyWith(reviewScope: scope),
                );
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.controller.settings;
    final scope = settings.reviewScope;
    final now = DateTime.now();
    final dayKey = '${now.year}-${now.month}-${now.day}';
    // Header totals come from the child's stats callback; the local
    // queue is only a fallback before its first report. (The chip count
    // for the current scope is exactly that scope queue's remaining.)
    int remaining;
    int answersToday;
    if (_statRemaining != null) {
      remaining = _statRemaining!;
      answersToday = _statAnswersToday!;
    } else {
      if (!identical(_cacheSource, _cards) ||
          _cacheScope != scope ||
          _cacheDay != dayKey) {
        _cachedQueue = ReviewQueue.build(_cards, settings, now, scope: scope);
        _cacheSource = _cards;
        _cacheScope = scope;
        _cacheDay = dayKey;
      }
      remaining = _cachedQueue!.remaining;
      answersToday = _cachedQueue!.answersToday;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxPageHeader(
          title: '卡片复习',
          subtitle: '今日待学 $remaining · 已答 $answersToday',
          actions: [
            LxChip(
              label: reviewScopeLabel(scope),
              icon: FIcons.listFilter,
              count: remaining,
              selected: scope != 'all',
              onTap: () => _pickScope(),
            ),
          ],
        ),
        Expanded(
          child: _loading
              ? const Center(child: FCircularProgress())
              : _reviewView,
        ),
      ],
    );
  }
}
