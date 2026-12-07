import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// The page of one item in a practice module: the study status (level,
/// counts, dates, recent answers, manual level), the module's [body], the
/// star and 加入卡片. Opened from a browse list.
class PracticeDetailPage extends StatefulWidget {
  const PracticeDetailPage({
    super.key,
    required this.title,
    required this.itemId,
    required this.progress,
    required this.save,
    required this.onProgress,
    required this.body,
    this.addCard,
    this.cardAdded = false,
    this.onCardAdded,
  });

  final String title;
  final String itemId;
  final PracticeProgress? progress;
  final Future<PracticeProgress> Function(PracticeProgress) save;
  final ValueChanged<PracticeProgress> onProgress;

  /// The module's content for the item.
  final Widget body;

  /// Adds the item's study card; null hides the button.
  final Future<PracticeCardResult> Function()? addCard;
  final bool cardAdded;
  final VoidCallback? onCardAdded;

  @override
  State<PracticeDetailPage> createState() => _PracticeDetailPageState();
}

class _PracticeDetailPageState extends State<PracticeDetailPage> {
  late PracticeProgress? _progress = widget.progress;
  late bool _cardAdded = widget.cardAdded;

  void _saved(PracticeProgress saved) {
    setState(() => _progress = saved);
    widget.onProgress(saved);
  }

  Future<void> _toggleStar() async {
    final base = _progress ?? PracticeProgress(itemId: widget.itemId);
    final saved = await widget.save(base.copyWith(starred: !base.starred));
    if (!mounted) return;
    _saved(saved);
  }

  Future<void> _addCard() async {
    final add = widget.addCard;
    if (add == null) return;
    try {
      final result = await add();
      if (!mounted) return;
      setState(() => _cardAdded = true);
      widget.onCardAdded?.call();
      showFToast(
        context: context,
        title: Text(result == PracticeCardResult.added ? '已加入卡片' : '卡片已存在'),
      );
    } catch (_) {
      if (!mounted) return;
      showFToast(context: context, title: const Text('加入失败'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final starred = _progress?.starred ?? false;

    return ColoredBox(
      color: lx.canvas,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LxPageHeader(
              title: widget.title,
              leading: LxIconAction(
                icon: FIcons.arrowLeft,
                tooltip: '返回',
                onPress: () => Navigator.of(context).maybePop(),
              ),
              actions: [
                LxIconAction(
                  icon: FIcons.star,
                  tooltip: starred ? '取消收藏' : '收藏',
                  active: starred,
                  onPress: _toggleStar,
                ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad, 4, pad, pad + LxSpace.lg),
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LxCard(
                            padding: const EdgeInsets.all(LxSpace.lg),
                            child: PracticeStudyStatus(
                              itemId: widget.itemId,
                              progress: _progress,
                              save: widget.save,
                              onSaved: _saved,
                            ),
                          ),
                          const SizedBox(height: LxSpace.lg),
                          LxCard(
                            padding: const EdgeInsets.all(LxSpace.lg),
                            child: widget.body,
                          ),
                          if (widget.addCard != null) ...[
                            const SizedBox(height: LxSpace.xl),
                            FButton(
                              variant: FButtonVariant.outline,
                              onPress: _cardAdded ? null : _addCard,
                              child: Text(_cardAdded ? '已加入卡片' : '加入卡片'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
