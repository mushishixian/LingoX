import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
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

/// Text for a vocabulary card back: phonetic, optional inflection note, then
/// one sense per line.
String dictCardBack(DictLookup lookup) {
  final entry = lookup.entry;
  final lines = <String>[
    if (entry.phonetic.isNotEmpty) '/${entry.phonetic}/',
    if (lookup.inflectionNote != null) lookup.inflectionNote!,
    for (final sense in entry.senses) _senseLine(sense),
  ];
  return lines.join('\n');
}

/// Dictionary entry: headword, phonetic, exam and frequency tags, inflection
/// note, one row per sense and (when not [compact]) the inflected forms.
class DictEntryView extends StatelessWidget {
  final DictLookup lookup;
  final bool compact;

  const DictEntryView(this.lookup, {super.key, this.compact = false});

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

    final pills = <Widget>[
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

    final forms = [
      for (final e in entry.forms.entries) '${e.key} ${e.value}',
    ];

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
            Text(
              lookup.inflectionNote!,
              style: style(13, lx.textMuted),
            ),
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
          if (!compact && forms.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              forms.join(' · '),
              style: style(13, lx.textMuted, height: 1.5),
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
