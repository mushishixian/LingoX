import 'dart:async' show Timer, unawaited;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/ai_enrich_existing.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/dictionary/word_detail_blocks.dart';
import 'package:lingox/core/dictionary/word_resources.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';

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

/// Confusable words for [entry] (the extras 易混淆 line plus the 易混词
/// group members), deduped with the headword excluded. Fed to AI助记 so
/// it can prefer a confusable-sentence hook over a homophone one.
List<String> dictConfusableWords(DictEntry entry) {
  final out = <String>[];
  final seen = {entry.word.trim().toLowerCase()};
  void add(String word) {
    final trimmed = word.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed.toLowerCase())) {
      out.add(trimmed);
    }
  }

  for (final c in entry.extras?.confusables ?? const <DictConfusable>[]) {
    add(c.word);
  }
  for (final group in entry.resources.confusableGroups) {
    for (final other in group.others) {
      add(other);
    }
  }
  return out;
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
/// (callers that own an AI client and the repository); [aiBusyKind] marks
/// which one is running ('enrich' or 'mnemonic'). [isSticking] marks a
/// 墨墨顽固词 with a pill.
class DictEntryView extends StatelessWidget {
  final DictLookup lookup;
  final bool compact;
  final AiWordInfo? aiInfo;
  final Future<void> Function()? onAiEnrich;
  final Future<void> Function()? onAiMnemonic;
  final String? aiBusyKind;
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

  /// Block keys hidden from display (settings → 卡片设置 switches). Display
  /// only: hidden blocks are still generated and stored as usual.
  final List<String>? hiddenBlocks;

  const DictEntryView(
    this.lookup, {
    super.key,
    this.compact = false,
    this.aiInfo,
    this.onAiEnrich,
    this.onAiMnemonic,
    this.aiBusyKind,
    this.isSticking = false,
    this.detailOrder,
    this.selectable = true,
    this.showAiActions = true,
    this.onEditMnemonic,
    this.hiddenBlocks,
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
          )
        : const <String, Widget>{};
    final aiExtraItems = !compact && aiInfo != null && !aiInfo!.isEmpty
        ? buildAiWordInfoExtraItems(context, aiInfo!, entry: entry)
        : const <String, List<Widget>>{};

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
    putBlock('senses', mergeParts([dictSenses, aiBlocks['senses']]));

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
                    child: _HoverWord(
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
    putBlock(
      'confusables',
      mergeParts([confusablesLine, confusableGroups, aiBlocks['confusables']]),
    );

    final extraRows = <String, _ExtraRow>{};
    if (!compact) {
      if (forms.isNotEmpty) {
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
                    child: _HoverWord(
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
        extraRows['collocations'] = _ExtraRow('搭配', collocationItems);
      }
      final synonymItems = <Widget>[
        if (extras != null)
          for (final w in extras.synonyms)
            _HoverWord(
              lookupText: w,
              child: Text(w, style: style(14, lx.text, height: 1.5)),
            ),
        ...?aiExtraItems['synonyms'],
      ];
      if (synonymItems.isNotEmpty) {
        extraRows['synonyms'] = _ExtraRow('近义', synonymItems);
      }
      final antonymItems = <Widget>[
        if (extras != null)
          for (final w in extras.antonyms)
            _HoverWord(
              lookupText: w,
              child: Text(w, style: style(14, lx.text, height: 1.5)),
            ),
        ...?aiExtraItems['antonyms'],
      ];
      if (antonymItems.isNotEmpty) {
        extraRows['antonyms'] = _ExtraRow('反义', antonymItems);
      }
      final familyItems = <Widget>[
        if (extras != null)
          for (final w in extras.family)
            _HoverWord(
              lookupText: w,
              child: Text(w, style: style(14, lx.text, height: 1.5)),
            ),
        ...?aiExtraItems['family'],
      ];
      if (familyItems.isNotEmpty) {
        extraRows['family'] = _ExtraRow('词族', familyItems);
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
    putBlock('examples', mergeParts([dictExamples, aiBlocks['examples']]));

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
    putBlock('phrases', mergeParts([dictPhrases, aiBlocks['phrases']]));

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
                ),
                if (ex.zh.isNotEmpty)
                  Text(ex.zh, style: style(13, lx.textMuted, height: 1.45)),
              ],
            ],
          );
    putBlock('irregular', mergeParts([dictIrregular, aiBlocks['irregular']]));
    putBlock('decomposition', aiBlocks['decomposition']);
    putBlock('mnemonics', aiBlocks['mnemonics']);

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
      if (block != null) assembled.add(block);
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
            _HoverWord(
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
            busyKind: aiBusyKind,
          ),
        ],
      ],
    );
    return selectable ? LxSelectable(child: body) : body;
  }
}

/// Stored AI-generated info (AI完善 categories + AI助记） rendered with an
/// small "AI 生成" marker on every block, so it stays distinct from the
/// dictionary data above it. The blocks follow [order] (the saved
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

  /// Block keys hidden from display (see [DictEntryView.hiddenBlocks]).
  final List<String>? hiddenBlocks;

  const AiWordInfoSections({
    super.key,
    required this.info,
    this.entry,
    this.order,
    this.onEditMnemonic,
    this.hiddenBlocks,
  });

  @override
  Widget build(BuildContext context) {
    final byKey = buildAiWordInfoBlocks(
      context,
      info,
      entry: entry,
      onEditMnemonic: onEditMnemonic,
    );
    final extraItems = buildAiWordInfoExtraItems(context, info, entry: entry);
    if (byKey.isEmpty && extraItems.isEmpty) {
      return const SizedBox.shrink();
    }
    final lx = LxColors.of(context);
    final labelStyle = context.theme.typography.sm.copyWith(
      fontSize: 12.5,
      color: lx.textMuted,
      fontWeight: FontWeight.w600,
    );
    final widgets = <Widget>[];
    final hiddenKeys = hiddenBlocks?.toSet() ?? const <String>{};
    for (final k in resolveWordDetailOrder(order)) {
      if (hiddenKeys.contains(k)) continue;
      final extra = extraItems[k];
      final w =
          byKey[k] ??
          (extra == null
              ? null
              : _ExtraPanel(
                  labelStyle: labelStyle,
                  rows: [_ExtraRow(wordDetailBlockLabel(k), extra)],
                ));
      if (w != null) widgets.add(w);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < widgets.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          widgets[i],
        ],
      ],
    );
  }
}

/// The AI sub-blocks of [info] keyed by their (merged) word-detail block
/// key ('senses', 'examples', 'confusables', 'phrases', 'irregular',
/// 'mnemonics'), pruned against [entry] when given. The panel categories
/// (collocations/synonyms/antonyms/family) are built by
/// [buildAiWordInfoExtraItems] instead.
Map<String, Widget> buildAiWordInfoBlocks(
  BuildContext context,
  AiWordInfo info, {
  DictEntry? entry,
  Future<void> Function(int index, String current)? onEditMnemonic,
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

  // Quiet AI marker: a small dot + tiny muted label, so the block title
  // stays primary and the badge does not outshine the content.
  Widget header(String title) => Row(
    children: [
      Text(title, style: t(12.5, lx.textMuted, weight: FontWeight.w600)),
      const SizedBox(width: 6),
      Container(
        width: 5,
        height: 5,
        decoration: BoxDecoration(
          color: lx.accent.withValues(alpha: 0.55),
          shape: BoxShape.circle,
        ),
      ),
      const SizedBox(width: 4),
      Text('AI 生成', style: t(10, lx.textSubtle)),
    ],
  );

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
          header('释义'),
          const SizedBox(height: 4),
          if (phonetic.isNotEmpty)
            Text(
              phonetic.startsWith('/') ? phonetic : '/$phonetic/',
              style: t(13, lx.textMuted),
            ),
          for (final s in senses)
            Text(
              [
                field(s, 'pos'),
                field(s, 'meaning'),
              ].where((x) => x.isNotEmpty).join(' '),
              style: t(14, lx.text, h: 1.5),
            ),
        ],
      ),
    );
  }

  final examples = maps('examples').where((m) => field(m, 'en').isNotEmpty);
  if (examples.isNotEmpty) {
    addBlock(
      'examples',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header('例句'),
          const SizedBox(height: 4),
          for (final ex in examples) ...[
            _hoverEnglishText(field(ex, 'en'), t(13, lx.text, h: 1.45)),
            if (field(ex, 'zh').isNotEmpty)
              Text(field(ex, 'zh'), style: t(13, lx.textMuted, h: 1.45)),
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
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header('易混词'),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              style: t(13, lx.warning, h: 1.45),
              children: [
                for (var i = 0; i < confusables.length; i++) ...[
                  if (i > 0) const TextSpan(text: ' · '),
                  WidgetSpan(
                    child: _HoverWord(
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
        ],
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
          header('短语'),
          const SizedBox(height: 4),
          for (final p in phrases) ...[
            _hoverEnglishText(
              [
                field(p, 'phrase'),
                if (field(p, 'meaningZh').isNotEmpty) field(p, 'meaningZh'),
              ].join(' — '),
              t(14, lx.text, h: 1.5),
            ),
            if (field(p, 'exampleEn').isNotEmpty)
              _hoverEnglishText(
                field(p, 'exampleEn'),
                t(13, lx.textMuted, h: 1.45),
              ),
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
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('不规则动词'),
            const SizedBox(height: 4),
            Text(
              '过去式 ${past.join('/')} · 过去分词 ${participle.join('/')}',
              style: t(14, lx.text, h: 1.5),
            ),
          ],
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
            header('拆解'),
            const SizedBox(height: 4),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header('AI 助记'),
          const SizedBox(height: 4),
          for (var i = 0; i < info.mnemonics.length; i++) ...[
            if (i > 0) const SizedBox(height: 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _hoverEnglishText(
                    '· ${info.mnemonics[i]}',
                    t(14, lx.text, h: 1.5),
                  ),
                ),
                if (onEditMnemonic != null)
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
        _HoverWord(
          lookupText: w,
          child: Text(w, style: itemStyle),
        ),
    ];
  }
  return out;
}

/// The AI完善 / AI助记 buttons under the word detail. [busyKind] ('enrich'
/// or 'mnemonic') disables both and spins the running one. [compact] makes
/// the row shorter (34px, smaller label) for pinned bottom bars.
class AiWordActionRow extends StatelessWidget {
  final Future<void> Function()? onEnrich;
  final Future<void> Function()? onMnemonic;
  final String? busyKind;
  final bool compact;

  const AiWordActionRow({
    super.key,
    this.onEnrich,
    this.onMnemonic,
    this.busyKind,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    Widget button(String label, String kind, Future<void> Function()? cb) {
      final fbutton = FButton(
        variant: FButtonVariant.outline,
        size: compact ? FButtonSizeVariant.sm : FButtonSizeVariant.md,
        onPress: (busyKind == null && cb != null)
            ? () => unawaited(cb())
            : null,
        prefix: busyKind == kind
            ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
            : null,
        child: Text(label),
      );
      // Compact uses the button's own small-size height; forcing a tight
      // fixed height clips the label. Full size keeps the 40px row.
      return Expanded(
        child: compact ? fbutton : SizedBox(height: 40, child: fbutton),
      );
    }

    return Row(
      children: [
        if (onEnrich != null) button('AI 完善', 'enrich', onEnrich),
        if (onEnrich != null && onMnemonic != null) const SizedBox(width: 8),
        if (onMnemonic != null) button('AI 助记', 'mnemonic', onMnemonic),
      ],
    );
  }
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

  const _ExtraRow(this.label, this.items);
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
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 40,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(rows[i].label, style: labelStyle),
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

/// Every English token in [text] becomes a [_HoverWord]: hovering (mouse) or
/// tapping (touch) it pops up that word's dictionary explanation. Non-English
/// runs (Chinese, punctuation) stay plain text, so wrapping is unchanged.
Widget _hoverEnglishText(String text, TextStyle style) {
  final spans = <InlineSpan>[];
  var start = 0;
  for (final m in _englishTokenRe.allMatches(text)) {
    if (m.start > start) {
      spans.add(TextSpan(text: text.substring(start, m.start), style: style));
    }
    final word = m.group(0)!;
    spans.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: _HoverWord(
          lookupText: word,
          child: Text(word, style: style),
        ),
      ),
    );
    start = m.end;
  }
  if (start == 0) return Text(text, style: style);
  if (start < text.length) {
    spans.add(TextSpan(text: text.substring(start), style: style));
  }
  return Text.rich(TextSpan(style: style, children: spans));
}

final RegExp _englishTokenRe = RegExp(r"[A-Za-z][A-Za-z'\-]*");

/// Makes [child] (a word in the detail) pop up its dictionary explanation:
/// mouse hover shows it while hovered, a touch tap pins it until tapped
/// away. Only one popup exists at a time and its content carries no
/// [_HoverWord], so popups never nest （最多一层套娃）.
class _HoverWord extends StatefulWidget {
  final String lookupText;
  final Widget child;

  const _HoverWord({required this.lookupText, required this.child});

  @override
  State<_HoverWord> createState() => _HoverWordState();
}

class _HoverWordState extends State<_HoverWord> {
  final GlobalKey _anchorKey = GlobalKey();
  Timer? _showTimer;

  String get _word => widget.lookupText.trim();

  Rect? _anchorRect() {
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _show({required bool modal}) {
    final rect = _anchorRect();
    if (rect == null || !mounted) return;
    _WordPopup.show(context, _word, rect, modal: modal);
  }

  @override
  void dispose() {
    _showTimer?.cancel();
    _WordPopup.hideFor(_word);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_word.isEmpty) return widget.child;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        _WordPopup.hoverEnter(_word);
        _showTimer?.cancel();
        _showTimer = Timer(const Duration(milliseconds: 300), () {
          if (mounted) _show(modal: false);
        });
      },
      onExit: (_) {
        _showTimer?.cancel();
        _WordPopup.hoverExit(_word);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          // Touch/stylus only: mouse is served by hover above, and a tap
          // there would fight the hover popup. Tapping pins the popup.
          if (details.kind == PointerDeviceKind.touch ||
              details.kind == PointerDeviceKind.stylus) {
            _showTimer?.cancel();
            final rect = _anchorRect();
            if (rect != null) _WordPopup.toggle(context, _word, rect);
          }
        },
        child: KeyedSubtree(key: _anchorKey, child: widget.child),
      ),
    );
  }
}

/// The single word-explanation popup （一层）. Hover popups follow the mouse
/// (hide shortly after leaving the word); touch popups are pinned behind a
/// transparent barrier that any outside tap dismisses.
class _WordPopup {
  _WordPopup._();

  static OverlayEntry? _entry;
  static String? _word;
  static bool _modal = false;
  static Timer? _hideTimer;
  static Timer? _lifetimeTimer;

  /// Normalized word currently under the mouse (any _HoverWord instance),
  /// or null when the mouse is over no word. The popup hides only when this
  /// becomes null — entering another word never cancels the hide of the
  /// previous one without a following show/exit managing it.
  static String? _hoverKey;

  /// Screen rect of the word the popup is anchored to (for the global
  /// pointer listeners below).
  static Rect? _anchor;

  static String _key(String word) => word.trim().toLowerCase();

  static void hoverEnter(String word) {
    _hoverKey = _key(word);
    cancelPendingHide();
  }

  static void hoverExit(String word) {
    if (_hoverKey == _key(word)) _hoverKey = null;
    if (_modal || _entry == null || _hoverKey != null) return;
    _scheduleHide(const Duration(milliseconds: 180));
  }

  static void cancelPendingHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  /// Hides on the next event-loop turn (safe to call mid pointer dispatch).
  static void _hideSoon() {
    cancelPendingHide();
    _hideTimer = Timer(Duration.zero, hide);
  }

  static void _scheduleHide(Duration delay) {
    cancelPendingHide();
    _hideTimer = Timer(delay, hide);
  }

  static void hideFor(String word) {
    if (_key(word) == _word) hide();
  }

  static void hide() {
    cancelPendingHide();
    _lifetimeTimer?.cancel();
    _lifetimeTimer = null;
    _entry?.remove();
    _entry = null;
    _word = null;
    _modal = false;
    _anchor = null;
  }

  static void toggle(BuildContext context, String word, Rect anchor) {
    if (_key(word) == _word && _entry != null && _modal) {
      hide();
      return;
    }
    show(context, word, anchor, modal: true);
  }

  static Future<DictLookup?> _lookup(String word) async {
    try {
      final dict = dictionaryIfReady() ?? await OfflineDictionary.instance();
      return dict.lookup(word);
    } catch (_) {
      return null;
    }
  }

  static void show(
    BuildContext context,
    String word,
    Rect anchor, {
    required bool modal,
  }) {
    hide();
    final screen = MediaQuery.of(context).size;
    final width = screen.width - 24 < 300 ? screen.width - 24 : 300.0;
    var left = anchor.left;
    if (left + width > screen.width - 12) left = screen.width - 12 - width;
    if (left < 12) left = 12;
    // Below the word unless that would run off the bottom of the screen.
    final below = anchor.bottom + 170 < screen.height;
    final future = _lookup(word);
    _word = _key(word);
    _modal = modal;
    _anchor = anchor;
    if (!modal) {
      // Failsafe: a hover popup never outlives this, even when no exit
      // event ever arrives (wheel-scrolled away under a stationary mouse,
      // window focus lost, word unmounted without disposal, ...).
      _lifetimeTimer = Timer(const Duration(seconds: 6), hide);
    }
    _entry = OverlayEntry(
      builder: (overlayContext) {
        final lx = LxColors.of(overlayContext);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (modal)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: hide,
                child: const SizedBox.expand(),
              ),
            Positioned(
              left: left,
              top: below ? anchor.bottom + 6 : null,
              bottom: below ? null : screen.height - anchor.top + 6,
              width: width,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: lx.surface,
                  borderRadius: BorderRadius.circular(LxRadius.md),
                  border: Border.all(color: lx.border),
                  boxShadow: lxCardShadow,
                ),
                child: _WordPopupCard(word: word, future: future),
              ),
            ),
            // Screen-wide, non-absorbing pointer watch: scrolling (wheel
            // signal, or a touch drag that leaves the anchor), or pressing
            // anywhere away from the word, dismisses the popup. These are
            // the cases where the word's own hover-exit may never fire.
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) _hideSoon();
              },
              onPointerDown: (event) {
                final a = _anchor;
                if (a != null && !a.inflate(16).contains(event.position)) {
                  _hideSoon();
                }
              },
              onPointerMove: (event) {
                final a = _anchor;
                if (a != null &&
                    _modal &&
                    !a.inflate(40).contains(event.position)) {
                  _hideSoon();
                }
              },
              child: const SizedBox.expand(),
            ),
          ],
        );
      },
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }
}

/// Plain (non-interactive, no nested hover words) dictionary summary shown
/// in the [_WordPopup]: headword, phonetic, inflection note, first senses.
class _WordPopupCard extends StatelessWidget {
  final String word;
  final Future<DictLookup?> future;

  const _WordPopupCard({required this.word, required this.future});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    TextStyle t(double size, Color color, {FontWeight? weight}) =>
        typo.sm.copyWith(fontSize: size, color: color, fontWeight: weight);

    return FutureBuilder<DictLookup?>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Text('正在加载词典…', style: t(13, lx.textMuted));
        }
        final lookup = snapshot.data;
        if (lookup == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(word, style: t(15, lx.text, weight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('词典未收录', style: t(13, lx.textMuted)),
            ],
          );
        }
        final entry = lookup.entry;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 6,
              children: [
                Text(
                  entry.word,
                  style: t(15, lx.text, weight: FontWeight.w700),
                ),
                if (entry.phonetic.isNotEmpty)
                  Text('/${entry.phonetic}/', style: t(13, lx.textMuted)),
              ],
            ),
            if (lookup.inflectionNote != null) ...[
              const SizedBox(height: 2),
              Text(lookup.inflectionNote!, style: t(12, lx.textMuted)),
            ],
            for (var i = 0; i < entry.senses.length && i < 3; i++) ...[
              const SizedBox(height: 4),
              Text(
                _senseLine(entry.senses[i]),
                style: typo.sm.copyWith(
                  fontSize: 13,
                  color: lx.text,
                  height: 1.45,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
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
