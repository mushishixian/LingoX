import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/ai_enrich_existing.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/dictionary/word_detail_blocks.dart';
import 'package:lingox/core/dictionary/word_resources.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/ui/ai_streaming.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/ui/word_hover_popup.dart';

export 'package:lingox/core/dictionary/offline_dictionary.dart';

OfflineDictionary? _ready;

/// Loads the shared dictionary and keeps it for [dictionaryIfReady].
Future<void> preloadDictionary() async {
  final dict = await OfflineDictionary.instance();
  _ready = dict;
}

/// The shared dictionary once loaded, else null (and loading starts). Lookups
/// on the UI path use this so a loaded dictionary answers synchronously.
OfflineDictionary? dictionaryIfReady() {
  if (_ready == null) preloadDictionary().catchError((_) {});
  return _ready;
}

/// One sense as text: 'vt. 放弃, 抛弃', or just the meaning when pos is empty.
String _senseLine(DictSense sense) =>
    sense.pos.isEmpty ? sense.meaning : '${sense.pos} ${sense.meaning}';

/// Senses on one line, e.g. 'vt. 放弃, 抛弃；n. 放任' (at most [max] senses).
String dictSensesText(DictEntry entry, {int max = 3}) {
  return entry.senses.take(max).map(_senseLine).join('；');
}

bool _hasNounSense(DictEntry entry) =>
    entry.senses.any((s) => s.pos == 'n.' || s.pos.startsWith('n.'));

/// Text for a vocabulary card back: phonetic, optional inflection note,
/// optional countability/confusables, senses, and optional bilingual
/// examples — assembled by the shared word-card template
/// (`buildWordCardDraft`), so 查询回答、编辑器填入 and saved cards agree.
String dictCardBack(DictLookup lookup) => buildWordCardDraft(
  front: lookup.entry.word,
  dict: lookup,
  source: 'manual',
  sourceLabel: '词典',
).back;

/// Dictionary entry: headword, phonetic, exam and frequency tags, inflection
/// note, one row per sense and (when not [compact]) the inflected forms.
///
/// [aiInfo] is the stored AI-generated info for the word (AI完善 + AI助记),
/// rendered with an AI badge so it stays distinct from dictionary data.
/// [onAiEnrich]/[onAiMnemonic] show the AI完善/AI助记 buttons when given
/// (callers that own an AI client and the repository); [aiBusyKinds] marks
/// which ones are running ('enrich' and/or 'mnemonic'). [isSticking] marks a
/// 墨墨顽固词 with a pill. [onAiMnemonicLongPress] enables long-press (and
/// desktop right-click) on the AI助记 button to pick a different mnemonic
/// prompt preset; callers that own the settings pass it.
class DictEntryView extends StatelessWidget {
  final DictLookup lookup;
  final bool compact;
  final AiWordInfo? aiInfo;
  final Future<void> Function()? onAiEnrich;
  final Future<void> Function()? onAiMnemonic;
  final VoidCallback? onAiMnemonicLongPress;
  final Set<String> aiBusyKinds;
  final bool isSticking;

  /// Saved word-detail block order from settings （卡片设置）; null/empty means
  /// the default order. See `word_detail_blocks.dart`.
  final List<String>? detailOrder;

  /// Wraps the detail in an [LxSelectable] selection area. Pass false when
  /// an ancestor already provides one (the capture popup) to avoid nesting.
  final bool selectable;

  /// Shows the AI完善/AI助记 row at the end of the detail. Pass false when
  /// the caller pins its own (compact) action row at the bottom of the
  /// page instead (MaiMemo review, capture popup).
  final bool showAiActions;

  /// Manual mnemonic editing: shows a pencil on each mnemonic; the caller
  /// opens the editor ([showMnemonicEditor]) and persists the result.
  final Future<void> Function(int index, String current)? onEditMnemonic;

  /// Manual AI补充 editing: shows a pencil on each supplement; the caller
  /// opens the editor ([showAiSupplementEditor]) and persists the result.
  final Future<void> Function(int index, String current)? onEditSupplement;

  /// Block keys hidden from display (settings → 卡片设置 switches). Display
  /// only: hidden blocks are still generated and stored as usual.
  final List<String>? hiddenBlocks;

  /// Optional plus-button handler for English-word popups inside this detail.
  final WordPopupAddCallback? onAddWord;

  /// Optional already-in-cards check for those popups (shows a check
  /// instead of the plus button); forwarded with [onAddWord].
  final WordPopupInCardsCallback? inCards;

  const DictEntryView(
    this.lookup, {
    super.key,
    this.compact = false,
    this.aiInfo,
    this.onAiEnrich,
    this.onAiMnemonic,
    this.onAiMnemonicLongPress,
    this.aiBusyKinds = const {},
    this.isSticking = false,
    this.detailOrder,
    this.selectable = true,
    this.showAiActions = true,
    this.onEditMnemonic,
    this.onEditSupplement,
    this.hiddenBlocks,
    this.onAddWord,
    this.inCards,
  });

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final entry = lookup.entry;

    TextStyle style(
      double size,
      Color color, {
      FontWeight weight = FontWeight.w400,
      double? height,
    }) {
      return typo.sm.copyWith(
        fontSize: size,
        color: color,
        fontWeight: weight,
        height: height,
      );
    }

    final extras = entry.extras;
    final isNoun = _hasNounSense(entry);

    final pills = <Widget>[
      if (isSticking)
        _DictPill(label: '墨墨顽固词', fg: lx.danger, bg: lx.dangerSoft),
      if (isNoun && extras?.countability == 'U')
        _DictPill(label: 'n. 不可数 [U]', fg: lx.danger, bg: lx.dangerSoft),
      if (isNoun && extras?.countability == 'CU')
        _DictPill(
          label: 'n. 可数/不可数 [C/U]',
          fg: lx.textMuted,
          bg: lx.surfaceMuted,
        ),
      if (extras != null && extras.cefr.isNotEmpty)
        _DictPill(
          label: 'CEFR ${extras.cefr}',
          fg: lx.accent,
          bg: lx.accentSoft,
        ),
      if (extras != null && extras.variantWord.isNotEmpty)
        _DictPill(
          label:
              '${extras.variantType == 'US' ? '美式' : '英式'} ${extras.variantWord}',
          fg: lx.textMuted,
          bg: lx.surfaceMuted,
        ),
      for (final tag in entry.tags)
        _DictPill(label: tag, fg: lx.accent, bg: lx.accentSoft),
      if (entry.collins > 0)
        _DictPill(
          label: '柯林斯 ${'★' * (entry.collins > 5 ? 5 : entry.collins)}',
          fg: lx.warning,
          bg: lx.warningSoft,
        ),
      if (entry.oxford3000)
        _DictPill(label: '牛津3000', fg: lx.textMuted, bg: lx.surfaceMuted),
    ];

    final forms = [for (final e in entry.forms.entries) (e.key, e.value)];

    // Reorderable blocks （设置 → 卡片设置）: every detail section is built
    // once under its block key, then assembled in the saved order.
    // Consecutive 词形/搭配/近义/反义/词族 rows share one soft panel, as
    // before; when the user moves one of them away it gets its own panel.
    final blocks = <String, Widget>{};
    final dictBlockKeys = <String>{};

    // One settings entry per category: each block merges its dictionary
    // part and its AI part (AI senses/examples/confusables/phrases/
    // irregular/mnemonics as a badged sub-block below the dictionary part;
    // panel-category AI items join the dictionary row, accent-coloured).
    final aiBlocks = !compact && aiInfo != null && !aiInfo!.isEmpty
        ? buildAiWordInfoBlocks(
            context,
            aiInfo!,
            entry: entry,
            onEditMnemonic: onEditMnemonic,
            onEditSupplement: onEditSupplement,
            streamingMnemonic: aiBusyKinds.contains('mnemonic'),
          )
        : const <String, Widget>{};
    final aiExtraItems = !compact && aiInfo != null && !aiInfo!.isEmpty
        ? buildAiWordInfoExtraItems(context, aiInfo!, entry: entry)
        : const <String, List<Widget>>{};
    Widget? aiPart(String key) {
      final ai = aiBlocks[key];
      if (ai == null) return null;
      // 纯 AI 区块直接用外层 section 的底色区分，不再套内嵌面板；只有
      // 词典 + AI 混排时，AI 部分才需要独立的内嵌面板。
      if (!dictBlockKeys.contains(key)) return ai;
      return _AiInlinePanel(aiKind: key, child: ai);
    }

    Widget? mergeParts(List<Widget?> parts) {
      final present = <Widget>[
        for (final p in parts)
          if (p != null) p,
      ];
      if (present.isEmpty) return null;
      if (present.length == 1) return present.first;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < present.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            present[i],
          ],
        ],
      );
    }

    void putBlock(String key, Widget? widget) {
      if (widget != null) blocks[key] = widget;
    }

    putBlock(
      'pills',
      pills.isNotEmpty
          ? Wrap(spacing: 6, runSpacing: 6, children: pills)
          : null,
    );

    final Widget? dictSenses = entry.senses.isEmpty
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < entry.senses.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 40),
                      child: Text(
                        entry.senses[i].pos,
                        style: style(14, lx.textMuted, height: 1.6),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        entry.senses[i].meaning,
                        style: style(15, lx.text, height: 1.6),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          );
    if (dictSenses != null) dictBlockKeys.add('senses');
    putBlock('senses', mergeParts([dictSenses, aiPart('senses')]));

    final Widget? confusablesLine =
        (extras == null || extras.confusables.isEmpty)
        ? null
        : Text.rich(
            TextSpan(
              style: style(13, lx.warning, height: 1.45),
              children: [
                const TextSpan(text: '易混淆：'),
                for (
                  var i = 0;
                  i < extras.confusables.length && i < (compact ? 2 : 3);
                  i++
                ) ...[
                  if (i > 0) const TextSpan(text: ' · '),
                  WidgetSpan(
                    child: HoverWord(
                      lookupText: extras.confusables[i].word,
                      child: Text(
                        extras.confusables[i].word,
                        style: style(13, lx.warning, height: 1.45),
                      ),
                    ),
                  ),
                  if (extras.confusables[i].displayHint.isNotEmpty)
                    TextSpan(text: ' (${extras.confusables[i].displayHint})'),
                ],
              ],
            ),
          );
    final Widget? confusableGroups =
        (compact || entry.resources.confusableGroups.isEmpty)
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '易混词',
                style: style(12.5, lx.textMuted, weight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              for (
                var i = 0;
                i < entry.resources.confusableGroups.length && i < 2;
                i++
              ) ...[
                if (i > 0) const SizedBox(height: 6),
                _ConfusableGroupCard(info: entry.resources.confusableGroups[i]),
              ],
            ],
          );
    if (confusablesLine != null || confusableGroups != null) {
      dictBlockKeys.add('confusables');
    }
    putBlock(
      'confusables',
      mergeParts([confusablesLine, confusableGroups, aiPart('confusables')]),
    );

    final extraRows = <String, _ExtraRow>{};
    if (!compact) {
      if (forms.isNotEmpty) {
        dictBlockKeys.add('forms');
        extraRows['forms'] = _ExtraRow('词形', [
          for (final (label, word) in forms)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label ',
                    style: style(12.5, lx.textMuted, height: 1.5),
                  ),
                  WidgetSpan(
                    child: HoverWord(
                      lookupText: word,
                      child: Text(
                        word,
                        style: style(
                          14,
                          lx.text,
                          weight: FontWeight.w500,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ]);
      }
      final collocationItems = <Widget>[
        if (extras != null)
          for (final c in extras.collocations)
            _hoverEnglishText(c, style(14, lx.text, height: 1.5)),
        ...?aiExtraItems['collocations'],
      ];
      if (collocationItems.isNotEmpty) {
        if (extras != null && extras.collocations.isNotEmpty) {
          dictBlockKeys.add('collocations');
        }
        extraRows['collocations'] = _ExtraRow(
          '搭配',
          collocationItems,
          hasAi: aiExtraItems['collocations']?.isNotEmpty ?? false,
        );
      }
      final synonymItems = <Widget>[
        if (extras != null)
          for (final w in extras.synonyms)
            HoverWord(
              lookupText: w,
              child: Text(w, style: style(14, lx.text, height: 1.5)),
            ),
        ...?aiExtraItems['synonyms'],
      ];
      if (synonymItems.isNotEmpty) {
        if (extras != null && extras.synonyms.isNotEmpty) {
          dictBlockKeys.add('synonyms');
        }
        extraRows['synonyms'] = _ExtraRow(
          '近义',
          synonymItems,
          hasAi: aiExtraItems['synonyms']?.isNotEmpty ?? false,
        );
      }
      final antonymItems = <Widget>[
        if (extras != null)
          for (final w in extras.antonyms)
            HoverWord(
              lookupText: w,
              child: Text(w, style: style(14, lx.text, height: 1.5)),
            ),
        ...?aiExtraItems['antonyms'],
      ];
      if (antonymItems.isNotEmpty) {
        if (extras != null && extras.antonyms.isNotEmpty) {
          dictBlockKeys.add('antonyms');
        }
        extraRows['antonyms'] = _ExtraRow(
          '反义',
          antonymItems,
          hasAi: aiExtraItems['antonyms']?.isNotEmpty ?? false,
        );
      }
      final familyItems = <Widget>[
        if (extras != null)
          for (final w in extras.family)
            HoverWord(
              lookupText: w,
              child: Text(w, style: style(14, lx.text, height: 1.5)),
            ),
        ...?aiExtraItems['family'],
      ];
      if (familyItems.isNotEmpty) {
        if (extras != null && extras.family.isNotEmpty) {
          dictBlockKeys.add('family');
        }
        extraRows['family'] = _ExtraRow(
          '词族',
          familyItems,
          hasAi: aiExtraItems['family']?.isNotEmpty ?? false,
        );
      }
    }

    final Widget? dictExamples =
        (compact || extras == null || extras.examples.isEmpty)
        ? (compact || extras == null || extras.phrasalExample.isEmpty)
              ? null
              : Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: lx.surfaceMuted,
                    borderRadius: BorderRadius.circular(LxRadius.sm),
                  ),
                  child: _hoverEnglishText(
                    extras.phrasalExample,
                    style(13, lx.text, height: 1.45),
                  ),
                )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < extras.examples.length && i < 2; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: lx.surfaceMuted,
                    borderRadius: BorderRadius.circular(LxRadius.sm),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _hoverEnglishText(
                        extras.examples[i].en,
                        style(13, lx.text, height: 1.45),
                        highlightWords: exampleHighlightWords(
                          entry.word,
                          entry.forms.values,
                        ),
                        highlightStyle: style(
                          13,
                          lx.accent,
                          weight: FontWeight.w700,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        extras.examples[i].zh,
                        style: style(13, lx.textMuted, height: 1.45),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
    if (dictExamples != null) dictBlockKeys.add('examples');
    putBlock('examples', mergeParts([dictExamples, aiPart('examples')]));

    final Widget? dictPhrases = (compact || entry.resources.phrases.isEmpty)
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '短语',
                style: style(12.5, lx.textMuted, weight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              for (
                var i = 0;
                i < entry.resources.phrases.length && i < 3;
                i++
              ) ...[
                if (i > 0) const SizedBox(height: 6),
                _hoverEnglishText(
                  [
                    entry.resources.phrases[i].phrase,
                    if (entry.resources.phrases[i].meaningZh.isNotEmpty)
                      entry.resources.phrases[i].meaningZh
                    else if (entry.resources.phrases[i].meaningEn.isNotEmpty)
                      entry.resources.phrases[i].meaningEn,
                  ].join(' — '),
                  style(14, lx.text, height: 1.5),
                ),
                if (entry.resources.phrases[i].exampleEn.isNotEmpty)
                  _hoverEnglishText(
                    entry.resources.phrases[i].exampleEn,
                    style(13, lx.textMuted, height: 1.45),
                  ),
              ],
            ],
          );
    if (dictPhrases != null) dictBlockKeys.add('phrases');
    putBlock('phrases', mergeParts([dictPhrases, aiPart('phrases')]));

    final Widget? dictIrregular = (compact || entry.resources.irregular == null)
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '不规则动词',
                style: style(12.5, lx.textMuted, weight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              _hoverEnglishText(
                '过去式 ${entry.resources.irregular!.pastForms.join('/')} · '
                '过去分词 ${entry.resources.irregular!.participleForms.join('/')}'
                '${entry.resources.irregular!.pattern.isEmpty ? '' : '（${entry.resources.irregular!.pattern} 型）'}',
                style(14, lx.text, height: 1.5),
              ),
              for (final ex in entry.resources.irregular!.examples.take(2)) ...[
                const SizedBox(height: 2),
                _hoverEnglishText(
                  '${ex.formLabel}：${ex.en}',
                  style(13, lx.textMuted, height: 1.45),
                  highlightWords: exampleHighlightWords(entry.word, [
                    ...entry.forms.values,
                    ...entry.resources.irregular!.pastForms,
                    ...entry.resources.irregular!.participleForms,
                  ]),
                  highlightStyle: style(
                    13,
                    lx.accent,
                    weight: FontWeight.w700,
                    height: 1.45,
                  ),
                ),
                if (ex.zh.isNotEmpty)
                  Text(ex.zh, style: style(13, lx.textMuted, height: 1.45)),
              ],
            ],
          );
    if (dictIrregular != null) dictBlockKeys.add('irregular');
    putBlock('irregular', mergeParts([dictIrregular, aiPart('irregular')]));
    putBlock('decomposition', aiBlocks['decomposition']);
    putBlock('mnemonics', aiBlocks['mnemonics']);
    putBlock('supplements', aiBlocks['supplements']);

    final assembled = <Widget>[];
    final pendingRows = <_ExtraRow>[];
    void flushRows() {
      if (pendingRows.isEmpty) return;
      assembled.add(
        _ExtraPanel(
          labelStyle: style(12.5, lx.textMuted, weight: FontWeight.w600),
          rows: List.of(pendingRows),
        ),
      );
      pendingRows.clear();
    }

    final hiddenKeys = hiddenBlocks?.toSet() ?? const <String>{};
    for (final key in resolveWordDetailOrder(detailOrder)) {
      if (hiddenKeys.contains(key)) continue;
      if (kWordDetailExtraRowKeys.contains(key)) {
        final row = extraRows[key];
        if (row != null) pendingRows.add(row);
        continue;
      }
      flushRows();
      final block = blocks[key];
      if (block == null) continue;
      if (key == 'pills') {
        assembled.add(block);
        continue;
      }
      final aiOnly = aiBlocks.containsKey(key) && !dictBlockKeys.contains(key);
      assembled.add(
        _DetailSection(
          title: wordDetailBlockLabel(key),
          aiKind: aiOnly ? key : null,
          child: block,
        ),
      );
    }
    flushRows();

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            HoverWord(
              lookupText: entry.word,
              child: Text(
                entry.word,
                style: style(
                  compact ? 17 : 22,
                  lx.text,
                  weight: FontWeight.w700,
                ),
              ),
            ),
            if (entry.phonetic.isNotEmpty)
              Text(
                '/${entry.phonetic}/',
                style: style(compact ? 13 : 15, lx.textMuted),
              ),
            LxSpeakInline(
              text: entry.word,
              id: 'dict:${entry.word}',
              lineHeight: compact ? 22 : 28,
            ),
          ],
        ),
        if (lookup.inflectionNote != null) ...[
          const SizedBox(height: 8),
          Text(lookup.inflectionNote!, style: style(13, lx.textMuted)),
        ],
        for (var i = 0; i < assembled.length; i++) ...[
          const SizedBox(height: 12),
          assembled[i],
        ],
        if (!compact &&
            showAiActions &&
            (onAiEnrich != null || onAiMnemonic != null)) ...[
          const SizedBox(height: 12),
          AiWordActionRow(
            onEnrich: onAiEnrich,
            onMnemonic: onAiMnemonic,
            onMnemonicLongPress: onAiMnemonicLongPress,
            busyKinds: aiBusyKinds,
          ),
        ],
      ],
    );
    Widget result = selectable ? LxSelectable(child: body) : body;
    if (onAddWord != null) {
      result = WordPopupAddScope(
        onAddWord: onAddWord,
        inCards: inCards,
        child: result,
      );
    }
    return result;
  }
}

/// Stored AI-generated info (AI完善 categories + AI助记） rendered with
/// tinted section styling so it stays distinct from the dictionary data
/// above it. The blocks follow [order] (the saved
/// word-detail order); used where the AI blocks form their own chunk (the
/// dictionary-miss panel) — in `DictEntryView` they interleave with the
/// dictionary blocks via [buildAiWordInfoBlocks].
class AiWordInfoSections extends StatelessWidget {
  final AiWordInfo info;

  /// The dictionary entry the info sits under, when there is one: AI
  /// categories/items the entry already provides are pruned away here too,
  /// so previously saved AI info cannot duplicate the dictionary part.
  final DictEntry? entry;

  /// Saved word-detail order; the AI blocks render in this relative order.
  final List<String>? order;

  /// Manual mnemonic editing affordance (see [DictEntryView.onEditMnemonic]).
  final Future<void> Function(int index, String current)? onEditMnemonic;

  /// Manual AI补充 editing affordance (see [DictEntryView.onEditSupplement]).
  final Future<void> Function(int index, String current)? onEditSupplement;

  /// Block keys hidden from display (see [DictEntryView.hiddenBlocks]).
  final List<String>? hiddenBlocks;

  /// Optional plus-button handler for English-word popups inside these blocks.
  final WordPopupAddCallback? onAddWord;

  /// Optional already-in-cards check for those popups (shows a check
  /// instead of the plus button); forwarded with [onAddWord].
  final WordPopupInCardsCallback? inCards;

  /// Active AI generation kinds ('enrich' and/or 'mnemonic') for streaming UI.
  final Set<String> aiBusyKinds;

  const AiWordInfoSections({
    super.key,
    required this.info,
    this.entry,
    this.order,
    this.onEditMnemonic,
    this.onEditSupplement,
    this.hiddenBlocks,
    this.onAddWord,
    this.inCards,
    this.aiBusyKinds = const {},
  });

  @override
  Widget build(BuildContext context) {
    final byKey = buildAiWordInfoBlocks(
      context,
      info,
      entry: entry,
      onEditMnemonic: onEditMnemonic,
      onEditSupplement: onEditSupplement,
      streamingMnemonic: aiBusyKinds.contains('mnemonic'),
    );
    final extraItems = buildAiWordInfoExtraItems(context, info, entry: entry);
    if (byKey.isEmpty && extraItems.isEmpty) {
      return const SizedBox.shrink();
    }
    final widgets = <Widget>[];
    final hiddenKeys = hiddenBlocks?.toSet() ?? const <String>{};
    for (final k in resolveWordDetailOrder(order)) {
      if (hiddenKeys.contains(k)) continue;
      final block = byKey[k];
      final extra = extraItems[k];
      if (block != null) {
        widgets.add(
          _DetailSection(
            title: wordDetailBlockLabel(k),
            aiKind: k,
            child: block,
          ),
        );
      } else if (extra != null) {
        widgets.add(
          _DetailSection(
            title: wordDetailBlockLabel(k),
            aiKind: k,
            child: Wrap(spacing: 14, runSpacing: 4, children: extra),
          ),
        );
      }
    }
    Widget result = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < widgets.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          widgets[i],
        ],
      ],
    );
    if (onAddWord != null) {
      result = WordPopupAddScope(
        onAddWord: onAddWord,
        inCards: inCards,
        child: result,
      );
    }
    return result;
  }
}

/// The AI sub-blocks of [info] keyed by their (merged) word-detail block
/// key ('senses', 'examples', 'confusables', 'phrases', 'irregular',
/// 'mnemonics', 'supplements'), pruned against [entry] when given. The
/// panel categories (collocations/synonyms/antonyms/family) are built by
/// [buildAiWordInfoExtraItems] instead.
Map<String, Widget> buildAiWordInfoBlocks(
  BuildContext context,
  AiWordInfo info, {
  DictEntry? entry,
  Future<void> Function(int index, String current)? onEditMnemonic,
  Future<void> Function(int index, String current)? onEditSupplement,
  bool streamingMnemonic = false,
}) {
  final lx = LxColors.of(context);
  final typo = context.theme.typography;
  final enrich = pruneAiEnrichAgainstEntry(info.enrich, entry);

  TextStyle t(double size, Color color, {FontWeight? weight, double? h}) => typo
      .sm
      .copyWith(fontSize: size, color: color, fontWeight: weight, height: h);

  List<Map<String, dynamic>> maps(String key) {
    final v = enrich[key];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is Map) Map<String, dynamic>.from(e),
    ];
  }

  String field(Map<String, dynamic> m, String k) =>
      m[k]?.toString().trim() ?? '';

  final blocks = <String, Widget>{};
  void addBlock(String key, Widget w) => blocks[key] = w;

  final phonetic = enrich['phonetic']?.toString().trim() ?? '';
  final senses = maps('senses').where((m) => field(m, 'meaning').isNotEmpty);
  if (phonetic.isNotEmpty || senses.isNotEmpty) {
    addBlock(
      'senses',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (phonetic.isNotEmpty)
            Text(
              phonetic.startsWith('/') ? phonetic : '/$phonetic/',
              style: t(13, lx.textMuted),
            ),
          if (phonetic.isNotEmpty && senses.isNotEmpty)
            const SizedBox(height: 4),
          for (final s in senses) ...[
            Text(
              [
                field(s, 'pos'),
                field(s, 'meaning'),
              ].where((x) => x.isNotEmpty).join(' '),
              style: t(14, lx.text, h: 1.5),
            ),
            const SizedBox(height: 2),
          ],
        ],
      ),
    );
  }

  final examples = maps(
    'examples',
  ).where((m) => field(m, 'en').isNotEmpty).take(2).toList();
  if (examples.isNotEmpty) {
    addBlock(
      'examples',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < examples.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: lx.surface.withValues(alpha: lx.isDark ? 0.45 : 0.75),
                borderRadius: BorderRadius.circular(LxRadius.sm),
                border: Border.all(color: lx.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _hoverEnglishText(
                    field(examples[i], 'en'),
                    t(13, lx.text, h: 1.45),
                    highlightWords: exampleHighlightWords(
                      entry?.word ?? info.word,
                      entry?.forms.values ?? const <String>[],
                    ),
                    highlightStyle: t(
                      13,
                      lx.accent,
                      weight: FontWeight.w700,
                      h: 1.45,
                    ),
                  ),
                  if (field(examples[i], 'zh').isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      field(examples[i], 'zh'),
                      style: t(13, lx.textMuted, h: 1.45),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  final confusables = maps(
    'confusables',
  ).where((m) => field(m, 'word').isNotEmpty).toList();
  if (confusables.isNotEmpty) {
    addBlock(
      'confusables',
      Text.rich(
        TextSpan(
          style: t(13, lx.warning, h: 1.45),
          children: [
            for (var i = 0; i < confusables.length; i++) ...[
              if (i > 0) const TextSpan(text: ' · '),
              WidgetSpan(
                child: HoverWord(
                  lookupText: field(confusables[i], 'word'),
                  child: Text(
                    field(confusables[i], 'word'),
                    style: t(13, lx.warning, h: 1.45),
                  ),
                ),
              ),
              if (field(confusables[i], 'meaningZh').isNotEmpty)
                TextSpan(text: '（${field(confusables[i], 'meaningZh')}）'),
            ],
          ],
        ),
      ),
    );
  }

  final phrases = maps('phrases').where((m) => field(m, 'phrase').isNotEmpty);
  if (phrases.isNotEmpty) {
    addBlock(
      'phrases',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final p in phrases) ...[
            _hoverEnglishText(
              [
                field(p, 'phrase'),
                if (field(p, 'meaningZh').isNotEmpty) field(p, 'meaningZh'),
              ].join(' — '),
              t(14, lx.text, h: 1.5),
            ),
            if (field(p, 'exampleEn').isNotEmpty) ...[
              const SizedBox(height: 2),
              _hoverEnglishText(
                field(p, 'exampleEn'),
                t(13, lx.textMuted, h: 1.45),
              ),
            ],
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  final irregularRaw = enrich['irregular'];
  if (irregularRaw is Map) {
    final past = [
      for (final e in (irregularRaw['past'] as List? ?? const []))
        if (e.toString().trim().isNotEmpty) e.toString().trim(),
    ];
    final participle = [
      for (final e in (irregularRaw['participle'] as List? ?? const []))
        if (e.toString().trim().isNotEmpty) e.toString().trim(),
    ];
    if (past.isNotEmpty && participle.isNotEmpty) {
      addBlock(
        'irregular',
        Text(
          '过去式 ${past.join('/')} · 过去分词 ${participle.join('/')}',
          style: t(14, lx.text, h: 1.5),
        ),
      );
    }
  }

  // Word decomposition (e.g. disable = dis + able): shown only when the
  // AI breakdown exists — most words have none and render nothing here.
  final decompositionRaw = enrich['decomposition'];
  if (decompositionRaw is Map) {
    final rawParts = decompositionRaw['parts'];
    final parts = <Map<String, dynamic>>[
      if (rawParts is List)
        for (final p in rawParts)
          if (p is Map) Map<String, dynamic>.from(p),
    ].where((m) => field(m, 'text').isNotEmpty).toList();
    if (parts.isNotEmpty) {
      final summary = decompositionRaw['summary']?.toString().trim() ?? '';
      addBlock(
        'decomposition',
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (var i = 0; i < parts.length; i++) ...[
                  if (i > 0)
                    Text(
                      '+',
                      style: t(15, lx.textSubtle, weight: FontWeight.w600),
                    ),
                  Text(
                    field(parts[i], 'text'),
                    style: t(15, lx.text, weight: FontWeight.w700),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            for (final p in parts)
              Text(
                [
                  field(p, 'text'),
                  if (field(p, 'role').isNotEmpty) '（${field(p, 'role')}）',
                  if (field(p, 'meaningZh').isNotEmpty)
                    '：${field(p, 'meaningZh')}',
                ].join(),
                style: t(13, lx.text, h: 1.5),
              ),
            if (summary.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('组合：$summary', style: t(13, lx.textMuted, h: 1.5)),
            ],
          ],
        ),
      );
    }
  }

  if (info.mnemonics.isNotEmpty) {
    addBlock(
      'mnemonics',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < info.mnemonics.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
              decoration: BoxDecoration(
                color: lx.surface.withValues(alpha: lx.isDark ? 0.45 : 0.78),
                borderRadius: BorderRadius.circular(LxRadius.sm),
                border: Border.all(color: lx.warning.withValues(alpha: 0.25)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: streamingMnemonic && i == info.mnemonics.length - 1
                        ? Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: '· ${info.mnemonics[i]}'),
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 2),
                                    child: AiStreamingCaret(color: lx.warning),
                                  ),
                                ),
                              ],
                            ),
                            style: t(14, lx.text, h: 1.5),
                          )
                        : _hoverEnglishText(
                            '· ${info.mnemonics[i]}',
                            t(14, lx.text, h: 1.5),
                          ),
                  ),
                  if (onEditMnemonic != null && !streamingMnemonic)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () =>
                          unawaited(onEditMnemonic(i, info.mnemonics[i])),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8, top: 3),
                        child: Icon(
                          FIcons.pencil,
                          size: 14,
                          color: lx.textSubtle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  if (info.supplements.isNotEmpty) {
    addBlock(
      'supplements',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < info.supplements.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 10),
              decoration: BoxDecoration(
                color: lx.surface.withValues(alpha: lx.isDark ? 0.45 : 0.78),
                borderRadius: BorderRadius.circular(LxRadius.sm),
                border: Border.all(color: lx.success.withValues(alpha: 0.25)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 2),
                      child: LxMarkdown(
                        info.supplements[i],
                        style: t(14, lx.text, h: 1.55),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  LxNoSelect(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LxIconAction(
                          icon: FIcons.copy,
                          tooltip: '复制 Markdown',
                          onPress: () => unawaited(
                            copyMarkdownToClipboard(
                              context,
                              info.supplements[i],
                            ),
                          ),
                        ),
                        if (onEditSupplement != null)
                          LxIconAction(
                            icon: FIcons.pencil,
                            tooltip: '编辑 AI 补充解释',
                            onPress: () => unawaited(
                              onEditSupplement(i, info.supplements[i]),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  return blocks;
}

/// The AI items for the panel categories (collocations/synonyms/antonyms/
/// family), keyed by block key, accent-coloured so they stay distinct from
/// the dictionary items they join in the same row. Empty lists omitted.
Map<String, List<Widget>> buildAiWordInfoExtraItems(
  BuildContext context,
  AiWordInfo info, {
  DictEntry? entry,
}) {
  final lx = LxColors.of(context);
  final typo = context.theme.typography;
  final enrich = pruneAiEnrichAgainstEntry(info.enrich, entry);

  List<String> strings(String key) {
    final v = enrich[key];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e.toString().trim().isNotEmpty) e.toString().trim(),
    ];
  }

  final itemStyle = typo.sm.copyWith(
    fontSize: 14,
    color: lx.accent,
    height: 1.5,
  );
  final out = <String, List<Widget>>{};

  final collocations = strings('collocations');
  if (collocations.isNotEmpty) {
    out['collocations'] = [
      for (final w in collocations) _hoverEnglishText(w, itemStyle),
    ];
  }
  for (final (key) in ['synonyms', 'antonyms', 'family']) {
    final words = strings(key);
    if (words.isEmpty) continue;
    out[key] = [
      for (final w in words)
        HoverWord(
          lookupText: w,
          child: Text(w, style: itemStyle),
        ),
    ];
  }
  return out;
}

/// The AI完善 / AI助记 buttons under the word detail. Each kind in
/// [busyKinds] ('enrich' and/or 'mnemonic') spins and disables only its own
/// button, so the two generation kinds can run side by side. [compact]
/// makes the row shorter (34px, smaller label) for pinned bottom bars.
///
/// Long-pressing (touch) or right-clicking (desktop) the AI助记 button
/// calls [onMnemonicLongPress] so the caller can offer the mnemonic
/// prompt-preset picker; a plain tap still generates with the active preset.
///
/// Desktop shortcut: while this row is visible on a non-compact (desktop)
/// layout, pressing R (no modifiers) re-runs [onMnemonic] to refresh the
/// mnemonic. It stays out of the way while a mnemonic is generating, while
/// the user is typing in a text field, and on phone layouts. Because it is
/// a hardware-keyboard handler registered by the row itself, every surface
/// showing the row (card review, 墨墨 review/word sheet, capture popup)
/// gets the shortcut without per-surface wiring; on the revealed back of a
/// word/phrase card it pre-empts card review's R-to-speak shortcut.
class AiWordActionRow extends StatefulWidget {
  final Future<void> Function()? onEnrich;
  final Future<void> Function()? onMnemonic;
  final VoidCallback? onMnemonicLongPress;
  final Set<String> busyKinds;
  final bool compact;

  const AiWordActionRow({
    super.key,
    this.onEnrich,
    this.onMnemonic,
    this.onMnemonicLongPress,
    this.busyKinds = const {},
    this.compact = false,
  });

  @override
  State<AiWordActionRow> createState() => _AiWordActionRowState();
}

class _AiWordActionRowState extends State<AiWordActionRow> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onMnemonicKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onMnemonicKey);
    super.dispose();
  }

  /// R refreshes the mnemonic (see the class doc). Returns true only when
  /// the keypress was consumed as a refresh, so fallthrough handlers
  /// (card-review R-to-speak, text fields) keep working otherwise.
  bool _onMnemonicKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyR) return false;
    final onMnemonic = widget.onMnemonic;
    if (onMnemonic == null || widget.busyKinds.contains('mnemonic')) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return false;
    }
    if (!mounted) return false;
    // Desktop layouts only: phone layouts (compact) have no keyboard, and
    // the capture popup's desktop window reports compact: false.
    final scope = context.getInheritedWidgetOfExactType<LxScope>();
    if (scope?.compact ?? false) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (_isEditingText()) return false;
    unawaited(onMnemonic());
    return true;
  }

  /// True while an editable text field owns the focus, so typed letters
  /// (incl. the r in a spelling answer or the capture input) never refresh.
  bool _isEditingText() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    if (focusContext.widget is EditableText) return true;
    var found = false;
    focusContext.visitAncestorElements((element) {
      if (element.widget is EditableText) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  @override
  Widget build(BuildContext context) {
    Widget button(String label, String kind, Future<void> Function()? cb) {
      final busy = widget.busyKinds.contains(kind);
      final fbutton = FButton(
        variant: FButtonVariant.outline,
        size: widget.compact ? FButtonSizeVariant.sm : FButtonSizeVariant.md,
        onPress: (cb != null && !busy) ? () => unawaited(cb()) : null,
        prefix: busy
            ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
            : null,
        child: Text(label),
      );
      // Compact uses the button's own small-size height; forcing a tight
      // fixed height clips the label. Full size keeps the 40px row.
      final sized = widget.compact
          ? fbutton
          : SizedBox(height: 40, child: fbutton);
      if (kind == 'mnemonic' && widget.onMnemonicLongPress != null) {
        return Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: widget.onMnemonicLongPress,
            onSecondaryTap: widget.onMnemonicLongPress,
            child: sized,
          ),
        );
      }
      return Expanded(child: sized);
    }

    return Row(
      children: [
        if (widget.onEnrich != null) button('AI 完善', 'enrich', widget.onEnrich),
        if (widget.onEnrich != null && widget.onMnemonic != null)
          const SizedBox(width: 8),
        if (widget.onMnemonic != null)
          button('AI 助记', 'mnemonic', widget.onMnemonic),
      ],
    );
  }
}

/// Long-press picker for the AI助记 prompt preset: lists [presets] (the
/// built-in default first) in a sheet/dialog and resolves with the chosen
/// preset id, or null when dismissed. The active preset is check-marked.
/// Callers persist the choice (synced settings) so later generations —
/// manual and automatic alike — use it.
Future<String?> showAiMnemonicPromptPicker(
  BuildContext context, {
  required List<AiMnemonicPromptPreset> presets,
  required String activePromptId,
}) {
  return showLxSheet<String>(
    context,
    title: '选择 AI 助记提示',
    builder: (sheetContext) {
      final lx = LxColors.of(sheetContext);
      final typo = sheetContext.theme.typography;
      TextStyle style(double size, Color color, {FontWeight? weight}) =>
          typo.sm.copyWith(fontSize: size, color: color, fontWeight: weight);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '点击 AI 助记按所选提示生成；预设在「设置 → 卡片设置 → AI 助记提示」里配置（最多 3 个自定义）。',
            style: style(13, lx.textMuted, weight: FontWeight.w400),
          ),
          const SizedBox(height: 12),
          for (final (index, preset) in presets.indexed) ...[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(sheetContext).pop(preset.id),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: lx.surface,
                  borderRadius: BorderRadius.circular(LxRadius.md),
                  border: Border.all(color: lx.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            preset.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style(15, lx.text, weight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            preset.prompt.trim().isEmpty
                                ? '（空提示词）'
                                : preset.prompt.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: style(
                              13,
                              lx.textMuted,
                              weight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (preset.id == activePromptId) ...[
                      const SizedBox(width: 8),
                      Icon(FIcons.check, size: 18, color: lx.accent),
                    ],
                  ],
                ),
              ),
            ),
            if (index < presets.length - 1) const SizedBox(height: 8),
          ],
        ],
      );
    },
  );
}

/// One 易混词 group (from the practice sets) as a soft card: the group title,
/// this word's meaning and example, the 辨析 notes and the memory tip.
class _ConfusableGroupCard extends StatelessWidget {
  final DictConfusableGroupInfo info;

  const _ConfusableGroupCard({required this.info});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;

    TextStyle t(double size, Color color, {FontWeight? weight}) =>
        typo.sm.copyWith(fontSize: size, color: color, fontWeight: weight);

    final meaningLine = [
      if (info.pos.isNotEmpty) info.pos,
      if (info.meaningZh.isNotEmpty) info.meaningZh,
    ].join(' ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _hoverEnglishText(
            info.title,
            t(14, lx.text, weight: FontWeight.w600),
          ),
          if (meaningLine.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(meaningLine, style: t(13, lx.text)),
          ],
          if (info.exampleEn.isNotEmpty) ...[
            const SizedBox(height: 2),
            _hoverEnglishText(info.exampleEn, t(13, lx.textMuted)),
            if (info.exampleZh.isNotEmpty)
              Text(info.exampleZh, style: t(13, lx.textMuted)),
          ],
          for (final n in info.note) ...[
            const SizedBox(height: 2),
            _hoverEnglishText('· $n', t(13, lx.text)),
          ],
          if (info.tip.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text('助记：${info.tip}', style: t(13, lx.warning)),
          ],
        ],
      ),
    );
  }
}

class _ExtraRow {
  final String label;
  final List<Widget> items;
  final bool hasAi;

  const _ExtraRow(this.label, this.items, {this.hasAi = false});
}

/// A word-detail block card: neutral for dictionary content, tinted and
/// badged for AI-generated blocks (accent = AI完善, warning = AI助记,
/// success = AI补充解释).
class _DetailSection extends StatelessWidget {
  final String? title;
  final String? aiKind;
  final Widget child;

  const _DetailSection({this.title, this.aiKind, required this.child});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final hasAi = aiKind != null;
    final isMnemonic = aiKind == 'mnemonics';
    final isSupplement = aiKind == 'supplements';
    final accent = isMnemonic
        ? lx.warning
        : isSupplement
        ? lx.success
        : lx.accent;
    final soft = isMnemonic
        ? lx.warningSoft
        : isSupplement
        ? lx.successSoft
        : lx.accentSoft;
    final bg = hasAi
        ? Color.alphaBlend(
            soft.withValues(alpha: lx.isDark ? 0.30 : 0.55),
            lx.surface,
          )
        : lx.surfaceMuted.withValues(alpha: lx.isDark ? 0.55 : 0.72);
    final borderColor = hasAi ? accent.withValues(alpha: 0.42) : lx.border;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Container(
                  width: 3,
                  height: 14,
                  decoration: BoxDecoration(
                    color: hasAi ? accent : lx.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  title!,
                  style: typo.sm.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: hasAi ? accent : lx.textMuted,
                  ),
                ),
                // 不再显示「AI 生成」文字徽标，只用标题颜色/底色区分。
              ],
            ),
            const SizedBox(height: 8),
          ],
          child,
        ],
      ),
    );
  }
}

/// The AI sub-block inside a mixed dictionary+AI section (e.g. AI senses
/// below dictionary senses): tinted accent panel so it stays distinct from
/// the dictionary part above it without repeating an AI text label.
class _AiInlinePanel extends StatelessWidget {
  final String aiKind;
  final Widget child;

  const _AiInlinePanel({required this.aiKind, required this.child});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final isMnemonic = aiKind == 'mnemonics';
    final isSupplement = aiKind == 'supplements';
    final accent = isMnemonic
        ? lx.warning
        : isSupplement
        ? lx.success
        : lx.accent;
    final soft = isMnemonic
        ? lx.warningSoft
        : isSupplement
        ? lx.successSoft
        : lx.accentSoft;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: soft.withValues(alpha: lx.isDark ? 0.24 : 0.5),
        borderRadius: BorderRadius.circular(LxRadius.sm),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          child,
        ],
      ),
    );
  }
}

/// The word-forms / collocations / synonyms block: a soft panel with one row
/// per kind. Labels sit in a fixed column; items wrap as whole units.
class _ExtraPanel extends StatelessWidget {
  final List<_ExtraRow> rows;
  final TextStyle labelStyle;

  const _ExtraPanel({required this.rows, required this.labelStyle});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: lx.surfaceMuted.withValues(alpha: lx.isDark ? 0.55 : 0.72),
        borderRadius: BorderRadius.circular(LxRadius.md),
        border: Border.all(color: lx.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) ...[
              const SizedBox(height: 8),
              Container(height: 1, color: lx.border),
              const SizedBox(height: 8),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 44,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      children: [
                        Text(
                          rows[i].label,
                          style: rows[i].hasAi
                              ? labelStyle.copyWith(color: lx.accent)
                              : labelStyle,
                        ),
                        if (rows[i].hasAi) ...[
                          const SizedBox(width: 3),
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: lx.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Wrap(
                    spacing: 14,
                    runSpacing: 2,
                    children: rows[i].items,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Small tag pill; the same look as the AI 查询 pills.
class _DictPill extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;

  const _DictPill({required this.label, required this.fg, required this.bg});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        label,
        style: context.theme.typography.sm.copyWith(
          fontSize: 12,
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// English tokens become hover/tap words (see word_hover_popup.dart).
/// [highlightWords] (lower-cased tokens) render in [highlightStyle] —
/// used so an example sentence highlights its headword and inflections.
Widget _hoverEnglishText(
  String text,
  TextStyle style, {
  Set<String> highlightWords = const {},
  TextStyle? highlightStyle,
}) => hoverEnglishText(
  text,
  style,
  highlightedWords: highlightWords,
  highlightStyle: highlightStyle,
);

/// Lower-cased highlight tokens for [word] plus its inflected [forms]:
/// the word itself split on whitespace (phrases), and every form.
Set<String> exampleHighlightWords(String word, Iterable<String> forms) {
  final out = <String>{};
  void add(String value) {
    for (final token in value.toLowerCase().split(RegExp(r'\s+'))) {
      if (token.isNotEmpty) out.add(token);
    }
  }

  add(word);
  forms.forEach(add);
  return out;
}

/// Manual mnemonic editor: shows [initial] in a sheet/dialog and resolves
/// with the saved text (possibly empty = clear), or null when cancelled.
/// Callers persist the result and mark the record manually edited.
Future<String?> showMnemonicEditor(BuildContext context, String initial) async {
  final controller = TextEditingController(text: initial);
  try {
    return await showLxSheet<String>(
      context,
      title: '编辑助记',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FTextField(
            control: FTextFieldControl.managed(controller: controller),
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            hint: '写下你的记忆方法…',
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FButton(
                variant: FButtonVariant.outline,
                onPress: () => Navigator.of(sheetContext).pop(),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FButton(
                onPress: () => Navigator.of(sheetContext).pop(controller.text),
                child: const Text('保存'),
              ),
            ],
          ),
        ],
      ),
    );
  } finally {
    controller.dispose();
  }
}

/// Manual AI补充 editor: shows [initial] in a sheet/dialog and resolves with
/// the saved Markdown text (possibly empty = delete), or null when cancelled.
/// Callers persist the result and sync the card back.
Future<String?> showAiSupplementEditor(
  BuildContext context,
  String initial,
) {
  return showLxSheet<String>(
    context,
    title: '编辑 AI 补充解释',
    builder: (sheetContext) => _AiSupplementEditorBody(initial: initial),
  );
}

/// Owns the text controller so it is disposed with the sheet route after
/// the exit animation, not while the route still rebuilds.
class _AiSupplementEditorBody extends StatefulWidget {
  final String initial;

  const _AiSupplementEditorBody({required this.initial});

  @override
  State<_AiSupplementEditorBody> createState() =>
      _AiSupplementEditorBodyState();
}

class _AiSupplementEditorBodyState extends State<_AiSupplementEditorBody> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FTextField.multiline(
          control: FTextFieldControl.managed(controller: _controller),
          autofocus: true,
          minLines: 4,
          maxLines: 10,
          hint: '使用 Markdown 编辑补充解释，留空可删除…',
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            FButton(
              onPress: () => Navigator.of(context).pop(_controller.text),
              child: const Text('保存'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Asks before AI助记 overwrites manually edited mnemonics. Resolves true
/// only when the user confirms.
Future<bool> showMnemonicOverwriteConfirm(BuildContext context) async {
  final confirmed = await showLxSheet<bool>(
    context,
    title: '覆盖手动助记？',
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '当前助记包含你的手动修改。重新生成 AI 助记会覆盖它，确定继续吗？',
          style: context.theme.typography.sm.copyWith(
            fontSize: 14,
            height: 1.5,
            color: LxColors.of(sheetContext).text,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(sheetContext).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            FButton(
              onPress: () => Navigator.of(sheetContext).pop(true),
              child: const Text('覆盖生成'),
            ),
          ],
        ),
      ],
    ),
  );
  return confirmed == true;
}
