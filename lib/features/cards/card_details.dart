import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/listening_card.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/srs/card_familiarity.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';

/// One label/value row of the card details section.
class CardDetailRow {
  const CardDetailRow(this.label, this.value, {this.link = false});

  final String label;
  final String value;

  /// The value is a URL: shown with a copy action.
  final bool link;
}

/// Local time as yyyy-MM-dd HH:mm, or '' when [iso] is empty or unparsable.
String formatCardDetailTime(String iso) {
  if (iso.isEmpty) return '';
  final d = DateTime.tryParse(iso);
  return d == null ? '' : formatCardDetailDateTime(d);
}

/// Local time of [date] as yyyy-MM-dd HH:mm.
String formatCardDetailDateTime(DateTime date) {
  final d = date.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} '
      '${two(d.hour)}:${two(d.minute)}';
}

/// Rows of the 详情 section for [card]. Rows with an empty value are left out.
///
List<CardDetailRow> cardDetailRows(StudyCard card, {required bool ankiOn}) {
  final srs = card.srs;
  final origin = [
    card.originApp,
    card.originTitle,
  ].where((s) => s.trim().isNotEmpty).join(' — ');
  final ankiStatus = switch (card.ankiSyncStatus) {
    'synced' => card.ankiNoteId == null
        ? '已同步'
        : '已同步 #${card.ankiNoteId}',
    'dirty' => '待更新',
    _ => '未同步',
  };
  final rows = <CardDetailRow>[
    CardDetailRow('类型', cardKindLabel(card.effectiveKind)),
    CardDetailRow('来源', cardFeatureLabel(card)),
    CardDetailRow('来自', origin),
    CardDetailRow('网址', card.originUrl, link: true),
    CardDetailRow('原句', card.originContext),
    CardDetailRow('创建时间', formatCardDetailTime(card.createdAt)),
    CardDetailRow('修改时间', formatCardDetailTime(card.updatedAt)),
    if (srs != null) ...[
      CardDetailRow('复习次数', '${srs.reps}'),
      CardDetailRow('遗忘次数', '${srs.lapses}'),
      CardDetailRow('上次复习', srs.lastReview == null
          ? ''
          : formatCardDetailDateTime(srs.lastReview!)),
      CardDetailRow('下次复习', formatCardDetailDateTime(srs.due)),
      if (srs.stability != null)
        CardDetailRow(
          '稳定性',
          '${srs.stability!.toStringAsFixed(1)} 天',
        ),
      if (srs.difficulty != null)
        CardDetailRow(
          '难度',
          '${srs.difficulty!.toStringAsFixed(1)} / 10',
        ),
    ],
    CardDetailRow('熟悉度', cardFamiliarity(card).labelZh),
    CardDetailRow(
      '标签',
      card.tags
          .where((t) => !t.startsWith(kListeningAudioTagPrefix))
          .join(' · '),
    ),
    if (ankiOn) CardDetailRow('Anki 状态', ankiStatus),
  ];
  return rows.where((r) => r.value.trim().isNotEmpty).toList();
}

/// The 详情 section: rows from [cardDetailRows] in one card. Long values wrap;
/// URLs get a copy button, so a 390 px phone never overflows.
class CardDetailsPanel extends StatelessWidget {
  const CardDetailsPanel({super.key, required this.rows});

  final List<CardDetailRow> rows;

  @override
  Widget build(BuildContext context) {
    return LxCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final row in rows) _CardDetailRowView(row: row),
        ],
      ),
    );
  }
}

class _CardDetailRowView extends StatelessWidget {
  const _CardDetailRowView({required this.row});

  final CardDetailRow row;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    final typo = context.theme.typography;
    final value = Text(
      row.value,
      maxLines: row.link ? 2 : null,
      overflow: row.link ? TextOverflow.ellipsis : null,
      style: typo.sm.copyWith(color: lx.text),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              row.label,
              style: typo.sm.copyWith(color: lx.textMuted),
            ),
          ),
          Expanded(
            child: row.link
                ? Row(
                    children: [
                      Expanded(child: value),
                      LxIconAction(
                        icon: FIcons.copy,
                        tooltip: '复制网址',
                        onPress: () async {
                          await Clipboard.setData(
                            ClipboardData(text: row.value),
                          );
                          if (!context.mounted) return;
                          showFToast(
                            context: context,
                            title: const Text('已复制网址'),
                          );
                        },
                      ),
                    ],
                  )
                : LxSelectable(child: value),
          ),
        ],
      ),
    );
  }
}
