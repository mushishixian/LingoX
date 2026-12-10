import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/dictionary/word_resources.dart';
import 'package:lingox/core/models/ai_word_info.dart';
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

bool _hasNounSense(DictEntry entry) =>
    entry.senses.any((s) => s.pos == 'n.' || s.pos.startsWith('n.'));

String _formatConfusables(List<DictConfusable> items, {int max = 3}) {
  return items
      .take(max)
      .map(
        (c) => c.displayHint.isEmpty ? c.word : '${c.word} (${c.displayHint})',
      )
      .join(' · ');
}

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

  const DictEntryView(
    this.lookup, {
    super.key,
    this.compact = false,
    this.aiInfo,
    this.onAiEnrich,
    this.onAiMnemonic,
    this.aiBusyKind,
    this.isSticking = false,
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

    return LxSelectable(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                entry.word,
                style: style(
                  compact ? 17 : 22,
                  lx.text,
                  weight: FontWeight.w700,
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
          if (pills.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: pills),
          ],
          if (lookup.inflectionNote != null) ...[
            const SizedBox(height: 8),
            Text(lookup.inflectionNote!, style: style(13, lx.textMuted)),
          ],
          if (entry.senses.isNotEmpty) ...[
            const SizedBox(height: 10),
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
          if (extras != null && extras.confusables.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '易混淆：${_formatConfusables(extras.confusables, max: compact ? 2 : 3)}',
              style: style(13, lx.warning, height: 1.45),
            ),
          ],
          if (!compact &&
              (forms.isNotEmpty ||
                  (extras != null &&
                      (extras.collocations.isNotEmpty ||
                          extras.synonyms.isNotEmpty ||
                          extras.antonyms.isNotEmpty ||
                          extras.family.isNotEmpty)))) ...[
            const SizedBox(height: 12),
            // Word forms and related words: one row per kind, a fixed label
            // column, and items that never break in the middle.
            _ExtraPanel(
              labelStyle: style(12.5, lx.textMuted, weight: FontWeight.w600),
              rows: [
                if (forms.isNotEmpty)
                  _ExtraRow('词形', [
                    for (final (label, word) in forms)
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '$label ',
                            style: style(12.5, lx.textMuted, height: 1.5),
                          ),
                          TextSpan(
                            text: word,
                            style: style(
                              14,
                              lx.text,
                              weight: FontWeight.w500,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                  ]),
                if (extras != null && extras.collocations.isNotEmpty)
                  _ExtraRow('搭配', [
                    for (final c in extras.collocations)
                      TextSpan(text: c, style: style(14, lx.text, height: 1.5)),
                  ]),
                if (extras != null && extras.synonyms.isNotEmpty)
                  _ExtraRow('近义', [
                    for (final w in extras.synonyms)
                      TextSpan(text: w, style: style(14, lx.text, height: 1.5)),
                  ]),
                if (extras != null && extras.antonyms.isNotEmpty)
                  _ExtraRow('反义', [
                    for (final w in extras.antonyms)
                      TextSpan(text: w, style: style(14, lx.text, height: 1.5)),
                  ]),
                if (extras != null && extras.family.isNotEmpty)
                  _ExtraRow('词族', [
                    for (final w in extras.family)
                      TextSpan(text: w, style: style(14, lx.text, height: 1.5)),
                  ]),
              ],
            ),
          ],
          if (!compact && extras != null) ...[
            if (extras.examples.isNotEmpty) ...[
              const SizedBox(height: 10),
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
                      Text(
                        extras.examples[i].en,
                        style: style(13, lx.text, height: 1.45),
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
            ] else if (extras.phrasalExample.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: lx.surfaceMuted,
                  borderRadius: BorderRadius.circular(LxRadius.sm),
                ),
                child: Text(
                  extras.phrasalExample,
                  style: style(13, lx.text, height: 1.45),
                ),
              ),
            ],
          ],
          if (!compact && entry.resources.confusableGroups.isNotEmpty) ...[
            const SizedBox(height: 12),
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
              _ConfusableGroupCard(
                info: entry.resources.confusableGroups[i],
              ),
            ],
          ],
          if (!compact && entry.resources.phrases.isNotEmpty) ...[
            const SizedBox(height: 12),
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
              Text(
                [
                  entry.resources.phrases[i].phrase,
                  if (entry.resources.phrases[i].meaningZh.isNotEmpty)
                    entry.resources.phrases[i].meaningZh
                  else if (entry.resources.phrases[i].meaningEn.isNotEmpty)
                    entry.resources.phrases[i].meaningEn,
                ].join(' — '),
                style: style(14, lx.text, height: 1.5),
              ),
              if (entry.resources.phrases[i].exampleEn.isNotEmpty)
                Text(
                  entry.resources.phrases[i].exampleEn,
                  style: style(13, lx.textMuted, height: 1.45),
                ),
            ],
          ],
          if (!compact && entry.resources.irregular != null) ...[
            const SizedBox(height: 12),
            Text(
              '不规则动词',
              style: style(12.5, lx.textMuted, weight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '过去式 ${entry.resources.irregular!.pastForms.join('/')} · '
              '过去分词 ${entry.resources.irregular!.participleForms.join('/')}'
              '${entry.resources.irregular!.pattern.isEmpty ? '' : '（${entry.resources.irregular!.pattern} 型）'}',
              style: style(14, lx.text, height: 1.5),
            ),
            for (final ex in entry.resources.irregular!.examples.take(2)) ...[
              const SizedBox(height: 2),
              Text(
                '${ex.formLabel}：${ex.en}',
                style: style(13, lx.textMuted, height: 1.45),
              ),
              if (ex.zh.isNotEmpty)
                Text(ex.zh, style: style(13, lx.textMuted, height: 1.45)),
            ],
          ],
          if (!compact && aiInfo != null && !aiInfo!.isEmpty) ...[
            const SizedBox(height: 12),
            AiWordInfoSections(info: aiInfo!),
          ],
          if (!compact && (onAiEnrich != null || onAiMnemonic != null)) ...[
            const SizedBox(height: 12),
            AiWordActionRow(
              onEnrich: onAiEnrich,
              onMnemonic: onAiMnemonic,
              busyKind: aiBusyKind,
            ),
          ],
        ],
      ),
    );
  }
}

/// Stored AI-generated info (AI完善 categories + AI助记） rendered with an
/// "AI 生成" badge on every block, so it stays visually distinct from the
/// dictionary data above it.
class AiWordInfoSections extends StatelessWidget {
  final AiWordInfo info;

  const AiWordInfoSections({super.key, required this.info});

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final enrich = info.enrich;

    TextStyle t(double size, Color color, {FontWeight? weight, double? h}) =>
        typo.sm.copyWith(
          fontSize: size,
          color: color,
          fontWeight: weight,
          height: h,
        );

    List<String> strings(String key) {
      final v = enrich[key];
      if (v is! List) return const [];
      return [
        for (final e in v)
          if (e.toString().trim().isNotEmpty) e.toString().trim(),
      ];
    }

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

    Widget header(String title) => Row(
      children: [
        Text(
          title,
          style: t(12.5, lx.textMuted, weight: FontWeight.w600),
        ),
        const SizedBox(width: 6),
        _DictPill(label: 'AI 生成', fg: lx.accent, bg: lx.accentSoft),
      ],
    );

    final blocks = <Widget>[];
    void addBlock(Widget w) {
      if (blocks.isNotEmpty) blocks.add(const SizedBox(height: 12));
      blocks.add(w);
    }

    final phonetic = enrich['phonetic']?.toString().trim() ?? '';
    final senses = maps('senses').where((m) => field(m, 'meaning').isNotEmpty);
    if (phonetic.isNotEmpty || senses.isNotEmpty) {
      addBlock(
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
                [field(s, 'pos'), field(s, 'meaning')]
                    .where((x) => x.isNotEmpty)
                    .join(' '),
                style: t(14, lx.text, h: 1.5),
              ),
          ],
        ),
      );
    }

    final examples = maps('examples').where((m) => field(m, 'en').isNotEmpty);
    if (examples.isNotEmpty) {
      addBlock(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('例句'),
            const SizedBox(height: 4),
            for (final ex in examples) ...[
              Text(field(ex, 'en'), style: t(13, lx.text, h: 1.45)),
              if (field(ex, 'zh').isNotEmpty)
                Text(field(ex, 'zh'), style: t(13, lx.textMuted, h: 1.45)),
            ],
          ],
        ),
      );
    }

    final relatedRows = <_ExtraRow>[
      if (strings('collocations').isNotEmpty)
        _ExtraRow('搭配', [
          for (final w in strings('collocations'))
            TextSpan(text: w, style: t(14, lx.text, h: 1.5)),
        ]),
      if (strings('synonyms').isNotEmpty)
        _ExtraRow('近义', [
          for (final w in strings('synonyms'))
            TextSpan(text: w, style: t(14, lx.text, h: 1.5)),
        ]),
      if (strings('antonyms').isNotEmpty)
        _ExtraRow('反义', [
          for (final w in strings('antonyms'))
            TextSpan(text: w, style: t(14, lx.text, h: 1.5)),
        ]),
      if (strings('family').isNotEmpty)
        _ExtraRow('词族', [
          for (final w in strings('family'))
            TextSpan(text: w, style: t(14, lx.text, h: 1.5)),
        ]),
    ];
    if (relatedRows.isNotEmpty) {
      addBlock(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('关联词'),
            const SizedBox(height: 6),
            _ExtraPanel(
              labelStyle: t(12.5, lx.textMuted, weight: FontWeight.w600),
              rows: relatedRows,
            ),
          ],
        ),
      );
    }

    final confusables = maps('confusables').where(
      (m) => field(m, 'word').isNotEmpty,
    );
    if (confusables.isNotEmpty) {
      addBlock(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('易混词'),
            const SizedBox(height: 4),
            Text(
              confusables
                  .map(
                    (m) => field(m, 'meaningZh').isEmpty
                        ? field(m, 'word')
                        : '${field(m, 'word')}（${field(m, 'meaningZh')}）',
                  )
                  .join(' · '),
              style: t(13, lx.warning, h: 1.45),
            ),
          ],
        ),
      );
    }

    final phrases = maps('phrases').where((m) => field(m, 'phrase').isNotEmpty);
    if (phrases.isNotEmpty) {
      addBlock(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('短语'),
            const SizedBox(height: 4),
            for (final p in phrases) ...[
              Text(
                [
                  field(p, 'phrase'),
                  if (field(p, 'meaningZh').isNotEmpty) field(p, 'meaningZh'),
                ].join(' — '),
                style: t(14, lx.text, h: 1.5),
              ),
              if (field(p, 'exampleEn').isNotEmpty)
                Text(field(p, 'exampleEn'), style: t(13, lx.textMuted, h: 1.45)),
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

    if (info.mnemonics.isNotEmpty) {
      addBlock(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('AI 助记'),
            const SizedBox(height: 4),
            for (final m in info.mnemonics)
              Text('· $m', style: t(14, lx.text, h: 1.5)),
          ],
        ),
      );
    }

    if (blocks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks,
    );
  }
}

/// The AI完善 / AI助记 buttons under the word detail. [busyKind] ('enrich'
/// or 'mnemonic') disables both and spins the running one.
class AiWordActionRow extends StatelessWidget {
  final Future<void> Function()? onEnrich;
  final Future<void> Function()? onMnemonic;
  final String? busyKind;

  const AiWordActionRow({
    super.key,
    this.onEnrich,
    this.onMnemonic,
    this.busyKind,
  });

  @override
  Widget build(BuildContext context) {
    Widget button(String label, String kind, Future<void> Function()? cb) =>
        Expanded(
          child: SizedBox(
            height: 40,
            child: FButton(
              variant: FButtonVariant.outline,
              onPress: (busyKind == null && cb != null)
                  ? () => unawaited(cb())
                  : null,
              prefix: busyKind == kind
                  ? const FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    )
                  : null,
              child: Text(label),
            ),
          ),
        );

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
          Text(info.title, style: t(14, lx.text, weight: FontWeight.w600)),
          if (meaningLine.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(meaningLine, style: t(13, lx.text)),
          ],
          if (info.exampleEn.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(info.exampleEn, style: t(13, lx.textMuted)),
            if (info.exampleZh.isNotEmpty)
              Text(info.exampleZh, style: t(13, lx.textMuted)),
          ],
          for (final n in info.note) ...[
            const SizedBox(height: 2),
            Text('· $n', style: t(13, lx.text)),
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
  final List<InlineSpan> items;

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
                    children: [
                      for (final item in rows[i].items) Text.rich(item),
                    ],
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
