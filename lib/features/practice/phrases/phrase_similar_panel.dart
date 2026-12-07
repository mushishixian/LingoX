import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/phrases/phrase_card.dart';
import 'package:lingox/core/phrases/phrase_catalog.dart';
import 'package:lingox/core/phrases/phrase_models.dart';
import 'package:lingox/core/phrases/phrase_question.dart';
import 'package:lingox/core/phrases/phrase_similar.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';

/// The most rows of the feedback list that come from the question's options
/// and related phrases; then up to [kPhraseSimilarExtra] similar phrases.
const kPhraseSimilarRows = 5;
const kPhraseSimilarExtra = 2;

/// The 相似短语 list after an answer: the question's options (a particle
/// question's options as verb + particle) and the related phrases that exist
/// in the catalog, with the correct one and the picked one marked, then up
/// to two more similar phrases. Each row speaks and adds a card. Shown only
/// after an answer (the review builds it then).
class PhraseSimilarPanel extends StatefulWidget {
  const PhraseSimilarPanel({
    super.key,
    required this.controller,
    required this.catalog,
    required this.item,
    required this.question,
    required this.chosen,
  });

  final AppController controller;
  final List<PhraseItem> catalog;
  final PhraseItem item;
  final PhraseQuestion question;

  /// The option picked (a particle or a phrase), or null.
  final String? chosen;

  @override
  State<PhraseSimilarPanel> createState() => _PhraseSimilarPanelState();
}

class _Row {
  const _Row(this.item, {this.correct = false, this.picked = false});

  final PhraseItem item;
  final bool correct;
  final bool picked;
}

class _PhraseSimilarPanelState extends State<PhraseSimilarPanel> {
  Set<String> _cardIds = const {};
  final _added = <String>{};

  @override
  void initState() {
    super.initState();
    _loadCardIds();
  }

  @override
  void didUpdateWidget(covariant PhraseSimilarPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) _loadCardIds();
  }

  Future<void> _loadCardIds() async {
    final ids = await phraseCardItemIds(widget.controller.repository);
    if (mounted) setState(() => _cardIds = ids);
  }

  /// The phrase text of an option: a particle question's option is the verb
  /// with the particle.
  String _phraseOf(String option) {
    final q = widget.question;
    if (q.type != PhraseQuizType.particle) return option;
    final verb = phraseParts(widget.item.phrase).verb;
    return verb.isEmpty ? option : '$verb $option';
  }

  List<_Row> _rows(Map<String, PhraseItem> byPhrase) {
    final q = widget.question;
    final correctText = _phraseOf(q.answer);
    final pickedText = widget.chosen == null ? null : _phraseOf(widget.chosen!);
    final shown = <String>{};
    final rows = <_Row>[];
    PhraseItem? found(String text) => byPhrase[text];

    void add(String text, {bool correct = false, bool picked = false}) {
      if (!shown.add(text) || rows.length >= kPhraseSimilarRows) return;
      if (found(text) case final item?) {
        rows.add(_Row(item, correct: correct, picked: picked));
      }
    }

    add(correctText, correct: true);
    if (pickedText != null && pickedText != correctText) {
      add(pickedText, picked: true);
    }
    for (final o in q.options) {
      add(_phraseOf(o));
    }
    for (final r in relatedPhrases(widget.item, widget.catalog)) {
      add(r.phrase);
    }

    // Up to two more similar phrases that were not options.
    final extra = <PhraseItem>[];
    for (final s in similarPhrases(widget.item, widget.catalog)) {
      if (extra.length >= kPhraseSimilarExtra) break;
      if (shown.add(s.phrase)) extra.add(s);
    }
    return [...rows, for (final e in extra) _Row(e)];
  }

  Future<void> _addCard(PhraseItem item) async {
    try {
      final result = await addPhraseCard(widget.controller.repository, item);
      if (!mounted) return;
      setState(() => _added.add(item.id));
      if (result == PracticeCardResult.added) {
        widget.controller.notifyCardsChanged();
      }
      showFToast(
        context: context,
        title: Text(
          result == PracticeCardResult.added ? '已加入卡片' : '卡片已存在',
        ),
      );
    } catch (_) {
      if (mounted) showFToast(context: context, title: const Text('加入失败'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final byPhrase = {for (final i in widget.catalog) i.phrase: i};
    final rows = _rows(byPhrase);
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LxSectionTitle('相似短语'),
        for (final row in rows)
          _SimilarRow(
            key: ValueKey('similar-${row.item.id}'),
            row: row,
            meaning: row.item.meaningZh.isNotEmpty
                ? row.item.meaningZh
                : row.item.meaningEn,
            mark: row.correct
                ? ('正确', lx.success)
                : row.picked
                ? ('你的选择', lx.danger)
                : null,
            typography: typography,
            lx: lx,
            added: _cardIds.contains(row.item.id) || _added.contains(row.item.id),
            onAdd: () => _addCard(row.item),
          ),
      ],
    );
  }
}

class _SimilarRow extends StatelessWidget {
  const _SimilarRow({
    super.key,
    required this.row,
    required this.meaning,
    required this.mark,
    required this.typography,
    required this.lx,
    required this.added,
    required this.onAdd,
  });

  final _Row row;
  final String meaning;
  final (String, Color)? mark;
  final FTypography typography;
  final LxColors lx;
  final bool added;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final phrase = row.item.phrase;
    return Padding(
      padding: const EdgeInsets.only(bottom: LxSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        phrase,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typography.sm.copyWith(
                          fontWeight: FontWeight.w700,
                          color: lx.accent,
                        ),
                      ),
                    ),
                    if (mark case (final text, final color)) ...[
                      const SizedBox(width: LxSpace.sm),
                      Text(
                        text,
                        style: typography.xs.copyWith(
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                    ],
                  ],
                ),
                if (meaning.isNotEmpty)
                  Text(
                    meaning,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: typography.xs.copyWith(color: lx.textMuted),
                  ),
              ],
            ),
          ),
          LxSpeakButton(
            text: phrase,
            id: 'similar:${row.item.id}',
            language: 'en-US',
            tooltip: '朗读',
          ),
          LxIconAction(
            icon: added ? FIcons.check : FIcons.plus,
            tooltip: added ? '已加入卡片' : '加入卡片',
            onPress: added ? null : onAdd,
          ),
        ],
      ),
    );
  }
}
