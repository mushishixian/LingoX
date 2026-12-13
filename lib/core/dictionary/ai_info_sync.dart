import 'package:flutter/foundation.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

import 'dict_example_store.dart';
import 'offline_dictionary.dart';

/// Copies stored AI info into the places that present it as part of the
/// word's own material, so every surface stays complete without the
/// generating page being open:
///
/// * the dictionary examples store ([DictExampleStore]), which the
///   offline dictionary merges into every lookup's examples;
/// * the matching study card's back (the same blocks
///   `buildWordCardDraft` would have written for a new card).
///
/// All functions here are idempotent and never throw into callers that
/// just saved fresh AI info: copy-on-save is a best-effort side effect,
/// and [repairAiInfo] re-runs the whole copy later.

/// The AI完善 examples of [info] as dictionary examples (both languages
/// required, matching what the example store keeps).
List<DictExample> aiInfoExamples(AiWordInfo info) {
  final raw = info.enrich['examples'];
  if (raw is! List) return const [];
  return [
    for (final e in raw)
      if (e is Map &&
          (e['en']?.toString().trim().isNotEmpty ?? false) &&
          (e['zh']?.toString().trim().isNotEmpty ?? false))
        DictExample(
          en: e['en'].toString().trim(),
          zh: e['zh'].toString().trim(),
          ai: true,
        ),
  ];
}

/// Copies [info]'s examples into the dictionary example store.
Future<void> syncAiInfoToDictionary(
  AiWordInfo info, {
  DictExampleStore? store,
}) async {
  final examples = aiInfoExamples(info);
  if (examples.isEmpty) return;
  await (store ?? DictExampleStore.instance).add(info.word, examples);
}

/// The card back [back] with [info]'s missing AI content appended in the
/// same block shapes `buildWordCardDraft` writes:
///
/// * AI senses whose meaning is not in the back yet (bullet lines);
/// * AI examples whose English is not in the back yet (quote blocks),
///   inserted before the mnemonics block when there is one;
/// * the mnemonics block (`助记：` + `- …` lines), replaced wholesale so
///   manual edits and regenerations never leave stale lines behind,
///   appended when the back has none.
///
/// Returns [back] unchanged when nothing is missing.
String appendAiInfoToCardBack(String back, AiWordInfo info) {
  final blocks = back.trim().isEmpty ? <String>[] : back.split('\n\n');
  var changed = false;

  final senses = info.enrich['senses'];
  if (senses is List) {
    final lines = <String>[];
    for (final s in senses) {
      if (s is! Map) continue;
      final meaning = (s['meaning']?.toString() ?? '')
          .replaceAll(RegExp(r'\s*\n\s*'), ' ')
          .trim();
      if (meaning.isEmpty || back.contains(meaning)) continue;
      final pos = s['pos']?.toString().trim() ?? '';
      lines.add(pos.isEmpty ? '- $meaning' : '- *$pos* $meaning');
    }
    if (lines.isNotEmpty) {
      blocks.add(lines.join('\n'));
      changed = true;
    }
  }

  final rawExamples = info.enrich['examples'];
  if (rawExamples is List) {
    final missing = <String>[];
    for (final e in rawExamples) {
      if (e is! Map) continue;
      final en = e['en']?.toString().trim() ?? '';
      final zh = e['zh']?.toString().trim() ?? '';
      if (en.isEmpty || back.contains(en)) continue;
      missing.add(wordCardExampleQuote(en, zh));
    }
    if (missing.isNotEmpty) {
      final at = blocks.indexWhere(_isMnemonicsBlock);
      if (at >= 0) {
        blocks.insertAll(at, missing);
      } else {
        blocks.addAll(missing);
      }
      changed = true;
    }
  }

  final mnemonics = [
    for (final m in info.mnemonics)
      if (m.trim().isNotEmpty) m.trim(),
  ];
  if (mnemonics.isNotEmpty) {
    final block = ['助记：', for (final m in mnemonics) '- $m'].join('\n');
    final at = blocks.indexWhere(_isMnemonicsBlock);
    if (at >= 0) {
      if (blocks[at] != block) {
        blocks[at] = block;
        changed = true;
      }
    } else {
      blocks.add(block);
      changed = true;
    }
  }

  return changed ? blocks.join('\n\n') : back;
}

bool _isMnemonicsBlock(String block) =>
    block.startsWith('助记：') || block.startsWith('助记:');

/// Copies [info] into the matching study card's back. Returns whether
/// the card changed.
Future<bool> syncAiInfoToCard(
  LingoRepository repo,
  AiWordInfo info, {
  StudyCard? card,
}) async {
  final target = card ?? await repo.findStudyCardByFront(info.word);
  if (target == null) return false;
  final newBack = appendAiInfoToCardBack(target.back, info);
  if (newBack == target.back) return false;
  await repo.updateStudyCard(target.copyWith(back: newBack));
  return true;
}

/// Copy-on-save hook: after a fresh AI info record is persisted, mirror
/// it into the dictionary examples and the matching card. Never throws.
Future<void> syncAiInfoAfterSave(
  LingoRepository repo,
  AiWordInfo info, {
  DictExampleStore? store,
}) async {
  try {
    await syncAiInfoToDictionary(info, store: store);
    await syncAiInfoToCard(repo, info);
  } catch (e) {
    debugPrint('[aiinfo] sync after save failed for ${info.word}: $e');
  }
}

/// One-time-style backfill: copies every stored AI info record into the
/// dictionary examples (one batched write) and card backs. Idempotent —
/// running it on already-repaired data changes nothing — so it is safe
/// to run at startup. Returns how many words' examples were offered to
/// the dictionary store and how many card backs were updated.
Future<({int dictionaryWords, int cardsUpdated})> repairAiInfo(
  LingoRepository repo, {
  DictExampleStore? store,
}) async {
  final infos = await repo.listAiWordInfos();
  if (infos.isEmpty) return (dictionaryWords: 0, cardsUpdated: 0);

  final byWord = <String, List<DictExample>>{};
  for (final info in infos) {
    final examples = aiInfoExamples(info);
    if (examples.isNotEmpty) byWord[info.word] = examples;
  }
  if (byWord.isNotEmpty) {
    await (store ?? DictExampleStore.instance).addMany(byWord);
  }

  // Bulk front-key map (first card wins, like findStudyCardByFront) so
  // the repair is one pass over the cards, not one scan per record.
  final cardsByFront = <String, StudyCard>{};
  for (final card in await repo.listStudyCards()) {
    cardsByFront.putIfAbsent(studyCardFrontKey(card.front), () => card);
  }

  var updated = 0;
  for (final info in infos) {
    final key = studyCardFrontKey(info.word);
    final card = cardsByFront[key];
    if (card == null) continue;
    if (await syncAiInfoToCard(repo, info, card: card)) {
      updated++;
      cardsByFront[key] = card.copyWith(
        back: appendAiInfoToCardBack(card.back, info),
      );
    }
  }
  return (dictionaryWords: byWord.length, cardsUpdated: updated);
}
