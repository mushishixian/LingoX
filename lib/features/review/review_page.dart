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
  int _lastCardsVersion = 0;
  String _seenScope = 'all';

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    _lastCardsVersion = widget.controller.cardsVersion;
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
    final scope = widget.controller.settings.reviewScope;
    if (scope != _seenScope) {
      _seenScope = scope;
      setState(() {});
    }
    final v = widget.controller.dataVersion;
    final cv = widget.controller.cardsVersion;
    if (v != _lastDataVersion || cv != _lastCardsVersion) {
      _lastDataVersion = v;
      _lastCardsVersion = cv;
      _loadCards();
    }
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
  Future<void> _pickScope(Map<String, int> counts) {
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
    final queue = ReviewQueue.build(_cards, settings, now, scope: scope);
    final counts = reviewScopeDueCounts(_cards, settings, now);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxPageHeader(
          title: '卡片复习',
          subtitle: '今日待学 ${queue.remaining} · 已答 ${queue.answersToday}',
          actions: [
            LxChip(
              label: reviewScopeLabel(scope),
              icon: FIcons.listFilter,
              count: counts[scope],
              selected: scope != 'all',
              onTap: () => _pickScope(counts),
            ),
          ],
        ),
        Expanded(
          child: _loading
              ? const Center(child: FCircularProgress())
              : CardReviewView(
                  controller: widget.controller,
                  onEdit: (card) => openCardEditor(
                    context,
                    controller: widget.controller,
                    existing: card,
                  ),
                ),
        ),
      ],
    );
  }
}
