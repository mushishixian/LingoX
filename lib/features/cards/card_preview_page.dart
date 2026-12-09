import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/cards/card_editor_page.dart';
import 'package:lingox/features/cards/card_review_view.dart';

/// Opens the review-style preview of [card] (see CardReviewView.previewCardId).
Future<void> openCardPreview(
  BuildContext context, {
  required AppController controller,
  required StudyCard card,
}) async {
  final theme = FTheme.of(context);
  final scope = LxScope.of(context);
  await Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (routeContext, animation, secondaryAnimation) => FTheme(
        data: theme,
        child: LxScope(
          glass: scope.glass,
          compact: scope.compact,
          accent: scope.accent,
          child: _CardPreviewPage(controller: controller, card: card),
        ),
      ),
      transitionsBuilder: (routeContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.04),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

class _CardPreviewPage extends StatefulWidget {
  final AppController controller;
  final StudyCard card;

  const _CardPreviewPage({required this.controller, required this.card});

  @override
  State<_CardPreviewPage> createState() => _CardPreviewPageState();
}

class _CardPreviewPageState extends State<_CardPreviewPage> {
  void _close() {
    unawaited(Navigator.of(context).maybePop());
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: ColoredBox(
        color: lx.canvas,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LxPageHeader(
                title: '卡片预览',
                leading: LxIconAction(
                  icon: FIcons.arrowLeft,
                  tooltip: '返回',
                  onPress: _close,
                ),
              ),
              Expanded(
                child: CardReviewView(
                  controller: widget.controller,
                  previewCardId: widget.card.id,
                  onEdit: (c) async {
                    await openCardEditor(
                      context,
                      controller: widget.controller,
                      existing: c,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
