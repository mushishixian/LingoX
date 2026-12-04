import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_fields.dart';

class AnkiSyncReport {
  int added = 0;
  int updated = 0;
  int deleted = 0;
  int recreated = 0;
  final List<({String card, String error})> failures = [];

  bool get ok => failures.isEmpty;

  String get summary {
    final parts = <String>[
      '新增 $added',
      '更新 $updated',
      '重建 $recreated',
      '删除 $deleted',
    ];
    if (failures.isNotEmpty) parts.add('失败 ${failures.length}');
    return parts.join('，');
  }
}

/// One-way sync of LingoX study cards into Anki through AnkiConnect.
class AnkiSyncService {
  AnkiSyncService({required this.repository, required this.client});

  final LingoRepository repository;
  final AnkiConnectClient client;

  /// Number of actions sent per `multi` request.
  static const int _batchSize = 25;

  static const String _notConfiguredMessage =
      '请先在 设置 → Anki 同步 中选择牌组、笔记模板并映射字段';

  Future<AnkiSyncReport> sync(
    AppSettings s, {
    void Function(String stage, int done, int total)? onProgress,
  }) async {
    final deck = s.ankiDeck.trim();
    final model = s.ankiModel.trim();
    final hasMapping = s.ankiFieldMap.values.any((v) => v.isNotEmpty);
    if (deck.isEmpty || model.isEmpty || !hasMapping) {
      throw const AnkiConnectException(_notConfiguredMessage);
    }

    await client.version(s);
    await client.invoke(s, 'createDeck', {'deck': deck});

    final report = AnkiSyncReport();

    // 1. Deletions of cards removed in LingoX.
    final deletions = await repository.listPendingAnkiDeletions();
    if (deletions.isNotEmpty) {
      onProgress?.call('删除', 0, deletions.length);
      await client.invoke(s, 'deleteNotes', {'notes': deletions});
      await repository.clearPendingAnkiDeletions(deletions);
      report.deleted = deletions.length;
      onProgress?.call('删除', deletions.length, deletions.length);
    }

    var fieldNames = s.ankiModelFields;
    if (fieldNames.isEmpty) {
      fieldNames = await client.modelFieldNames(s, model);
    }
    if (fieldNames.isEmpty) {
      throw AnkiConnectException('笔记模板 "$model" 没有字段');
    }

    final cards = await repository.listStudyCards();
    // No note yet → add. Has a note but isn't confirmed 'synced' (dirty, or a
    // 'pending' card that already carries an id) → update, or recreate if the
    // note no longer exists in Anki. Never add a second note for one card.
    final pending = [
      for (final c in cards)
        if (c.ankiNoteId == null) c,
    ];
    final dirty = [
      for (final c in cards)
        if (c.ankiNoteId != null && c.ankiSyncStatus != 'synced') c,
    ];

    // 2. New notes for pending cards.
    if (pending.isNotEmpty) {
      await _addCards(
        s,
        pending,
        fieldNames,
        report,
        stage: '新增',
        recreate: false,
        onProgress: onProgress,
      );
    }

    // 3. Updates for dirty cards; notes that vanished in Anki are re-added.
    if (dirty.isNotEmpty) {
      final infos = await client.invoke(s, 'notesInfo', {
        'notes': [for (final c in dirty) c.ankiNoteId],
      });
      final infoList = infos is List ? infos : const [];

      final missing = <StudyCard>[];
      final existing = <StudyCard>[];
      for (var i = 0; i < dirty.length; i++) {
        final info = i < infoList.length ? infoList[i] : null;
        if (info is Map && info.isNotEmpty) {
          existing.add(dirty[i]);
        } else {
          missing.add(dirty[i]);
        }
      }

      if (missing.isNotEmpty) {
        await _addCards(
          s,
          missing,
          fieldNames,
          report,
          stage: '重建',
          recreate: true,
          onProgress: onProgress,
        );
      }
      if (existing.isNotEmpty) {
        await _updateCards(s, existing, fieldNames, report, onProgress);
      }
    }

    return report;
  }

  Future<void> _addCards(
    AppSettings s,
    List<StudyCard> cards,
    List<String> fieldNames,
    AnkiSyncReport report, {
    required String stage,
    required bool recreate,
    void Function(String stage, int done, int total)? onProgress,
  }) async {
    final deck = s.ankiDeck.trim();
    final model = s.ankiModel.trim();
    onProgress?.call(stage, 0, cards.length);

    for (var start = 0; start < cards.length; start += _batchSize) {
      final chunk = cards.sublist(
        start,
        (start + _batchSize) < cards.length ? start + _batchSize : cards.length,
      );
      final results = await client.multi(s, [
        for (final card in chunk)
          (
            action: 'addNote',
            params: {
              'note': {
                'deckName': deck,
                'modelName': model,
                'fields': _fieldsFor(card, s, fieldNames),
                'tags': ankiTagsFor(card, s.ankiExtraTags),
                'options': {
                  'allowDuplicate': s.ankiAllowDuplicate,
                  'duplicateScope': 'deck',
                },
              },
            },
          ),
      ]);

      for (var i = 0; i < chunk.length; i++) {
        final card = chunk[i];
        final item = results[i];
        final noteId = item.result;
        if (item.error == null && noteId is num) {
          await repository.setStudyCardAnkiState(
            card.id,
            noteId: noteId.toInt(),
            status: 'synced',
          );
          if (recreate) {
            report.recreated++;
          } else {
            report.added++;
          }
        } else {
          report.failures.add((
            card: _cardLabel(card),
            error: _translateAddError(item.error ?? '未知错误'),
          ));
        }
      }
      onProgress?.call(stage, start + chunk.length, cards.length);
    }
  }

  Future<void> _updateCards(
    AppSettings s,
    List<StudyCard> cards,
    List<String> fieldNames,
    AnkiSyncReport report,
    void Function(String stage, int done, int total)? onProgress,
  ) async {
    onProgress?.call('更新', 0, cards.length);

    for (var start = 0; start < cards.length; start += _batchSize) {
      final chunk = cards.sublist(
        start,
        (start + _batchSize) < cards.length ? start + _batchSize : cards.length,
      );
      final results = await client.multi(s, [
        for (final card in chunk)
          (
            action: 'updateNote',
            params: {
              'note': {
                'id': card.ankiNoteId,
                'fields': _fieldsFor(card, s, fieldNames),
                'tags': ankiTagsFor(card, s.ankiExtraTags),
              },
            },
          ),
      ]);

      for (var i = 0; i < chunk.length; i++) {
        final card = chunk[i];
        final item = results[i];
        if (item.error == null) {
          await repository.setStudyCardAnkiState(card.id, status: 'synced');
          report.updated++;
        } else {
          report.failures.add((card: _cardLabel(card), error: item.error!));
        }
      }
      onProgress?.call('更新', start + chunk.length, cards.length);
    }
  }

  Map<String, String> _fieldsFor(
    StudyCard card,
    AppSettings s,
    List<String> fieldNames,
  ) => {
    for (final field in fieldNames)
      field: ankiFieldValue(card, s.ankiFieldMap[field] ?? ''),
  };

  String _cardLabel(StudyCard card) {
    final front = card.front.trim();
    if (front.isEmpty) return '卡片 #${card.id}';
    return front.length > 30 ? '${front.substring(0, 30)}…' : front;
  }

  String _translateAddError(String error) {
    if (error.contains('duplicate')) return 'Anki 中已有重复笔记';
    if (error.contains('empty')) {
      return '首个字段为空，Anki 无法创建（检查字段映射）';
    }
    return error;
  }
}
