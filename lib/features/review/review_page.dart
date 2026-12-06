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

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    _lastCardsVersion = widget.controller.cardsVersion;
    widget.controller.addListener(_onControllerChanged);
    _loadCards();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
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

  @override
  Widget build(BuildContext context) {
    final queue = ReviewQueue.build(
      _cards,
      widget.controller.settings,
      DateTime.now(),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxPageHeader(
          title: '卡片复习',
          subtitle: '今日待学 ${queue.remaining} · 已答 ${queue.answersToday}',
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
